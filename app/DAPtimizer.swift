import SwiftUI
import AppKit

// MARK: - Data

struct Change: Hashable { let kind, title, detail: String }

struct Album: Identifiable, Hashable {
    let id: String
    let keys: [String]
    let discs: Int
    let base, title, artist: String
    let tracks: Int
    let changes: [Change]
    let warnings: [String]
    let thumb: String?
    let songs: [String]
    var nocover = false        // the person has to choose one
    var apart: [String] = []   // the discs this one belongs with, itself included, that show as separate albums
    var whole: String?         // what they'd be called together
    var needsWork: Bool { !changes.isEmpty }
    var isReady: Bool { !needsWork && warnings.isEmpty }
}

struct Player: Decodable, Identifiable, Hashable {
    let id, maker, name, screen: String
    let cover: Int
    let tidy: Bool?
    let note: String
    let playlists: [PlaylistFormat]
    var firmware: Firmwares? = nil   // what can be installed on it
    static let all: [Player] = {
        guard let u = Bundle.main.url(forResource: "players", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [] }
        return (try? JSONDecoder().decode([Player].self, from: d)) ?? []
    }()
    /// The manufacturers, in the order of the file.
    static let makers: [String] = all.reduce(into: []) { if !$0.contains($1.maker) { $0.append($1.maker) } }
    static func by(_ maker: String) -> [Player] { all.filter { $0.maker == maker } }
    /// The name without the company in front, for a list that only has that company's players. "Android with Poweramp" stays whole.
    var short: String {
        guard name.hasPrefix(maker + " ") else { return name }
        let rest = name.dropFirst(maker.count + 1)
        return rest.first?.isLowercase == true ? name : String(rest)
    }
}

struct Settings: Hashable { var library: String?; var options: [String]; var opened = 0 }

struct Skipped: Hashable { let path, reason: String }

struct Report { let changed, covers: Int; let problems: [String]; let stopped: Bool; let undone: Bool }

enum Filter: Hashable { case all, needs, ready, attention, skipped, artist(String), newPlaylist, importList, playlist(String), sync, dapMusic, dapLists, gather, options
    var isPlaylist: Bool { switch self { case .newPlaylist, .importList, .playlist: true; default: false } }
    /// The pages behind the tiles of Music health.
    var isHealth: Bool { switch self { case .all, .needs, .ready, .attention, .skipped: true; default: false } }
    /// Sync DAP and the two pages under it.
    var isDap: Bool { switch self { case .sync, .dapMusic, .dapLists: true; default: false } }
    var artist: String? { if case .artist(let a) = self { a } else { nil } }
}

enum Phase { case scanning, idle, working }

@MainActor @Observable
final class Store {
    var albums: [Album] = [] { didSet { sortOut() } }  // by artist
    // What pages ask for on every redraw, worked out once for each check of the library.
    private(set) var titled: [Album] = []  // the same albums, by title
    private(set) var needs: [Album] = []
    private(set) var ready: [Album] = []
    private(set) var attention: [Album] = []
    private(set) var artists: [String] = []
    private(set) var folderCovers: [String: String] = [:]   // the small cover of each album folder
    private var works: [String: [Album]] = [:]         // by artist
    func albums(by artist: String) -> [Album] { works[artist] ?? [] }
    private func sortOut() {
        titled = albums.sorted { let c = $0.title.localizedStandardCompare($1.title); return c == .orderedSame ? $0.artist.localizedStandardCompare($1.artist) == .orderedAscending : c == .orderedAscending }
        needs = albums.filter(\.needsWork); ready = albums.filter(\.isReady); attention = albums.filter { !$0.warnings.isEmpty }
        works = Dictionary(grouping: albums, by: \.artist)
        artists = works.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        folderCovers = Dictionary(albums.compactMap { a in a.thumb.map { (a.base, $0) } }, uniquingKeysWith: { a, _ in a })
    }
    var byArtist = UserDefaults.standard.bool(forKey: "sortByArtist") { didSet { UserDefaults.standard.set(byArtist, forKey: "sortByArtist") } }
    var skipped: [Skipped] = []
    var library = UserDefaults.standard.string(forKey: "library") { didSet { UserDefaults.standard.set(library, forKey: "library") } }
    var libraryName: String { library.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "" }
    var unavailable: String?  // why the chosen folder can't be used
    var filter: Filter = .needs { didSet { if filter != oldValue { keepVisible() } } }
    var search = "" { didSet { if search != oldValue { keepVisible() } } }
    var selection: Set<String> = []
    var phase: Phase = .scanning
    var progressText = "Opening your library"
    var progress: Double?
    var stopping = false
    var report: Report?
    var error: String?
    var undoDate: String?
    var undoFiles = 0
    var undoOlder = false  // from before the app could tell later edits apart
    var hasLoaded = false
    var onFinish: (() -> Void)?

    // what optimizing does: these for the whole library, the rest for each DAP
    var online = UserDefaults.standard.object(forKey: "online") as? Bool ?? true { didSet { UserDefaults.standard.set(online, forKey: "online") } }
    var level = UserDefaults.standard.object(forKey: "level") as? Bool ?? true { didSet { UserDefaults.standard.set(level, forKey: "level") } }
    let daps = Daps.shared
    var dap: Dap { get { daps.dap } set { daps.dap = newValue } }
    var player: Player? { dap.player }
    var names: String { get { dap.names } set { dap.names = newValue } }
    var covers: Bool { get { dap.covers } set { dap.covers = newValue } }
    var simple: Bool { get { dap.simple } set { dap.simple = newValue } }
    var coverChoice: Int { get { dap.coverChoice } set { dap.coverChoice = newValue } }  // 0 fits the player
    /// The firmware of the loaded DAP, which decides where its playlists go.
    var format: PlaylistFormat? { dap.format }
    private var opened = 0   // goes up with every folder that is opened, so going back to the one before is a change too
    var settings: Settings { Settings(library: library, options: options, opened: opened) }
    private var options: [String] { daps.options + (online ? [] : ["--offline"]) + (level ? [] : ["--no-volume"]) }

