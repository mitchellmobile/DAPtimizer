import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct PlaylistFormat: Decodable, Identifiable, Hashable {
    let id, name, folder, style: String
    var ext: String? = nil
    let max, folders: Int
    let note: String
    var works: Bool { !folder.isEmpty }
}

struct SavedList: Decodable, Identifiable, Hashable {
    let name, file: String
    let paths, missing: [String]
    var id: String { file }
}

struct Entry: Identifiable, Hashable { let id = UUID(); let song: Song }

struct Draft { var name = ""; var entries: [Entry] = []; var missing: [String] = []; var file: String? }

@MainActor @Observable
final class PlaylistStore {
    var songs: [Song] = [] { didSet { sortOut() } }
    var genres: [Genre] = []     // broad ones, with their kinds
    // What pages ask for on every redraw, worked out once for each reading of the songs.
    private(set) var artists: [(String, Int)] = []
    /// Every album artist with their albums, both in order.
    struct Shelf { let by: String; let albums: [(name: String, songs: [Song])] }
    private(set) var shelves: [Shelf] = []
    private var shelfOf: [String: Int] = [:]
    func shelf(by artist: String) -> Shelf? { shelfOf[artist].map { shelves[$0] } }
    private func sortOut() {
        artists = counts(songs.map(\.artist))
        shelves = Dictionary(grouping: songs, by: \.by).map { by, l in
            Shelf(by: by, albums: Dictionary(grouping: l, by: \.album).map { (name: $0.key, songs: $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }.sorted { $0.by.localizedStandardCompare($1.by) == .orderedAscending }
        shelfOf = Dictionary(uniqueKeysWithValues: shelves.enumerated().map { ($0.element.by, $0.offset) })
    }
    var saved: [SavedList] = []
    var unknown = 0
    var loaded = false
    var busy: String?            // what it is doing, or nil
    var progress: Double?
    var lookingUp = false
    var error: String?
    var recipe = Recipe()
    var drafts: [Filter: Draft] = [:]
    var pasted = ""
    var askReplace = false
    var done: (file: String, note: String)?
    var notice: Notice?
    @ObservationIgnored var waiting: Set<String> = []   // playlists about to be saved
    @ObservationIgnored private var stdin: FileHandle?
    @ObservationIgnored private(set) var library: String?
    @ObservationIgnored private var running: String?   // the library the current job is for
    @ObservationIgnored private var visit = 0          // goes up when another library is chosen, so late answers can be told apart
    @ObservationIgnored private var reading = false    // the current job only reads, so it can be cut short

    private struct Loaded: Decodable, Sendable { var songs: [Song]; let genres: [Genre]; let saved: [SavedList]; let unknown: Int; let reached: Bool }

    private func counts(_ l: [String]) -> [(String, Int)] {
        Dictionary(l.map { ($0, 1) }, uniquingKeysWith: +).map { ($0.key, $0.value) }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    func reset() { songs = []; genres = []; saved = []; drafts = [:]; recipe = Recipe(); loaded = false; pasted = "" }

    func load(_ library: String?, lookUp: Bool = false) async {
        guard let library else { return }
        if library != self.library {
            reset(); self.library = library; visit += 1; running = nil
            if reading { stop() }
        }
        while busy != nil {  // wait for a job on the library that was open before
            if running == library || Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard library == self.library, !Task.isCancelled else { return }
        lookingUp = lookUp; reading = true
        defer { reading = false }
        var got: Data?
        await run(lookUp ? "Looking up popularity" : "Reading your songs", [lookUp ? "popularity" : "songs"]) { e, line in if e["type"] as? String == "songs" { got = line } }
        if let line = got, library == self.library {
            busy = "Reading your songs"; running = library   // nothing else starts until these songs are in
            let l = await Task.detached { () -> Loaded? in   // thousands of songs would hold up the window
                guard var l = try? JSONDecoder().decode(Loaded.self, from: line) else { return nil }
                for i in l.songs.indices { l.songs[i].version = isVersion(l.songs[i]); l.songs[i].filler = isFiller(l.songs[i]) }
                return l
            }.value
            busy = nil; running = nil
            guard let l, library == self.library else { lookingUp = false; return }
            self.recipe.genres = kept(self.recipe.genres, self.genres, l.genres); self.genres = l.genres
            self.songs = l.songs; self.saved = l.saved; self.unknown = l.unknown; self.loaded = true
            let now = Dictionary(l.songs.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            self.drafts = self.drafts.mapValues { old in
                var d = old
                d.entries = old.entries.compactMap { x in now[x.song.path].map { $0 == x.song ? x : Entry(song: $0) } }
                return d
            }
            if !l.reached { self.error = "Deezer can't be reached right now. Try again later." }
        }
        lookingUp = false
    }

    func stop() { try? stdin?.write(contentsOf: Data("stop\n".utf8)) }

    func open(_ f: Filter) {
        guard case .playlist(let file) = f, drafts[f] == nil, let s = saved.first(where: { $0.file == file }) else { return }
        drafts[f] = Draft(name: s.name, entries: entries(s.paths), missing: s.missing, file: file)
    }

    private func entries(_ paths: [String]) -> [Entry] {
        let all = Dictionary(songs.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        return paths.compactMap { all[$0] }.map { Entry(song: $0) }
    }

    func make(_ f: Filter, _ format: PlaylistFormat?) {
        var g = SystemRandomNumberGenerator()
        let list = pick(eligible(songs, recipe), recipe, maxSongs: format?.max ?? 0, maxFolders: format?.folders ?? 0, using: &g)
        drafts[f, default: Draft()].entries = list.map { Entry(song: $0) }
    }

    /// Trades one song for another that fits the same choices.
    func swap(_ e: Entry, _ f: Filter) {
        guard var d = drafts[f], let i = d.entries.firstIndex(of: e) else { return }
        let used = Set(d.entries.map(\.song.key)); var one = recipe; one.count = 1; one.byTime = false; one.perArtist = 0
        var pool = eligible(songs, recipe).filter { !used.contains($0.key) }
        if recipe.perArtist > 0 && recipe.artists.count != 1 {
            let n = Dictionary(d.entries.filter { $0 != e }.map { ($0.song.artist, 1) }, uniquingKeysWith: +)
            pool = pool.filter { n[$0.artist, default: 0] < recipe.perArtist }
        }
        var g = SystemRandomNumberGenerator()
        if recipe.artists.count > 1 && !d.entries.contains(where: { $0 != e && $0.song.artist == e.song.artist }) {  // the only song of an artist who was chosen
            let same = pool.filter { $0.artist == e.song.artist }
            if !same.isEmpty { pool = same }
        }
        if recipe.onlyHits { pool = Array(biggest(pool).prefix(10)); one.depth = 0.5 }  // any of the next biggest, or two swaps would only trade back
        guard let s = pick(pool, one, maxSongs: 0, maxFolders: 0, using: &g).first else { NSSound.beep(); return }
        d.entries[i] = Entry(song: s); drafts[f] = d
    }

    func match() async {
        guard let file = write(Data(pasted.utf8), "txt") else { return }
        await run("Finding the songs", ["import", "--list", file.path]) { e, _ in
            guard e["type"] as? String == "matched" else { return }
            var d = Draft(); d.name = e["name"] as? String ?? ""
            d.entries = self.entries(e["paths"] as? [String] ?? []); d.missing = e["missing"] as? [String] ?? []
            self.drafts[.importList] = d
        }
        try? FileManager.default.removeItem(at: file)
    }

    @discardableResult func save(_ f: Filter, _ format: PlaylistFormat, replace: Bool = false, quiet: Bool = false) async -> SavedList? {
        var renames = false, old: String?
        if case .playlist(let file) = f { renames = true; old = file }
        guard let d = drafts[f], let ok = await write(d, format, replace: replace, rename: renames) else { return nil }
        if f != .playlist(ok) { drafts[.playlist(ok)] = nil }
        drafts[f]?.file = ok
        drafts[f]?.name = ((ok as NSString).lastPathComponent as NSString).deletingPathExtension  // a slash can't be in a file's name
        await load(library)
        if let old, old != ok { drafts[f] = nil; open(.playlist(ok)) }  // the old row, if it's still there, shows its own songs again
        if !quiet { done = (ok, format.note) }
        return saved.first { $0.file == ok }
    }

    /// Writes a playlist and returns where it went, or nil if it wasn't written. Its own file is replaced without asking, and with `rename` the file with the old name goes.
    func write(_ d: Draft, _ format: PlaylistFormat, replace: Bool, rename: Bool = false) async -> String? {
        let ask: [String: Any] = ["name": d.name, "paths": d.entries.map(\.song.path), "format": format.id, "replace": replace, "old": d.file ?? "", "rename": rename]
        guard let data = try? JSONSerialization.data(withJSONObject: ask), let file = write(data, "json") else { return nil }
        var ok: String?
        await run("Saving", ["save", "--list", file.path]) { e, _ in
            if e["type"] as? String == "exists" { self.askReplace = true }
            if e["type"] as? String == "saved" { ok = e["file"] as? String }
        }
        try? FileManager.default.removeItem(at: file)
        return ok
    }

    func trash(_ s: SavedList) {
        guard let library else { return }
        NSWorkspace.shared.recycle([URL(fileURLWithPath: library + "/" + s.file)]) { _, e in
            Task { @MainActor in
                if let e { self.error = e.localizedDescription } else { self.saved.removeAll { $0 == s }; self.drafts[.playlist(s.file)] = nil }
            }
        }
    }

    private func write(_ d: Data, _ ext: String) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).\(ext)")
        do { try d.write(to: u); return u } catch { self.error = error.localizedDescription; return nil }
    }

    private func run(_ what: String, _ args: [String], handle: @escaping ([String: Any], Data) -> Void) async {
        guard let library, busy == nil else { return }
        busy = what; progress = nil; running = library
        let visit = visit
        let failure = await launch("playlists.py", library, args, started: { self.stdin = $0 }) { e, line in
            guard visit == self.visit else { return }  // another library was chosen since
            if e["type"] as? String == "progress" {
                self.busy = e["text"] as? String ?? what
                let n = e["n"] as? Double ?? 0, total = e["total"] as? Double ?? 0
                self.progress = total > 0 ? n / total : nil
            } else { handle(e, line) }
        }
        stdin = nil; busy = nil; progress = nil; running = nil
        if let failure, visit == self.visit { error = failure }
    }
}

func duration(_ secs: Int) -> String {
    let m = Int((Double(secs) / 60).rounded())
    return m < 60 ? "\(m) min" : "\(m / 60) hr" + (m % 60 > 0 ? " \(m % 60) min" : "")
}

// MARK: - Choices

struct PickList: View {
    let title, all: String
    let items: [(String, Int)]
    @Binding var chosen: Set<String>
    @State private var open = false
    @State private var find = ""

    var label: String { chosen.isEmpty ? all : chosen.count == 1 ? chosen.first! : "\(chosen.count) chosen" }
    var body: some View {
        HStack {
            Text(title).font(.ui(size: 14))
            Spacer()
            Button { open = true } label: { HStack(spacing: 5) { Text(label).lineLimit(1); Image(systemName: "chevron.down").font(.ui(size: 10, weight: .bold)) }.frame(maxWidth: 150) }
                .controlSize(.small).fixedSize().accessibilityLabel("\(title): \(label)")
                .popover(isPresented: $open, arrowEdge: .trailing) {
                    VStack(spacing: 8) {
                        TextField("Find", text: $find).textFieldStyle(.roundedBorder).onSubmit { open = false }
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(items.filter { find.isEmpty || $0.0.localizedStandardContains(find) }, id: \.0) { name, n in
                                    Toggle(isOn: Binding(get: { chosen.contains(name) }, set: { on in if on { chosen.insert(name) } else { chosen.remove(name) } })) {
                                        HStack { Text(name).lineLimit(1); Spacer(); Text("\(n)").foregroundStyle(.quiet).monospacedDigit() }.frame(maxWidth: .infinity)
                                    }.toggleStyle(Tick()).padding(.vertical, 2)
                                }
                            }.padding(.horizontal, 2)
                        }.frame(height: 280)
                        HStack {
                            Button("Clear") { chosen = [] }.disabled(chosen.isEmpty)
                            Spacer()
                            Button("OK") { open = false }.keyboardShortcut(.defaultAction)  // what was ticked already counts
                        }
                    }.foregroundStyle(Color.plain).padding(12).frame(width: 270).background(Color.raised)  // the system's own can be dark in a light theme
                }
        }
    }
}

struct Choices: View {
    @Bindable var p: PlaylistStore
    let filter: Filter
    let library: String?
    let format: PlaylistFormat?

    var body: some View {
        let fits = eligible(p.songs, p.recipe).count
        let made = !(p.drafts[filter]?.entries.isEmpty ?? true)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Length").font(.ui(size: 14))
                        Picker("Length", selection: $p.recipe.byTime) { Text("Songs").tag(false); Text("Minutes").tag(true) }.pickerStyle(.segmented).labelsHidden()
                        HStack {
                            if p.recipe.byTime { NumberField(value: $p.recipe.minutes, range: 5...1440, step: 5, label: "Minutes") }
                            else { NumberField(value: $p.recipe.count, range: 1...(format.map { $0.max > 0 ? $0.max : 999 } ?? 999), step: 5, label: "Songs") }
                            Text(p.recipe.byTime ? "minutes" : "songs").foregroundStyle(.quiet).font(.ui(size: 14))
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Popularity").font(.ui(size: 14))
                        Slider(value: $p.recipe.depth, in: 0...1).accessibilityLabel("From hits to deep cuts")
                        HStack { Text("Hits"); Spacer(); Text("Any"); Spacer(); Text("Deep cuts") }.font(.ui(size: 13.5)).foregroundStyle(.quiet)
                        if p.lookingUp {
                            HStack { Meter(value: p.progress ?? 0.02); Button("Stop") { p.stop() }.controlSize(.small) }
                            Text(p.busy ?? "").font(.ui(size: 13.5)).foregroundStyle(.quiet)
                        } else if p.unknown > 0 {
                            Text("\(plural(p.unknown, "song")) not looked up yet. This sends artist, album and song names to Deezer.").font(.ui(size: 13.5)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                            Button("Look Up Popularity") { Task { await p.load(library, lookUp: true) } }.controlSize(.small).disabled(p.busy != nil)
                        }
                    }
                    Divider()
                    PickList(title: "Artists", all: "All", items: p.artists, chosen: $p.recipe.artists)
                    if p.recipe.artists.isEmpty { GenreList(genres: p.genres, chosen: $p.recipe.genres) }
                    HStack {
                        Text("Years").font(.ui(size: 14)); Spacer()
                        TextField("From", text: $p.recipe.from).frame(width: 54); Text("to").foregroundStyle(.quiet); TextField("To", text: $p.recipe.to).frame(width: 54)
                    }.textFieldStyle(.roundedBorder).font(.ui(size: 14)).multilineTextAlignment(.center)
                    if p.recipe.artists.count != 1 {
                        HStack {
                            Text("Most per artist").font(.ui(size: 14)); Spacer()
                            Picker("Most per artist", selection: $p.recipe.perArtist) { ForEach([1, 2, 3, 5, 10], id: \.self) { Text("\($0)").tag($0) }; Text("No limit").tag(0) }.labelsHidden().controlSize(.small).fixedSize()
                        }
                    }
                    HStack {
                        Text("Order").font(.ui(size: 14)); Spacer()
                        Picker("Order", selection: $p.recipe.inOrder) { Text("Mixed").tag(false); Text("Oldest first").tag(true) }.labelsHidden().controlSize(.small).fixedSize()
                    }
                    Divider()
                    option("Skip live versions and remixes", $p.recipe.skipVersions)
                    option("Skip intros, skits and full-album tracks", $p.recipe.skipShort)
                }.font(.ui(size: 14)).padding(20)
            }
            VStack(spacing: 8) {
                Text(fits == 0 ? "No songs fit these choices" : "\(plural(fits, "song")) to choose from").font(.ui(size: 14)).foregroundStyle(fits == 0 ? Color.coral : .quiet)
                Button { p.make(filter, format) } label: { Text(made ? "Make Another Mix" : "Make Playlist").frame(maxWidth: .infinity) }
                    .buttonStyle(WarmButton()).disabled(fits == 0)
            }.padding(16)
        }
        .onChange(of: format) { if let m = format?.max, m > 0 { p.recipe.count = min(p.recipe.count, m) } }
    }
    func option(_ title: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(Flip()).controlSize(.small)
    }
}

struct NumberField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>, step: Int, label: String
    var body: some View {
        HStack(spacing: 4) {
            TextField(label, value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }), format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder).frame(width: 60).multilineTextAlignment(.trailing)
            Stepper(label, value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }), step: step).labelsHidden()
        }
    }
}

