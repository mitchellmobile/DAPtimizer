import SwiftUI
import AppKit

/// What an artist's row opens: the name, the covers, and every song by album.
struct ArtistPage: View {
    @Bindable var store: Store
    let lists: PlaylistStore, name: String

    struct Shelf: Identifiable { let album: Album; let songs: [Line]; var id: String { album.id } }
    struct Line: Identifiable { let path, title, by: String; let disc, track, secs: Int; var id: String { path } }

    var albums: [Album] { store.albums.filter { $0.artist == name } }

    /// The songs of each album in order. A search keeps the songs that match, or a whole album when its title does.
    var shelves: [Shelf] {
        let root = (store.library ?? "") + "/", mine = albums, wanted = Set(mine.flatMap(\.songs))
        let known = Dictionary(lists.songs.filter { wanted.contains(root + $0.path) }.map { (root + $0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let q = store.search.trimmingCharacters(in: .whitespaces)
        return mine.compactMap { a in
            var l = a.songs.map { p in
                let s = known[p]
                return Line(path: p, title: s?.title ?? URL(fileURLWithPath: p).deletingPathExtension().lastPathComponent, by: s?.artist ?? name, disc: s?.disc ?? 0, track: s?.track ?? 0, secs: s?.secs ?? 0)
            }
            if !q.isEmpty && !a.title.localizedStandardContains(q) && !name.localizedStandardContains(q) { l = l.filter { $0.title.localizedStandardContains(q) } }
            return l.isEmpty ? nil : Shelf(album: a, songs: l.sorted { ($0.disc, $0.track, $0.path) < ($1.disc, $1.track, $1.path) })
        }
    }

    var body: some View {
        let found = shelves
        ScrollView { page(found) }
            .overlay { if found.isEmpty && !store.search.isEmpty { ContentUnavailableView.search(text: store.search) } }
    }

    func page(_ shelves: [Shelf]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text(name).font(.ui(size: 34, weight: .bold)).lineLimit(2).textSelection(.enabled)
            Text("\(plural(albums.count, "album")), \(plural(albums.reduce(0) { $0 + $1.tracks }, "song"))").font(.ui(size: 16)).foregroundStyle(.quiet).padding(.top, 3)
            ScrollView(.horizontal) { HStack(spacing: 14) { ForEach(albums) { cover($0) } }.padding(4) }.scrollIndicators(.automatic).padding(.top, 14)
            ForEach(shelves) { s in
                HStack(alignment: .firstTextBaseline) {
                    Text(s.album.title.isEmpty ? "Unknown Album" : s.album.title).font(.ui(size: 18)).lineLimit(1)
                    Spacer(minLength: 8)
                    if s.album.needsWork { Label("Needs work", systemImage: "wand.and.stars").font(.ui(size: 14)).foregroundStyle(Color.amber) }
                }.padding(.top, 24).padding(.bottom, 7)
                Divider()
                ForEach(s.songs) { row($0, s) }
            }
        }.padding(24)
    }

    func cover(_ a: Album) -> some View {
        Button { pick(a) } label: {
            Cover(album: a).frame(width: 128, height: 128).overlay { if store.selection.contains(a.id) { Box(13).strokeBorder(warm, lineWidth: 3).padding(-4) } }
        }
        .buttonStyle(.plain).help(a.title).accessibilityLabel(a.title)
        .contextMenu { AddToPlaylist(store: store, lists: lists, songs: a.songs); ChangeArtist(store: store, move: Move(a)); FixAlbum(store: store, album: a) }
        .draggable(Move(a).text) { MoveLabel(name: a.title) }
    }

    func row(_ l: Line, _ s: Shelf) -> some View {
        var m = Move(songs: [l.path], name: l.title, from: l.by); m.song = true
        return Button { pick(s.album) } label: {
            HStack(spacing: 12) {
                Text(l.track == 0 ? "–" : s.album.discs > 1 ? "\(max(1, l.disc))-\(l.track)" : "\(l.track)").foregroundStyle(.quiet).monospacedDigit().frame(width: 34, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.title).lineLimit(1)
                    if l.by != name { Text(l.by).font(.ui(size: 13.5)).foregroundStyle(.quiet).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if l.secs > 0 { Text(String(format: "%d:%02d", l.secs / 60, l.secs % 60)).foregroundStyle(.quiet).monospacedDigit() }
            }.font(.ui(size: 15)).padding(.vertical, 7).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            AddToPlaylist(store: store, lists: lists, songs: [l.path])
            Button("Edit Details…") { store.changing = Editing(songs: [l.path]) }.disabled(store.phase != .idle)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: l.path)]) }
        }
        .draggable(m.text) { MoveLabel(name: l.title, icon: "music.note") }
    }

    /// Shows an album's details on the right. A second click closes them, and Command picks several.
    func pick(_ a: Album) {
        if NSEvent.modifierFlags.contains(.command) { store.selection.formSymmetricDifference([a.id]) } else { store.selection = store.selection == [a.id] ? [] : [a.id] }
    }
}
