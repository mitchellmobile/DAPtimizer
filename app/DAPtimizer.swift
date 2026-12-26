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
}

struct Player: Decodable, Identifiable, Hashable {
    let id, name, screen: String
    let cover: Int
    let tidy: Bool?
    let note: String
    let playlists: [PlaylistFormat]
    static let all: [Player] = {
        guard let u = Bundle.main.url(forResource: "players", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [] }
        return (try? JSONDecoder().decode([Player].self, from: d)) ?? []
    }()
}

struct Settings: Hashable { var library: String?; var options: [String] }

struct Skipped: Hashable { let path, reason: String }

struct Report { let changed, covers: Int; let problems: [String]; let stopped: Bool; let undone: Bool }

enum Filter: Hashable { case all, needs, ready, attention, skipped, artist(String), newPlaylist, importList, playlist(String), sync, gather, options
    var isPlaylist: Bool { switch self { case .newPlaylist, .importList, .playlist: true; default: false } }
}

enum Phase { case scanning, idle, working }

@MainActor @Observable
final class Store {
    var albums: [Album] = []
    var skipped: [Skipped] = []
    var library = UserDefaults.standard.string(forKey: "library") { didSet { UserDefaults.standard.set(library, forKey: "library") } }
    var libraryName: String { library.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "" }
    var unavailable: String?  // why the chosen folder can't be used
    var filter: Filter = .needs
    var search = ""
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
    var settings: Settings { Settings(library: library, options: options) }
    private var options: [String] { daps.options + (online ? [] : ["--offline"]) + (level ? [] : ["--no-volume"]) }

    var editing: Dap?   // the DAP being added or changed
    func newDap() -> Dap { var d = Dap(model: dap.model); d.name = daps.free(d.player?.name ?? "My DAP"); return d }

    /// Makes each DAP's covers ahead of time, so syncing doesn't have to. Syncing makes what's missing.
    func makeCovers() async {
        guard let library, !daps.sizes.isEmpty else { return }
        _ = await withRequest(["sizes": daps.sizes]) { f in await launch("sync.py", library, ["covers", "--list", f], started: { self.pipe = $0 }) { _, _ in } }
    }
    @ObservationIgnored private var pipe: FileHandle?   // kept open, since the engine stops when it closes

    @ObservationIgnored private var stdin: FileHandle?

    var needs: [Album] { albums.filter(\.needsWork) }
    var ready: [Album] { albums.filter { !$0.needsWork && $0.warnings.isEmpty } }
    var attention: [Album] { albums.filter { !$0.warnings.isEmpty } }
    var artists: [String] { Array(Set(albums.map(\.artist))).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    var selected: [Album] { albums.filter { selection.contains($0.id) } }

    var visible: [Album] {
        let base: [Album] = switch filter {
        case .all: albums
        case .needs: needs
        case .ready: ready
        case .attention: attention
        case .skipped, .newPlaylist, .importList, .playlist, .sync, .gather, .options: []
        case .artist(let a): albums.filter { $0.artist == a }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return base }
        return base.filter { $0.title.localizedStandardContains(q) || $0.artist.localizedStandardContains(q) }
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
        albums = []; skipped = []; selection = []; undoDate = nil; hasLoaded = false; unavailable = nil; filter = .needs; search = ""
        library = u.path
    }

    func scan() async {
        guard library != nil else { phase = .idle; return }
        phase = .scanning
        progress = nil
        progressText = "Looking through your library"
        var found: [Album] = []
        unavailable = nil
        var ok = false
        await run(["--app", "scan"] + options) { e in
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
                if !self.hasLoaded && self.needs.isEmpty { self.filter = .all }
                self.hasLoaded = true
            }
        }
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
        let failure = await launch("daptimizer.py", library, args, started: { self.stdin = $0 }) { e, _ in
            if e["type"] as? String == "progress" {
                self.progressText = e["text"] as? String ?? ""
                let n = e["n"] as? Double ?? 0, total = e["total"] as? Double ?? 0
                self.progress = total > 0 ? n / total : nil
            } else { handle(e) }
        }
        stdin = nil
        if let failure { error = failure }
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
                    Text("macOS may be asking for permission").font(.ui(size: 15, weight: .semibold))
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
    static let cache = NSCache<NSString, NSImage>()
    static func image(_ path: String?) -> NSImage? {
        guard let path else { return nil }
        if let i = cache.object(forKey: path as NSString) { return i }
        guard let i = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(i, forKey: path as NSString)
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
                Text(album.title).font(.ui(size: 15, weight: .semibold)).lineLimit(1)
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
        .background(Look.light ? .white.opacity(0.92) : .black.opacity(0.72), in: Pill())
    }
}

struct Grid: View {
    @Bindable var store: Store
    let lists: PlaylistStore
    /// A right-click on one of several selected albums means all of them.
    func together(_ a: Album) -> [String] { store.selection.contains(a.id) ? store.visible.filter { store.selection.contains($0.id) }.flatMap(\.songs) : a.songs }
    var body: some View {
        if store.filter == .skipped && store.search.isEmpty { SkippedList(store: store) } else { albums }
    }