struct ImportPane: View {
    @Bindable var p: PlaylistStore
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paste a song list").font(.ui(size: 16))
            Text("One song per line, like Artist - Title. A link to a public Deezer playlist works too. Only songs you already have can be added.")
                .font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $p.pasted).font(.ui(size: 14)).scrollContentBackground(.hidden).padding(8)
                .background(Color.veil(0.06), in: Box(10)).accessibilityLabel("Song list")
            Button("Open a File") { openFile() }
            Button { Task { await p.match() } } label: { Text("Find in My Library").frame(maxWidth: .infinity) }
                .buttonStyle(WarmButton()).disabled(p.busy != nil || p.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.padding(20)
    }
    func openFile() {
        let o = NSOpenPanel(); o.message = "Choose an M3U or text file."
        o.allowedContentTypes = [.plainText, .text, .m3uPlaylist] + ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) }
        guard o.runModal() == .OK, let u = o.url, let d = try? Data(contentsOf: u) else { return }
        p.pasted = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? ""
        Task { await p.match(); if p.drafts[.importList]?.name == "" { p.drafts[.importList]?.name = u.deletingPathExtension().lastPathComponent } }
    }
}

// MARK: - Song list

struct SongRow: View {
    let song: Song
    let thumb: String?
    var body: some View {
        HStack(spacing: 12) {
            Color.veil(0.06).frame(width: 38, height: 38)
                .overlay { if let i = Covers.image(thumb) { Image(nsImage: i).resizable().scaledToFill() } }
                .clipShape(Box(6))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.ui(size: 15)).foregroundStyle(Look.retro ? Color.amber : .primary).lineLimit(1)
                Text("\(song.artist), \(song.album)").font(.ui(size: 13.5)).foregroundStyle(.quiet).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let d = song.depth, d <= 0.15 || d >= 0.6 {
                Text(d <= 0.15 ? "Hit" : "Deep cut").font(.ui(size: 11)).foregroundStyle(d <= 0.15 ? Color.amber : Color.mint2)
                    .padding(.horizontal, 7).padding(.vertical, 3).background((d <= 0.15 ? Color.amber : Color.mint2).opacity(0.14), in: Pill())
            }
            Text(String(format: "%d:%02d", song.secs / 60, song.secs % 60)).font(.ui(size: 13.5)).monospacedDigit().foregroundStyle(.quiet).frame(width: 42, alignment: .trailing)
        }
    }
}

