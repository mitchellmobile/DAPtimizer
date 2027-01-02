import SwiftUI

/// One of the person's players, with everything the app needs to know to get music ready for it.
struct Dap: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name = "", model = "shanling-q2"
    var firmware = ""
    var names = "main"     // main, guests or leave
    var covers = true
    var coverChoice = 0    // 0 fits the player
    var simple = false
    var cards: [String] = []

    var player: Player? { Player.all.first { $0.id == model } ?? Player.all.first }
    var coverSize: Int { coverChoice > 0 ? coverChoice : player?.cover ?? 320 }
    var tidy: Bool { simple || player?.tidy == true }
    var format: PlaylistFormat? { let l = player?.playlists ?? []; return l.first { $0.id == firmware } ?? l.first }
    /// What a song has to look like on this player. Sync fits each copy to it.
    var fit: [String: Any] { ["covers": covers, "size": coverSize, "feat": ["guests": "on", "leave": "leave"][names] ?? "off", "tidy": tidy] }
}

/// The saved DAPs. One of them is loaded, and all of them together decide what the library needs.
@MainActor @Observable
final class Daps {
    static let shared = Daps()
    private struct Saved: Codable { var list: [Dap]; var current: String; var ignored: [String]; var said: [String]?; var loose: [String: String]? }

    private(set) var list: [Dap] = []
    private(set) var current = ""
    private(set) var ignored: Set<String> = []   // cards and drives that aren't players
    private var said: Set<String> = []           // cards the person has said the owner of
    private var loose: [String: String] = [:]    // unlinked cards that may still have the file, and the DAP it names
    private var answered: Set<String> = []       // said just now, so it beats what's on the card
    /// Whether the cards from before there were profiles still have to be given to one.
    @ObservationIgnored private var fresh = false

