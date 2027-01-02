import SwiftUI
import UniformTypeIdentifiers

// Choosing a cover, joining discs, and the page with every optimization setting.

// MARK: - Choosing a cover

struct FoundCover: Identifiable, Hashable { let url, thumb, artist, album, site: String; var id: String { url } }

struct CoverSheet: View {
    let store: Store, cards: SyncStore, album: Album
    @State private var found: [FoundCover] = []
    @State private var picked: FoundCover?
    @State private var file: URL?
    @State private var text = ""
    @State private var looking = false
    @State private var asked = false
    @State private var failed: [String] = []
    @State private var problem: String?
    @State private var over = false
    @State private var turn = 0
    @Environment(\.dismiss) private var dismiss

    var preview: NSImage? { file.flatMap { NSImage(contentsOf: $0) } ?? picked.flatMap { Covers.image($0.thumb) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Choose a cover").font(.ui(size: 19))
                Text("\(album.title) by \(album.artist)").foregroundStyle(.quiet).lineLimit(1)
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Cover(album: album, picture: preview, radius: 12).frame(width: 190, height: 190)
                        .overlay { if over { Box(12).strokeBorder(Color.amber, lineWidth: 3) } }
                    Text(preview == nil ? (album.thumb == nil || album.nocover ? "No cover yet" : album.changes.contains { $0.title == "Add this cover" } ? "Found online" : "The cover now") : "Your new cover").font(.ui(size: 15))
                    Text(file?.lastPathComponent ?? picked.map { "\($0.album), from \($0.site)" } ?? "Pick one on the right, or use a picture of your own.")
                        .font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                    Button("Use My Own Picture…") { open() }.padding(.top, 4)
                    Text("You can also drag a picture here.").font(.ui(size: 13.5)).foregroundStyle(.quiet)
                }.frame(width: 190, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("Artist and album", text: $text).textFieldStyle(.roundedBorder).onSubmit { look() }
                        Button("Search") { look() }.disabled(looking || text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    results.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.veil(0.05), in: Box(10))
                    if !failed.isEmpty { Text("\(failed.joined(separator: " and ")) didn't answer. Try again in a minute for more covers.").font(.ui(size: 13.5)).foregroundStyle(.quiet) }
                }
            }
            if let problem { Text(problem).foregroundStyle(Color.coral) }
            if cards.busy != nil { Text("Wait for the sync page to finish first.").foregroundStyle(Color.amber) }
            HStack {
                Text("It goes into \(album.tracks == 1 ? "the song" : "all \(album.tracks) songs"), sized for your player. You can undo this.").font(.ui(size: 14)).foregroundStyle(.quiet)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use This Cover") { go() }.buttonStyle(WarmButton()).disabled((picked == nil && file == nil) || cards.busy != nil || store.phase != .idle)
            }
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 780, height: 570)
        .dropDestination(for: URL.self) { items, _ in
            guard let u = items.first(where: \.isFileURL) else { return false }
            return use(u)
        } isTargeted: { over = $0 }
        .task { await search(["artist": album.artist, "album": album.title]) }
    }

    @ViewBuilder var results: some View {
        if found.isEmpty {
            VStack(spacing: 10) {
                if looking { ProgressView().controlSize(.small); Text("Looking on Apple Music and Deezer").foregroundStyle(.quiet) }
                else if asked {
                    Image(systemName: "photo.on.rectangle.angled").font(.ui(size: 32, weight: .light)).foregroundStyle(.faint)
                    Text("No covers found").font(.ui(size: 16))
                    Text("Try fewer words, or use a picture of your own.").foregroundStyle(.quiet)
                }
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 160), spacing: 14)], spacing: 14) {
                    ForEach(found) { c in
                        let on = picked == c && file == nil
                        Button { picked = c; file = nil; problem = nil } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Cover(album: album, picture: Covers.image(c.thumb), radius: 8)
                                    .overlay { if on { Box(10).strokeBorder(Color.amber, lineWidth: 3).padding(-3) } }
                                Text(c.album).font(.ui(size: 13.5)).lineLimit(2).multilineTextAlignment(.leading)
                                Text(c.artist).font(.ui(size: 13)).foregroundStyle(.quiet).lineLimit(1)
                            }.frame(maxHeight: .infinity, alignment: .top).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help("\(c.album) by \(c.artist), from \(c.site)")
                        .accessibilityLabel("\(c.album) by \(c.artist), from \(c.site)").accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(14)
            }
        }
    }

    func look() { let t = text; Task { await search(["text": t]) } }

    func search(_ request: [String: String]) async {
        guard let library = store.library else { return }
        turn += 1; let mine = turn
        looking = true; found = []; failed = []; picked = nil; problem = nil
        let why = await withRequest(request) { f in
            await launch("daptimizer.py", library, ["--app", "covers", "--list", f], started: { _ in }) { e, _ in
                guard mine == turn else { return }  // a newer search has started
                if e["type"] as? String == "cover" {
                    let s = { (k: String) in e[k] as? String ?? "" }
                    found.append(FoundCover(url: s("url"), thumb: s("thumb"), artist: s("artist"), album: s("album"), site: s("site")))
                } else if e["type"] as? String == "covers" {
                    failed = e["failed"] as? [String] ?? []
                    if text.isEmpty { text = e["text"] as? String ?? "" }
                }
            }
        }
        guard mine == turn else { return }
        looking = false; asked = true; problem = why
    }

    func open() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = false
        p.prompt = "Use Picture"; p.message = "Choose a picture for \(album.title)."
        if p.runModal() == .OK, let u = p.url { _ = use(u) }
    }

    /// Takes a picture file. Kinds the engine can't read, such as an iPhone's HEIC, are turned into a JPEG first.
    func use(_ u: URL) -> Bool {
        guard let i = NSImage(contentsOf: u), i.isValid else { problem = "\(u.lastPathComponent) isn't a picture this app can read."; return false }
        problem = nil
        if ["jpg", "jpeg", "png", "webp"].contains(u.pathExtension.lowercased()) { file = u; return true }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".jpg")
        guard let t = i.tiffRepresentation, let d = NSBitmapImageRep(data: t)?.representation(using: .jpeg, properties: [.compressionFactor: 0.95]), (try? d.write(to: copy)) != nil else {
            problem = "\(u.lastPathComponent) isn't a picture this app can read."; return false
        }
        file = copy
        return true
    }

    func go() {
        var r: [String: Any] = ["songs": album.songs]
        if let file { r["file"] = file.path } else if let picked { r["url"] = picked.url } else { return }
        dismiss()
        Task { await store.request("cover", r, starting: "Getting the cover") }
    }
}