    var editing: Dap?   // the DAP being added or changed
    var flashing: Dap?   // the DAP getting another firmware
    func newDap() -> Dap { var d = Dap(model: dap.model); d.name = daps.free(d.player?.name ?? "My DAP"); return d }

    /// Makes each DAP's covers ahead of time, so syncing doesn't have to. Syncing makes what's missing.
    func makeCovers() async {
        guard let library, !daps.sizes.isEmpty else { return }
        _ = await withRequest(["sizes": daps.sizes]) { f in await launch("sync.py", library, ["covers", "--list", f], started: { self.pipe = $0 }) { _, _ in } }
    }
    @ObservationIgnored private var pipe: FileHandle?   // kept open, since the engine stops when it closes

    @ObservationIgnored private var stdin: FileHandle?

    var selected: [Album] { selection.isEmpty ? [] : albums.filter { selection.contains($0.id) } }

    var visible: [Album] {
        let all = byArtist ? albums : titled
        let base: [Album] = switch filter {
        case .all: all
        case .needs: all.filter(\.needsWork)
        case .ready: all.filter(\.isReady)
        case .attention: all.filter { !$0.warnings.isEmpty }
        case .skipped, .newPlaylist, .importList, .playlist, .sync, .dapMusic, .dapLists, .gather, .options: []
        case .artist(let a): albums(by: a)
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return base }
        return base.filter { $0.title.localizedStandardContains(q) || $0.artist.localizedStandardContains(q) }
    }

    /// Lets go of albums that aren't on the page anymore, so the details on the right are never about another artist's album.
    private func keepVisible() {
        guard !selection.isEmpty else { return }
        let shown = Set(visible.map(\.id))
        if !selection.isSubset(of: shown) { selection.formIntersection(shown) }
    }

    /// Lets the person pick their music folder.
    func chooseLibrary() {
        guard phase != .working else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = false
        p.prompt = "Choose"; p.message = "Choose the folder that holds your music, on this Mac or an external drive. Don't choose your player."
        p.directoryURL = library.map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
        guard p.runModal() == .OK, let u = p.url else { return }
        if u.path == library { Task { await scan() }; return }
        filter = .needs; search = ""
        open(u.path)
    }

    /// Starts over with another music folder. Its songs are read first and then its albums, and the bar at the bottom says so all along.
    func open(_ folder: String) {
        if phase == .scanning { try? stdin?.write(contentsOf: Data("stop\n".utf8)) }  // nobody needs the old folder's albums anymore
        albums = []; skipped = []; selection = []; undoDate = nil; hasLoaded = false; unavailable = nil
        phase = .scanning; progress = nil; progressText = "Opening your library"
        library = folder; opened += 1
    }

    func scan() async {
        guard let folder = library else { phase = .idle; return }
        phase = .scanning
        progress = nil
        progressText = "Looking through your library"
        var found: [Album] = []
        unavailable = nil
        var ok = false
        await run(["--app", "scan"] + options) { e in
            guard folder == self.library else { return }
            if e["type"] as? String == "album" {
                found.append(Album(
                    id: e["id"] as? String ?? UUID().uuidString,
                    keys: e["keys"] as? [String] ?? [],
                    discs: e["discs"] as? Int ?? 1,
                    base: e["base"] as? String ?? "",
                    title: e["album"] as? String ?? "",
                    artist: e["artist"] as? String ?? "",
                    tracks: e["tracks"] as? Int ?? 0,
                    changes: (e["changes"] as? [[String]] ?? []).filter { $0.count >= 3 }.map { Change(kind: $0[0], title: $0[1], detail: $0[2]) },
                    warnings: e["warnings"] as? [String] ?? [],
                    thumb: e["thumb"] as? String,
                    songs: e["songs"] as? [String] ?? [],
                    nocover: e["nocover"] as? Bool ?? false,
                    apart: (e["apart"] as? [String: Any])?["ids"] as? [String] ?? [],
                    whole: (e["apart"] as? [String: Any])?["title"] as? String))
            } else if e["type"] as? String == "scanned" {
                self.albums = found.sorted {
                    let c = $0.artist.localizedStandardCompare($1.artist)
                    return c == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : c == .orderedAscending
                }
                self.skipped = (e["skipped"] as? [[String]] ?? []).filter { $0.count == 2 }.map { Skipped(path: $0[0], reason: $0[1]) }
                if self.skipped.isEmpty && self.filter == .skipped { self.filter = .all }
                ok = true
                let u = e["undo"] as? [String: Any]
                self.undoDate = u?["date"] as? String
                self.undoFiles = u?["files"] as? Int ?? 0
                self.undoOlder = u?["older"] as? Bool ?? false
                self.selection = self.selection.filter { id in found.contains { $0.id == id } }
                if self.filter.artist != nil { self.keepVisible() }  // an album may have moved to another artist
                if !self.hasLoaded && self.needs.isEmpty { self.filter = .all }
                self.hasLoaded = true
            }
        }
        guard folder == library else { return }  // another folder was chosen meanwhile, and its own check follows
        if !ok {  // show the reason in the window, with a way to pick another folder
            albums = []; skipped = []; selection = []; undoDate = nil
            unavailable = error ?? "Your library couldn't be read."
            error = nil
        }
        phase = .idle
    }

