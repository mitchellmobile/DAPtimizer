import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// What can be installed on a player. Its ways differ by what the player runs now: where the file goes and what to do on the player.
struct Firmwares: Decodable, Hashable {
    struct Way: Decodable, Hashable { let to, name, steps: String; let from: [String]? }
    struct Choice: Decodable, Identifiable, Hashable {
        let id, name, by, note, page: String
        let get: String?
        let ways: [Way]
        func way(_ now: String) -> Way? { ways.first { $0.from?.contains(now) ?? true } }
    }
    /// What the picture of the buttons to press says.
    struct Buttons: Decodable, Hashable { let title, text: String }
    let kind, help: String
    var tested: Bool? = nil   // true once this app has put a firmware on a real one
    let buttons: Buttons?   // how to start it with the player's buttons
    let stuck: String?
    let choices: [Choice]
}

/// Flash downloads a firmware, checks it, copies it to the card and ejects that. The person then starts it on the player.
@MainActor @Observable
final class Flasher {
    struct File { let path, name, version, sha: String; let sure: Bool }
    struct Drive: Decodable, Identifiable, Hashable { let id, name, path: String }
    static private(set) var copying = false   // for the whole app, so it doesn't quit halfway
    static var onFinish: (() -> Void)?
    static private weak var last: Flasher?

    let dap: Dap, library: String
    var now: String { didSet { if now != oldValue { reset(); drives = []; drive = nil; looked = false } } }
    var choice: Firmwares.Choice { didSet { if choice != oldValue { reset(); drives = []; drive = nil; looked = false } } }
    private(set) var file: File?
    private(set) var drives: [Drive] = []
    var drive: String? { didSet { if drive != oldValue { replace = [] } } }
    var mine = false   // the person says an unmarked file is for this player
    private(set) var replace: [String] = []  // files there that may be something else, so the person is asked
    private(set) var busy: String?
    private(set) var part: Double?
    private(set) var steps: String?
    private(set) var ejected = false
    private(set) var buttons: Firmwares.Buttons?  // the picture that's shown
    private(set) var looked = false
    var wrong: String?
    @ObservationIgnored private var stdin: FileHandle?
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var again = false

    init?(_ d: Dap, library: String?) {
        guard let p = d.player, let all = p.firmware, let first = all.choices.first else { return nil }
        let n = d.format?.id ?? ""
        dap = d; self.library = library ?? "/"; now = n
        choice = first
    }

    var player: Player { dap.player! }
    var way: Firmwares.Way? { choice.way(now) }
    var asksNow: Bool { player.firmware?.choices.contains { $0.ways.count > 1 } == true }  // it only matters on some players
    var target: Drive? { drives.first { $0.id == drive } }
    var title: String { choice.name + (file.map { $0.version.isEmpty ? "" : " " + $0.version } ?? "") }
    var canFlash: Bool { way != nil && target != nil && (file.map { $0.sure || mine } ?? (choice.get != nil)) }

    private func reset() { file = nil; mine = false; wrong = nil; steps = nil; ejected = false; buttons = nil; replace = [] }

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