    var albums: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 22)], spacing: 26) {
                ForEach(store.visible) { album in
                    Button {
                        if NSEvent.modifierFlags.contains(.command) {
                            store.selection.formSymmetricDifference([album.id])
                        } else {
                            store.selection = [album.id]
                        }
                    } label: { Tile(album: album, selected: store.selection.contains(album.id)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(album.title), \(album.artist), \(album.needsWork ? "needs work" : "ready")")
                    .contextMenu {
                        if album.needsWork {
                            Button("Optimize This Album") { Task { await store.optimize([album]) } }.disabled(store.phase != .idle)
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
        .overlay {
            if store.library == nil { welcome }
            else if let why = store.unavailable { problem("Can't open this library", "externaldrive.badge.exclamationmark", why) }
            else if store.albums.isEmpty && store.hasLoaded { problem("No music found", "music.note", "There are no songs this app can update in \(store.libraryName).") }
            else if store.visible.isEmpty && store.hasLoaded { empty }
        }
    }

    var welcome: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Get your music ready for your player").font(.ui(size: 22, weight: .bold))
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
            ContentUnavailableView("Nothing left to optimize", systemImage: "checkmark.seal", description: Text(store.attention.isEmpty ? "Every album in your library is ready for \(store.daps.list.count > 1 ? "your DAPs" : store.dap.name)." : "Look under Needs attention for albums the app couldn't finish."))
        } else {
            ContentUnavailableView("No albums here", systemImage: "square.stack")
        }
    }
}

struct SkippedList: View {
    let store: Store
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("These were left as they are.").foregroundStyle(.quiet)
                ForEach(store.skipped, id: \.self) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.path).font(.ui(size: 15, weight: .medium)).textSelection(.enabled)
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
            else if !store.albums.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "square.stack").font(.ui(size: 34, weight: .light)).foregroundStyle(.faint)
                    Text("Pick an album to see what it needs").foregroundStyle(.quiet)
                    Text("Hold Command to pick several").font(.ui(size: 13.5)).foregroundStyle(.faint)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { Color.clear }
        }
    }

    func info(_ a: Album) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Cover(album: a, radius: 14).shadow(color: .shade(0.5), radius: 18, y: 10)
            VStack(alignment: .leading, spacing: 4) {
                Text(a.title).font(.ui(size: 20, weight: .bold)).textSelection(.enabled)
                Text(a.artist).font(.ui(size: 16)).foregroundStyle(.quiet)
                Text(plural(a.tracks, "song") + (a.discs > 1 ? ", \(a.discs) discs" : "")).font(.ui(size: 14)).foregroundStyle(.faint)
            }
            if a.apart.count > 1 { apart(a) }
            HStack(spacing: 8) { FixAlbum(store: store, album: a) }
            if a.changes.isEmpty && a.warnings.isEmpty {
                Label("Ready for your player", systemImage: "checkmark.circle.fill").foregroundStyle(Color.mint2).font(.ui(size: 15, weight: .medium))
            }
            ForEach(a.warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.coral).font(.ui(size: 14))
            }
            ForEach(a.changes, id: \.self) { row($0) }
            SongTags(album: a, library: store.library, store: store, lists: lists).id(a)
        }.padding(20)
    }

    func one(_ a: Album) -> some View {
        VStack(spacing: 0) {
            ScrollView { info(a) }
            if a.needsWork {
                Button { Task { await store.optimize([a]) } } label: { Text("Optimize This Album").frame(maxWidth: .infinity) }
                    .buttonStyle(WarmButton()).disabled(store.phase != .idle).padding(16)
            }
        }
        .background {
            if let i = Covers.image(a.thumb) {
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

    func row(_ c: Change) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon(c.kind)).font(.ui(size: 14, weight: .semibold)).foregroundStyle(Color.amber)
                .frame(width: 28, height: 28).background(Color.amber.opacity(0.14), in: Box(8))
            VStack(alignment: .leading, spacing: 2) {
                if c.kind == "artist" {
                    Text(c.title).font(.ui(size: 14)).strikethrough().foregroundStyle(.quiet)
                    Text(c.detail).font(.ui(size: 15, weight: .medium))
                } else {
                    Text(c.title).font(.ui(size: 15, weight: .medium))
                    Text(c.detail).font(.ui(size: 14)).foregroundStyle(.quiet)
                }
            }
            Spacer(minLength: 0)
        }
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
            Text(plural(list.count, "album") + " picked").font(.ui(size: 18, weight: .bold))
            Text(work.isEmpty ? "All of them are ready" : "\(work.count) need work").foregroundStyle(.quiet)
            Button("Combine into One Album…") { store.combining = Combine(list) }.disabled(store.phase != .idle)
            Spacer()
            if !work.isEmpty {
                Button { Task { await store.optimize(work) } } label: { Text("Optimize \(plural(work.count, "Album"))").frame(maxWidth: .infinity) }
                    .buttonStyle(WarmButton()).disabled(store.phase != .idle).padding(16)
            }
        }.frame(maxWidth: .infinity)
    }
}