    func optimize(_ list: [Album]) async {
        let keys = list.filter(\.needsWork).flatMap(\.keys)
        if !keys.isEmpty { await request("apply", keys, starting: "Getting started") }
    }

    /// Measures the volume of every song, also where there are tags already.
    func measureAgain() async { await request("apply", albums.flatMap(\.keys), ["--relevel"], starting: "Getting started") }

    var move: Move?  // waiting for a yes
    var covering: Album?
    var combining: Combine?
    var findingDiscs = false   // the list of albums that come as separate discs
    var nextCombine: Combine?  // picked in that list, opens once it's closed
    var changing: Editing?   // songs whose details are being typed
    var runs = 0             // goes up when files may have changed, so open lists of tags read them again
    var reviewing: Review?

    /// Gives songs a new artist in the library.
    func change(_ m: Move, to name: String, picks: [[String]]) async {
        await request("artist", ["songs": m.songs, "artist": name, "picks": picks] as [String: Any], starting: "Changing the artist")
    }

    /// Runs one of the engine's commands that change music.
    func request(_ command: String, _ request: Any, _ more: [String] = [], starting: String) async {
        guard phase == .idle else { return }
        if let why = await withRequest(request, { f in await self.change(["--app", command, "--list", f] + options + more, starting: starting); return nil }) { error = why }
    }

    func undo() async {
        guard phase == .idle, undoDate != nil else { return }
        await change(["--app", "undo"], starting: "Putting files back")
    }

    private func change(_ args: [String], starting: String) async {
        phase = .working
        stopping = false
        progress = nil
        progressText = starting
        var result: Report?
        await run(args) { e in
            switch e["type"] as? String {
            case "done":
                result = Report(changed: e["changed"] as? Int ?? 0, covers: e["covers"] as? Int ?? 0,
                                problems: e["problems"] as? [String] ?? [], stopped: e["stopped"] as? Bool ?? false, undone: false)
            case "undone":
                result = Report(changed: e["done"] as? Int ?? 0, covers: 0,
                                problems: e["problems"] as? [String] ?? [], stopped: e["stopped"] as? Bool ?? false, undone: true)
            default: break
            }
        }
        if let onFinish { onFinish(); return }
        let failure = error
        runs += 1
        await scan()
        error = failure
        report = result
        Task { await makeCovers() }
    }

    /// Finishes the song it is on, then stops.
    func stop() {
        stopping = true
        try? stdin?.write(contentsOf: Data("stop\n".utf8))
    }

    private func run(_ args: [String], handle: @escaping ([String: Any]) -> Void) async {
        guard let library else { return }
        var mine: FileHandle?
        let failure = await launch("daptimizer.py", library, args, started: { mine = $0; self.stdin = $0 }) { e, _ in
            if e["type"] as? String == "progress" {
                guard library == self.library else { return }
                self.progressText = e["text"] as? String ?? ""
                let n = e["n"] as? Double ?? 0, total = e["total"] as? Double ?? 0
                self.progress = total > 0 ? n / total : nil
            } else { handle(e) }
        }
        if stdin === mine { stdin = nil }  // it may be another run's by now
        if let failure, library == self.library { error = failure }
    }
}

/// What a program prints, as it comes. Each one is read on a thread of its own: the system's own async reader shares one queue,
/// so a program waiting for a card that doesn't answer would hold up all the others.
func pieces(_ h: FileHandle) -> AsyncStream<Data> {
    AsyncStream { c in
        Thread.detachNewThread {
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = read(h.fileDescriptor, &buffer, buffer.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                c.yield(Data(buffer[0..<n]))
            }
            c.finish()
        }
    }
}

func lines(_ h: FileHandle) -> AsyncStream<Data> {
    AsyncStream { c in
        Task.detached {
            var rest = Data()
            for await d in pieces(h) {
                var from = d.startIndex
                while let i = d[from...].firstIndex(of: 10) {
                    rest.append(d[from..<i])
                    if !rest.isEmpty { c.yield(rest) }
                    rest = Data(); from = i + 1
                }
                rest.append(d[from...])
            }
            if !rest.isEmpty { c.yield(rest) }
            c.finish()
        }
    }
}

/// Notices a program that has said nothing for a while, which is what a macOS permission question looks like from here.
@MainActor @Observable final class Waiting {
    static let shared = Waiting()
    static var patience = Duration.seconds(6)
    private var slow: Set<UUID> = []
    @ObservationIgnored private var open: Set<UUID> = []
    var on: Bool { !slow.isEmpty }

    func start() -> UUID {
        let id = UUID()
        open.insert(id)
        Task { try? await Task.sleep(for: Self.patience); if open.contains(id) { slow.insert(id) } }
        return id
    }

    func end(_ id: UUID) {
        guard open.remove(id) != nil else { return }
        slow.remove(id)
    }
}