/// Writes a request to a file for the engine, and takes the file away afterwards.
@MainActor func withRequest(_ request: Any, _ run: (String) async -> String?) async -> String? {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
    do { try JSONSerialization.data(withJSONObject: request).write(to: f) } catch { return error.localizedDescription }
    defer { try? FileManager.default.removeItem(at: f) }
    return await run(f.path)
}

// MARK: - Joining discs

struct Combine: Identifiable {
    var albums: [Album]
    var title: String
    var id: String { albums.map(\.id).joined() }

    /// The album itself when it has several discs, or the other discs that belong with it.
    @MainActor init?(_ a: Album, _ store: Store) {
        let parts = a.apart.compactMap { id in store.albums.first { $0.id == id } }
        if parts.count > 1 { albums = parts; title = a.whole ?? a.title } else if a.discs > 1 { albums = [a]; title = a.title } else { return nil }
    }
    init(_ list: [Album]) {
        albums = list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        title = list.compactMap(\.whole).first ?? albums.first?.title ?? ""
    }

    /// Every album in the library that shows as separate discs.
    @MainActor static func found(_ store: Store) -> [Combine] {
        store.albums.filter { $0.apart.count > 1 && $0.apart.first == $0.id }.compactMap { Combine($0, store) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    @MainActor static func label(_ store: Store) -> String {
        let n = store.albums.filter { $0.apart.count > 1 && $0.apart.first == $0.id }.count
        return n > 0 ? "Combine Discs (\(n))…" : "Combine Discs…"
    }
}

/// The albums that come as separate discs, to pick one to combine.
struct DiscsSheet: View {
    let store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let found = Combine.found(store)  // looked up each time, so a new scan never leaves old albums on show
        VStack(alignment: .leading, spacing: 16) {
            Text(found.isEmpty ? "No separate discs found" : "Combine discs").font(.ui(size: 19))
            if !found.isEmpty {
                Text("Your player shows each disc of these as its own album. Choose one to check its order and name. Nothing changes until you confirm.").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                if found.count > 5 { ScrollView { rows(found) }.frame(height: 340).background(Color.veil(0.05), in: Box(10)) } else { rows(found).background(Color.veil(0.05), in: Box(10)) }
            }
            Text((found.isEmpty ? "To combine discs yourself" : "If an album is missing here") + ", close this, hold Command and click each of its discs, then click Combine into One Album in the panel on the right.")
                .foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Close", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 540)
    }

    func rows(_ found: [Combine]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(found) { c in
                HStack(spacing: 12) {
                    Cover(album: c.albums[0], radius: 5).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.title).font(.ui(size: 15)).lineLimit(2)
                        Text("\(c.albums[0].artist), \(c.albums.count) discs").font(.ui(size: 14)).foregroundStyle(.quiet).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button("Combine…") { store.nextCombine = c; dismiss() }.disabled(store.phase != .idle).accessibilityLabel("Combine \(c.title)")
                }.padding(10)
                if c.id != found.last?.id { Divider() }
            }
        }
    }
}