struct PlaylistPage: View {
    @Bindable var store: Store
    @Bindable var p: PlaylistStore
    let cards: SyncStore
    @State private var hover: UUID?
    @State private var ticked: Set<String> = []

    var filter: Filter { store.filter }
    var formats: [PlaylistFormat] { store.player?.playlists ?? [] }
    var format: PlaylistFormat? { store.format }
    var draft: Binding<Draft> { Binding(get: { p.drafts[filter] ?? Draft() }, set: { p.drafts[filter] = $0 }) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if filter == .importList { ImportPane(p: p).frame(width: 304); Divider() }
                if filter == .newPlaylist { Choices(p: p, filter: filter, library: store.library, format: format).frame(width: 304); Divider() }
                list.frame(maxWidth: .infinity, maxHeight: .infinity).modifier(TakesSongs(filter: filter, store: store, lists: p, page: true))
            }.frame(maxHeight: .infinity)
            bar
        }
        .task(id: "\(store.library ?? "") \(store.phase == .working)") { if store.phase != .working { await p.load(store.library); p.open(filter) } }
        .onChange(of: store.filter) { _, f in p.open(f) }
        .alert("Replace this playlist?", isPresented: $p.askReplace) {
            Button("Replace", role: .destructive) { if let format { Task { await save(format, replace: true) } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("There is already a playlist called \(draft.wrappedValue.name).") }
        .alert("Playlist saved", isPresented: Binding(get: { p.done != nil }, set: { if !$0 { p.done = nil } })) {
            Button("Show in Finder") { if let f = p.done?.file { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: (store.library ?? "") + "/" + f)]) } }
            Button("OK", role: .cancel) {}
        } message: { Text("It's in your music folder. " + (p.done?.note ?? "")) }
        .alert("Something went wrong", isPresented: Binding(get: { p.error != nil }, set: { if !$0 { p.error = nil } })) { Button("OK") {} } message: { Text(p.error ?? "") }
    }

    @ViewBuilder var list: some View {
        let thumbs = store.folderCovers
        let cover = { (s: Song) -> String? in
            let f = (store.library ?? "") + "/" + s.folder
            return thumbs[f] ?? thumbs[(f as NSString).deletingLastPathComponent]
        }
        let q = store.search.trimmingCharacters(in: .whitespaces), d = draft.wrappedValue
        if !p.loaded {
            ProgressView(p.busy ?? "Reading your songs")
        } else if !q.isEmpty {
            let hits = Array(p.songs.lazy.filter { $0.title.localizedStandardContains(q) || $0.artist.localizedStandardContains(q) || $0.album.localizedStandardContains(q) }.prefix(200))  // stops looking at 200
            if hits.isEmpty { ContentUnavailableView.search(text: q) } else {
                let picked = hits.filter { ticked.contains($0.path) }
                VStack(spacing: 0) {
                HStack {
                    Text(picked.isEmpty ? plural(hits.count, "song") + (hits.count == 200 ? " shown" : "") : "\(picked.count) ticked").font(.ui(size: 14)).foregroundStyle(.quiet)
                    Spacer()
                    if !picked.isEmpty { Button("Clear") { ticked = [] } }
                    Button(picked.isEmpty ? "Add All" : "Add \(plural(picked.count, "Song"))") { p.add((picked.isEmpty ? hits : picked).map(\.path), to: filter, store); ticked = [] }
                }.controlSize(.small).padding(.horizontal, 20).padding(.vertical, 10)
                Divider()
                List(hits) { s in
                    let inside = d.entries.contains { $0.song.key == s.key }
                    HStack {
                        Toggle("Tick \(s.title)", isOn: Binding(get: { ticked.contains(s.path) }, set: { if $0 { ticked.insert(s.path) } else { ticked.remove(s.path) } })).toggleStyle(Tick()).labelsHidden()
                        SongRow(song: s, thumb: cover(s))
                        Button { draft.wrappedValue.entries.append(Entry(song: s)) } label: { Image(systemName: inside ? "checkmark.circle.fill" : "plus.circle.fill").font(.ui(size: 17)) }
                            .buttonStyle(.plain).foregroundStyle(inside ? Color.mint2 : Color.amber).disabled(inside).accessibilityLabel(inside ? "Already added" : "Add \(s.title)")
                    }.listRowSeparator(.hidden)
                }.scrollContentBackground(.hidden)
                }.onChange(of: q) { ticked = [] }
            }
        } else if d.entries.isEmpty && d.missing.isEmpty {
            ContentUnavailableView(filter == .importList ? "Your matches show up here" : "No songs yet", systemImage: "music.note.list",
                description: Text(filter == .importList ? "Only songs you already have can be added." : "Pick what you want and make a playlist, or add songs yourself: search at the top, or drag songs, albums and artists onto a playlist in the sidebar."))
        } else {
            List {
                if !d.missing.isEmpty {
                    DisclosureGroup("\(plural(d.missing.count, "song")) not in your library") {
                        ForEach(Array(d.missing.enumerated()), id: \.offset) { Text($0.element).font(.ui(size: 14)).foregroundStyle(.quiet).textSelection(.enabled) }
                        Button("Copy List") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d.missing.joined(separator: "\n"), forType: .string) }.controlSize(.small)
                    }.foregroundStyle(Color.amber).font(.ui(size: 14))
                }
                ForEach(d.entries) { e in
                    HStack {
                        SongRow(song: e.song, thumb: cover(e.song))
                        HStack(spacing: 8) {
                            if filter == .newPlaylist { Button { p.swap(e, filter) } label: { Image(systemName: "arrow.triangle.2.circlepath") }.help("Swap for another song").accessibilityLabel("Swap \(e.song.title)") }
                            Button { draft.wrappedValue.entries.removeAll { $0.id == e.id } } label: { Image(systemName: "xmark") }.help("Remove").accessibilityLabel("Remove \(e.song.title)")
                        }.buttonStyle(.plain).foregroundStyle(.quiet).opacity(hover == e.id ? 1 : 0.35)
                    }
                    .onHover { hover = $0 ? e.id : (hover == e.id ? nil : hover) }.listRowSeparator(.hidden)
                }
                .onMove { draft.wrappedValue.entries.move(fromOffsets: $0, toOffset: $1) }
                .dropDestination(for: String.self) { items, i in p.add(items.compactMap(Move.init(text:)).flatMap(\.songs), to: filter, store, at: i) }
            }.scrollContentBackground(.hidden)
        }
    }

    /// Saves what's on screen, and follows a saved playlist to its new name.
    @discardableResult func save(_ format: PlaylistFormat, replace: Bool = false, quiet: Bool = false) async -> SavedList? {
        let f = filter, l = await p.save(f, format, replace: replace, quiet: quiet)
        if let l, case .playlist(let file) = f, file != l.file, store.filter == f { store.filter = .playlist(l.file) }
        return l
    }

    /// Saves what's on screen if it changed, then shows what syncing it would do.
    func send() {
        let d = draft.wrappedValue, f = filter
        if case .playlist(let file) = f, let l = p.saved.first(where: { $0.file == file }), l.name == d.name, l.paths == d.entries.map(\.song.path) { return sendToPlayer([l], store, p, cards) }
        guard let format else { return }
        Task { if let l = await save(format, quiet: true) { sendToPlayer([l], store, p, cards) } }
    }

    var bar: some View {
        let d = draft.wrappedValue, folders = Set(d.entries.map(\.song.folder)).count
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(d.entries.isEmpty ? "Empty playlist" : "\(plural(d.entries.count, "song")), \(duration(d.entries.reduce(0) { $0 + $1.song.secs }))").font(.ui(size: 16))
                if let f = format, !f.works { Text("This firmware can't read playlists").font(.ui(size: 13.5)).foregroundStyle(Color.coral) }
                else if let f = format, f.max > 0 && d.entries.count > f.max { Text("\(f.name) reads up to \(f.max) songs").font(.ui(size: 13.5)).foregroundStyle(Color.coral) }
                else if let f = format, f.folders > 0 && folders > f.folders { Text("\(f.name) reads songs from up to \(f.folders) folders").font(.ui(size: 13.5)).foregroundStyle(Color.coral) }
                else { Text("For \(store.dap.name)").font(.ui(size: 13.5)).foregroundStyle(.quiet) }
            }.lineLimit(2).minimumScaleFactor(0.85).layoutPriority(1)
            Spacer(minLength: 0)
            Picker("Firmware", selection: Binding(get: { format?.id ?? "" }, set: { id in
                store.dap.firmware = id
            })) { ForEach(formats) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize().help(format?.note ?? "")
            TextField("Playlist name", text: draft.name).textFieldStyle(.roundedBorder).frame(minWidth: 90, maxWidth: 150)
            Group {
                Button("Save") { if let format { Task { await save(format) } } }.controlSize(.large)
                Button("Sync to Player") { send() }.buttonStyle(WarmButton()).help("Saves this playlist, then shows what will be copied to your player")
            }.fixedSize().disabled(d.entries.isEmpty || d.name.trimmingCharacters(in: .whitespaces).isEmpty || p.busy != nil || !(format?.works ?? false))
        }
        .padding(.horizontal, 24).frame(height: 66).background(BarBack()).overlay(alignment: .top) { Divider() }
    }
}