struct WaitingView: View {
    var body: some View {
        if Waiting.shared.on {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Color.amber)
                VStack(alignment: .leading, spacing: 3) {
                    Text("macOS may be asking for permission").font(.ui(size: 15))
                    Text("Look for a small window, maybe behind this one. If it asks to let DAPtimizer use your files or a card, click Allow. If there isn't one, a drive or card is just slow to answer.")
                        .font(.ui(size: 14)).foregroundStyle(Color.veil(0.78)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14).frame(width: 420, alignment: .leading)
            .background(Color.raised, in: Box(12))
            .overlay(Box(12).stroke(Color.veil(0.12)))
            .shadow(radius: 12, y: 4).padding(.top, 12)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Runs one of the built-in programs and passes on each event it prints. Returns what went wrong, if anything.
/// It always runs to the end, even when the view that asked has moved on: a program nobody reads from would wait forever.
@MainActor func launch(_ script: String, _ library: String, _ args: [String], started: @escaping (FileHandle) -> Void, handle: @escaping ([String: Any], Data) -> Void) async -> String? {
    await Task { @MainActor in await follow(script, library, args, started: started, handle: handle) }.value
}

@MainActor private func follow(_ script: String, _ library: String, _ args: [String], started: (FileHandle) -> Void, handle: ([String: Any], Data) -> Void) async -> String? {
    #if arch(arm64)
    let arch = "arm64"
    #else
    let arch = "x86_64"
    #endif
    guard let base = Bundle.main.resourceURL else { return nil }
    let python = base.appendingPathComponent("python-\(arch)/bin/python3")
    guard FileManager.default.isExecutableFile(atPath: python.path) else { return "The app is incomplete. Download it again." }
    let p = Process(), out = Pipe(), input = Pipe(), err = Pipe()
    p.executableURL = python
    p.arguments = ["-I", "-B", "-u", base.appendingPathComponent(script).path, library] + args
    p.standardOutput = out
    p.standardInput = input
    p.standardError = err
    do { try p.run() } catch { return error.localizedDescription }
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)  // "stop" may come just after it ended, and would end the app too
    started(input.fileHandleForWriting)
    let errors = pieces(err.fileHandleForReading)
    let wait = Waiting.shared.start()
    defer { Waiting.shared.end(wait) }
    var finished = false, failure: String?
    for await data in lines(out.fileHandleForReading) {
        Waiting.shared.end(wait)
        guard let e = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = e["type"] as? String else { continue }
        if type == "error" { failure = e["text"] as? String; finished = true; continue }
        if type != "album" && type != "progress" { finished = true }
        handle(e, data)
    }
    var said = Data()
    for await d in errors { said.append(d) }
    let message = String(decoding: said, as: UTF8.self)
    return failure ?? (finished ? nil : message.isEmpty ? "It stopped unexpectedly." : String(message.suffix(500)))
}

// MARK: - Look

@MainActor enum Covers {
    static let cache = { let c = NSCache<NSString, NSImage>(); c.totalCostLimit = 250_000_000; return c }()  // some 350 covers
    static func image(_ path: String?) -> NSImage? {
        guard let path else { return nil }
        if let i = cache.object(forKey: path as NSString) { return i }
        guard let i = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(i, forKey: path as NSString, cost: i.representations.reduce(0) { $0 + $1.pixelsWide * $1.pixelsHigh * 4 })
        return i
    }
}

struct Cover: View {
    let album: Album
    var picture: NSImage?  // shown in place of the album's own
    var radius: CGFloat = 10
    var body: some View {
        Color.veil(0.06)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let i = picture ?? Covers.image(album.thumb) {
                    Image(nsImage: i).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(systemName: "opticaldisc").font(.ui(size: 40, weight: .ultraLight)).foregroundStyle(.quiet)
                }
            }
            .clipShape(Box(radius))
            .overlay(Box(radius).strokeBorder(Color.veil(0.1)))
    }
}

func icon(_ kind: String) -> String {
    switch kind { case "cover": "photo"; case "artist": "person.fill"; case "tags": "tag.fill"; default: "speaker.wave.2.fill" }
}

func plural(_ n: Int, _ word: String) -> String { "\(n.formatted()) \(word)\(n == 1 ? "" : "s")" }

// MARK: - Album grid

struct Tile: View {
    let album: Album
    let selected: Bool
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Cover(album: album)
                .overlay(alignment: .bottomTrailing) { badge.padding(8) }
                .overlay {
                    if selected { Box(13).strokeBorder(warm, lineWidth: 3).padding(-4) }
                }
                .shadow(color: .shade(hover ? 0.55 : 0.35), radius: hover ? 14 : 7, y: hover ? 8 : 4)
                .scaleEffect(hover ? 1.02 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).font(.ui(size: 15)).lineLimit(1)
                Text(album.artist).font(.ui(size: 14)).foregroundStyle(.quiet).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .help("\(album.title) by \(album.artist)")
    }

    @ViewBuilder var badge: some View {
        let kinds = ["cover", "artist", "tags", "volume"].filter { k in album.changes.contains { $0.kind == k } }
        HStack(spacing: 6) {
            if !album.warnings.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.coral) }
            if kinds.isEmpty && album.warnings.isEmpty { Image(systemName: "checkmark").foregroundStyle(Color.mint2) }
            ForEach(kinds, id: \.self) { Image(systemName: icon($0)).foregroundStyle(Color.amber) }
        }
        .font(.ui(size: 11, weight: .bold))
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Look.bright ? .white.opacity(0.92) : .black.opacity(0.72), in: Pill())
    }
}

struct Grid: View {
    @Bindable var store: Store
    let lists: PlaylistStore
    /// A right-click on one of several selected albums means all of them.
    func together(_ a: Album) -> [String] { store.selection.contains(a.id) ? store.visible.filter { store.selection.contains($0.id) }.flatMap(\.songs) : a.songs }
    var body: some View {
        VStack(spacing: 0) {
            if store.library != nil && store.unavailable == nil && store.hasLoaded && !(store.albums.isEmpty && store.skipped.isEmpty) { HealthTiles(store: store); Divider() }
            if store.filter == .skipped && store.search.isEmpty && !store.skipped.isEmpty { SkippedList(store: store) } else { albums }
        }
    }

