import SwiftUI
import UniformTypeIdentifiers

/// An artist or album on its way to another artist.
struct Move: Codable, Identifiable {
    var songs: [String]      // full paths
    var name, from: String   // what is moving, and the artist it is under now
    var to: String?          // nil asks for a name
    var song: Bool?          // a single song, which only playlists take
    var id: String { name + from + (to ?? "") }

    init(songs: [String], name: String, from: String) { self.songs = songs; self.name = name; self.from = from }
    init(_ a: Album) { self.init(songs: a.songs, name: a.title.isEmpty ? "Unknown Album" : a.title, from: a.artist) }

    private static let mark = "daptimizer-move:"
    var text: String { Move.mark + ((try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "") }
    init?(text: String) {
        guard text.hasPrefix(Move.mark), let m = try? JSONDecoder().decode(Move.self, from: Data(text.dropFirst(Move.mark.count).utf8)), !m.songs.isEmpty else { return nil }
        self = m
    }
}

struct MoveLabel: View {
    let name: String
    var icon = "music.mic"
    var body: some View { Label(name, systemImage: icon).font(.ui(size: 14, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 6).background(Color.amber.opacity(0.9), in: Pill()).foregroundStyle(Color.onWarm) }
}

struct ChangeArtist: View {
    let store: Store, move: Move
    var body: some View { Button("Change Artist…") { store.move = move }.disabled(store.phase != .idle) }
}

struct TakesArtist: ViewModifier {
    let artist: String, store: Store
    @State private var over = false
    func body(content: Content) -> some View {
        content.background(Box(5).fill(Color.amber.opacity(over ? 0.35 : 0)).padding(-3))
            .dropDestination(for: String.self) { items, _ in
                guard store.phase == .idle, var m = items.first.flatMap(Move.init(text:)), m.from != artist, m.song != true else { return false }
                m.to = artist; store.move = m
                return true
            } isTargeted: { over = $0 }
    }
}

extension View { func takesArtist(_ a: String, _ s: Store) -> some View { modifier(TakesArtist(artist: a, store: s)) } }

/// Says what will change before anything does.
struct MoveSheet: View {
    let store: Store, lists: PlaylistStore, cards: SyncStore, move: Move
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss
    var to: String { (move.to ?? name).trimmingCharacters(in: .whitespaces) }
    var known: [String] { name.isEmpty ? [] : Array(store.artists.filter { $0.localizedStandardContains(name) && $0 != name && $0 != move.from }.prefix(4)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(move.to.map { "Move \(move.name) to \($0)?" } ?? "Change the artist of \(move.name)").font(.ui(size: 17, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            if move.to == nil {
                TextField("Artist", text: $name).textFieldStyle(.roundedBorder)
                ForEach(known, id: \.self) { a in Button(a) { name = a }.buttonStyle(.link) }
            }
            Text("The artist and album artist of \(plural(move.songs.count, "song")) will change from \(move.from)\(to.isEmpty ? "" : " to \(to)"). Guests in the artist tag and song titles are kept. The files stay in their folders, and you can undo this.")
                .foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            if cards.busy != nil { Text("Wait for the sync page to finish first.").foregroundStyle(Color.amber) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Change Artist") { go() }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction)
                    .disabled(to.isEmpty || to == move.from || cards.busy != nil || store.phase != .idle)
            }
        }.font(.ui(size: 15)).padding(24).frame(width: 430)
    }

    func go() {
        let to = to, root = (store.library ?? "") + "/", paths = Set(move.songs)
        let albums = Set(lists.songs.filter { paths.contains(root + $0.path) }.map { [$0.by + "\u{1}" + $0.album, to + "\u{1}" + $0.album] })
        dismiss()
        Task {
            let was = store.filter
            await store.change(move, to: to, picks: Array(albums))
            await lists.load(store.library)
            let add = albums.filter { cards.picks.contains($0[0]) }.map { $0[1] }
            if !cards.everything && !add.isEmpty { cards.picks.formUnion(add) } else { cards.plan = nil; cards.refresh() }
            if case .artist(let a) = was, !store.artists.contains(a) { store.filter = .artist(to) }
        }
    }
}