struct CombineSheet: View {
    let store: Store, lists: PlaylistStore, cards: SyncStore
    @State var c: Combine
    @State private var artist = ""
    @State private var one = true
    @Environment(\.dismiss) private var dismiss
    var songs: Int { c.albums.reduce(0) { $0 + $1.tracks } }
    var discs: Int { c.albums.reduce(0) { $0 + max(1, $1.discs) } }
    private func clean(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(c.albums.count > 1 ? "Combine \(c.albums.count) discs into one album" : "Make \(c.title) one disc").font(.ui(size: 19)).fixedSize(horizontal: false, vertical: true)
            if c.albums.count > 1 {
                VStack(spacing: 0) {
                    ForEach(Array(c.albums.enumerated()), id: \.element.id) { i, a in
                        HStack(spacing: 12) {
                            Text("\(i + 1)").font(.ui(size: 16)).monospacedDigit().foregroundStyle(Color.amber).frame(width: 20)
                            Cover(album: a, radius: 5).frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 1) { Text(a.title).font(.ui(size: 15)).lineLimit(1); Text(plural(a.tracks, "song")).font(.ui(size: 14)).foregroundStyle(.quiet) }
                            Spacer()
                            Button { c.albums.swapAt(i, i - 1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).accessibilityLabel("Move \(a.title) up")
                            Button { c.albums.swapAt(i, i + 1) } label: { Image(systemName: "chevron.down") }.disabled(i == c.albums.count - 1).accessibilityLabel("Move \(a.title) down")
                        }.padding(10)
                        if i < c.albums.count - 1 { Divider() }
                    }
                }.background(Color.veil(0.05), in: Box(10))
                SwiftUI.Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow { Text("Album"); TextField("Album", text: $c.title).textFieldStyle(.roundedBorder) }
                    GridRow { Text("Artist"); TextField("Artist", text: $artist).textFieldStyle(.roundedBorder) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Choice(on: one, title: "One disc", note: "Songs are numbered 1 to \(songs), in the order above.") { one = true }
                    Choice(on: !one, title: "One album, \(discs) discs", note: "Each disc keeps its own song numbers.") { one = false }
                }
            }
            Text((c.albums.count > 1 ? "" : "Its \(songs) songs will be numbered 1 to \(songs), in disc order. ") + "Only the tags change. The files stay in their folders, and you can undo this." + (c.albums.count > 1 ? " Optimize the album afterwards to give it one volume level." : ""))
                .foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            if cards.busy != nil { Text("Wait for the sync page to finish first.").foregroundStyle(Color.amber) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Combine") { go() }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction)
                    .disabled(clean(c.title).isEmpty || clean(artist).isEmpty || cards.busy != nil || store.phase != .idle)
            }
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 500)
        .onAppear { if artist.isEmpty { artist = c.albums.first?.artist ?? "" } }
    }

    func go() {
        let title = clean(c.title), by = clean(artist), root = (store.library ?? "") + "/", all = c.albums.flatMap(\.songs), paths = Set(all)
        let old = Set(lists.songs.filter { paths.contains(root + $0.path) }.map { $0.by + "\u{1}" + $0.album }), new = by + "\u{1}" + title
        let request: [String: Any] = ["discs": c.albums.map(\.songs), "title": title, "artist": by, "one": one || c.albums.count == 1, "picks": old.map { [$0, new] }]
        dismiss()
        Task {
            await store.request("combine", request, starting: "Combining the discs")
            await lists.load(store.library)
            if !cards.everything && !cards.picks.isDisjoint(with: old) { cards.picks.insert(new) } else { cards.plan = nil; cards.refresh() }
            guard let a = store.albums.first(where: { !paths.isDisjoint(with: $0.songs) }) else { return }
            if !store.visible.contains(where: { $0.id == a.id }) { store.search = ""; store.filter = .artist(a.artist) }
            store.selection = [a.id]
        }
    }
}