// MARK: - Player

/// A row of the sidebar. The light and retro themes mark the open one in blue themselves, since the Mac's own grey hardly shows there.
struct SideRow: ViewModifier {
    let filter: Filter, store: Store
    var count = 0
    func body(content: Content) -> some View {
        let on = Look.now != .dark && store.filter == filter
        content.font(.ui(size: 16, weight: .medium)).labelStyle(SideLabel()).badge(count > 0 ? Text("\(count)").font(.ui(size: 14, weight: .medium)).foregroundStyle(on ? Color.white : .quiet) : nil).foregroundStyle(on ? Color.white : Look.light ? .rgb(0x16181C) : .primary).padding(.vertical, 1).tag(filter)
            .listRowBackground(on ? Box(7).fill(chosenRow).padding(.horizontal, 10) : nil)
    }
}
struct SideLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8) { configuration.icon.frame(width: 24); configuration.title } }
}
struct SideTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.ui(size: 14, weight: .bold)).foregroundStyle(.quiet) }
}
struct PlayerCard: View {
    @Bindable var store: Store
    let cards: SyncStore
    @State private var info = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your DAP").font(.ui(size: 14, weight: .semibold)).foregroundStyle(.quiet)
                Spacer()
                Button { info.toggle() } label: { Image(systemName: "info.circle") }.buttonStyle(.plain).foregroundStyle(.quiet).focusEffectDisabled()
                    .accessibilityLabel("About this DAP's settings")
                    .popover(isPresented: $info, arrowEdge: .trailing) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.player?.name ?? "").font(.headline)
                            Text(store.player?.note ?? "").fixedSize(horizontal: false, vertical: true)
                        }.font(.ui(size: 15)).padding(16).frame(width: 270, alignment: .leading)
                    }
            }
            DapMenu(store: store).disabled(cards.copying).spot("player")
            VStack(alignment: .leading, spacing: 3) {
                Text(store.covers ? "Covers up to \(store.dap.coverSize) px" : "Covers as in your library").font(.ui(size: 15, weight: .semibold))
                Text(store.dap.name.contains(store.player?.name ?? "-") ? "\(store.player?.screen ?? "") screen" : store.player?.name ?? "").font(.ui(size: 14)).foregroundStyle(.quiet)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Music folder").font(.ui(size: 15, weight: .semibold))
                    Text(store.library == nil ? "None yet" : store.libraryName).font(.ui(size: 14)).foregroundStyle(.quiet).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("Change") { store.chooseLibrary() }.accessibilityLabel("Change music folder")
            }.help(store.library ?? "").spot("folder")
        }
        .padding(14)
        .modifier(Panel())
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8)
        .disabled(store.phase == .working)
    }
}

// MARK: - Window

