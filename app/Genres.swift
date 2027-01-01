import SwiftUI

// Broad genres for a new playlist, each with its own kinds. The engine sorts them (genres.py); the tags in the music files stay as they are.

/// One genre inside a broad one, with every way the files write it.
struct GenreKind: Decodable, Hashable {
    let name: String, songs: Int, tags: [String]
    func on(_ chosen: Set<String>) -> Bool { chosen.isSuperset(of: tags) }
}

struct Genre: Decodable, Hashable, Identifiable {
    let name: String, songs: Int, kinds: [GenreKind]
    var id: String { name }
    var tags: [String] { kinds.flatMap(\.tags) }
    func on(_ chosen: Set<String>) -> Bool { chosen.isSuperset(of: tags) }
}

/// What the button says: the one genre that's chosen, or how many are.
func genreLabel(_ genres: [Genre], _ chosen: Set<String>) -> String {
    if chosen.isEmpty { return "All" }
    let names = genres.flatMap { g in g.on(chosen) ? [g.name] : g.kinds.filter { $0.on(chosen) }.map { $0.name == "General" ? "\(g.name), general" : $0.name } }
    return names.count == 1 ? names[0] : "\(names.count) chosen"
}

/// The genres with this in their name. A broad one that fits keeps all its kinds, any other only the kinds that fit.
func found(_ genres: [Genre], _ text: String) -> [Genre] {
    let t = text.trimmingCharacters(in: .whitespaces)
    if t.isEmpty { return genres }
    return genres.compactMap { g in
        if g.name.localizedStandardContains(t) { return g }
        let k = g.kinds.filter { ($0.tags + [$0.name]).contains { $0.localizedStandardContains(t) } }
        return k.isEmpty ? nil : Genre(name: g.name, songs: g.songs, kinds: k)
    }
}

/// What stays chosen after the songs were read again. A whole broad genre stays whole, and genres that are gone don't count.
func kept(_ chosen: Set<String>, _ old: [Genre], _ new: [Genre]) -> Set<String> {
    let whole = Set(old.filter { $0.on(chosen) }.map(\.name))
    return Set(new.flatMap { g in whole.contains(g.name) ? g.tags : g.tags.filter(chosen.contains) })
}

struct GenreList: View {
    let genres: [Genre]
    @Binding var chosen: Set<String>
    @State private var open = false
    @State private var find = ""
    @State private var unfolded: Set<String> = []

    var body: some View {
        let label = genreLabel(genres, chosen)
        HStack {
            Text("Genres").font(.ui(size: 14))
            Spacer()
            Button { open = true } label: { HStack(spacing: 5) { Text(label).lineLimit(1); Image(systemName: "chevron.down").font(.ui(size: 10, weight: .bold)) }.frame(maxWidth: 150) }
                .controlSize(.small).fixedSize().accessibilityLabel("Genres: \(label)")
                .popover(isPresented: $open, arrowEdge: .trailing) {
                    VStack(spacing: 8) {
                        TextField("Find", text: $find).textFieldStyle(.roundedBorder).onSubmit { open = false }
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) { ForEach(found(genres, find)) { group($0) } }.padding(.horizontal, 2)
                        }.frame(height: 280)
                        HStack {
                            Button("Clear") { chosen = [] }.disabled(chosen.isEmpty)
                            Spacer()
                            Button("OK") { open = false }.keyboardShortcut(.defaultAction)  // what was ticked already counts
                        }
                    }.foregroundStyle(Color.plain).padding(12).frame(width: 290).background(Color.raised)  // the system's own can be dark in a light theme
                }
        }
    }

    @ViewBuilder func group(_ shown: Genre) -> some View {
        let g = genres.first { $0.name == shown.name } ?? shown  // ticking a broad genre takes all of it, even while finding shows a part
        let show = unfolded.contains(g.name) || !find.trimmingCharacters(in: .whitespaces).isEmpty
        HStack(spacing: 4) {
            Button { if !unfolded.insert(g.name).inserted { unfolded.remove(g.name) } } label: {
                Image(systemName: "chevron.right").font(.ui(size: 11)).rotationEffect(.degrees(show ? 90 : 0)).frame(width: 18, height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.quiet).opacity(g.kinds.count > 1 ? 1 : 0).disabled(g.kinds.count < 2)
                .accessibilityLabel("\(show ? "Hide" : "Show") kinds of \(g.name)").accessibilityHidden(g.kinds.count < 2)
            Toggle(sources: g.kinds.map { tick($0.tags) }, isOn: \.self) { row(g.name, g.songs) }.toggleStyle(Tick())
        }.padding(.vertical, 2)
        if show && g.kinds.count > 1 {
            ForEach(shown.kinds, id: \.name) { k in
                Toggle(isOn: tick(k.tags)) { row(k.name, k.songs) }.toggleStyle(Tick()).padding(.vertical, 2).padding(.leading, 42)
                    .accessibilityLabel(k.name == "General" ? "\(g.name), general" : k.name)
            }
        }
    }
    func row(_ name: String, _ n: Int) -> some View {
        HStack { Text(name).lineLimit(1); Spacer(); Text("\(n)").foregroundStyle(.quiet).monospacedDigit() }.frame(maxWidth: .infinity)
    }
    func tick(_ tags: [String]) -> Binding<Bool> {
        Binding(get: { chosen.isSuperset(of: tags) }, set: { on in if on { chosen.formUnion(tags) } else { chosen.subtract(tags) } })
    }
}
