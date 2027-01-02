import SwiftUI
import AppKit

/// The left side of the window: the DAP in use, the music folder, and everything that can be opened.
struct Sidebar: View {
    @Bindable var store: Store
    let lists: PlaylistStore, cards: SyncStore
    @AppStorage("hideMaintenance") private var hideMaintenance = false
    @AppStorage("hidePlaylists") private var hidePlaylists = false
    @AppStorage("hideArtists") private var hideArtists = false

    var body: some View {
        VStack(spacing: 0) {
            PlayerCard(store: store, cards: cards)
            ScrollViewReader { reader in
                ScrollView { rows.padding(.horizontal, 10).padding(.bottom, 12) }
                    .focusable().focusEffectDisabled()
                    .onMoveCommand { way in
                        guard way == .up || way == .down, let f = next(way == .down ? 1 : -1) else { return }
                        store.filter = f; reader.scrollTo(f)
                    }
            }
            .spot("sidebar")
            .clipped()  // the rows scroll below the card, never under it
        }
        .background { if Look.retro { slate.ignoresSafeArea() } else { sideColor.ignoresSafeArea() } }
    }

    var rows: some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            SideFold(text: "Library maintenance", count: 0, hidden: $hideMaintenance, holds: store.filter.isHealth || store.filter == .gather || store.filter == .options)
            if !hideMaintenance {
                Group {
                    SideRow("Gather music", "tray.and.arrow.down", .gather, store, nested: true).help("Find music in different places and copy it into one folder")
                    SideRow("Music health", "waveform.path.ecg", .all, store, count: store.albums.count, nested: true).help("Which albums are ready and which need work")
                    SideRow("Optimization settings", "slider.horizontal.3", .options, store, nested: true).help("What optimizing does to covers, artist names, volume and tags")
                }
            }
            if store.library != nil {
                SideFold(text: "Playlists", count: lists.saved.count, hidden: $hidePlaylists, holds: store.filter.isPlaylist)
                if !hidePlaylists { playlists }
            }
            if !store.artists.isEmpty {
                SideFold(text: "Artists", count: store.artists.count, hidden: $hideArtists, holds: store.filter.artist != nil)
                if !hideArtists { ForEach(store.artists, id: \.self) { ArtistRow(store: store, lists: lists, artist: $0) } }
            }
        }
    }

    @ViewBuilder var playlists: some View {
        SideRow("New playlist", "plus.square", .newPlaylist, store, count: lists.drafts[.newPlaylist]?.entries.count ?? 0).modifier(TakesSongs(filter: .newPlaylist, store: store, lists: lists))
        SideRow("Import a list", "square.and.arrow.down", .importList, store)
        ForEach(lists.saved) { l in
            SideRow(l.name, "music.note.list", .playlist(l.file), store, count: l.paths.count).modifier(TakesSongs(filter: .playlist(l.file), store: store, lists: lists)).help(l.file)
                .contextMenu {
                    Button("Sync to Player") { sendToPlayer([l], store, lists, cards) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: (store.library ?? "") + "/" + l.file)]) }
                    Button("Move to Trash") { if store.filter == .playlist(l.file) { store.filter = .newPlaylist }; lists.trash(l) }
                }
        }
    }

    /// The row above or below the open one, for the arrow keys.
    private func next(_ step: Int) -> Filter? {
        var l: [Filter] = store.library == nil ? [] : [.sync, .dapMusic, .dapLists]  // it's in the card above the rows
        if !hideMaintenance { l += [.gather, .all, .options] }
        if store.library != nil && !hidePlaylists { l += [.newPlaylist, .importList] + lists.saved.map { .playlist($0.file) } }
        if !hideArtists { l += store.artists.map { .artist($0) } }
        guard let i = l.firstIndex(of: store.filter.isHealth ? .all : store.filter) else { return l.first }
        return l.indices.contains(i + step) ? l[i + step] : nil
    }
}

/// A row of the sidebar. The open one is filled in and bold.
struct SideRow: View {
    let text: String, icon: String?, filter: Filter, store: Store, count: Int, nested: Bool
    init(_ text: String, _ icon: String?, _ filter: Filter, _ store: Store, count: Int = 0, nested: Bool = false) { self.nested = nested; self.text = text; self.icon = icon; self.filter = filter; self.store = store; self.count = count }
    var body: some View {
        let on = store.filter == filter || filter == .all && store.filter.isHealth
        Button { store.filter = filter } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).frame(width: 24).foregroundStyle(on ? Color.onChosen : .amber) }
                Text(text).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if count > 0 { Text("\(count)").font(.ui(size: 14)).monospacedDigit().foregroundStyle(on ? Color.onChosen : .quiet) }
            }
            .font(.ui(size: 16, weight: on ? .bold : .regular)).foregroundStyle(on ? Color.onChosen : .plain)
            .padding(.leading, nested ? 18 : 8).padding(.trailing, 8).padding(.vertical, 6)
            .background { if on { Box(7).fill(chosenRow) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().id(filter)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// An icon and its words, with the icons lined up.
struct SideLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 8) { configuration.icon.frame(width: 24); configuration.title } }
}