    var albums: some View {
      ScrollViewReader { reader in
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 22)], spacing: 26) {
                ForEach(store.visible) { album in
                    Button {
                        if NSEvent.modifierFlags.contains(.command) {
                            store.selection.formSymmetricDifference([album.id])
                        } else {
                            store.selection = store.selection == [album.id] ? [] : [album.id]  // a second click closes the details
                        }
                    } label: { Tile(album: album, selected: store.selection.contains(album.id)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(album.title), \(album.artist), \(album.needsWork ? "needs work" : "ready")")
                    .contextMenu {
                        if album.needsWork {
                            Button("Apply Changes to This Album") { Task { await store.optimize([album]) } }.disabled(store.phase != .idle)
                        }
                        AddToPlaylist(store: store, lists: lists, songs: together(album))
                        ChangeArtist(store: store, move: Move(album))
                        FixAlbum(store: store, album: album)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: album.base)]) }
                    }
                    .draggable(Move(album).text) { MoveLabel(name: album.title) }
                }
            }
            .padding(24)
        }
        // opening or closing the details changes how many covers fit beside each other, so the one that was clicked is kept in sight
        .onChange(of: store.selection) { old, new in
            guard old.isEmpty != new.isEmpty, let id = new.first ?? old.first else { return }
            Task { try? await Task.sleep(for: .milliseconds(50)); reader.scrollTo(id) }
        }
        .overlay {
            if store.library == nil { welcome }
            else if let why = store.unavailable { problem("Can't open this library", "externaldrive.badge.exclamationmark", why) }
            else if store.albums.isEmpty && store.hasLoaded && store.filter != .skipped { problem("No music found", "music.note", "There are no songs this app can update in \(store.libraryName).") }
            else if store.visible.isEmpty && store.hasLoaded { empty }
        }
      }
    }

    var welcome: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Get your music ready for your player").font(.ui(size: 22))
            Text("Choose the folder that holds your music. DAPtimizer checks it and shows what each album needs. Nothing changes until you optimize.")
                .foregroundStyle(.quiet).multilineTextAlignment(.center).frame(maxWidth: 380)
            Button("Choose Music Folder") { store.chooseLibrary() }.buttonStyle(WarmButton()).keyboardShortcut(Tour.shared.at == nil ? .defaultAction : nil)
            HStack(spacing: 18) {
                Button("My Music Is in Several Places") { store.filter = .gather }.buttonStyle(.link)
                Button("Show the Guide") { Tour.shared.start(store) }.buttonStyle(.link)
            }
        }.padding(30)
    }

    func problem(_ title: String, _ symbol: String, _ text: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: { Text(text) } actions: {
            Button("Choose Another Folder") { store.chooseLibrary() }.buttonStyle(WarmButton())
        }
    }

    @ViewBuilder var empty: some View {
        if !store.search.isEmpty {
            ContentUnavailableView.search(text: store.search)
        } else if store.filter == .needs {
            ContentUnavailableView("Nothing left to optimize", systemImage: "checkmark.seal", description: Text(store.attention.isEmpty ? "Every album in your library is ready for \(store.daps.list.count > 1 ? "your DAPs" : store.dap.name)." : "Click Needs attention above for albums the app couldn't finish."))
        } else if store.filter == .skipped {
            ContentUnavailableView("Nothing was left out", systemImage: "checkmark.seal", description: Text("The app can update every song in \(store.libraryName)."))
        } else {
            ContentUnavailableView("No albums here", systemImage: "square.stack")
        }
    }
}

/// How the library is doing: tiles that choose which albums show below, and how they're sorted.
struct HealthTiles: View {
    @Bindable var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TileRows {
                ForEach(parts, id: \.filter) { p in
                    CountTile(name: p.name, n: p.n, help: p.help, chosen: store.filter == p.filter) { store.filter = p.filter } icon: { Image(systemName: p.icon).font(.ui(size: 18)).foregroundStyle(p.color) }
                }
            }
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) { Text(summary).foregroundStyle(.quiet).fixedSize(); Color.clear.frame(width: 0, height: 0) }  // sorting comes first in a small window
                    .frame(maxWidth: .infinity, alignment: .leading)
                sorting
            }.frame(minHeight: 26)
            if store.filter != .skipped {
                HStack(spacing: 10) {
                    Text("Hold Command to pick several albums").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(Combine.label(store)) { store.findingDiscs = true }.fixedSize().disabled(store.phase != .idle).help("Albums that come as separate discs")
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 12)
    }

    @ViewBuilder private var sorting: some View {
        if store.filter != .skipped {
            Text("Sort by").foregroundStyle(.quiet).fixedSize().accessibilityHidden(true)
            Picker("Sort by", selection: $store.byArtist) { Text("Album title").tag(false); Text("Artist name").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    var summary: String {
        if store.filter == .skipped { return store.skipped.isEmpty ? "" : "These were left as they are." }
        let n = store.visible.count
        return store.search.trimmingCharacters(in: .whitespaces).isEmpty ? plural(n, "album") : "\(plural(n, "album")) found"
    }

    private struct Part { let filter: Filter; let icon, name: String; let n: Int; let color: Color; let help: String }
    private var parts: [Part] {
        var l = [Part(filter: .all, icon: "square.grid.2x2", name: "All music", n: store.albums.count, color: .plain, help: "Every album in your library"),
                 Part(filter: .needs, icon: "wand.and.stars", name: "Needs work", n: store.needs.count, color: .amber, help: "Albums the app can optimize"),
                 Part(filter: .ready, icon: "checkmark.circle", name: "Ready", n: store.ready.count, color: .mint2, help: "Albums with nothing left to do")]
        if !store.attention.isEmpty { l.append(Part(filter: .attention, icon: "exclamationmark.triangle", name: "Needs attention", n: store.attention.count, color: .coral, help: "Albums the app couldn't finish")) }
        l.append(Part(filter: .skipped, icon: "minus.circle", name: "Not included", n: store.skipped.count, color: .quiet, help: "Files the app leaves as they are"))
        return l
    }
}

struct SkippedList: View {
    let store: Store
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(store.skipped, id: \.self) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.path).font(.ui(size: 15)).textSelection(.enabled)
                        Text(s.reason).font(.ui(size: 14)).foregroundStyle(.quiet)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.veil(0.05), in: Box(10))
                    .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: (store.library ?? "") + "/" + s.path)]) } }
                }
            }.padding(24)
        }
    }
}