/// One of several answers, with a line about what it means.
struct Choice: View {
    let on: Bool, title: String, note: String
    let pick: () -> Void
    var body: some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.amber : .quiet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ui(size: 15))
                    Text(note).font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The buttons for albums, in the details and on a right-click.
struct FixAlbum: View {
    let store: Store, album: Album
    var body: some View {
        Button("Choose Cover…") { store.covering = album }.disabled(store.phase != .idle)
        Button("Edit Details…") { store.changing = Editing(songs: album.songs) }.disabled(store.phase != .idle)
        if let c = Combine(album, store) { Button("Combine Discs…") { store.combining = c }.disabled(store.phase != .idle) }
    }
}

// MARK: - Reviewing changes

/// Several albums whose changes are shown before anything happens.
struct Review: Identifiable {
    let id = UUID(), albums: Set<String>
    init(_ list: [Album]) { albums = Set(list.map(\.id)) }
    static func label(_ n: Int) -> String { "Review Changes for \(plural(n, "Album"))" }
}

/// One thing that will change in an album.
struct ChangeRow: View {
    let c: Change
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon(c.kind)).font(.ui(size: 14)).foregroundStyle(Color.amber)
                .frame(width: 28, height: 28).background(Color.amber.opacity(0.14), in: Box(8))
            VStack(alignment: .leading, spacing: 2) {
                if c.kind == "artist" {
                    Text(c.title).font(.ui(size: 14)).strikethrough().foregroundStyle(.quiet)
                    Text(c.detail).font(.ui(size: 15))
                } else {
                    Text(c.title).font(.ui(size: 15))
                    Text(c.detail).font(.ui(size: 14)).foregroundStyle(.quiet)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct ReviewSheet: View {
    let store: Store, review: Review
    @Environment(\.dismiss) private var dismiss
    /// Looked up each time, so a new scan never leaves old changes on show.
    var albums: [Album] { store.needs.filter { review.albums.contains($0.id) } }
    static let kinds = [("cover", "Covers"), ("artist", "Artist names"), ("tags", "Tags"), ("volume", "Volume")]
    var swinsianOpen: Bool { NSWorkspace.shared.runningApplications.contains { $0.localizedName == "Swinsian" } }

    var body: some View {
        let l = albums
        VStack(alignment: .leading, spacing: 16) {
            Text("Changes for \(plural(l.count, "album"))").font(.ui(size: 19))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Self.kinds, id: \.0) { kind, name in
                    let n = l.filter { $0.changes.contains { $0.kind == kind } }.count
                    if n > 0 { Label("\(name) in \(plural(n, "album"))", systemImage: icon(kind)).labelStyle(SideLabel()) }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(l) { a in
                        HStack(alignment: .top, spacing: 14) {
                            Cover(album: a, radius: 6).frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 10) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(a.title).font(.ui(size: 16))
                                    Text(a.artist).font(.ui(size: 14)).foregroundStyle(.quiet)
                                }
                                ForEach(a.changes, id: \.self) { ChangeRow(c: $0) }
                            }
                        }.padding(14)
                        if a.id != l.last?.id { Divider() }
                    }
                }
            }.frame(height: 340).background(Color.veil(0.05), in: Box(10))
            Text((swinsianOpen ? "Quit Swinsian first so it doesn't move files during the run. " : "") + (store.daps.list.count > 1 ? "Covers are sized for the DAP that needs the largest, and syncing fits them to the others. " : "Covers are sized for \(store.dap.name). ") + "The music itself is not changed, and you can undo the run afterwards.")
                .foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply to \(plural(l.count, "Album"))") { dismiss(); Task { await store.optimize(l) } }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction)
                    .disabled(l.isEmpty || store.phase != .idle)
            }
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 600)
    }
}