    init() {
        let d = UserDefaults.standard
        if let s = d.data(forKey: "daps").flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }), !s.list.isEmpty {
            list = s.list; current = s.current; ignored = Set(s.ignored); said = Set(s.said ?? []); loose = s.loose ?? [:]
            return
        }
        // the player and settings from before there were profiles
        var p = Dap(model: d.string(forKey: "player") ?? "shanling-q2")
        p.name = p.player?.name ?? "My DAP"
        p.names = d.string(forKey: "names") ?? (d.bool(forKey: "featured") ? "guests" : "main")
        p.covers = d.object(forKey: "covers") as? Bool ?? true
        p.coverChoice = d.integer(forKey: "coverChoice")
        p.simple = d.bool(forKey: "simple")
        let had = (d.string(forKey: "firmware") ?? "").split(separator: ",").map(String.init)
        p.firmware = p.player?.playlists.first { had.contains($0.id) }?.id ?? ""
        list = [p]; current = p.id; fresh = true
        save()
    }

    var dap: Dap {
        get { list.first { $0.id == current } ?? list.first ?? Dap() }
        set { if let i = list.firstIndex(where: { $0.id == newValue.id }), list[i] != newValue { list[i] = newValue; save() } }
    }

    private func save() { if let d = try? JSONEncoder().encode(Saved(list: list, current: current, ignored: ignored.sorted(), said: said.sorted(), loose: loose)) { UserDefaults.standard.set(d, forKey: "daps") } }

    func load(_ id: String) { if id != current, list.contains(where: { $0.id == id }) { current = id; save() } }

    /// Saves a new DAP and loads it, or keeps the changes to one there is.
    func keep(_ d: Dap) {
        if let i = list.firstIndex(where: { $0.id == d.id }) {
            for c in list[i].cards where !d.cards.contains(c) { loose[c] = d.id; said.remove(c); answered.remove(c) }
            list[i] = d
        } else { list.append(d); current = d.id }
        save()
    }

    func remove(_ id: String) {
        guard list.count > 1 else { return }
        list.removeAll { $0.id == id }
        if current == id { current = list[0].id }
        save()
    }

    // MARK: Cards

    func owner(_ card: String?) -> Dap? { card.flatMap { c in list.first { $0.cards.contains(c) } } }

    /// A card belongs to one DAP. `sure` is when the person said so, here or in the file on the card.
    func give(_ card: Card, to id: String, sure: Bool = true) {
        for i in list.indices {
            list[i].cards.removeAll { $0 == card.id }
            guard list[i].id == id else { continue }
            list[i].cards.append(card.id)
            if list[i].cards.count == 1, list[i].firmware.isEmpty, let f = card.settings?.firmware, list[i].player?.playlists.contains(where: { $0.id == f }) == true { list[i].firmware = f }
        }
        ignored.remove(card.id); loose[card.id] = nil
        if sure { said.insert(card.id); answered.insert(card.id) }
        save()
    }

    func ignore(_ card: Card) {
        for i in list.indices { list[i].cards.removeAll { $0 == card.id } }
        ignored.insert(card.id); said.remove(card.id); answered.remove(card.id)
        if let t = card.tag { loose[card.id] = t.id }
        save()
    }

    /// The saved DAP a card's file means. On another computer the same DAP has another ID, so its name and model count too.
    private func named(_ t: Card.Tag) -> Dap? {
        list.first { $0.id == t.id } ?? list.first { $0.model == t.model && $0.name.localizedCaseInsensitiveCompare(t.name) == .orderedSame }
    }
    /// What the card's file says, unless it's left over from before the card was unlinked.
    private func says(_ c: Card) -> Card.Tag? { c.tag.flatMap { stale(c, $0) ? nil : $0 } }
    private func stale(_ c: Card, _ t: Card.Tag) -> Bool { loose[c.id].map { $0 == t.id || $0 == named(t)?.id } ?? false }

    /// Whether the person has to say whose card this is: nobody has yet, or the card and the app disagree.
    func unsure(_ c: Card) -> Bool {
        guard c.connected, !ignored.contains(c.id) else { return false }
        guard let o = owner(c.id) else { return true }
        if answered.contains(c.id) || (c.locked && said.contains(c.id)) { return false }
        if let t = says(c) {
            if let d = named(t) { return d.id != o.id }
            if !t.copied { return true }
        }
        return !said.contains(c.id)
    }

    /// Links the cards whose file names a DAP that's saved here.
    func welcome(_ cards: [Card]) {
        for c in cards where c.connected && !ignored.contains(c.id) {
            guard let t = says(c), let d = named(t) else { continue }
            if let o = owner(c.id) { if o.id == d.id, !said.contains(c.id) { said.insert(c.id); save() } }
            else if !t.copied { give(c, to: d.id); answered.remove(c.id) }
        }
    }

    /// Whether the file on a card has to be written, changed or taken off.
    func outdated(_ c: Card) -> Bool {
        if let t = c.tag, stale(c, t) { return owner(c.id) == nil }
        guard said.contains(c.id), !unsure(c), let d = owner(c.id) else { return false }
        guard let t = c.tag else { return true }
        return t.copied || t.name != d.name || t.model != d.model || t.firmware != d.format?.id
    }

    /// The file on the card is right now. A card without an ID of its own also got one.
    func noted(_ old: String, as id: String) {
        answered.remove(old); loose[old] = nil
        if id != old {
            for i in list.indices { list[i].cards = list[i].cards.map { $0 == old ? id : $0 } }
            if said.remove(old) != nil { said.insert(id) }
        }
        save()
    }

    /// Cards that were taken out may have been changed elsewhere, so what was said before no longer beats them.
    func forget(but here: [String]) { answered.formIntersection(here) }

    /// The DAP this card is most likely for, and why.
    func guess(_ c: Card) -> (dap: Dap?, why: String?) {
        let o = owner(c.id), has = o.map { ", but the app has it down as \($0.name)" } ?? ""
        if let t = says(c) {
            let d = named(t)
            if t.copied { return (d ?? o, "The file on this card came from another card, so check that it's right. It says \(t.name).") }
            return (d, "A file on this card says it's for \(t.name)" + (d == nil ? ", which isn't saved in this app." : has + "."))
        }
        if let p = Player.all.first(where: { $0.id == c.looks }) {
            if let o, o.model == p.id { return (o, nil) }
            return (list.first { $0.model == p.id }, "It has a folder that a \(p.name) makes\(has).")
        }
        return (o ?? list.first { d in c.settings?.firmware.map { f in d.player?.playlists.contains { $0.id == f } == true } == true }, nil)
    }

    /// A new DAP for a card, filled in with what the card says about it.
    func fresh(for c: Card) -> Dap {
        var d = Dap(model: c.looks ?? dap.model), name = d.player?.name ?? "My DAP"
        if let t = says(c), named(t) == nil {
            d.id = t.id; name = t.name
            if !t.model.isEmpty { d.model = t.model; d.firmware = t.firmware }
        }
        d.name = free(name)
        return d
    }

    /// Gives the first DAP the card it was used with before there were profiles, so its music shows. The app still asks when that card is connected.
    func settle(_ cards: [Card]) {
        guard list.count == 1, list[0].cards.isEmpty else { fresh = false; return }
        let free = cards.filter { !ignored.contains($0.id) }
        let known = free.filter { c in list[0].player?.playlists.contains { $0.id == c.settings?.firmware } == true }
        if fresh, let c = known.max(by: { ($0.connected ? 1 : 0, $0.seen) < ($1.connected ? 1 : 0, $1.seen) }) { give(c, to: list[0].id, sure: false) }
        fresh = false
    }

    // MARK: What the library needs

    /// Songs in the library suit every DAP: covers as large as the largest any of them needs, and names that each can be made from.
    var options: [String] { Self.options(list) }
    static func size(_ l: [Dap]) -> Int { let c = l.filter(\.covers); return (c.isEmpty ? l : c).map(\.coverSize).max() ?? 320 }
    static func names(_ l: [Dap]) -> String {
        let all = Set(l.map(\.names))
        return all.contains("guests") ? "guests" : all.count == 1 ? all.first! : "leave"
    }
    static func options(_ l: [Dap]) -> [String] {
        let n = names(l)
        return ["--size", String(size(l)), "--feat", n == "main" ? "off" : "on"] + (n == "leave" ? ["--no-artist"] : []) + (l.contains(where: \.covers) ? [] : ["--no-covers"]) + (l.allSatisfy(\.tidy) ? ["--tidy"] : [])
    }
    /// The sizes covers are made in ahead of time.
    var sizes: [Int] { Set(list.filter(\.covers).map(\.coverSize)).sorted() }

    /// A name nothing else has yet.
    func free(_ name: String) -> String {
        var n = name, i = 2
        while list.contains(where: { $0.name.localizedCaseInsensitiveCompare(n) == .orderedSame }) { n = "\(name) \(i)"; i += 1 }
        return n
    }
}