// MARK: - Details

struct Details: View {
    @Bindable var store: Store
    let lists: PlaylistStore
    var body: some View {
        let chosen = store.selected
        Group {
            if chosen.count == 1, let a = chosen.first { one(a) }
            else if chosen.count > 1 { many(chosen) }
        }
    }

    func info(_ a: Album) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Cover(album: a, radius: 14).shadow(color: .shade(0.5), radius: 18, y: 10)
            VStack(alignment: .leading, spacing: 4) {
                Text(a.title).font(.ui(size: 20)).textSelection(.enabled)
                Text(a.artist).font(.ui(size: 16)).foregroundStyle(.quiet)
                Text(plural(a.tracks, "song") + (a.discs > 1 ? ", \(a.discs) discs" : "")).font(.ui(size: 14)).foregroundStyle(.faint)
            }
            if a.apart.count > 1 { apart(a) }
            ViewThatFits(in: .horizontal) {  // three buttons are too wide for the panel, so they go below each other
                HStack(spacing: 8) { FixAlbum(store: store, album: a) }
                VStack(alignment: .leading, spacing: 8) { FixAlbum(store: store, album: a) }
            }
            if a.changes.isEmpty && a.warnings.isEmpty {
                Label("Ready for your player", systemImage: "checkmark.circle.fill").foregroundStyle(Color.mint2).font(.ui(size: 15))
            }
            ForEach(a.warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.coral).font(.ui(size: 14, weight: .semibold))
            }
            ForEach(a.changes, id: \.self) { ChangeRow(c: $0) }
            SongTags(album: a, library: store.library, store: store, lists: lists).id([AnyHashable(a), AnyHashable(store.runs)])
        }.padding(20)
    }

    func one(_ a: Album) -> some View {
        VStack(spacing: 0) {
            ScrollView { info(a) }
            if a.needsWork {
                Button { Task { await store.optimize([a]) } } label: { Text("Apply to This Album").frame(maxWidth: .infinity) }
                    .buttonStyle(WarmButton()).disabled(store.phase != .idle).padding(16)
            }
        }
        .background {
            if !Look.bright, let i = Covers.image(a.thumb) {
                Image(nsImage: i).resizable().scaledToFill().blur(radius: 70).opacity(0.35).clipped().allowsHitTesting(false)
            }
        }
        .clipped()
    }

    /// Says that this is one disc of several.
    func apart(_ a: Album) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "opticaldisc").foregroundStyle(Color.amber)
            Text("This looks like disc \((a.apart.firstIndex(of: a.id) ?? 0) + 1) of \(a.apart.count) of \(a.whole ?? a.title). Your player shows the discs as separate albums.").font(.ui(size: 14)).fixedSize(horizontal: false, vertical: true)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.veil(0.07), in: Box(10))
    }

    func many(_ list: [Album]) -> some View {
        let work = list.filter(\.needsWork)
        return VStack(spacing: 18) {
            Spacer()
            ZStack {
                ForEach(Array(list.prefix(3).enumerated().reversed()), id: \.element.id) { i, a in
                    Cover(album: a).frame(width: 150).rotationEffect(.degrees(Double(i) * 7 - 5)).offset(x: CGFloat(i) * 16 - 14).shadow(radius: 8)
                }
            }
            Text(plural(list.count, "album") + " picked").font(.ui(size: 18))
            Text(work.isEmpty ? "All of them are ready" : "\(work.count) need work").foregroundStyle(.quiet)
            Button("Combine into One Album…") { store.combining = Combine(list) }.disabled(store.phase != .idle)
            Button("Edit Details…") { store.changing = Editing(songs: list.flatMap(\.songs)) }.disabled(store.phase != .idle)
            Spacer()
            if !work.isEmpty {
                Button { store.reviewing = Review(work) } label: { Text(Review.label(work.count)).frame(maxWidth: .infinity) }
                    .buttonStyle(WarmButton()).disabled(store.phase != .idle).padding(16)
            }
        }.frame(maxWidth: .infinity)
    }
}

// MARK: - Window

struct BottomBar: View {
    @Bindable var store: Store
    var body: some View {
        HStack(spacing: 16) {
            if store.phase == .idle && store.albums.isEmpty {
                Text(store.library == nil ? "Choose a music folder to start" : "No albums to show").font(.ui(size: 16))
                Spacer()
            } else if store.phase == .idle {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.needs.isEmpty ? (store.attention.isEmpty ? "Your library is ready" : "\(plural(store.attention.count, "album")) still \(store.attention.count == 1 ? "needs" : "need") attention") : "\(plural(store.needs.count, "album")) to optimize").font(.ui(size: 16))
                    Text("\(store.albums.count - store.needs.count) of \(store.albums.count) done").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                if !store.needs.isEmpty { Button(Review.label(store.needs.count)) { store.reviewing = Review(store.needs) }.buttonStyle(WarmButton()) }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Text(store.stopping ? "Stopping after this song" : store.progressText).font(.ui(size: 15)).lineLimit(1).monospacedDigit()
                    Meter(value: store.progress ?? 0.02)
                }
                if store.phase == .working {
                    Button("Stop") { store.stop() }.disabled(store.stopping).controlSize(.large)
                }
            }
        }
        .padding(.horizontal, 24).frame(height: 66)
        .background(BarBack())
        .overlay(alignment: .top) { Divider() }
    }
}