// MARK: - The settings page

struct OptimizePage: View {
    @Bindable var store: Store
    @State private var ask = false
    @State private var custom: String?   // the DAP a size is being typed for
    @State private var size = ""
    @State private var wrong = false
    var own: Int { store.player?.cover ?? 320 }
    private var typing: Bool { custom == store.dap.id || CoverSize.isCustom(store.coverChoice) }

    private func pick(_ n: Int) {
        wrong = false
        if n < 0 { custom = store.dap.id; size = String(store.dap.coverSize) } else { custom = nil; store.coverChoice = n }
    }
    /// The size only counts once it's confirmed, so typing 1200 doesn't pass through 120 on the way.
    private func use() {
        guard let n = CoverSize.read(size) else { wrong = true; return }
        wrong = false; custom = store.dap.id; store.coverChoice = n
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView { form }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.phase == .idle ? (store.needs.isEmpty ? "Nothing to optimize with these settings" : "\(plural(store.needs.count, "album")) to optimize with these settings") : store.progressText).font(.ui(size: 16)).lineLimit(1)
                    Text(store.daps.list.count > 1 ? "For your \(store.daps.list.count) DAPs" : "For \(store.dap.name)").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                if store.phase == .working { Button("Stop") { store.stop() }.disabled(store.stopping).controlSize(.large) }
                else if !store.needs.isEmpty { Button("Review Albums") { store.filter = .needs }.buttonStyle(WarmButton()) }
            }
            .padding(.horizontal, 24).frame(height: 66).background(BarBack()).overlay(alignment: .top) { Divider() }
        }
        .onChange(of: store.dap.id, initial: true) { custom = nil; wrong = false; size = String(store.dap.coverSize) }
        .alert("Measure every song again?", isPresented: $ask) {
            Button("Measure Again") { Task { await store.measureAgain() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This measures the volume of \(plural(store.albums.count, "album")) and replaces their volume tags. Albums that need other work are optimized too. You can undo it afterwards.") }
    }

    var form: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Changing a setting only updates what the app suggests. Your music changes when you apply the changes or sync.")
                .foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            part("For \(store.dap.name)", store.daps.list.count > 1 ? "Songs get these as they're copied to it. Your other DAPs have their own." : "Songs on this DAP get these.") { Button("Edit DAP…") { store.editing = store.dap } }
            card("Covers", "photo") {
                flip("Fit covers to this DAP", "Songs get a cover in the size below.", $store.covers)
                Divider()
                HStack(alignment: .top) {
                    words("Cover size", store.dap.coverSize > own ? "Larger than the \(store.player?.name ?? "player") needs. Files grow, and very large covers can restart some players." : "The longest side. Smaller covers are never enlarged.")
                    Spacer(minLength: 16)
                    Picker("Cover size", selection: Binding(get: { typing ? -1 : store.coverChoice }, set: { pick($0) })) {
                        Text("Fit my DAP (\(own) px)").tag(0)
                        ForEach(CoverSize.common, id: \.self) { Text("\(String($0)) px").tag($0) }
                        Text("Custom size").tag(-1)
                    }.labelsHidden().fixedSize()
                }.disabled(!store.covers).opacity(store.covers ? 1 : 0.5)
                if typing && store.covers {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            CoverSizeBox(text: $size).onSubmit { use() }
                            Button("Use This Size") { use() }.controlSize(.small)
                        }
                        if wrong { Text(CoverSize.wrong).font(.ui(size: 14)).foregroundStyle(Color.coral) }
                    }
                }
            }
            card("Artist names", "person.2") {
                Choice(on: store.names == "main", title: "Main artist only", note: "\"Artist feat. Guest\" shows as \"Artist\", so your DAP's artist list stays short.") { store.names = "main" }
                Choice(on: store.names == "guests", title: "Show featured artists", note: "Brings back guests that were hidden before.") { store.names = "guests" }
                Choice(on: store.names == "leave", title: "Leave names as they are", note: "Uses the names in your library.") { store.names = "leave" }
            }
            card("Tags", "tag") {
                flip("Make tags simple to read", store.player?.tidy == true ? "The \(store.player?.name ?? "player") needs this, so it stays on." : "For small players that show garbled text or restart on long tags. Yours doesn't need it.",
                     store.player?.tidy == true ? .constant(true) : $store.simple).disabled(store.player?.tidy == true)
            }
            part("For your whole library", store.daps.list.count > 1 ? "Covers in your library are kept at \(Daps.size(store.daps.list)) px, the largest any of your DAPs needs." : "The same for every DAP you add.") { EmptyView() }.padding(.top, 8)
            card("Missing covers", "magnifyingglass") {
                flip("Look for missing covers online", "Searches Apple Music and Deezer. When it isn't sure, it leaves the choice to you.", $store.online).disabled(store.daps.sizes.isEmpty).opacity(store.daps.sizes.isEmpty ? 0.5 : 1)
            }
            card("Volume", "speaker.wave.2") {
                flip("Level the volume", "Adds ReplayGain tags so albums play about equally loud. The sound itself isn't changed.", $store.level)
                Divider()
                HStack(alignment: .top) {
                    words("Measure everything again", "Replaces volume tags made by other programs too. This can take a while.")
                    Spacer(minLength: 16)
                    Button("Measure Again…") { ask = true }.disabled(!store.level || store.phase != .idle || store.albums.isEmpty)
                }.opacity(store.level ? 1 : 0.5)
            }
        }.padding(24).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
    }

    func part(_ title: String, _ note: String, @ViewBuilder _ more: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.ui(size: 20)); Text(note).font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 16)
            more()
        }
    }
    func words(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ui(size: 15))
            Text(note).font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }
    func flip(_ title: String, _ note: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { words(title, note).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(Flip()).controlSize(.small)
    }
    func card(_ title: String, _ symbol: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.ui(size: 17))
            VStack(alignment: .leading, spacing: 12, content: content).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.veil(0.05), in: Box(12)).overlay(Box(12).strokeBorder(Color.veil(0.08)))
        }.disabled(store.phase == .working)
    }
}