    /// Everything in one go. It only stops halfway for a file that doesn't say its player, or files on the drive that may be something else.
    func flash() async {
        guard canFlash, busy == nil else { return }
        if file == nil {
            await ready("get")
            guard file?.sure == true else { return }
        }
        await copy()
    }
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
    }

    func look() async {
        guard busy == nil, steps == nil, way != nil else { return }
        if looking { again = true; return }
        looking = true; defer { looking = false }
        repeat {
            again = false
            var l: [Drive] = []
            _ = await run("drives") { e in
                if let x = e["drives"], let d = try? JSONSerialization.data(withJSONObject: x) { l = (try? JSONDecoder().decode([Drive].self, from: d)) ?? [] }
            }
            guard steps == nil, busy == nil else { return }
            if again { continue }
            let all = Daps.shared
            drives = l.filter { d in !all.ignored.contains(d.id) && (all.owner(d.id).map { $0.id == dap.id } ?? true) }
            looked = true
            if target == nil { drive = drives.count == 1 ? drives[0].id : nil }
        } while again
    }

    private func copy() async {
        guard canFlash, busy == nil, let file, let to = target else { return }
        Self.last = self; busy = "Getting started"; part = nil; wrong = nil; Self.copying = true
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying a firmware to a card")
        var there: [String]?, said: String?, pressed = false
        wrong = await run("put", ["file": file.path, "sha": file.sha, "card": to.path, "id": to.id, "replace": replace]) { e in
            if e["type"] as? String == "there" { there = e["files"] as? [String] }
            if e["type"] as? String == "copied" { said = e["steps"] as? String; pressed = e["buttons"] as? Bool ?? false }
        }
        ProcessInfo.processInfo.endActivity(awake)
        if said != nil {
            ejected = false
            for n in 1...4 {  // the Mac can keep a card busy for a moment after a copy
                eject()
                if ejected || n == 4 { break }
                wrong = nil; try? await Task.sleep(for: .seconds(1))
            }
        }
        Self.copying = false; busy = nil; stdin = nil; steps = said
        buttons = pressed ? player.firmware?.buttons : nil
        replace = there ?? []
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
                Text("Flash downloads the firmware, checks it, and puts it on your player.").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            if let steps = f.steps { if let b = f.buttons { guide(b) } else { after(steps) } } else { before }
            if let w = f.wrong {
                Text(w).font(.ui(size: 14)).foregroundStyle(Color.coral).fixedSize(horizontal: false, vertical: true)
                Button("Report a Problem") { Bugs.report(w) }
            }
            foot
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 540)
        .interactiveDismissDisabled(f.busy != nil)
        .task(id: [f.now, f.choice.id]) { await f.look() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in Task { try? await Task.sleep(for: .seconds(1)); await f.look() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in Task { await f.look() } }
    }

    @ViewBuilder var before: some View {
        SwiftUI.Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
            if f.asksNow { GridRow { Text("On it now"); Picker("On it now", selection: $f.now) { ForEach(f.player.playlists) { Text($0.name).tag($0.id) } }.labelsHidden() } }
            GridRow { Text("Install"); Picker("Install", selection: $f.choice) { ForEach(f.player.firmware?.choices ?? []) { Text($0.name).tag($0) } }.labelsHidden() }
        }.disabled(f.busy != nil)
        Text("\(f.choice.note) By \(f.choice.by).").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        if f.way == nil {
            box(warn: true) { Text(f.player.firmware?.stuck ?? "This can't be installed over what's on the player now.") }
        } else if let busy = f.busy {
            box { Text(busy); if let p = f.part { ProgressView(value: p) } else { ProgressView().controlSize(.small) } }
        } else {
            if let file = f.file {
                box(warn: !file.sure) {
                    Label(file.sure ? "\(f.title) is ready and checked" : "This file doesn't say which player it's for", systemImage: file.sure ? "checkmark.circle" : "exclamationmark.triangle")
                    if !file.sure { Toggle("I got it from \(f.choice.by)'s page for the \(f.player.name)", isOn: $f.mine).toggleStyle(.checkbox) }
                }
            } else if f.choice.get == nil {
                box {
                    Text("Download it from \(f.choice.by)'s page, then choose the file here. You don't have to unzip it.")
                    HStack { Button("Open Its Page") { web(f.choice.page) }; Button("Choose the File…") { choose() } }
                }
            }
            if f.drives.count > 1 {
                HStack(spacing: 16) {
                    Text("Put it on")
                    Picker("Put it on", selection: $f.drive) {
                        if f.drive == nil { Text("Choose a drive").tag(String?.none) }
                        ForEach(f.drives) { Text($0.name).tag(Optional($0.id)) }
                    }.labelsHidden()
                }
            } else if let t = f.target {
                box { Label("\(t.name) is connected", systemImage: "checkmark.circle") }
            } else if f.looked {
                box {
                    Text(f.way?.to == "card" ? "Plug in your \(f.player.short) with its memory card in it." : "Plug in your \(f.player.short) with its USB cable. It shows up as a drive named \(f.way?.to ?? "").")
                    Button("Look Again") { Task { await f.look() } }.controlSize(.small)
                }
            }
            if !f.replace.isEmpty {
                box(warn: true) { Text("These files on \(f.target?.name ?? "the drive") look like firmware too, and the player could take the wrong one: \(f.replace.joined(separator: ", ")). Flash replaces them.") }
            }
            if f.player.firmware?.tested != true {
                Label("Not yet tested. This app hasn't installed firmware on a real \(f.player.short) yet.", systemImage: "exclamationmark.triangle").font(.ui(size: 14)).fixedSize(horizontal: false, vertical: true)
            }
            Text("Your music isn't touched. An older firmware file on the card is replaced. Charge the player first: if an update is interrupted, it may not start any more." + (["Shanling", "Fosi Audio"].contains(f.choice.by) ? "" : " \(f.player.maker) doesn't support this firmware."))
                .font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder func after(_ steps: String) -> some View {
        Text("\(f.choice.name) is on \(f.target?.name ?? "the drive")\(f.ejected ? ", and it's ejected" : ". Eject it first"). Now install it on the player:").fixedSize(horizontal: false, vertical: true)
        box {
            ForEach(Array(steps.split(separator: "\n").enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\(i + 1).").foregroundStyle(Color.amber).frame(width: 20, alignment: .leading); Text(String(s)).fixedSize(horizontal: false, vertical: true) }
            }
        }
        Text("When the player has started with its new firmware, click It's Installed. The app then saves playlists the way that firmware reads them.").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        Button("If Something Goes Wrong") { web(f.player.firmware?.help ?? f.choice.page) }.controlSize(.small)
    }

    /// The one thing left to do, with the player's buttons drawn.
    @ViewBuilder func guide(_ b: Firmwares.Buttons) -> some View {
        Text("\(f.choice.name) is on \(f.target?.name ?? "the card")\(f.ejected ? ", and it's ejected" : ". Eject it first").").fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .center, spacing: 24) {
            PlayerPicture()
            VStack(alignment: .leading, spacing: 10) {
                Text(b.title).font(.ui(size: 20)).fixedSize(horizontal: false, vertical: true)
                Text(b.text).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Color.veil(0.06), in: Box(12))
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
                if f.way != nil { Button(f.replace.isEmpty ? "Flash" : "Replace and Flash") { Task { await f.flash() } }.buttonStyle(WarmButton()).disabled(!f.canFlash) }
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

/// The silver Q2 seen from the front, drawn to its proportions (50 by 80 mm), with the two buttons to hold lit up. The same drawing is in Flash.cs.
struct PlayerPicture: View {
    private let light = Color(red: 1, green: 0.7, blue: 0.25)

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 45).fill(shade(0.985, 0.84)).overlay { RoundedRectangle(cornerRadius: 45).strokeBorder(Color(white: 0.61), lineWidth: 1.5) }.frame(width: 180, height: 288)
            RoundedRectangle(cornerRadius: 39).fill(Color(white: 0.02)).frame(width: 168, height: 144).offset(x: 6, y: 6)  // the glass
            RoundedRectangle(cornerRadius: 34).fill(shade(0.23, 0.02)).frame(width: 158, height: 134).offset(x: 11, y: 11)  // the display
            Circle().fill(Color(white: 0.11)).frame(width: 118, height: 118).offset(x: 31, y: 159)
            Circle().fill(light).frame(width: 34, height: 34).offset(x: 26, y: 201)
            Circle().strokeBorder(light.opacity(0.6), lineWidth: 3).frame(width: 44, height: 44).offset(x: 21, y: 196)
            Circle().fill(light).frame(width: 44, height: 44).offset(x: 68, y: 196)
            Circle().strokeBorder(light.opacity(0.6), lineWidth: 3).frame(width: 54, height: 54).offset(x: 63, y: 191)
            Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.85)).frame(width: 50, height: 50).offset(x: 65, y: 146)
            lines([[(11, 5), (4, 12), (11, 19)], [(20, 5), (13, 12), (20, 19)]], 43, 218, 16, .black, 2)
            lines([[(4, 5), (11, 12), (4, 19)], [(13, 5), (20, 12), (13, 19)]], 137, 218, 16)
            lines([[(4, 5), (11, 12), (4, 19)], [(15, 5), (15, 19)], [(20, 5), (20, 19)]], 90, 265, 13)
        }
        .frame(width: 180, height: 288, alignment: .topLeading)
        .accessibilityElement(children: .ignore).accessibilityLabel("The Q2 with the left side of the wheel and the centre button lit up")
    }

    private func shade(_ a: Double, _ b: Double) -> LinearGradient { LinearGradient(colors: [Color(white: a), Color(white: b)], startPoint: .topLeading, endPoint: .bottomTrailing) }

    /// Thin lines like the ones printed on the wheel, given on a 24 by 24 grid.
    private func lines(_ all: [[(CGFloat, CGFloat)]], _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Color = .white.opacity(0.85), _ width: CGFloat = 1.4) -> some View {
        Path { p in
            for line in all { p.addLines(line.map { CGPoint(x: $0.0 * size / 24, y: $0.1 * size / 24) }) }
        }
        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)).frame(width: size, height: size).offset(x: x - size / 2, y: y - size / 2)
    }
}