struct ReportView: View {
    let report: Report
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: report.problems.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.ui(size: 46)).foregroundStyle(report.problems.isEmpty ? AnyShapeStyle(Color.mint2) : AnyShapeStyle(Color.amber))
            Text(report.stopped ? "Stopped" : report.undone ? "Changes undone" : "All done").font(.ui(size: 20))
            Text(summary).foregroundStyle(.quiet).multilineTextAlignment(.center)
            if !report.problems.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) { ForEach(report.problems, id: \.self) { Text($0).font(.ui(size: 14)).textSelection(.enabled) } }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .frame(maxHeight: 180).background(Color.veil(0.05), in: Box(10))
            }
            Button("Done") { dismiss() }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction)
        }.padding(28).frame(width: 420)
    }
    var summary: String {
        if report.undone { return "\(plural(report.changed, "file")) put back." + (report.stopped ? " Undo again to put back the rest." : "") }
        var s = "\(plural(report.changed, "song")) updated."
        if report.covers > 0 { s += " \(plural(report.covers, "new cover")) found." }
        if report.stopped { s += " The rest are unchanged." }
        return s
    }
}

struct Main: View {
    @Bindable var store: Store
    @Bindable var lists: PlaylistStore
    @Bindable var cards: SyncStore
    @Bindable var gather: GatherStore
    @State private var confirmUndo = false
    @State private var showReport = false

