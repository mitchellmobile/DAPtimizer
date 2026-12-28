import SwiftUI

// Changing the details of one song or many: typing them, seeing what would change, then saving.

struct Editing: Identifiable { let id = UUID(); let songs: [String] }

/// What saving the typed details would do to one song: rows of name, old and new.
struct Edited: Identifiable { let path, file: String; let changes: [[String]]; var id: String { path } }

struct EditSheet: View {
    let store: Store, lists: PlaylistStore, cards: SyncStore, e: Editing
    @State private var texts: [String: String] = [:]
    @State private var was: [String: String] = [:]    // the fields shown, with what they started as
    @State private var mixed: Set<String> = []        // fields that differ between the songs
    @State private var rows: [Edited]?                // the preview, once it's there
    @State private var same = 0
    @State private var odd: [String] = []
    @State private var problem: String?
    @State private var working = true
    @State private var stdin: FileHandle?
    @FocusState private var at: String?
    @Environment(\.dismiss) private var dismiss

    static let fields = [("title", "Title"), ("artist", "Artist"), ("album", "Album"), ("albumartist", "Album artist"), ("track", "Track"), ("disc", "Disc"), ("year", "Year"), ("genre", "Genre")]
    private func clean(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    /// The fields the person changed. The rest keep what each song has.
    private var typed: [String: String] { texts.mapValues(clean).filter { $0.value != was[$0.key] } }
    private var blocked: Bool { cards.busy != nil || store.phase != .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(e.songs.count == 1 ? "Edit song details" : "Edit details of \(plural(e.songs.count, "song"))").font(.ui(size: 19, weight: .bold))
            if let rows { preview(rows) } else if was.isEmpty { if working { Text("Reading the tags").foregroundStyle(.quiet) } } else { form }
            if let problem { Text(problem).foregroundStyle(Color.coral).fixedSize(horizontal: false, vertical: true) }
            if cards.busy != nil { Text("Wait for the sync page to finish first.").foregroundStyle(Color.amber) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if let rows {
                    Button("Back") { self.rows = nil }
                    Button("Save to \(plural(rows.count, "Song"))") { save() }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction).disabled(blocked)
                } else if !was.isEmpty {
                    Button("Preview Changes") { Task { await look() } }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction).disabled(typed.isEmpty || working || blocked)
                }
            }
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 560)
        .task { await load() }
        .onDisappear { try? stdin?.close() }
    }

    var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            SwiftUI.Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                ForEach(Self.fields.filter { was[$0.0] != nil }, id: \.0) { key, name in
                    GridRow {
                        Text(name)
                        TextField(name, text: Binding(get: { texts[key] ?? "" }, set: { texts[key] = $0; problem = nil }), prompt: Text(mixed.contains(key) ? "Different in these songs" : "Empty"))
                            .textFieldStyle(.roundedBorder).focused($at, equals: key)
                    }
                }
            }.disabled(working)
            if e.songs.count > 1 { Text("Only what you type is changed. Fields you leave alone keep each song's own details.").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
        }
    }

    func preview(_ rows: [Edited]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(r.file).fontWeight(.medium)
                            ForEach(r.changes, id: \.first) { c in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(c[0]).foregroundStyle(.quiet).frame(width: 100, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 1) {
                                        if !c[1].isEmpty { Text(c[1]).strikethrough().foregroundStyle(.quiet) }
                                        Text(c[2].isEmpty ? "Empty" : c[2]).fontWeight(.medium).foregroundStyle(c[2].isEmpty ? Color.quiet : .primary)
                                    }
                                }.font(.ui(size: 14))
                            }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        if r.id != rows.last?.id { Divider() }
                    }
                }
            }.frame(height: min(360, 60 + CGFloat(rows.count) * 70)).background(Color.veil(0.05), in: Box(10))
            if same > 0 { Text("\(plural(same, "song")) already \(same == 1 ? "has" : "have") these details.").font(.ui(size: 14)).foregroundStyle(.quiet) }
            if let first = odd.first { Text("\(plural(odd.count, "song")) can't be changed: \(first)").font(.ui(size: 14)).foregroundStyle(Color.coral).fixedSize(horizontal: false, vertical: true) }
            Text("Only the tags change. The files keep their names and folders, and you can undo this.").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }

    func load() async {
        guard let library = store.library, was.isEmpty else { return }
        var songs: [SongInfo] = []
        let why = await withRequest(e.songs) { f in
            await launch("playlists.py", library, ["tags", "--list", f], started: { stdin = $0 }) { e, _ in
                if let l = e["songs"], let d = try? JSONSerialization.data(withJSONObject: l) { songs = (try? JSONDecoder().decode([SongInfo].self, from: d)) ?? [] }
            }
        }
        working = false
        guard why == nil, !songs.isEmpty else { problem = why ?? "These songs can't be read."; return }
        var start: [String: String] = [:]
        for (key, name) in Self.fields where key != "title" || songs.count == 1 {
            // "3/12" is track 3 of 12. Only the 3 can be changed.
            let values = Set(songs.map { s in let v = s.value(name); return key == "track" || key == "disc" ? clean(String(v.prefix { $0 != "/" })) : v })
            if values.count > 1 { mixed.insert(key) }
            start[key] = values.count == 1 ? values.first! : ""
        }
        texts = start; was = start
        at = songs.count == 1 ? "title" : "artist"
    }

    func look() async {
        let set = typed
        guard let library = store.library, !set.isEmpty else { return }
        working = true; problem = nil; odd = []; same = 0
        var got: [Edited] = []
        let why = await withRequest(["songs": e.songs, "set": set, "preview": true] as [String: Any]) { f in
            await launch("daptimizer.py", library, ["--app", "edit", "--list", f], started: { stdin = $0 }) { e, _ in
                guard e["type"] as? String == "edits" else { return }
                got = (e["songs"] as? [[String: Any]] ?? []).map { Edited(path: $0["path"] as? String ?? "", file: $0["file"] as? String ?? "", changes: ($0["changes"] as? [[String]] ?? []).filter { $0.count == 3 }) }
                odd = e["problems"] as? [String] ?? []; same = e["same"] as? Int ?? 0
            }
        }
        working = false
        if why != nil || got.isEmpty { problem = why ?? odd.first ?? "These songs already have those details." } else { rows = got }
    }

    func save() {
        guard let library = store.library else { return }
        let set = typed, root = library + "/", paths = Set(e.songs), by = set["albumartist"], album = set["album"]
        // albums ticked for a player stay ticked under their new name
        var picks: [[String]] = []
        if by != nil || album != nil {
            picks = Set(lists.songs.filter { paths.contains(root + $0.path) }.map { [$0.by + "\u{1}" + $0.album, (by ?? $0.by) + "\u{1}" + (album ?? $0.album)] }).filter { $0[0] != $0[1] }
        }
        let request: [String: Any] = ["songs": e.songs, "set": set, "picks": picks]
        dismiss()
        Task {
            await store.request("edit", request, starting: "Changing the details")
            await lists.load(store.library)
            let add = picks.filter { cards.picks.contains($0[0]) }.map { $0[1] }
            if !cards.everything && !add.isEmpty { cards.picks.formUnion(add) } else { cards.plan = nil; cards.refresh() }
            guard let a = store.albums.first(where: { !paths.isDisjoint(with: $0.songs) }) else { return }
            store.selection = [a.id]
            if !store.visible.contains(where: { $0.id == a.id }) { store.search = ""; store.filter = .artist(a.artist) }
        }
    }
}
