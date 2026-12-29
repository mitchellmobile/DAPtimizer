import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// What can be installed on a player. Its ways differ by what the player runs now: where the file goes and what to do on the player.
struct Firmwares: Decodable, Hashable {
    struct Way: Decodable, Hashable { let to, name, steps: String; let from: [String]?; let itself: String? }
    struct Choice: Decodable, Identifiable, Hashable {
        let id, name, by, note, page: String
        let get: String?
        let ways: [Way]
        func way(_ now: String) -> Way? { ways.first { $0.from?.contains(now) ?? true } }
    }
    let kind, help: String
    let stuck: String?
    let choices: [Choice]
}

/// Gets a firmware ready and puts it on the card. A Q2 with Q2 Pod installs it by itself; on others the person starts it.
@MainActor @Observable
final class Flasher {
    struct File { let path, name, version, sha: String; let sure: Bool }
    struct Drive: Decodable, Identifiable, Hashable { let id, name, path: String }
    static private(set) var copying = false   // for the whole app, so it doesn't quit halfway
    static var onFinish: (() -> Void)?
    static private weak var last: Flasher?

    let dap: Dap, library: String
    var now: String { didSet { if now != oldValue { reset() } } }
    var choice: Firmwares.Choice { didSet { if choice != oldValue { reset() } } }
    private(set) var file: File?
    private(set) var drives: [Drive] = []
    var drive: String? { didSet { if drive != oldValue { asks = false; replace = [] } } }
    var mine = false   // the person says an unmarked file is for this player
    var asks = false
    private(set) var replace: [String] = []
    private(set) var busy: String?
    private(set) var part: Double?
    private(set) var steps: String?
    private(set) var itself = false    // the player installs it without being asked
    private(set) var ejected = false
    var wrong: String?
    @ObservationIgnored private var stdin: FileHandle?
    @ObservationIgnored private var looking = false

    init?(_ d: Dap, library: String?) {
        guard let p = d.player, let all = p.firmware, let first = all.choices.first else { return nil }
        let n = d.format?.id ?? ""
        dap = d; self.library = library ?? "/"; now = n
        choice = all.choices.first { $0.id != n } ?? first
    }

    var player: Player { dap.player! }
    var way: Firmwares.Way? { choice.way(now) }
    var alone: Bool { way?.itself != nil && file?.name == "update.tar" }
    var target: Drive? { drives.first { $0.id == drive } }
    var title: String { choice.name + (file.map { $0.version.isEmpty ? "" : " " + $0.version } ?? "") }
    var canCopy: Bool { file != nil && way != nil && target != nil && (file?.sure == true || mine) }

    private func reset() { file = nil; mine = false; wrong = nil; steps = nil; itself = false; ejected = false; asks = false; replace = []; drives = []; drive = nil }

    func stop() { try? stdin?.write(contentsOf: Data("stop\n".utf8)) }
    static func stop() { last?.stop() }

    private func run(_ what: String, _ more: [String: Any] = [:], _ got: @escaping ([String: Any]) -> Void) async -> String? {
        let ask = more.merging(["model": player.id, "choice": choice.id, "now": now]) { a, _ in a }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
        guard let d = try? JSONSerialization.data(withJSONObject: ask), (try? d.write(to: u)) != nil else { return "The app couldn't write a temporary file." }
        defer { try? FileManager.default.removeItem(at: u) }
        return await launch("firmware.py", library, [what, "--list", u.path], started: { self.stdin = $0 }) { e, _ in
            guard e["type"] as? String == "progress" else { return got(e) }
            guard self.busy != nil else { return }
            self.busy = e["text"] as? String
            let n = e["n"] as? Double ?? 0, total = e["total"] as? Double ?? 0
            self.part = total > 0 ? n / total : nil
        }
    }

    func download() async { await ready("get") }
    func use(_ u: URL) async { await ready("check", ["file": u.path]) }

    private func ready(_ what: String, _ more: [String: Any] = [:]) async {
        guard busy == nil else { return }
        Self.last = self; reset(); busy = "Getting started"; part = nil
        var made: File?
        wrong = await run(what, more) { e in
            guard e["type"] as? String == "ready" else { return }
            made = File(path: e["path"] as? String ?? "", name: e["name"] as? String ?? "", version: e["version"] as? String ?? "", sha: e["sha"] as? String ?? "", sure: e["sure"] as? Bool ?? false)
        }
        busy = nil; stdin = nil; file = made
        if made != nil { await look() }
    }