    var split: some View {
        NavigationSplitView {
            Sidebar(store: store, lists: lists, cards: cards)
            .navigationSplitViewColumnWidth(min: 250, ideal: 280, max: 340)
        } detail: {
            Group {
                if store.filter.isDap {
                    SyncPage(store: store, lists: lists, s: cards)
                } else if store.filter == .gather {
                    GatherPage(store: store, g: gather).spot("page")
                } else if store.filter == .options {
                    OptimizePage(store: store).spot("page")
                } else if store.filter.isPlaylist {
                    PlaylistPage(store: store, p: lists, cards: cards).spot("page")
                } else {
                    let artist = store.filter.artist.flatMap { store.artists.contains($0) ? $0 : nil }
                    HStack(spacing: 0) {
                        if let artist { ArtistPage(store: store, lists: lists, name: artist).id(artist).frame(minWidth: 340, maxWidth: .infinity) }
                        else { Grid(store: store, lists: lists).frame(minWidth: 320, maxWidth: .infinity).spot("albums") }
                        if !store.selected.isEmpty {  // the covers have the whole width until an album is picked
                            Divider()
                            Details(store: store, lists: lists).frame(minWidth: 300, idealWidth: 340, maxWidth: 340)
                                .overlay(alignment: .topTrailing) {
                                    Button { store.selection = [] } label: { Image(systemName: "xmark").font(.ui(size: 12)).foregroundStyle(.white).frame(width: 26, height: 26).background(.black.opacity(0.65), in: Pill()).contentShape(Pill()) }
                                        .buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close the details (Esc)").accessibilityLabel("Close the details").padding(8)
                                }
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(store: store).spot("bar") }
                }
            }
            .background(Backdrop())
            .navigationTitle(title)
            .toolbar {
                ToolbarItemGroup {
                    if !store.filter.isPlaylist && !store.filter.isDap && store.filter != .gather && store.filter != .options {
                    Button { confirmUndo = true } label: { Label("Undo Last Run", systemImage: "arrow.uturn.backward") }
                        .help("Undo the last run").disabled(store.undoDate == nil || store.phase != .idle).buttonStyle(.automatic)  // no plates here, the toolbar has its own
                    Button { Task { await store.scan() } } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                        .help("Check the library again").disabled(store.phase != .idle || store.library == nil).buttonStyle(.automatic)
                    }
                    SettingsLink { Label("Settings", systemImage: "gearshape") }.help("Settings and themes").buttonStyle(.automatic)
                }
            }
            .searchable(text: $store.search, prompt: store.filter.isPlaylist ? "Add a song" : store.filter == .dapLists ? "Playlist" : "Album or artist")
            .onChange(of: [store.filter.isPlaylist, store.filter == .dapLists]) { store.search = "" }
        }
    }

    var framed: some View {
        split
        .overlay(alignment: .bottom) { NoticeView(p: lists) }
        .overlay(alignment: .top) { WaitingView() }
        .overlay { TourView(store: store) }
        .onAppear { if !UserDefaults.standard.bool(forKey: "guideSeen") { Tour.shared.start(store) } }
        .frame(minWidth: 960, minHeight: 600)
        .preferredColorScheme(Look.bright ? .light : .dark)
        .modifier(TopBar())
        .buttonStyle(PlainPlate())
        .font(.ui(size: 15))
        .tint(.amber)
    }

    var body: some View {
        framed
        .task(id: store.settings) {
            if let l = store.library { await lists.load(l) }
            if store.hasLoaded { try? await Task.sleep(for: .milliseconds(400)) }  // let quick changes settle
            while store.phase != .idle && store.hasLoaded && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
            if !Task.isCancelled { let s = store; await Task { await s.scan() }.value }
        }
        .onChange(of: store.dap) { cards.follow() }
        .onChange(of: store.daps.sizes) { Task { await store.makeCovers() } }
        .sheet(item: $store.editing) { DapSheet(store: store, cards: cards, d: $0) }
        .sheet(item: $store.flashing) { d in
            if let f = Flasher(d, library: store.library) {
                FlashSheet(f: f) { id in
                    guard var x = store.daps.list.first(where: { $0.id == d.id }) else { return }
                    x.firmware = id; store.daps.keep(x); cards.follow(); Task { await cards.note() }
                }
            }
        }
        .sheet(item: $cards.asking, onDismiss: { if let c = cards.pending { store.editing = store.daps.fresh(for: c) } else { Task { await cards.watch(store.library, quiet: store.phase == .working) } } }) { WhoseCard(store: store, cards: cards, card: $0) }
        .task(id: store.library) { await cards.watch(store.library, quiet: store.phase == .working) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in Task { try? await Task.sleep(for: .seconds(1)); await cards.watch(store.library, quiet: store.phase == .working) } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in Task { await cards.watch(store.library, quiet: store.phase == .working) } }
        .onChange(of: Tour.shared.at) { _, n in if n == nil { Task { await cards.watch(store.library, quiet: store.phase == .working) } } }  // a player connected during the guide
        .onChange(of: lists.saved) { if cards.plan == nil && cards.busy == nil { cards.refresh() } }  // a playlist that was changed isn't up to date on the player
        .onChange(of: cards.started) { _, on in if on { store.filter = .sync; cards.started = false } }
        .alert("\(cards.arrived?.name ?? "Your player") is connected", isPresented: Binding(get: { cards.arrived != nil }, set: { if !$0 { cards.arrived = nil } })) {
            Button(cards.arrived?.unfinished == nil ? "Review and Sync" : "Resume") {
                guard let c = cards.arrived else { return }
                cards.open(c); store.filter = .sync
                if c.unfinished != nil { Task { await cards.resume(store.library, lists) }; return }
                if let f = store.format { Task { await cards.check(store.library, f.id) } }
            }
            Button("Later", role: .cancel) {}
        } message: { Text(cards.arrivedText + (cards.arrived?.unfinished == nil ? ". You'll see what changes before anything is copied." : ". Pick up where it left off? It only does what you already agreed to. If anything else has changed, you'll see it first.")) }
        .onChange(of: store.report != nil) { _, has in showReport = has }
        .sheet(isPresented: $showReport, onDismiss: { store.report = nil }) { if let r = store.report { ReportView(report: r) } }
        .sheet(item: $store.reviewing) { ReviewSheet(store: store, review: $0) }
        .sheet(item: $store.covering) { CoverSheet(store: store, cards: cards, album: $0) }
        .sheet(isPresented: $store.findingDiscs, onDismiss: { store.combining = store.nextCombine; store.nextCombine = nil }) { DiscsSheet(store: store) }
        .sheet(item: $store.combining) { CombineSheet(store: store, lists: lists, cards: cards, c: $0) }
        .sheet(item: $store.changing) { EditSheet(store: store, lists: lists, cards: cards, e: $0) }
        .sheet(item: $store.move) { MoveSheet(store: store, lists: lists, cards: cards, move: $0) }
        .alert("Undo the last run?", isPresented: $confirmUndo) {
            Button("Undo", role: .destructive) { Task { await store.undo() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This puts back \(plural(store.undoFiles, "file")) from \(when). " + (store.undoOlder ? "This run is from an older version of the app, so any later edits to the same covers and tags are lost." : "Covers and tags you've changed since then are kept."))
        }
        .alert("Something went wrong", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") {}
        } message: { Text(store.error ?? "") }
    }

    var when: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        guard let d = store.undoDate.flatMap(f.date(from:)) else { return "the last run" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }
    var title: String {
        switch store.filter {
        case .all, .needs, .ready, .attention, .skipped: "Music health"; case .artist: "Artist"
        case .newPlaylist: "New playlist"; case .importList: "Import a list"; case .sync: "Sync DAP"; case .dapMusic: "DAP music"; case .dapLists: "DAP playlists"; case .gather: "Gather music"; case .options: "Optimization settings"
        case .playlist(let f): lists.saved.first { $0.file == f }?.name ?? "Playlist"
        }
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let lists = PlaylistStore()
    let cards = SyncStore()
    let gather = GatherStore()
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if cards.copying {
            cards.onFinish = { NSApp.reply(toApplicationShouldTerminate: true) }
            cards.stop()
            return .terminateLater
        }
        if gather.copying {
            gather.onFinish = { NSApp.reply(toApplicationShouldTerminate: true) }
            gather.stop()
            return .terminateLater
        }
        if Flasher.copying {
            Flasher.onFinish = { NSApp.reply(toApplicationShouldTerminate: true) }
            Flasher.stop()
            return .terminateLater
        }
        guard store.phase == .working else { return .terminateNow }
        store.onFinish = { NSApp.reply(toApplicationShouldTerminate: true) }
        store.stop()  // finish the current song first
        return .terminateLater
    }
}

@main struct DAPtimizerApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene {
        Window("DAPtimizer", id: "main") { Main(store: delegate.store, lists: delegate.lists, cards: delegate.cards, gather: delegate.gather) }
            .defaultSize(width: 1240, height: 800)
            .commands {
                CommandGroup(replacing: .newItem) { Button("Choose Music Folder") { delegate.store.chooseLibrary() }.keyboardShortcut("o") }
                CommandGroup(replacing: .help) { Button("Show the Guide") { Tour.shared.start(delegate.store) } }
            }
        SwiftUI.Settings { SettingsPage() }
    }
}
