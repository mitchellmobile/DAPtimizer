import SwiftUI

/// Adding songs to a playlist from anywhere in the app: by dragging, right-clicking or ticking several.
extension PlaylistStore {
    /// `paths` are full paths. Saved playlists are written right away when that can't lose anything.
    func add(_ paths: [String], to f: Filter, _ store: Store, at spot: Int? = nil) {
        guard loaded, let root = library.map({ $0 + "/" }) else { return say("Your songs are still being read. Try again in a moment.") }
        open(f)
        let was = drafts[f], now = was ?? Draft()
        let all = Dictionary(songs.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let asked = paths.compactMap { all[$0.hasPrefix(root) ? String($0.dropFirst(root.count)) : $0] }
        var have = Set(now.entries.map(\.song.key)), new: [Entry] = []
        for s in asked where have.insert(s.key).inserted { new.append(Entry(song: s)) }
        var name = "the new playlist", file: String?
        if case .playlist(let x) = f { file = x; name = saved.first { $0.file == x }?.name ?? now.name }
        guard !new.isEmpty else { return say(asked.isEmpty ? "Those songs can't go in a playlist." : "Already in \(name).") }
        // Only what is on disk already may be saved without asking.
        let settled = file.map { x in waiting.contains(x) || saved.first { $0.file == x }?.paths == now.entries.map(\.song.path) } ?? false
        drafts[f, default: Draft()].entries.insert(contentsOf: new, at: min(spot ?? now.entries.count, now.entries.count))
        let skipped = asked.count - new.count
        let text = "Added \(plural(new.count, "song")) to \(name)." + (skipped > 0 ? " \(skipped) already there." : "")
        let ids = Set(new.map(\.id))
        guard let file else { return say(text + " Give it a name and save it when you're done.") { self.drafts[f]?.entries.removeAll { ids.contains($0.id) } } }
        guard settled, now.missing.isEmpty, let format = store.format, format.works, file == "\(format.folder)/\(now.name).\(format.ext ?? "m3u")" else {
            return say(text + " Open it and click Save to keep the change.") { self.drafts[f]?.entries.removeAll { ids.contains($0.id) } }
        }
        say(text) { self.drafts[f]?.entries.removeAll { ids.contains($0.id) }; self.keep(f, file, format) }
        keep(f, file, format)
    }

    /// Saves a playlist quietly. Adding again while it waits goes into the same save.
    private func keep(_ f: Filter, _ file: String, _ format: PlaylistFormat) {
        guard waiting.insert(file).inserted else { return }
        Task {
            while busy != nil { try? await Task.sleep(for: .milliseconds(100)) }
            waiting.remove(file)
            guard let d = drafts[f] else { return }
            let paths = d.entries.map(\.song.path)
            if await write(d, format, replace: true) == file, let i = saved.firstIndex(where: { $0.file == file }) {
                saved[i] = SavedList(name: d.name, file: file, paths: paths, missing: [])
            } else { say("\(d.name) couldn't be saved. " + (error ?? "Open it and click Save.")); error = nil }
        }
    }

    func say(_ text: String, undo: (() -> Void)? = nil) {
        let n = Notice(text: text, undo: undo)
        withAnimation(.easeOut(duration: 0.2)) { notice = n }
        Task {
            try? await Task.sleep(for: .seconds(undo == nil ? 4 : 8))
            if notice?.id == n.id { withAnimation { notice = nil } }
        }
    }
}

struct Notice: Identifiable { let id = UUID(); let text: String; let undo: (() -> Void)? }

struct NoticeView: View {
    let p: PlaylistStore
    var body: some View {
        if let n = p.notice {
            HStack(spacing: 14) {
                Text(n.text).font(.ui(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if let undo = n.undo { Button("Undo") { undo(); withAnimation { p.notice = nil } }.buttonStyle(.plain).font(.ui(size: 15, weight: .semibold)).foregroundStyle(Color.amber) }
            }
            .padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: 520)
            .background(Color.raised, in: Pill()).overlay { Pill().stroke(Color.veil(0.12)) }
            .shadow(color: .shade(0.5), radius: 16, y: 6).padding(.bottom, 84)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }
}

struct AddToPlaylist: View {
    let store: Store, lists: PlaylistStore, songs: [String]
    var body: some View {
        Menu("Add to Playlist") {
            Button("New Playlist") { lists.add(songs, to: .newPlaylist, store); store.filter = .newPlaylist }
            if !lists.saved.isEmpty { Divider() }
            ForEach(lists.saved) { l in Button(l.name) { lists.add(songs, to: .playlist(l.file), store) } }
        }.disabled(!lists.loaded || songs.isEmpty)
    }
}

/// A playlist in the sidebar that songs, albums and artists can be dropped on.
struct TakesSongs: ViewModifier {
    let filter: Filter, store: Store, lists: PlaylistStore
    var page = false   // the open playlist rather than its row in the sidebar
    @State private var over = false
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: page ? .center : .leading).contentShape(Rectangle())
            .background(Box(5).fill(Color.amber.opacity(over ? (page ? 0.12 : 0.35) : 0)).padding(page ? 6 : -3))
            .dropDestination(for: String.self) { items, _ in
                let songs = items.compactMap(Move.init(text:)).flatMap(\.songs)
                guard !songs.isEmpty else { return false }
                lists.add(songs, to: filter, store)
                return true
            } isTargeted: { over = $0 }
    }
}