    func look() async {
        guard !looking, busy == nil, steps == nil, file != nil, way != nil else { return }
        looking = true; defer { looking = false }
        var l: [Drive] = []
        _ = await run("drives") { e in
            if let x = e["drives"], let d = try? JSONSerialization.data(withJSONObject: x) { l = (try? JSONDecoder().decode([Drive].self, from: d)) ?? [] }
        }
        guard steps == nil, busy == nil else { return }
        let all = Daps.shared
        drives = l.filter { d in !all.ignored.contains(d.id) && (all.owner(d.id).map { $0.id == dap.id } ?? true) }
        if target == nil { drive = drives.count == 1 ? drives[0].id : nil }
    }

    func copy() async {
        guard canCopy, busy == nil, let file, let to = target else { return }
        Self.last = self; asks = false; busy = "Getting started"; part = nil; wrong = nil; Self.copying = true
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying a firmware to a card")
        var there: [String]?, said: String?, alone = false
        wrong = await run("put", ["file": file.path, "sha": file.sha, "card": to.path, "id": to.id, "replace": replace]) { e in
            if e["type"] as? String == "there" { there = e["files"] as? [String] }
            if e["type"] as? String == "copied" { said = e["steps"] as? String; alone = e["itself"] as? Bool ?? false }
        }
        ProcessInfo.processInfo.endActivity(awake)
        Self.copying = false; busy = nil; stdin = nil; itself = alone; steps = said
        if let there { replace = there; asks = true }
        if said != nil { eject() }
        if let f = Self.onFinish { Self.onFinish = nil; f() }
    }

    func eject() {
        guard let t = target else { return }
        do { try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: t.path)); wrong = nil; ejected = true }
        catch { wrong = "\(t.name) couldn't be ejected. Something may still be using it. \(error.localizedDescription)" }
    }
}