/// The title of a part that can be folded away. It's bold when it hides the open page.
struct SideFold: View {
    let text: String, count: Int
    @Binding var hidden: Bool
    let holds: Bool
    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { hidden.toggle() } } label: {
            HStack(spacing: 6) {
                Text(text).font(.ui(size: 14, weight: hidden && holds ? .bold : .regular))
                Spacer(minLength: 4)
                if hidden && count > 0 { Text("\(count)").font(.ui(size: 14)).monospacedDigit() }
                Image(systemName: "chevron.down").font(.ui(size: 12)).rotationEffect(.degrees(hidden ? -90 : 0))
            }
            .foregroundStyle(hidden && holds ? Color.plain : .quiet).padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().help(hidden ? "Show \(text.lowercased())" : "Hide \(text.lowercased())")
        .accessibilityLabel(text).accessibilityValue(hidden ? "Hidden" : "Shown")
    }
}

struct ArtistRow: View {
    let store: Store, lists: PlaylistStore, artist: String
    var body: some View {
        let m = Move(songs: store.albums(by: artist).flatMap(\.songs), name: artist, from: artist)
        SideRow(artist, nil, .artist(artist), store)
            .takesArtist(artist, store).draggable(m.text) { MoveLabel(name: artist) }
            .contextMenu { AddToPlaylist(store: store, lists: lists, songs: m.songs); ChangeArtist(store: store, move: m) }
    }
}

/// The DAP in use, syncing to it, and the music folder.
struct PlayerCard: View {
    @Bindable var store: Store
    let cards: SyncStore
    @State private var info = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your DAP").font(.ui(size: 14)).foregroundStyle(.quiet)
                Spacer()
                Button { info.toggle() } label: { Image(systemName: "info.circle") }.buttonStyle(.plain).foregroundStyle(.quiet).focusEffectDisabled()
                    .accessibilityLabel("About this DAP's settings")
                    .popover(isPresented: $info, arrowEdge: .trailing) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.player?.name ?? "").font(.ui(size: 17))
                            if let t = store.player?.untested { Text(t).foregroundStyle(.quiet) }
                            Text(store.player?.note ?? "").fixedSize(horizontal: false, vertical: true)
                        }.font(.ui(size: 15)).foregroundStyle(Color.plain).padding(16).frame(width: 270, alignment: .leading).background(Color.raised)
                    }
            }
            DapMenu(store: store).disabled(cards.copying || store.phase == .working).spot("player")
            if store.library != nil {
                VStack(spacing: 1) {
                    SideRow("Sync DAP", "arrow.triangle.2.circlepath", .sync, store).help("Copy your music and playlists to your player")
                    SideRow("DAP music", "music.note", .dapMusic, store, count: cards.log?.here ?? 0, nested: true).help("Which songs are on your player")
                    SideRow("DAP playlists", "music.note.list", .dapLists, store, count: cards.log?.listsHere ?? 0, nested: true).help("Which playlists are on your player")
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Music folder").font(.ui(size: 14)).foregroundStyle(.quiet)
                    Text(store.library == nil ? "None yet" : store.libraryName).font(.ui(size: 15)).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("Change") { store.chooseLibrary() }.accessibilityLabel("Change music folder")
            }.help(store.library ?? "").disabled(store.phase == .working).spot("folder")
        }
        .padding(14)
        .modifier(Panel())
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
    }
}

/// The DAPs that are set up, to switch between them, change the one in use or add another. It opens in place and draws its own words:
/// the Mac's own menu button wrote white on white in the bright themes.
struct DapMenu: View {
    let store: Store
    @State var open = false
    var body: some View {
        let all = Daps.shared
        VStack(alignment: .leading, spacing: 2) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack {
                    Text(all.dap.name).font(.ui(size: 16)).lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.down").font(.ui(size: 12)).rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(Color.veil(0.07), in: Box(8)).overlay { Box(8).strokeBorder(Color.veil(0.22)) }.contentShape(Rectangle())
            }
            .accessibilityLabel("Your DAP, \(all.dap.name)").accessibilityValue(open ? "Open" : "Closed")
            if open {
                if all.list.count > 6 { ScrollView { daps(all) }.frame(height: 270) } else { daps(all) }
                Divider().padding(.vertical, 3)
                line("Add a DAP…", "plus") { store.editing = store.newDap() }
                line("Edit \(all.dap.name)…", "pencil") { store.editing = all.dap }
                if all.dap.player?.firmware != nil { line("Install firmware…", "arrow.down.to.line") { store.flashing = all.dap } }
            }
        }
        .buttonStyle(.plain).focusEffectDisabled()
    }

    private func daps(_ all: Daps) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(all.list) { d in
                let on = d.id == all.current
                line(d.name, on ? "checkmark" : nil, on: on) { all.load(d.id) }.accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(.top, 4)
    }

    private func line(_ text: String, _ icon: String?, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button { open = false; act() } label: {
            HStack(spacing: 8) {
                Group { if let icon { Image(systemName: icon).foregroundStyle(Color.amber) } else { Color.clear } }.frame(width: 18, height: 18)
                Text(text).font(.ui(size: 15, weight: on ? .bold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 6).padding(.vertical, 5).contentShape(Rectangle())
        }
    }
}