struct BottomBar: View {
    @Bindable var store: Store
    @Binding var confirmAll: Bool
    var body: some View {
        HStack(spacing: 16) {
            if store.phase == .idle && store.albums.isEmpty {
                Text(store.library == nil ? "Choose a music folder to start" : "No albums to show").font(.ui(size: 16, weight: .semibold))
                Spacer()
            } else if store.phase == .idle {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.needs.isEmpty ? (store.attention.isEmpty ? "Your library is ready" : "\(plural(store.attention.count, "album")) still \(store.attention.count == 1 ? "needs" : "need") attention") : "\(plural(store.needs.count, "album")) to optimize").font(.ui(size: 16, weight: .semibold))
                    Text("\(store.albums.count - store.needs.count) of \(store.albums.count) done").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                if !store.needs.isEmpty { Button("Optimize All") { confirmAll = true }.buttonStyle(WarmButton()) }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Text(store.stopping ? "Stopping after this song" : store.progressText).font(.ui(size: 15, weight: .medium)).lineLimit(1).monospacedDigit()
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
            Text(report.stopped ? "Stopped" : report.undone ? "Changes undone" : "All done").font(.ui(size: 20, weight: .bold))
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

struct ArtistRow: View {
    let store: Store, lists: PlaylistStore, artist: String
    var body: some View {
        let m = Move(songs: store.albums.filter { $0.artist == artist }.flatMap(\.songs), name: artist, from: artist)
        Text(artist).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .takesArtist(artist, store).draggable(m.text) { MoveLabel(name: artist) }
            .contextMenu { AddToPlaylist(store: store, lists: lists, songs: m.songs); ChangeArtist(store: store, move: m) }
    }
}

struct Main: View {
    @Bindable var store: Store
    @Bindable var lists: PlaylistStore
    @Bindable var cards: SyncStore
    @Bindable var gather: GatherStore
    @State private var confirmAll = false
    @State private var confirmUndo = false
    @State private var showReport = false

    var split: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
            PlayerCard(store: store, cards: cards)
            List(selection: Binding(get: { store.filter }, set: { if let f = $0 { store.filter = f } })) {
                Section(header: SideTitle("Library")) {
                    Label("Needs work", systemImage: "wand.and.stars").modifier(SideRow(filter: Filter.needs, store: store, count: store.needs.count))
                    Label("Ready", systemImage: "checkmark.circle").modifier(SideRow(filter: Filter.ready, store: store, count: store.ready.count))
                    if !store.attention.isEmpty { Label("Needs attention", systemImage: "exclamationmark.triangle").modifier(SideRow(filter: Filter.attention, store: store, count: store.attention.count)) }
                    if !store.skipped.isEmpty { Label("Not included", systemImage: "minus.circle").modifier(SideRow(filter: Filter.skipped, store: store, count: store.skipped.count)) }
                    Label("All albums", systemImage: "square.grid.2x2").modifier(SideRow(filter: Filter.all, store: store, count: store.albums.count))
                    Label("Gather music", systemImage: "tray.and.arrow.down").modifier(SideRow(filter: Filter.gather, store: store)).help("Find music in different places and copy it into one folder")
                    Label("Optimization settings", systemImage: "slider.horizontal.3").modifier(SideRow(filter: Filter.options, store: store)).help("What optimizing does to covers, artist names, volume and tags")
                }
                if store.library != nil {
                    Section(header: SideTitle("Player")) { Label("Sync", systemImage: "arrow.triangle.2.circlepath").modifier(SideRow(filter: Filter.sync, store: store)) }
                    Section(header: SideTitle("Playlists")) {
                        Label("New playlist", systemImage: "plus.square").modifier(TakesSongs(filter: .newPlaylist, store: store, lists: lists)).modifier(SideRow(filter: Filter.newPlaylist, store: store, count: lists.drafts[.newPlaylist]?.entries.count ?? 0))
                        Label("Import a list", systemImage: "square.and.arrow.down").modifier(SideRow(filter: Filter.importList, store: store))
                        ForEach(lists.saved) { l in
                            Label(l.name, systemImage: "music.note.list").modifier(TakesSongs(filter: .playlist(l.file), store: store, lists: lists)).modifier(SideRow(filter: Filter.playlist(l.file), store: store, count: l.paths.count)).help(l.file)
                                .contextMenu {
                                    Button("Sync to Player") { sendToPlayer(l, store, lists, cards) }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: (store.library ?? "") + "/" + l.file)]) }
                                    Button("Move to Trash") { if store.filter == .playlist(l.file) { store.filter = .newPlaylist }; lists.trash(l) }
                                }
                        }
                    }
                }
                artistRows
            }
            .font(.ui(size: 16, weight: .medium)).foregroundStyle(Look.light ? Color.rgb(0x16181C) : .primary)
            .scrollContentBackground(Look.now == .dark ? .automatic : .hidden)
            .spot("sidebar")
            .clipped()  // the list scrolls below the card, never under it
            }
            .background { if Look.retro { slate.ignoresSafeArea() } else if Look.light { LinearGradient(colors: [.rgb(0xDDE3EB), .rgb(0xCBD3DE)], startPoint: .top, endPoint: .bottom).ignoresSafeArea() } }
            .navigationSplitViewColumnWidth(min: 250, ideal: 280, max: 340)
        } detail: {
            Group {
                if store.filter == .sync {
                    SyncPage(store: store, lists: lists, s: cards)
                } else if store.filter == .gather {
                    GatherPage(store: store, g: gather).spot("page")
                } else if store.filter == .options {
                    OptimizePage(store: store).spot("page")
                } else if store.filter.isPlaylist {
                    PlaylistPage(store: store, p: lists, cards: cards).spot("page")
                } else {
                    HStack(spacing: 0) {
                        Grid(store: store, lists: lists).frame(minWidth: 380, maxWidth: .infinity).spot("albums")
                        Divider()
                        Details(store: store, lists: lists).frame(minWidth: 300, idealWidth: 340, maxWidth: 340)
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(store: store, confirmAll: $confirmAll).spot("bar") }
                }
            }
            .background(Backdrop())
            .navigationTitle(title)
            .toolbar {
                ToolbarItemGroup {
                    if !store.filter.isPlaylist && store.filter != .sync && store.filter != .gather && store.filter != .options {
                    Button { confirmUndo = true } label: { Label("Undo Last Run", systemImage: "arrow.uturn.backward") }
                        .help("Undo the last run").disabled(store.undoDate == nil || store.phase != .idle).buttonStyle(.automatic)  // no plates here, the toolbar has its own
                    Button { Task { await store.scan() } } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                        .help("Check the library again").disabled(store.phase != .idle || store.library == nil).buttonStyle(.automatic)
                    }
                    SettingsLink { Label("Settings", systemImage: "gearshape") }.help("Settings and themes").buttonStyle(.automatic)
                }
            }
            .searchable(text: $store.search, prompt: store.filter.isPlaylist ? "Add a song" : "Album or artist")
            .onChange(of: store.filter.isPlaylist) { store.search = "" }
        }
    }

    var framed: some View {
        split
        .overlay(alignment: .bottom) { NoticeView(p: lists) }
        .overlay(alignment: .top) { WaitingView() }
        .overlay { TourView(store: store) }
        .onAppear { if !UserDefaults.standard.bool(forKey: "guideSeen") { Tour.shared.start(store) } }
        .frame(minWidth: 960, minHeight: 600)
        .preferredColorScheme(Look.light ? .light : .dark)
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
        .sheet(item: $cards.asking, onDismiss: { if let c = cards.pending { store.editing = store.daps.fresh(for: c) } else { Task { await cards.watch(store.library, quiet: store.phase == .working) } } }) { WhoseCard(store: store, cards: cards, card: $0) }
        .task(id: store.library) { await cards.watch(store.library, quiet: store.phase == .working) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in Task { try? await Task.sleep(for: .seconds(1)); await cards.watch(store.library, quiet: store.phase == .working) } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in Task { await cards.watch(store.library, quiet: store.phase == .working) } }
        .onChange(of: Tour.shared.at) { _, n in if n == nil { Task { await cards.watch(store.library, quiet: store.phase == .working) } } }  // a player connected during the guide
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
        .alert("Optimize \(plural(store.needs.count, "album"))?", isPresented: $confirmAll) {
            Button("Optimize") { let l = store.needs; Task { await store.optimize(l) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text((swinsianOpen ? "Quit Swinsian first so it doesn't move files during the run. " : "") + (store.albums.count > 0 ? (store.daps.list.count > 1 ? "Covers are sized for the DAP that needs the largest, and syncing fits them to the others. " : "Covers are sized for \(store.dap.name). ") : "") + "The music itself is not changed, and you can undo the run afterwards.")
        }
        .sheet(item: $store.covering) { CoverSheet(store: store, cards: cards, album: $0) }
        .sheet(item: $store.combining) { CombineSheet(store: store, lists: lists, cards: cards, c: $0) }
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

    var artistRows: some View {
        Section(header: SideTitle("Artists")) { ForEach(store.artists, id: \.self) { ArtistRow(store: store, lists: lists, artist: $0).modifier(SideRow(filter: .artist($0), store: store)) } }
    }

    var swinsianOpen: Bool { NSWorkspace.shared.runningApplications.contains { $0.localizedName == "Swinsian" } }
    var when: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        guard let d = store.undoDate.flatMap(f.date(from:)) else { return "the last run" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }
    var title: String {
        switch store.filter {
        case .all: "All albums"; case .needs: "Needs work"; case .ready: "Ready"; case .attention: "Needs attention"; case .skipped: "Not included"; case .artist(let a): a
        case .newPlaylist: "New playlist"; case .importList: "Import a list"; case .sync: "Sync"; case .gather: "Gather music"; case .options: "Optimization settings"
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