/// How large covers are: the sizes most players need, or any other.
enum CoverSize {
    static let least = 100, most = 3000  // what the engine takes
    static let common = [170, 240, 320, 500, 720, 1000]
    static let wrong = "Type a size from \(least) to \(most.formatted()) pixels."
    static func read(_ t: String) -> Int? { Int(t.trimmingCharacters(in: .whitespaces)).flatMap { (least...most).contains($0) ? $0 : nil } }
    static func isCustom(_ n: Int) -> Bool { n > 0 && !common.contains(n) }
}

struct CoverSizeBox: View {
    @Binding var text: String
    var body: some View {
        TextField("Cover size in pixels", text: $text).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80)
        Text("px, from \(String(CoverSize.least)) to \(String(CoverSize.most))").font(.ui(size: 14)).foregroundStyle(.quiet)
    }
}

// MARK: - Adding and changing one

struct DapSheet: View {
    let store: Store, cards: SyncStore
    @State var d: Dap
    @State private var ask = false
    @State private var flashing: Dap?
    @State private var typed = false
    @State private var size: String?   // what is typed as a custom cover size
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var dismiss
    private var all: Daps { Daps.shared }
    private var new: Bool { !all.list.contains { $0.id == d.id } }
    private var name: String { d.name.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private var taken: Bool { all.list.contains { $0.id != d.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } }
    private var company: String { d.player?.maker ?? "" }
    private var custom: Bool { d.covers && (size != nil || CoverSize.isCustom(d.coverChoice)) }
    private var badSize: Bool { custom && size.map { CoverSize.read($0) == nil } == true }
    private var after: [Dap] { new ? all.list + [d] : all.list.map { $0.id == d.id ? d : $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(new ? "Add a DAP" : "Edit your DAP").font(.ui(size: 19))
                Text("Songs are fitted to each DAP as they're copied to it. Your library stays the same when you load another one.").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            SwiftUI.Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow { Text("Name"); TextField("Such as Gym Q2", text: Binding(get: { d.name }, set: { if $0 != d.name { typed = true }; d.name = $0 })).textFieldStyle(.roundedBorder).focused($naming) }
                GridRow { Text("Company"); Picker("Company", selection: Binding(get: { company }, set: { if $0 != company, let p = Player.by($0).first { model(p.id) } })) {
                    ForEach(Player.makers, id: \.self) { Text($0).tag($0) }
                }.labelsHidden() }
                GridRow { Text("Model"); Picker("Model", selection: Binding(get: { d.player?.id ?? "" }, set: { if $0 != d.model { model($0) } })) {
                    ForEach(Player.by(company)) { Text($0.short).tag($0.id) }
                }.labelsHidden() }
                if let t = d.player?.untested { GridRow { Text(""); Text(t).font(.ui(size: 14)).foregroundStyle(.quiet) } }
                GridRow { Text("Firmware"); Picker("Firmware", selection: Binding(get: { d.format?.id ?? "" }, set: { d.firmware = $0 })) { ForEach(d.player?.playlists ?? []) { Text($0.name).tag($0.id) } }.labelsHidden() }
                if d.player?.firmware != nil {
                    GridRow {
                        Text("")
                        HStack {
                            Text("Choose what's on the player now, or install another one.").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 12)
                            Button("Install Firmware…") { flashing = d }.controlSize(.small)
                        }
                    }
                }
                GridRow { Text("Covers"); Picker("Covers", selection: Binding(get: { !d.covers ? -1 : custom ? -2 : d.coverChoice }, set: { covers($0) })) {
                    Text("Fit the player (\(d.player?.cover ?? 320) px)").tag(0)
                    ForEach(CoverSize.common, id: \.self) { Text("\(String($0)) px").tag($0) }
                    Text("Custom size").tag(-2)
                    Text("Same as in my library").tag(-1)
                }.labelsHidden() }
                if custom {
                    GridRow(alignment: .top) {
                        Text("")
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) { CoverSizeBox(text: Binding(get: { size ?? String(d.coverSize) }, set: { size = $0; if let n = CoverSize.read($0) { d.coverChoice = n } })) }
                            if badSize { Text(CoverSize.wrong).font(.ui(size: 14)).foregroundStyle(Color.coral) }
                        }
                    }
                }
                GridRow { Text("Artist names"); Picker("Artist names", selection: $d.names) { Text("Main artist only").tag("main"); Text("Show featured artists").tag("guests"); Text("Leave as they are").tag("leave") }.labelsHidden() }
                if !d.cards.isEmpty {
                    GridRow(alignment: .top) {
                        Text(d.cards.count == 1 ? "Card" : "Cards")
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(d.cards, id: \.self) { id in
                                HStack { Text(cards.cards.first { $0.id == id }?.name ?? "A card that isn't connected").lineLimit(1); Spacer(); Button("Unlink") { d.cards.removeAll { $0 == id } }.controlSize(.small) }
                            }
                        }
                    }
                }
            }
            if let p = d.player { Text(p.note).font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
            if d.covers, d.coverSize > Daps.size(all.list) {
                Label("Your library's covers are \(Daps.size(all.list)) px now, and this DAP needs larger ones. After you save it, optimize your library once. Your other DAPs keep getting their own size.", systemImage: "wand.and.stars")
                    .font(.ui(size: 14)).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.amber.opacity(0.14), in: Box(10)).fixedSize(horizontal: false, vertical: true)
            } else if Daps.options(after) != all.options {
                Text("This changes what your library needs. The app shows which albums to optimize after you save.").font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            if taken { Text("You already have a DAP with this name.").font(.ui(size: 14)).foregroundStyle(Color.coral) }
            HStack {
                if !new && all.list.count > 1 { Button("Remove…") { ask = true } }
                Spacer()
                Button("Cancel", role: .cancel) { cards.pending = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction).disabled(name.isEmpty || taken || badSize || cards.copying || store.phase == .working)
            }
        }
        .font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 500)
        .onAppear { naming = new }
        .sheet(item: $flashing) { x in if let f = Flasher(x, library: store.library) { FlashSheet(f: f) { d.firmware = $0 } } }
        .alert("Remove \(d.name)?", isPresented: $ask) {
            Button("Remove", role: .destructive) { let id = d.id; dismiss(); all.remove(id); cards.follow() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes its name and settings from the app. The music on it and in your library stays.") }
    }

    /// Takes a choice from the Covers menu: 0 fits the player, -1 leaves covers alone, -2 is a size to type.
    func covers(_ n: Int) {
        if n == -2 { d.covers = true; d.coverChoice = d.coverSize; size = String(d.coverSize) } else { size = nil; d.covers = n >= 0; d.coverChoice = max(0, n) }
    }

    /// Picking a model also names a new DAP after it, until the person types a name.
    func model(_ id: String) {
        d.model = id; d.firmware = ""
        if new && !typed { d.name = all.free(d.player?.name ?? "My DAP") }
    }

    func save() {
        d.name = name
        all.keep(d)
        if let c = cards.pending { cards.pending = nil; cards.claim(c, for: d.id) } else { cards.follow(); Task { await cards.note() } }
        dismiss()
    }
}