struct FlashSheet: View {
    @State var f: Flasher
    let installed: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Firmware for \(f.dap.name.isEmpty ? f.player.name : f.dap.name)").font(.ui(size: 19))
                Text("The app checks the firmware and puts it on the player. A Q2 that runs Q2 Pod then installs it by itself. On other players you start the update yourself. You can go back to the maker's own firmware the same way.").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            if let steps = f.steps { after(steps) } else { before }
            if let w = f.wrong { Text(w).font(.ui(size: 14)).foregroundStyle(Color.coral).fixedSize(horizontal: false, vertical: true) }
            foot
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 540)
        .interactiveDismissDisabled(f.busy != nil)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in Task { try? await Task.sleep(for: .seconds(1)); await f.look() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in Task { await f.look() } }
    }

    @ViewBuilder var before: some View {
        SwiftUI.Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow { Text("On it now"); Picker("On it now", selection: $f.now) { ForEach(f.player.playlists) { Text($0.name).tag($0.id) } }.labelsHidden() }
            GridRow { Text("Install"); Picker("Install", selection: $f.choice) { ForEach(f.player.firmware?.choices ?? []) { Text($0.name).tag($0) } }.labelsHidden() }
        }.disabled(f.busy != nil)
        HStack {
            Text("\(f.choice.note) By \(f.choice.by).").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if f.choice.get != nil { Button("Open Its Page") { web(f.choice.page) }.controlSize(.small) }
        }
        if f.way == nil {
            box(warn: true) { Text(f.player.firmware?.stuck ?? "This can't be installed over what's on the player now.") }
        } else if let busy = f.busy {
            box { Text(busy); if let p = f.part { ProgressView(value: p) } else { ProgressView().controlSize(.small) } }
        } else if let file = f.file {
            box(warn: !file.sure) {
                Label(file.sure ? "\(f.title) is ready and checked" : "This file doesn't say which player it's for", systemImage: file.sure ? "checkmark.circle" : "exclamationmark.triangle")
                if !file.sure { Toggle("I got it from \(f.choice.by)'s page for the \(f.player.name)", isOn: $f.mine).toggleStyle(.checkbox) }
            }
            if f.drives.isEmpty {
                box {
                    Text(f.way?.to == "card" ? "2. Connect your \(f.player.short), or put its memory card in a card reader." : "2. Connect your \(f.player.short) with its USB cable. It shows up as a drive named \(f.way?.to ?? "").")
                    Button("Look Again") { Task { await f.look() } }
                }
            } else {
                HStack(spacing: 16) {
                    Text("Copy it to")
                    Picker("Copy it to", selection: $f.drive) {
                        if f.drive == nil { Text("Choose a drive").tag(String?.none) }
                        ForEach(f.drives) { Text($0.name).tag(Optional($0.id)) }
                    }.labelsHidden()
                }
            }
            Text("If an update is interrupted, a player may not start any more. Charge it first, and don't turn it off or take the card out while it updates." + (["Shanling", "Fosi Audio"].contains(f.choice.by) ? "" : " The maker of your player doesn't support this firmware."))
                .font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            if f.asks {
                box(warn: true) {
                    Text((f.replace.isEmpty ? "" : "There's already a firmware file there: \(f.replace.joined(separator: ", ")). It's replaced, so the player can't take the wrong one. ") + "Copy \(f.title) to \(f.target?.name ?? "the drive")\(f.alone ? " and install it" : "")? Your music isn't touched, and " + (f.alone ? "the \(f.player.short) installs it by itself as soon as it's unplugged." : "nothing is installed until you start it on the player."))
                }
            }
        } else if f.choice.get == nil {
            box {
                Text("1. Download it from \(f.choice.by)'s page. Then choose the file here, also if it's still packed.")
                HStack { Button("Open Its Page") { web(f.choice.page) }; Button("Choose the File…") { choose() } }
            }
        } else {
            box {
                Text("1. The app downloads the newest version from \(f.choice.by), and checks that it's whole and for your player.")
                HStack { Button("Download") { Task { await f.download() } }.buttonStyle(WarmButton()); Button("Choose a File…") { choose() } }
            }
        }
    }

    @ViewBuilder func after(_ steps: String) -> some View {
        Text("\(f.choice.name) is on \(f.target?.name ?? "the drive")\(f.ejected ? ", and it's ejected" : ". Eject it first"). " + (f.itself ? "The player does the rest:" : "Now install it on the player:")).fixedSize(horizontal: false, vertical: true)
        box {
            ForEach(Array(steps.split(separator: "\n").enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\(i + 1).").foregroundStyle(Color.amber).frame(width: 20, alignment: .leading); Text(String(s)).fixedSize(horizontal: false, vertical: true) }
            }
        }
        Text("When the player has started with its new firmware, click It's Installed. The app then saves playlists the way that firmware reads them.").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        Button("If Something Goes Wrong") { web(f.player.firmware?.help ?? f.choice.page) }.controlSize(.small)
    }

    var foot: some View {
        HStack {
            Spacer()
            if f.steps != nil {
                if !f.ejected { Button("Eject") { f.eject() } }
                Button("Not Yet") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("It's Installed") { installed(f.choice.id); dismiss() }.buttonStyle(WarmButton())
            } else if f.busy != nil {
                Button("Stop") { f.stop() }
            } else {
                Button("Close", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if f.file != nil && f.way != nil {
                    Button(f.alone ? (f.asks ? "Install It" : "Install…") : f.asks ? "Copy It" : "Copy to the Drive…") { if f.asks { Task { await f.copy() } } else { f.asks = true } }.buttonStyle(WarmButton()).disabled(!f.canCopy)
                }
            }
        }
    }

    private func box<V: View>(warn: Bool = false, @ViewBuilder _ inside: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) { inside() }.fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(warn ? Color.amber.opacity(0.14) : Color.veil(0.06), in: Box(10))
    }
    private func web(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }
    private func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false; p.prompt = "Use File"; p.message = "Choose the \(f.choice.name) firmware for the \(f.player.name)."
        p.allowedContentTypes = (f.player.firmware?.kind == "shanling" ? ["tar", "bin", "zip"] : ["img", "zip", "rar"]).compactMap { UTType(filenameExtension: $0) }
        if p.runModal() == .OK, let u = p.url { Task { await f.use(u) } }
    }
}
