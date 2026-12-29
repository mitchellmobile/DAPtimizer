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
    /// A page of the picture guide for updating a player with its buttons.
    struct Page: Decodable, Hashable { let picture, title, text: String }
    let kind, help: String
    let buttons, alone: [Page]?   // with the player's buttons, and when the player installs it by itself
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
    private(set) var pages: [Firmwares.Page] = []  // the picture guide that's shown
    private(set) var others: [Firmwares.Page] = []  // the one for the buttons, when the player should install it by itself
    private var menu: String?          // how to start it from the player's menu
    func useButtons() { pages = others; others = []; page = 0; itself = false; steps = menu ?? steps }
    var page: Int?                     // the page of the picture guide that's open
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

    private func reset() { file = nil; mine = false; wrong = nil; steps = nil; itself = false; ejected = false; pages = []; others = []; page = nil; asks = false; replace = []; drives = []; drive = nil }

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
        var there: [String]?, said: String?, alone = false, buttons = false
        wrong = await run("put", ["file": file.path, "sha": file.sha, "card": to.path, "id": to.id, "replace": replace]) { e in
            if e["type"] as? String == "there" { there = e["files"] as? [String] }
            if e["type"] as? String == "copied" { said = e["steps"] as? String; menu = e["menu"] as? String; alone = e["itself"] as? Bool ?? false; buttons = e["buttons"] as? Bool ?? false }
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
        Self.copying = false; busy = nil; stdin = nil; itself = alone; steps = said
        others = buttons ? player.firmware?.buttons ?? [] : []
        pages = alone ? player.firmware?.alone ?? [] : others
        if !alone { others = [] }
        page = pages.isEmpty ? nil : 0
        if let there { replace = there; asks = true }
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
            if let n = f.page, f.pages.indices.contains(n) { guide(n) } else if let steps = f.steps { after(steps) } else { before }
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
                    Text((f.replace.isEmpty ? "" : "There's already a firmware file there: \(f.replace.joined(separator: ", ")). It's replaced, so the player can't take the wrong one. ") + "Copy \(f.title) to \(f.target?.name ?? "the drive")\(f.alone ? " and install it" : "")? Your music isn't touched, and " + (f.alone ? "the \(f.player.short) installs it by itself once it's unplugged and awake." : "nothing is installed until you start it on the player."))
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
        HStack {
            if !f.pages.isEmpty { Button("Show the Pictures") { f.page = 0 } }
            Button("If Something Goes Wrong") { web(f.player.firmware?.help ?? f.choice.page) }
        }.controlSize(.small)
    }

    /// The picture guide: one step at a time, with the player's buttons drawn.
    @ViewBuilder func guide(_ n: Int) -> some View {
        let p = f.pages[n]
        Text("\(f.choice.name) is on \(f.target?.name ?? "the card")\(f.ejected ? ", and it's ejected" : ". Eject it first"). \(f.others.isEmpty ? "Start the update with the player's buttons:" : "The player does the rest:")").fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .center, spacing: 24) {
            PlayerPicture(show: p.picture)
            VStack(alignment: .leading, spacing: 10) {
                Text("Step \(n + 1) of \(f.pages.count)").font(.ui(size: 14)).foregroundStyle(.quiet)
                Text(p.title).font(.ui(size: 20)).fixedSize(horizontal: false, vertical: true)
                Text(p.text).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if n > 0 { Button("Back") { f.page = n - 1 } }
                    if n < f.pages.count - 1 { Button("Next") { f.page = n + 1 }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18).frame(maxWidth: .infinity, minHeight: 362, alignment: .leading).background(Color.veil(0.06), in: Box(12))
        HStack {
            if f.others.isEmpty { Button("Use the Menu Instead") { f.page = nil } } else { Button("Use the Buttons") { f.useButtons() } }
            Button("If Something Goes Wrong") { web(f.player.firmware?.help ?? f.choice.page) }
        }.controlSize(.small)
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

/// The silver Q2 seen from the front, drawn to its proportions (50 by 80 mm), with the buttons to press lit up. The same drawing is in Flash.cs.
struct PlayerPicture: View {
    let show: String   // unplug, off, hold, start, wifi or wait
    private var centre: Bool { ["off", "start"].contains(show) }
    private var previous: Bool { ["hold", "start"].contains(show) }
    private var dark: Bool { previous }
    private let light = Color(red: 1, green: 0.7, blue: 0.25)
    private let white = Color.white.opacity(0.85)
    private var says: String {
        switch show {
        case "unplug": "The Q2 with its cable taken out of the bottom"
        case "off": "The Q2 with the centre button lit up"
        case "hold": "The Q2 with the left side of the wheel lit up"
        case "start": "The Q2 with the left side of the wheel and the centre button lit up"
        case "wifi": "The Q2 connected to Wi-Fi"
        default: "The Q2 while it updates"
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if show == "unplug" {
                RoundedRectangle(cornerRadius: 3).fill(light).frame(width: 20, height: 13).offset(x: 80, y: 293)
                RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.5)).frame(width: 28, height: 20).offset(x: 76, y: 305)
            }
            RoundedRectangle(cornerRadius: 45).fill(shade(0.985, 0.84)).overlay { RoundedRectangle(cornerRadius: 45).strokeBorder(Color(white: 0.61), lineWidth: 1.5) }.frame(width: 180, height: 288)
            RoundedRectangle(cornerRadius: 39).fill(Color(white: 0.02)).frame(width: 168, height: 144).offset(x: 6, y: 6)  // the glass
            RoundedRectangle(cornerRadius: 34).fill(dark ? shade(0.23, 0.02) : shade(0.17, 0.17)).frame(width: 158, height: 134).offset(x: 11, y: 11)  // the display
            if !dark { display }
            Circle().fill(Color(white: 0.11)).frame(width: 118, height: 118).offset(x: 31, y: 159)
            if previous {
                Circle().fill(light).frame(width: 34, height: 34).offset(x: 26, y: 201)
                Circle().strokeBorder(light.opacity(0.6), lineWidth: 3).frame(width: 44, height: 44).offset(x: 21, y: 196)
            }
            Circle().fill(centre ? LinearGradient(colors: [light], startPoint: .top, endPoint: .bottom) : shade(1, 0.82)).frame(width: 44, height: 44).offset(x: 68, y: 196)
            if centre { Circle().strokeBorder(light.opacity(0.6), lineWidth: 3).frame(width: 54, height: 54).offset(x: 63, y: 191) }
            symbol("arrow.uturn.backward", 90, 171, 11)
            lines([[(11, 5), (4, 12), (11, 19)], [(20, 5), (13, 12), (20, 19)]], 43, 218, 16, previous ? .black : white, previous ? 2 : 1.4)
            lines([[(4, 5), (11, 12), (4, 19)], [(13, 5), (20, 12), (13, 19)]], 137, 218, 16)
            lines([[(4, 5), (11, 12), (4, 19)], [(15, 5), (15, 19)], [(20, 5), (20, 19)]], 90, 265, 13)
        }
        .frame(width: 180, height: 326, alignment: .topLeading)
        .accessibilityElement(children: .ignore).accessibilityLabel(says)
    }

    @ViewBuilder private var display: some View {
        symbol("play.fill", 45, 24, 7)
        symbol("battery.75percent", 137, 24, 10)
        if show != "wait" {
            lines([[(15, 5), (8, 12), (15, 19)]], 26, 78, 13)
            lines([[(9, 5), (16, 12), (9, 19)]], 154, 78, 13)
        }
        Circle().strokeBorder(.white.opacity(0.5), lineWidth: 2).frame(width: 52, height: 52).offset(x: 64, y: 52)
        symbol(["unplug": "eject", "off": "power", "wifi": "wifi"][show] ?? "arrow.triangle.2.circlepath", 90, 78, 22, ["wifi", "wait"].contains(show) ? light : white)
    }

    private func shade(_ a: Double, _ b: Double) -> LinearGradient { LinearGradient(colors: [Color(white: a), Color(white: b)], startPoint: .topLeading, endPoint: .bottomTrailing) }

    private func symbol(_ name: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Color = .white.opacity(0.85)) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .medium)).foregroundStyle(color).frame(width: 50, height: 50).offset(x: x - 25, y: y - 25)
    }

    /// Thin lines like the ones printed on the wheel, given on a 24 by 24 grid.
    private func lines(_ all: [[(CGFloat, CGFloat)]], _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Color = .white.opacity(0.85), _ width: CGFloat = 1.4) -> some View {
        Path { p in
            for line in all { p.addLines(line.map { CGPoint(x: $0.0 * size / 24, y: $0.1 * size / 24) }) }
        }
        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)).frame(width: size, height: size).offset(x: x - size / 2, y: y - size / 2)
    }
}