// MARK: - A card nobody knows yet

struct WhoseCard: View {
    let store: Store, cards: SyncStore, card: Card
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let all = Daps.shared, (likely, why) = all.guess(card)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Which DAP is \(card.name) for?").font(.ui(size: 19)).fixedSize(horizontal: false, vertical: true)
                Text("The app remembers it, and loads that DAP whenever you connect this card. It also puts a small file on the card, DAPtimizer.txt, that says whose it is. No music is copied yet.").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            if let why {
                Label(why, systemImage: "sdcard").font(.ui(size: 14)).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.amber.opacity(0.14), in: Box(10)).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                ForEach(all.list.filter { $0.id == likely?.id } + all.list.filter { $0.id != likely?.id }) { d in
                    Button { cards.claim(card, for: d.id); dismiss() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "headphones").foregroundStyle(Color.amber)
                            VStack(alignment: .leading, spacing: 1) { Text(d.name).font(.ui(size: 15)); Text(d.player?.name ?? "").font(.ui(size: 14)).foregroundStyle(.quiet) }
                            Spacer()
                            if d.id == likely?.id { Text("Most likely").font(.ui(size: 13.5)).foregroundStyle(Color.amber) }
                            Image(systemName: "chevron.right").foregroundStyle(.quiet)
                        }.padding(12).background(Color.veil(0.06), in: Box(10)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Button("It's Not a DAP") { all.ignore(card); cards.follow(); Task { await cards.note() }; dismiss() }.help("Don't ask about this card or drive again")
                Spacer()
                Button("Not Now", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(why != nil && likely == nil ? "Add \(all.fresh(for: card).name)…" : "Add a New DAP…") { cards.pending = card; dismiss() }
            }
        }.font(.ui(size: 15)).buttonStyle(PlainPlate()).padding(24).frame(width: 470)
    }
}
