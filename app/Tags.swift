import SwiftUI
import AppKit

struct SongInfo: Decodable, Identifiable {
    let path, file, title: String
    let secs, disc, track: Int
    let tags, more: [[String]]
    let notes: [String]
    var id: String { path }
    func value(_ k: String) -> String { tags.first { $0.first == k }?.last ?? "" }
}

/// The songs of the picked album, each with the tags that are in its file right now.
struct SongTags: View {
    let album: Album
    let library: String?
    let store: Store, lists: PlaylistStore
    @State private var songs: [SongInfo] = []
    @State private var error: String?
    @State private var loaded = false
    @State private var open: Set<String> = []
    @State private var more: Set<String> = []
    @State private var stdin: FileHandle?
    @AppStorage("showTags") private var showAll = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("Songs and tags").font(.ui(size: 15, weight: .semibold))
                Spacer()
                if !songs.isEmpty {
                    Button(open.isEmpty ? "Show All" : "Hide All") { showAll = open.isEmpty; open = showAll ? Set(songs.map(\.id)) : [] }.controlSize(.small)
                }
            }
            if !loaded { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
            else if let error { Text(error).font(.ui(size: 14)).foregroundStyle(.quiet) }
            else {
                let odd = songs.filter { !$0.notes.isEmpty }.count
                if odd > 0 { Label("\(plural(odd, "song")) to look at", systemImage: "exclamationmark.triangle.fill").font(.ui(size: 14, weight: .medium)).foregroundStyle(Color.amber) }
                LazyVStack(alignment: .leading, spacing: 2) { ForEach(songs) { song($0) } }
            }
        }
        .task {
            // Clicking quickly through albums only reads the one you stop on.
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { await load() }
        }
        .onDisappear { try? stdin?.close() }
    }

    func load() async {
        guard let library, !album.songs.isEmpty else { loaded = true; return }
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
        do { try JSONEncoder().encode(album.songs).write(to: list) } catch { self.error = error.localizedDescription; loaded = true; return }
        var found: [SongInfo] = []
        let failure = await launch("playlists.py", library, ["tags", "--list", list.path], started: { stdin = $0 }) { e, _ in
            if let l = e["songs"], let d = try? JSONSerialization.data(withJSONObject: l) { found = (try? JSONDecoder().decode([SongInfo].self, from: d)) ?? [] }
        }
        try? FileManager.default.removeItem(at: list)
        songs = found; error = failure
        open = showAll ? Set(found.map(\.id)) : []
        loaded = true
    }

    func one(_ s: SongInfo) -> Move { var m = Move(songs: [s.path], name: s.title, from: s.value("Artist")); m.song = true; return m }

    func song(_ s: SongInfo) -> some View {
        let isOpen = open.contains(s.id)
        return VStack(alignment: .leading, spacing: 6) {
            Button { if isOpen { open.remove(s.id) } else { open.insert(s.id) } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(s.track > 0 ? (s.disc > 1 || album.discs > 1 ? "\(max(1, s.disc))-\(s.track)" : "\(s.track)") : "–").foregroundStyle(.quiet).monospacedDigit().frame(minWidth: 18, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title.isEmpty ? s.file : s.title).fontWeight(.medium).multilineTextAlignment(.leading)
                        if !isOpen { Text(s.value("Artist")).font(.ui(size: 13.5)).foregroundStyle(.quiet).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    if !s.notes.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.amber).font(.ui(size: 11)) }
                    Text(String(format: "%d:%02d", s.secs / 60, s.secs % 60)).foregroundStyle(.quiet).monospacedDigit()
                    Image(systemName: "chevron.right").font(.ui(size: 10, weight: .bold)).foregroundStyle(.faint).rotationEffect(.degrees(isOpen ? 90 : 0))
                }.font(.ui(size: 14)).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("\(s.title.isEmpty ? s.file : s.title), \(isOpen ? "hide" : "show") tags")
            .contextMenu { AddToPlaylist(store: store, lists: lists, songs: [s.path]); Button("Edit Details…") { edit(s) }.disabled(store.phase != .idle) }
            .draggable(one(s).text) { MoveLabel(name: s.title.isEmpty ? s.file : s.title, icon: "music.note") }
            if isOpen {
                ForEach(s.notes, id: \.self) { Text($0).font(.ui(size: 13.5, weight: .medium)).foregroundStyle(Color.amber) }
                SwiftUI.Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 3) {
                    ForEach(s.tags, id: \.first) { line($0) }
                    GridRow { name("File"); Text(s.file).textSelection(.enabled) }
                    if more.contains(s.id) { ForEach(Array(s.more.enumerated()), id: \.offset) { line($0.element) } }
                }.font(.ui(size: 13.5))
                HStack(spacing: 14) {
                    Button("Edit") { edit(s) }.disabled(store.phase != .idle).accessibilityLabel("Edit \(s.title.isEmpty ? s.file : s.title)")
                    if !s.more.isEmpty { Button(more.contains(s.id) ? "Fewer tags" : "\(plural(s.more.count, "more tag"))") { if more.contains(s.id) { more.remove(s.id) } else { more.insert(s.id) } } }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s.path)]) }
                }.buttonStyle(.plain).font(.ui(size: 13.5)).foregroundStyle(Color.amber)
            }
        }
        .padding(8).background(Color.veil(isOpen ? 0.05 : 0), in: Box(8))
    }

    func edit(_ s: SongInfo) { store.changing = Editing(songs: [s.path]) }

    func name(_ t: String) -> some View { Text(t).foregroundStyle(.quiet).frame(maxWidth: 90, alignment: .leading) }

    func line(_ pair: [String]) -> some View {
        GridRow {
            name(pair.first ?? "")
            Text(pair.last?.isEmpty == false ? pair.last! : "Empty").foregroundStyle(pair.last?.isEmpty == false ? Color.primary : .faint).lineLimit(6).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
