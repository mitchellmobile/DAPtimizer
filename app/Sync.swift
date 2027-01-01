import SwiftUI
import AppKit

struct Card: Decodable, Identifiable, Hashable {
    struct Settings: Decodable, Hashable { let firmware, layout: String?; let picks: [String]?; let playlists, remove, verify, update, log, auto, bring: Bool? }
    struct Unfinished: Decodable, Hashable { let left: Int; let only: [String]; let firmware: String? }
    /// What the small file on the card says about whose it is.
    struct Tag: Decodable, Hashable { let id, name, model, firmware: String; let copied: Bool }   // copied: the file came from another card
    var id: String
    let name, path, fs: String
    let free, total: Int64
    let locked, connected: Bool
    let seen: Double
    let settings: Settings?
    let unfinished: Unfinished?   // a sync that was cut short
    var tag: Tag? = nil
    var looks: String? = nil      // the model that left its own folder on the card
}

struct SyncPlan {
    struct Row: Identifiable { let id = UUID(); let name: String; let new, updated: Int; let bytes: Int64 }
    var layout = "", new = 0, updated = 0, same = 0, other = 0, extras = 0, remove = 0, total = 0, over = 0, theirs = 0, kept = 0
    var removed: [String] = [], replaced: [String] = [], playlists: [(name: String, short: Int)] = [], albums: [Row] = [], skipped: [(String, String)] = []
    var cant: [(String, String)] = [], doubt: [(String, String)] = []   // left out because the player can't play them, and copied though it may not
    var bytes: Int64 = 0, short: Int64 = 0, free: Int64 = 0, grow: Int64 = 0, fits = true, approved = false
    var work: Bool { new + updated + extras + remove + playlists.count > 0 }
}

/// What was on a player when it was last connected, against the library and the choices of today.
struct SyncLog {
    var seen = Date.distantPast, songs = 0, new = 0, changed = 0, leaving = 0
    var states: [String: String] = [:], lists: [String] = [], others: [[String]] = []
    var synced: [String: String] = [:]   // playlists on the player: "on", or "changed" if the one in the library is different now
    var why: [String: String] = [:], stuck: Set<String> = []   // why a playlist isn't synced, and those that can't be, not even by themselves
    var here: Int { states.values.reduce(0) { $0 + ($1 == "new" ? 0 : 1) } }   // songs of the library that are on it
    var listsHere: Int { synced.values.reduce(0) { $0 + ($1 == "on" ? 1 : 0) } }
    /// Whether a song of the library is on the player.
    func has(_ path: String) -> Bool { states[path].map { $0 != "new" } ?? false }
    var waiting: Bool { new + changed + leaving + lists.count > 0 }
    var text: String {
        let t = [new > 0 ? plural(new, "new song") : nil, changed > 0 ? "\(plural(changed, "changed song"))" : nil, leaving > 0 ? "\(plural(leaving, "file")) to remove" : nil,
                 lists.count > 0 ? plural(lists.count, "playlist") : nil].compactMap { $0 }
        return t.isEmpty ? "Nothing waiting to sync" : t.formatted(.list(type: .and)) + " waiting to sync"
    }
    /// The same in a few words, for the bar at the bottom.
    var brief: String {
        let n = new + changed + leaving
        let t = [n > 0 ? plural(n, "song") : nil, lists.count > 0 ? plural(lists.count, "playlist") : nil].compactMap { $0 }
        return t.isEmpty ? "Nothing waiting to sync" : t.joined(separator: " and ") + " to sync"
    }
}

struct SyncDone { let new, updated, removed, playlists: Int; let problems: [String]; let stopped: Bool; let after: String; var held = 0 }

/// Music on a player that isn't in the library.
struct Found {
    struct Album: Identifiable { let by, name: String; let paths, titles: [String]; let bytes: Int64; var id: String { by + "\u{1}" + name } }
    let albums: [Album], have, unreadable: Int, free: Int64
}

/// What's on a card that the person may want to format.
struct Wipe { let id, name, path, fs, mark: String; let total, used: Int64; let songs, files, only, unread: Int }
struct Brought { let new: Int; let problems: [String]; let stopped: Bool }

@MainActor @Observable
final class SyncStore {
    var cards: [Card] = []
    var cardID: String? { didSet { if cardID != oldValue { recall() } } }
    var everything = true { didSet { edited() } }
    var picks: Set<String> = [] { didSet { edited() } }
    var layout = "" { didSet { if layout != oldValue { edited() } } }   // "" lets the app decide
    var playlists = true { didSet { edited() } }
    var remove = false { didSet { edited() } }
    var verify = true { didSet { if !settling { save() } } }
    var keepLog = true { didSet { if !settling { save(force: true) } } }
    var firmware = "" { didSet { if firmware != oldValue { edited() } } }
    var auto = false { didSet { if !settling { save(force: true) } } }    // sync when the player is connected
    var bring = false { didSet { if !settling { save(force: true); if !bring { found = nil } } } }   // offer music from the player for the library
    var found: Found?
    var wanted: Set<String> = []
    var brought: Brought?
    var started = false   // an automatic sync has begun, so show it
    var log: SyncLog? { didSet { dropped = [] } }
    var dropped: Set<String> = []   // albums unticked just now, until the log says how they stand
    var arrived: Card?   // a player that was just connected and has something waiting
    var arrivedText = ""
    var update = true { didSet { edited() } }
    var plan: SyncPlan? { didSet { if plan == nil { only = [] } } }
    var ticked: Set<String> = []   // the files of playlists ticked in DAP playlists, to sync together
    var only: [SavedList] = []   // syncing these playlists and their songs instead of everything chosen
    var done: SyncDone?
    var busy: String?
    var copying = false
    var erasing = false
    var wipe: Wipe?      // waiting for the person to agree
    var wiped: String?   // the card that was just formatted
    var stopping = false
    var progress: Double?
    var error: String?
    var onFinish: (() -> Void)?
    @ObservationIgnored private var settling = false
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored var library: String?
    @ObservationIgnored private var stdin: FileHandle?

    var asking: Card?    // a card that no DAP has yet
    var pending: Card?   // the card for the DAP that's being added
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var here: Set<String> = []
    @ObservationIgnored private var followed: Dap?
    @ObservationIgnored private var noting = false
    /// The DAP the card belongs to.
    var dap: Dap { Daps.shared.owner(cardID) ?? Daps.shared.dap }
    /// The cards the loaded DAP can use: its own, and connected ones that are nobody's.
    var usable: [Card] { cards.filter { c in Daps.shared.owner(c.id).map { $0.id == Daps.shared.current } ?? c.connected } }

    /// Shows the card and firmware of the loaded DAP, after it was loaded or changed.
    func follow() {
        let d = Daps.shared.dap
        guard d != followed else { return }
        followed = d
        if !d.cards.contains(cardID ?? "") { cardID = best(d) }   // starts over with the choices for that card
        settling = true; firmware = d.format?.id ?? ""; settling = false
        plan = nil
        refresh(keep: true)
    }
    private func best(_ d: Dap) -> String? { let l = cards.filter { d.cards.contains($0.id) }; return (l.first(where: \.connected) ?? l.max { $0.seen < $1.seen })?.id }

    /// Loads the DAP a card belongs to, with that card.
    func open(_ c: Card) {
        if let d = Daps.shared.owner(c.id) { Daps.shared.load(d.id) }
        cardID = c.id
        follow()
    }

    /// The person said whose card this is.
    func claim(_ c: Card, for id: String) {
        Daps.shared.give(c, to: id)
        open(c)
        Task { await note() }
    }

    /// Brings the small file on the connected cards up to date, so each says whose it is. Only for cards the person has said that about.
    func note() async {
        if noting { return }  // the one that's going sees later changes too
        noting = true
        defer { noting = false }
        var tried: Set<String> = []
        while let library, let c = cards.first(where: { $0.connected && !$0.locked && !tried.contains($0.id) && Daps.shared.outdated($0) }) {
            while busy != nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard cards.contains(c), Daps.shared.outdated(c) else { continue }
            tried.insert(c.id)
            var ask: [String: Any] = ["card": c.path, "id": c.id]
            if let d = Daps.shared.owner(c.id) { ask.merge(["dap": d.id, "name": d.name, "model": d.model, "firmware": d.format?.id ?? ""]) { $1 } } else { ask["remove"] = true }
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
            guard let data = try? JSONSerialization.data(withJSONObject: ask), (try? data.write(to: u)) != nil else { return }
            var id: String?, tag: Card.Tag?
            busy = "Noting whose card it is"
            // if it can't be written, the app still has its own notes
            _ = await launch("sync.py", library, ["tag", "--list", u.path], started: { _ in }) { e, _ in
                guard e["type"] as? String == "tagged" else { return }
                id = e["id"] as? String
                if let t = e["tag"] as? [String: Any], let d = try? JSONSerialization.data(withJSONObject: t) { tag = try? JSONDecoder().decode(Card.Tag.self, from: d) }
            }
            busy = nil
            try? FileManager.default.removeItem(at: u)
            guard let id, let i = cards.firstIndex(where: { $0.id == c.id }) else { continue }
            let mine = cardID == c.id
            cards[i].tag = tag
            Daps.shared.noted(c.id, as: id)
            if id != c.id { tried.insert(id); cards[i].id = id; if mine { cardID = id } }   // a card without an ID of its own just got one
        }
    }

    var card: Card? { cards.first { $0.id == cardID } }

    var choices: [String: Any] {
        ["firmware": firmware, "layout": layout, "picks": everything ? NSNull() : Array(picks) as Any, "playlists": playlists, "remove": remove, "verify": verify, "update": update, "log": keepLog, "auto": auto, "bring": bring,
         "fit": dap.fit]
    }

    /// Puts back what was chosen for this card last time.
    private func recall() {
        let s = card?.settings
        settling = true
        everything = s?.picks == nil; picks = Set(s?.picks ?? []); layout = s?.layout ?? ""
        playlists = s?.playlists ?? true; remove = s?.remove ?? false; verify = s?.verify ?? true; update = s?.update ?? true; keepLog = s?.log ?? true; auto = s?.auto ?? false; bring = s?.bring ?? false
        firmware = dap.format?.id ?? ""
        settling = false
        plan = nil; log = nil; found = nil
        refresh()
    }

    private func edited() {
        guard !settling else { return }
        plan = nil
        save()
    }

    /// Keeps the choices for a player it knows, connected or not, then updates the log.
    private func save(force: Bool = false) { refresh(keep: true, force: force) }

    func refresh(keep: Bool = false, force: Bool = false) {
        saving?.cancel()
        guard let library, let card, card.seen > 0 || card.settings != nil || force, !copying else { return }
        let id = card.id, chosen = choices
        saving = Task {
            try? await Task.sleep(for: .milliseconds(keep ? 400 : 0))
            if Task.isCancelled || self.copying { return }
            if keep { _ = await self.ask("choose", library, ["id": id, "settings": chosen]) }
            let l = await self.readLog(library, id, chosen)
            if !Task.isCancelled && self.cardID == id { self.log = l }
        }
    }

    private func ask(_ what: String, _ library: String, _ r: [String: Any]) async -> [String: Any]? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
        guard let d = try? JSONSerialization.data(withJSONObject: r), (try? d.write(to: u)) != nil else { return nil }
        var got: [String: Any]?, pipe: FileHandle?
        let failure = await launch("sync.py", library, [what, "--list", u.path], started: { pipe = $0 }) { e, _ in if e["type"] as? String != "progress" { got = e } }
        try? pipe?.close()
        try? FileManager.default.removeItem(at: u)
        return failure == nil ? got : nil
    }

    private func readLog(_ library: String, _ id: String, _ chosen: [String: Any]?) async -> SyncLog? {
        guard let e = await ask("log", library, chosen.map { ["id": id, "settings": $0] } ?? ["id": id, "fit": (Daps.shared.owner(id) ?? dap).fit]), let seen = (e["seen"] as? NSNumber)?.doubleValue, seen > 0 else { return nil }
        let i = { (k: String) in e[k] as? Int ?? 0 }
        return SyncLog(seen: Date(timeIntervalSince1970: seen), songs: i("songs"), new: i("new"), changed: i("changed"), leaving: i("leaving"),
                       states: e["states"] as? [String: String] ?? [:], lists: e["lists"] as? [String] ?? [], others: e["others"] as? [[String]] ?? [], synced: e["synced"] as? [String: String] ?? [:],
                       why: e["why"] as? [String: String] ?? [:], stuck: Set(e["stuck"] as? [String] ?? []))
    }

    func forget() {
        guard let library, let card else { return }
        saving?.cancel()
        Task { _ = await ask("choose", library, ["id": card.id, "forget": true]); cardID = nil; log = nil; await findCards(library) }
    }

    private var watching = false

    /// Looks for cards, and says so once when a player it knows is connected with something waiting.
    func watch(_ library: String?, quiet: Bool = false) async {
        if watching { return }  // the one that's waiting sees this card too
        watching = true
        while busy != nil { try? await Task.sleep(for: .milliseconds(200)) }
        watching = false
        await findCards(library)
        while busy != nil { try? await Task.sleep(for: .milliseconds(200)) }  // something else started meanwhile, and the card still has to be noticed
        guard let library else { return }
        let daps = Daps.shared
        daps.forget(but: cards.filter(\.connected).map(\.id))
        if Tour.shared.at == nil { await note() }
        let here = cards.filter(\.connected)
        announced.formIntersection(here.map(\.id))
        asked.formIntersection(here.map(\.id))
        guard Tour.shared.at == nil else { return }  // nothing starts while the guide is open
        let new = here.filter { !self.here.contains($0.id) && daps.owner($0.id) != nil && !daps.unsure($0) }
        self.here = Set(here.map(\.id))
        if plan == nil, !copying, !new.contains(where: { daps.dap.cards.contains($0.id) }), let c = new.first { open(c) }
        if asking == nil, pending == nil, let c = here.first(where: { daps.unsure($0) && !asked.contains($0.id) }) {
            asked.insert(c.id); asking = c
            NSApp?.requestUserAttention(.informationalRequest)
            return   // the rest follows after the answer
        }
        for c in here where daps.owner(c.id) != nil && !daps.unsure(c) && (c.seen > 0 || c.settings?.auto == true || c.unfinished != nil) && !announced.contains(c.id) {
            announced.insert(c.id)
            if c.settings?.auto == true, !c.locked, !quiet, !copying, let f = daps.owner(c.id)?.format?.id {
                open(c); started = true
                await sync(library, f, itself: true)
                continue
            }
            if let u = c.unfinished {
                done = nil; arrivedText = "The last sync stopped with \(plural(u.left, "file")) left"; arrived = c
                NSApp?.requestUserAttention(.informationalRequest)
                continue
            }
            if let l = await readLog(library, c.id, nil), l.waiting, !copying { arrivedText = l.text; arrived = c; NSApp?.requestUserAttention(.informationalRequest) }
        }
    }

    func findCards(_ library: String?) async {
        self.library = library
        guard let library, busy == nil else { return }
        busy = "Looking for players"
        var found: [Card] = []
        let failure = await launch("sync.py", library, ["cards"], started: { self.stdin = $0 }) { e, _ in
            if let l = e["cards"], let d = try? JSONSerialization.data(withJSONObject: l) { found = (try? JSONDecoder().decode([Card].self, from: d)) ?? [] }
        }
        busy = nil; stdin = nil
        if let failure { error = failure; return }
        let was = card
        cards = found
        Daps.shared.settle(found)
        Daps.shared.welcome(found)
        if let id = cardID, let d = Daps.shared.owner(id), d.id != Daps.shared.current { cardID = nil }
        if card == nil || (card?.connected == false && was?.connected != false) { plan = nil }
        if card == nil || card?.connected == false { let b = best(Daps.shared.dap); if b != cardID { cardID = b } else { refresh() } } else { refresh() }
    }

    private func request(_ library: String?, _ firmware: String, itself: Bool = false) -> URL? {
        guard let card else { return nil }
        let r = choices.merging(["card": card.path, "firmware": firmware, "by_itself": itself, "agreed": itself ? 0 : plan?.remove ?? 0, "agreed_replace": itself ? 0 : plan?.theirs ?? 0, "only": itself ? [] : only.map(\.file)]) { $1 }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
        do { try JSONSerialization.data(withJSONObject: r).write(to: u); return u } catch { self.error = error.localizedDescription; return nil }
    }

    private func run(_ what: String, _ start: String, _ library: String, _ file: URL, _ handle: @escaping ([String: Any]) -> Void) async {
        busy = start; progress = nil; stopping = false
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying music to a card")
        let failure = await launch("sync.py", library, [what, "--list", file.path], started: { self.stdin = $0 }) { e, _ in
            if e["type"] as? String == "progress" {
                self.busy = e["text"] as? String ?? start
                let n = e["n"] as? Double ?? 0, total = e["total"] as? Double ?? 0
                self.progress = total > 0 ? n / total : nil
            } else { handle(e) }
        }
        ProcessInfo.processInfo.endActivity(awake)
        try? FileManager.default.removeItem(at: file)
        busy = nil; progress = nil; stdin = nil
        if let failure, !(stopping && failure == "Stopped.") { error = failure }
    }

    /// Busy with more than a look for players, which takes a moment and starts by itself.
    var working: Bool { busy != nil && busy != "Looking for players" }
    /// So a click during such a look waits for it, and isn't lost.
    private func looked() async { while busy == "Looking for players" { try? await Task.sleep(for: .milliseconds(50)) } }

    func check(_ library: String?, _ firmware: String, only: [SavedList] = []) async {
        await looked()
        guard busy == nil else { return }
        plan = nil; self.only = only
        guard let library, let file = request(library, firmware) else { return }
        var got: SyncPlan?
        await run("plan", "Reading your songs", library, file) { e in
            guard e["type"] as? String == "plan" else { return }
            let i = { (k: String) in e[k] as? Int ?? 0 }, b = { (k: String) in (e[k] as? NSNumber)?.int64Value ?? 0 }
            var p = SyncPlan(layout: e["layout"] as? String ?? "", new: i("new"), updated: i("updated"), same: i("same"), other: i("other"), extras: i("extras"), remove: i("remove"), total: i("total"), over: i("over"))
            p.theirs = i("theirs"); p.kept = i("kept"); p.replaced = e["replaced"] as? [String] ?? []
            p.removed = e["removed"] as? [String] ?? []
            p.playlists = (e["playlists"] as? [[Any]] ?? []).compactMap { x in (x.first as? String).map { ($0, x.last as? Int ?? 0) } }
            p.albums = (e["albums"] as? [[Any]] ?? []).filter { $0.count == 4 }.map { SyncPlan.Row(name: $0[0] as? String ?? "", new: $0[1] as? Int ?? 0, updated: $0[2] as? Int ?? 0, bytes: ($0[3] as? NSNumber)?.int64Value ?? 0) }
            let why = { (k: String) in (e[k] as? [[String]] ?? []).filter { $0.count == 2 }.map { ($0[0], $0[1]) } }
            p.skipped = why("skipped"); p.cant = why("cant"); p.doubt = why("doubt")
            p.bytes = b("bytes"); p.short = b("short"); p.free = b("free"); p.grow = b("grow"); p.fits = e["fits"] as? Bool ?? false; p.approved = e["approved"] as? Bool ?? false
            got = p
        }
        if let got { found = nil; if only.isEmpty { settling = true; layout = got.layout; settling = false }; plan = got; await findCards(library) }
    }

    /// `itself` is a sync nobody pressed a button for. It only adds songs and updates the app's own copies.
    func sync(_ library: String?, _ firmware: String, itself: Bool = false) async {
        await looked()
        guard let library, busy == nil, plan != nil || itself, let file = request(library, firmware, itself: itself) else { return }
        copying = true
        let id = cardID, sent = itself ? [] : only.map(\.file)
        var result: SyncDone?
        await run("sync", "Getting started", library, file) { e in
            guard e["type"] as? String == "synced" else { return }
            let i = { (k: String) in e[k] as? Int ?? 0 }
            result = SyncDone(new: i("new"), updated: i("updated"), removed: i("removed"), playlists: i("playlists"), problems: e["problems"] as? [String] ?? [], stopped: e["stopped"] as? Bool ?? false, after: e["after"] as? String ?? "", held: i("held"))
        }
        copying = false
        if let onFinish { onFinish(); return }
        plan = nil
        if result?.stopped == false { ticked.subtract(sent) }
        await findCards(library)
        if result?.stopped != false, let id { announced.remove(id) }  // so connecting it again is noticed
        if itself, let r = result, r.new + r.updated + r.playlists == 0, r.problems.isEmpty { return }  // nothing to say
        done = result
    }

    /// Finishes a sync that was cut short. If that would now replace or remove anything new, the preview is shown instead.
    func resume(_ library: String?, _ lists: PlaylistStore) async {
        await looked()
        guard busy == nil, let u = card?.unfinished else { return }
        if !u.only.isEmpty && !lists.loaded { await lists.load(library) }
        let f = u.firmware ?? firmware
        await check(library, f, only: lists.saved.filter { u.only.contains($0.file) })
        if let p = plan, p.approved, p.fits { await sync(library, f) }
    }

    private func list(_ r: [String: Any]) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
        do { try JSONSerialization.data(withJSONObject: r).write(to: u); return u } catch { self.error = error.localizedDescription; return nil }
    }

    /// Looks for music on the player that isn't in the library. Only reads the card.
    func look(_ library: String?) async {
        await looked()
        guard let library, let card, busy == nil, let file = list(["card": card.path, "log": keepLog]) else { return }
        var got: Found?
        await run("find", "Looking for new music", library, file) { e in
            guard e["type"] as? String == "found" else { return }
            let albums = (e["albums"] as? [[String: Any]] ?? []).map { a in
                let songs = a["songs"] as? [[Any]] ?? []
                return Found.Album(by: a["by"] as? String ?? "", name: a["album"] as? String ?? "", paths: songs.compactMap { $0.first as? String }, titles: songs.compactMap { $0.count > 1 ? $0[1] as? String : nil }, bytes: (a["bytes"] as? NSNumber)?.int64Value ?? 0)
            }
            got = Found(albums: albums, have: e["have"] as? Int ?? 0, unreadable: e["unreadable"] as? Int ?? 0, free: (e["free"] as? NSNumber)?.int64Value ?? 0)
        }
        if let got { plan = nil; wanted = []; found = got }
    }

    /// Copies the ticked albums from the player to the library.
    func bringIn(_ library: String?) async {
        await looked()
        guard let library, let card, let found, busy == nil, let file = list(["card": card.path, "songs": found.albums.filter { wanted.contains($0.id) }.flatMap(\.paths)]) else { return }
        copying = true
        var result: Brought?
        await run("bring", "Getting started", library, file) { e in
            guard e["type"] as? String == "brought" else { return }
            result = Brought(new: e["new"] as? Int ?? 0, problems: e["problems"] as? [String] ?? [], stopped: e["stopped"] as? Bool ?? false)
        }
        copying = false
        if let onFinish { onFinish(); return }
        if result != nil { self.found = nil }
        brought = result
    }

    /// Looks at what formatting the card would erase, and then asks. Only reads the card.
    func askToErase(_ library: String?) async {
        await looked()
        guard let library, let card, card.connected, busy == nil, let file = list(["card": card.path, "id": card.id]) else { return }
        var got: Wipe?
        await run("contents", "Looking at the card", library, file) { e in
            guard e["type"] as? String == "contents", let id = e["id"] as? String, let mark = e["mark"] as? String else { return }
            let i = { (k: String) in e[k] as? Int ?? 0 }
            got = Wipe(id: id, name: e["name"] as? String ?? "", path: card.path, fs: e["fs"] as? String ?? "", mark: mark, total: (e["total"] as? NSNumber)?.int64Value ?? 0, used: (e["used"] as? NSNumber)?.int64Value ?? 0, songs: i("songs"), files: i("files"), only: i("only"), unread: i("unread"))
        }
        if let got { wipe = got }
    }

    /// Formats the card after the person agreed. It keeps its DAP and settings.
    func erase(_ library: String?, _ w: Wipe) async {
        await looked()
        guard let library, busy == nil, let file = list(["card": w.path, "id": w.id, "mark": w.mark]) else { return }
        saving?.cancel()
        copying = true; erasing = true
        var name: String?
        await run("erase", "Formatting \(w.name)", library, file) { e in
            guard e["type"] as? String == "erased", let id = e["id"] as? String else { return }
            name = e["name"] as? String ?? w.name
            Daps.shared.noted(w.id, as: id)   // it has a new ID now, and is still this DAP's
            self.announced.insert(id); self.here.insert(id)   // so an automatic sync waits for the next connection
        }
        copying = false; erasing = false
        if let onFinish { onFinish(); return }
        plan = nil; found = nil; log = nil
        await findCards(library)
        await note()
        wiped = name
    }

    func stop() { stopping = true; try? stdin?.write(contentsOf: Data("stop\n".utf8)) }

    func eject() {
        let id = cardID
        Task {
            await looked()
            guard let card, card.id == id, card.connected, busy == nil else { return }
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: card.path)); plan = nil; await findCards(library) }
            catch { self.error = "The card couldn't be ejected. Something may still be using it. \(error.localizedDescription)" }
        }
    }
}

/// Opens the Sync page with what copying these playlists would do. Nothing is copied before the person clicks Sync there.
@MainActor func sendToPlayer(_ l: [SavedList], _ store: Store, _ lists: PlaylistStore, _ s: SyncStore) {
    guard !s.working, store.phase != .working else { return lists.say("Wait until the app has finished what it's doing.") }
    if s.card?.connected != true { s.cardID = s.cards.first { $0.connected && store.dap.cards.contains($0.id) }?.id ?? s.cardID }
    guard s.card?.connected == true else {
        // Each firmware reads its own folder, so never guess when the DAP that's loaded isn't the one plugged in.
        if let d = s.cards.lazy.filter(\.connected).compactMap({ store.daps.owner($0.id) }).first { return lists.say("\(d.name) is connected, but \(store.dap.name) is loaded. Load \(d.name) at the top left, then try again.") }
        return lists.say("Connect \(store.dap.name) first, then try again.")
    }
    guard let format = store.format, format.works else { return lists.say("This firmware can't read playlists, so there's no folder to put them in.") }
    let f = format.id
    store.filter = .sync
    Task { await s.check(store.library, f, only: l) }
}

func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

/// Three pages about the DAP: Sync DAP with the settings and the preview, DAP music, and DAP playlists. They share the bar below.
struct SyncPage: View {
    @Bindable var store: Store
    @Bindable var lists: PlaylistStore
    @Bindable var s: SyncStore
    @State private var ask = false

    var firmwares: [PlaylistFormat] { store.player?.playlists ?? [] }
    var firmware: PlaylistFormat? { store.format }
    var ready: Bool { s.card?.connected == true && !s.working && store.phase != .working && (s.everything || !s.picks.isEmpty) }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch store.filter {
                case .dapMusic: music
                case .dapLists: playlists
                default: main
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            bar
        }
        .task(id: "\(store.library ?? "") \(store.phase == .working)") {
            guard store.phase != .working else { return }
            s.library = store.library; s.follow()
            await lists.load(store.library); s.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if s.plan == nil && s.busy == nil { s.refresh() } }
        .onChange(of: store.settings) { s.plan = nil }
        .alert("Change files already on the card?", isPresented: $ask) {
            Button("Sync", role: .destructive) { start() }
            Button("Cancel", role: .cancel) {}
        } message: { Text([(s.plan?.theirs ?? 0) > 0 ? "\(plural(s.plan!.theirs, "file")) that DAPtimizer didn't put there, or that changed since, will be replaced with your library's version." : nil,
                           (s.plan?.remove ?? 0) > 0 ? "\(plural(s.plan!.remove, "file")) copied there earlier will be removed." : nil,
                           "This can't be undone on the card. Your library isn't changed."].compactMap { $0 }.joined(separator: " ")) }
        .alert(s.done?.stopped == true ? "Stopped" : "Sync finished", isPresented: Binding(get: { s.done != nil }, set: { if !$0 { s.done = nil } })) {
            if s.card?.connected == true { Button("Eject Card") { s.done = nil; s.eject() } }
            Button("OK", role: .cancel) {}
        } message: { Text(summary) }
        .alert(s.brought?.stopped == true ? "Stopped" : "Music brought in", isPresented: Binding(get: { s.brought != nil }, set: { if !$0 { s.brought = nil } })) {
            if s.brought?.new ?? 0 > 0 { Button("Show What Needs Work") { store.filter = .needs } }
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(plural(s.brought?.new ?? 0, "song")) added to \(store.libraryName)." + ((s.brought?.new ?? 0) > 0 ? " Optimize the new albums before you sync them." : "")
                 + ((s.brought?.problems.isEmpty ?? true) ? "" : "\n\n" + s.brought!.problems.prefix(6).joined(separator: "\n")))
        }
        .alert("Erase \(s.wipe?.name ?? "the card")?", isPresented: Binding(get: { s.wipe != nil }, set: { if !$0 { s.wipe = nil } }), presenting: s.wipe) { w in
            Button("Erase Card", role: .destructive) { Task { await s.erase(store.library, w) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(warning($0)) }
        .alert("\(s.wiped ?? "The card") is formatted", isPresented: Binding(get: { s.wiped != nil }, set: { if !$0 { s.wiped = nil } })) { Button("OK") {} } message: { Text("It's empty now, and still belongs to \(s.dap.name). To copy your music, click Check the Card.") }
        .alert("Something went wrong", isPresented: Binding(get: { s.error != nil }, set: { if !$0 { s.error = nil } })) { Button("OK") {} } message: { Text(s.error ?? "") }
    }

    func start() { if let f = firmware { Task { await s.sync(store.library, f.id) } } }

    func warning(_ w: Wipe) -> String {
        var t = w.songs + w.files == 0 ? "The app found no songs or other files. Formatting also erases anything hidden, such as app data. \(size(w.used)) is in use." : "Everything on it is erased: \([w.songs > 0 ? plural(w.songs, "song") : nil, w.files > 0 ? plural(w.files, w.songs > 0 ? "other file" : "file") : nil].compactMap { $0 }.joined(separator: " and ")), \(size(w.used)) in all."
        if w.only > 0 { t += "\n\n\(plural(w.only, "song")) \(w.only == 1 ? "isn't" : "aren't") in your library, so you'd lose \(w.only == 1 ? "it" : "them"). To keep \(w.only == 1 ? "it" : "them"), cancel, and then use Bring music in from this player." }
        if w.unread > 0 { t += "\n\n\(plural(w.unread, "song")) couldn't be read, so the app can't tell if you have \(w.unread == 1 ? "it" : "them")." }
        return t + "\n\nThe \(size(w.total)) card stays \(w.fs == "exfat" ? "exFAT" : "FAT32"). Your library isn't changed. This can't be undone."
    }

    var summary: String {
        guard let d = s.done else { return "" }
        var t = "\(plural(d.new, "new song")), \(plural(d.updated, "updated song")) and \(plural(d.playlists, "playlist")) copied."
        if d.removed > 0 { t += " \(plural(d.removed, "song")) removed." }
        if d.held > 0 { t += " \(plural(d.held, "song")) already on the player \(d.held == 1 ? "differs" : "differ") from your library and \(d.held == 1 ? "was" : "were") left alone. Check the card to update \(d.held == 1 ? "it" : "them")." }
        if !d.problems.isEmpty { t += "\n\n" + d.problems.prefix(6).joined(separator: "\n") + (d.problems.count > 6 ? "\nand \(d.problems.count - 6) more" : "") }
        return t + (d.stopped ? (d.problems.contains { $0.contains("pick up where") } ? "" : "\n\nSync again to finish.") : "\n\nEject the card before you unplug it. " + d.after)
    }

    // MARK: Sync DAP

    @ViewBuilder var main: some View {
        if s.erasing { ContentUnavailableView("Formatting the card", systemImage: "sdcard", description: Text("Keep it connected until this is done.")) }
        else if s.copying, s.plan == nil, s.found == nil {
            ContentUnavailableView("Syncing \(store.dap.name)", systemImage: "arrow.triangle.2.circlepath", description: Text("Adding new songs and updating the ones the app copied. Keep the player connected."))
        }
        else if let f = s.found { bringing(f) }
        else if let p = s.plan { preview(p) }
        else {
            ScrollViewReader { reader in
                ScrollView { settings.padding(20) }
                    .onChange(of: Tour.shared.at, initial: true) { _, n in if let n, Tour.shared.steps[n].spot == "switches" { reader.scrollTo("switches", anchor: .bottom) } }
            }.spot("options")
        }
    }

    /// Everything that can be set for syncing, in four cards. They're beside each other where there's room.
    var settings: some View {
        ViewThatFits(in: .horizontal) {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 12) { what; place }.fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) { how; player }.fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 12) { what; place; how; player }.fixedSize(horizontal: false, vertical: true)  // each as tall as its words
        }.disabled(s.busy != nil && s.busy != "Looking for players")
    }

    private var what: some View {
        card("What to sync") {
            row("Music", s.everything ? "Everything in your library" : s.picks.isEmpty ? "Nothing new ticked yet" : "Only what you tick in DAP music") {
                Picker("Music", selection: Binding(get: { s.everything }, set: { v in
                    if !v && s.picks.isEmpty { s.picks = Set(lists.songs.map { $0.by + "\u{1}" + $0.album }) }  // start with all of them ticked
                    s.everything = v
                })) { Text("Everything").tag(true); Text("Choose").tag(false) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if !s.everything { Button("Open DAP Music") { store.filter = .dapMusic }.controlSize(.small) }
            flip("Copy my playlists", firmware?.works == true ? "With all of their songs" : "This firmware can't read playlists", $s.playlists).disabled(firmware?.works != true)
        }
    }

    private var place: some View {
        card("Card and firmware") {
            if s.usable.isEmpty {
                row("Card", "Connect \(store.dap.name) or its memory card. It has to be formatted as exFAT or FAT32.") {
                    Button("Look Again") { Task { await s.watch(store.library) } }.controlSize(.small).disabled(s.busy != nil)
                }
            } else {
                row("Card", s.card.map { "\(size($0.free)) free of \(size($0.total))\($0.connected ? "" : " when last connected")" } ?? "Choose the one to sync to") {
                    Picker("Card", selection: Binding(get: { s.cardID }, set: { id in   // picking a card that's nobody's makes it this DAP's
                        guard let c = s.usable.first(where: { $0.id == id }) else { return }
                        if store.daps.owner(c.id) == nil { s.claim(c, for: store.dap.id) } else { s.open(c) }
                    })) {
                        if s.card == nil { Text("Choose a card").tag(String?.none) }
                        ForEach(s.usable) { Text($0.name + ($0.connected ? store.daps.owner($0.id) == nil ? " (new)" : "" : s.usable.count > 1 ? " (not connected)" : "")).tag(Optional($0.id)) }  // the line beside it says so too
                    }.labelsHidden().frame(maxWidth: 170, alignment: .trailing)
                }
                row("Format", s.card?.locked == true ? "The card is read-only" : "Erases everything on the card") {
                    Button("Format Card…") { Task { await s.askToErase(store.library) } }.controlSize(.small).disabled(s.card?.connected != true || s.card?.locked == true || s.working || store.phase == .working)
                }
            }
            row("Firmware", "Decides where playlists go") {
                Picker("Firmware", selection: Binding(get: { firmware?.id ?? "" }, set: { id in store.dap.firmware = id; s.follow() })) { ForEach(firmwares) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize()
            }
            row("Folders", s.layout == "clean" ? "Music, Artist, Album, 01 Title" : s.layout == "same" ? "The folders you have in \(store.libraryName)" : "Matches the card if it already has your music") {
                Picker("Folders", selection: $s.layout) { Text("Automatic").tag(""); Text("Artist, Album").tag("clean"); Text("Same as library").tag("same") }.labelsHidden().fixedSize()
            }
        }
    }

    private var how: some View {
        card("How it copies") {
            flip("Update songs already on the card", "Off leaves songs you copied yourself as they are", $s.update)
            flip("Check each copy", "Slower, but finds failing cards", $s.verify).help("Reads every song back from the card.")
            flip("Remove what I no longer sync", "Only files DAPtimizer copied to this card", $s.remove)
        }
    }

    /// What a person can turn on or off for each player.
    private var player: some View {
        card("For this player") {
            Group {
                flip("Track what's synced", "Remembers which songs are on this player", $s.keepLog).help("Turn it off for a friend's player.")
                flip("Sync automatically", "Starts when you connect this player", $s.auto).help("It adds songs and updates its own copies, and never replaces or removes anything else.")
                flip("Bring music in from this player", "Finds songs that aren't in your library", $s.bring).help("You can then copy and optimize them. The player isn't changed.")
            }.disabled(s.card == nil)
            if s.card != nil && (s.bring || s.card?.seen ?? 0 > 0) {
                HStack {
                    if s.bring { Button("Find New Music") { Task { await s.look(store.library) } }.disabled(s.card?.connected != true || s.working || store.phase == .working) }
                    if s.card?.seen ?? 0 > 0 { Button("Forget This Player") { s.forget() }.help("Deletes the log and choices kept on this Mac. Nothing on the player changes.") }
                }.controlSize(.small)
            }
        }.spot("switches").id("switches")
    }

    private func card(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) { Text(title).font(.ui(size: 17)); content() }
            .padding(16).frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.veil(0.05), in: Box(12)).overlay(Box(12).strokeBorder(Color.veil(0.1)))
    }
    private func words(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.ui(size: 15))
            Text(note).font(.ui(size: 14)).foregroundStyle(.quiet)
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func row(_ title: String, _ note: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) { words(title, note); Spacer(minLength: 0); control() }
    }
    private func flip(_ title: String, _ note: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { words(title, note).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(Flip()).controlSize(.small)
    }

    func bringing(_ f: Found) -> some View {
        List {
            Section {
                if f.albums.isEmpty { line("checkmark.circle.fill", .mint2, "Nothing new here", "Every song this app can read on \(s.card?.name ?? "the player") is already in your library") }
                else {
                    Toggle(isOn: Binding(get: { s.wanted.count == f.albums.count }, set: { s.wanted = $0 ? Set(f.albums.map(\.id)) : [] })) { Text("All \(plural(f.albums.count, "album"))") }.toggleStyle(Tick())
                }
                if f.have > 0 { line("checkmark.circle", .quiet, "\(plural(f.have, "song")) you already have", "Matched by title, artist and length") }
                if f.unreadable > 0 { line("minus.circle", .quiet, "\(plural(f.unreadable, "file")) couldn't be read", "Left out") }
            }.listRowSeparator(.hidden)
            ForEach(f.albums) { a in
                DisclosureGroup {
                    ForEach(Array(a.titles.enumerated()), id: \.offset) { Text($0.element).foregroundStyle(.quiet) }
                } label: {
                    Toggle(isOn: Binding(get: { s.wanted.contains(a.id) }, set: { if $0 { s.wanted.insert(a.id) } else { s.wanted.remove(a.id) } })) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) { Text(a.name.isEmpty ? "Unknown Album" : a.name); Text(a.by).font(.ui(size: 13.5)).foregroundStyle(.quiet) }.lineLimit(1)
                            Spacer(); Text("\(plural(a.paths.count, "song")), \(size(a.bytes))").foregroundStyle(.quiet).monospacedDigit()
                        }
                    }.toggleStyle(Tick())
                }
            }
        }.scrollContentBackground(.hidden).font(.ui(size: 14))
    }

    func bringIn() {
        Task {
            await s.bringIn(store.library)
            if s.brought?.new ?? 0 > 0 { await store.scan(); await lists.load(store.library); s.refresh() }
        }
    }

    // MARK: DAP music

    @State private var show = "all"

    @ViewBuilder var music: some View {
        if lists.songs.isEmpty { ContentUnavailableView("No music yet", systemImage: "music.note", description: Text("Choose your music folder on the Music location page first.")) }
        else {
            let all = shelves
            VStack(spacing: 0) {
                if let l = s.log { heading(l) } else { untracked("what's on it") }
                Divider()
                if !s.everything { tickBar(all); Divider() }
                chooseList(all)
            }
        }
    }

    func heading(_ l: SyncLog) -> some View {
        let all = lists.songs.count, on = lists.songs.reduce(0) { $0 + (l.has($1.path) ? 1 : 0) }
        return VStack(alignment: .leading, spacing: 12) {
            DapTiles(show: $show, tiles: [
                .init(id: "all", name: "All music", n: all, color: .plain, help: "Everything in your library"),
                .init(id: "on", name: "On your DAP", n: on, color: .mint2, help: "Songs already on your player"),
                .init(id: "off", name: "Not on your DAP", n: all - on, color: .quiet, help: "Songs that are only in your library"),
                .init(id: "waiting", name: "Waiting to sync", n: l.new + l.changed + l.leaving, color: .amber, help: "What the next sync would add, update or remove")])
            Text("\(on.formatted()) of your \(plural(all, "song")) \(on == 1 ? "is" : "are") on \(store.dap.name). As of \(l.seen.formatted(date: .abbreviated, time: .shortened)).").font(.ui(size: 14)).foregroundStyle(.quiet)
        }.padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Said instead of the tiles while there's nothing to go by.
    func untracked(_ what: String) -> some View {
        Text(s.card == nil ? "Connect \(store.dap.name) to see \(what)." : !s.keepLog ? "Turn on Track what's synced in Sync DAP to see \(what)." : "Check the card in Sync DAP once to see \(what).")
            .font(.ui(size: 14)).foregroundStyle(.quiet).padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
    }

    @State private var unfolded: Set<String> = []  // artists whose albums are shown
    @State private var unfoldedOthers = false
    struct Shelf: Identifiable { let by: String; let albums: [(name: String, songs: [Song])]; var id: String { by } }

    /// The artists and albums that have a song the tile and the search ask for, each with all of its songs.
    var shelves: [Shelf] {
        let q = store.search.trimmingCharacters(in: .whitespaces), states = s.log?.states
        func fits(_ x: Song) -> Bool {
            if let states, show != "all" {
                let v = states[x.path]
                if show == "on" ? (v == nil || v == "new") : show == "off" ? !(v == nil || v == "new") : (v == nil || v == "on") { return false }
            }
            return q.isEmpty || x.by.localizedStandardContains(q) || x.album.localizedStandardContains(q)
        }
        return lists.shelves.compactMap { x in
            let albums = x.albums.filter { $0.songs.contains(where: fits) }
            return albums.isEmpty ? nil : Shelf(by: x.by, albums: albums)
        }
    }

    /// How an artist or album stands: its songs in words, and whether they're on the player.
    func standing(_ songs: [Song]) -> (note: String, mark: Mark?) {
        let t = plural(songs.count, "song")
        guard let states = s.log?.states else { return (t, nil) }
        var n: [String: Int] = [:]
        for x in songs { n[states[x.path] ?? "new", default: 0] += 1 }
        let off = n["new"] ?? 0
        let more = [off > 0 && off < songs.count ? "\(off) not on your DAP" : nil, n["changed"].map { "\($0) changed" }, n["leaving"].map { "\($0) to remove" }].compactMap { $0 }
        return (([t] + more).joined(separator: ", "), off == 0 ? .on : off == songs.count ? .off("Not on your DAP") : .part("Partly on your DAP"))
    }

    enum Mark {
        case on, stuck, part(String), off(String)
        var text: String { switch self { case .on: "On your DAP"; case .stuck: "Can't sync"; case .part(let t), .off(let t): t } }
        var icon: String { switch self { case .on: "checkmark.circle"; case .stuck: "exclamationmark.triangle"; case .part: "arrow.triangle.2.circlepath"; case .off: "minus.circle" } }
        var color: Color { switch self { case .on: .mint2; case .stuck: .coral; case .part: .amber; case .off: .quiet } }
    }

    /// Two lines on the left, and how it stands on the right.
    func entry(_ name: String, _ note: String, _ mark: Mark?, lines: Int = 1) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) { Text(name).font(.ui(size: 15)); Text(note).font(.ui(size: 13.5)).foregroundStyle(.quiet).lineLimit(lines) }.lineLimit(1)
            Spacer(minLength: 0)
            if let mark { HStack(spacing: 7) { Image(systemName: mark.icon); Text(mark.text) }.font(.ui(size: 14)).foregroundStyle(mark.color).fixedSize().frame(width: 160, alignment: .leading) }
        }.padding(.vertical, 3).contentShape(Rectangle())
    }

    /// Which albums show a tick: the chosen ones, and those already on the player with all their songs. That second kind isn't saved as a choice.
    /// `fixed` ones can't be unticked, because that wouldn't take them off the player.
    struct Ticks { var keys: Set<String> = [], on: Set<String> = [], fixed: Set<String> = []; var free: Set<String> { on.subtracting(fixed) } }
    func ticks(_ shelves: [(by: String, albums: [(name: String, songs: [Song])])]) -> Ticks {
        let states = s.log?.states
        var t = Ticks()
        for x in shelves { for a in x.albums {
            let key = x.by + "\u{1}" + a.name, chosen = s.picks.contains(key)
            let there = states != nil && !s.dropped.contains(key) && a.songs.allSatisfy { states?[$0.path] == "on" }
            t.keys.insert(key)
            if chosen || there { t.on.insert(key) }
            if there && !(chosen && s.remove) { t.fixed.insert(key) }
        } }
        return t
    }
    func untick(_ t: Ticks) { s.dropped.formUnion(t.free); s.picks.subtract(t.free) }

    /// The box and the row beside it. Both can be clicked, and the row can still be dragged when the box is fixed.
    @ViewBuilder func pick(_ t: Ticks, _ name: String, @ViewBuilder _ label: () -> some View) -> some View {
        if s.everything { label() } else {
            let all = t.on.count == t.keys.count, fixed = all && t.free.isEmpty
            let flip: () -> Void = { if fixed { return }; if all { untick(t) } else { s.picks.formUnion(t.keys) } }
            HStack(spacing: 7) {
                Toggle(isOn: Binding(get: { all }, set: { _ in flip() })) { EmptyView() }.labelsHidden().toggleStyle(Tick()).allowsHitTesting(!fixed).accessibilityLabel(name)
                label().onTapGesture(perform: flip)
            }.help(fixed ? "Already on your DAP" : "")
        }
    }

    /// Everything of theirs in the library, also songs the list is hiding right now.
    func move(_ shown: [Song], _ name: String, _ by: String) -> Move {
        let albums = Set(shown.map(\.album)), all = lists.shelf(by: by)?.albums ?? []
        return Move(songs: all.filter { albums.contains($0.name) }.flatMap(\.songs).map { (store.library ?? "") + "/" + $0.path }, name: name, from: by)
    }

    /// Every ticked song, also those the list is hiding, and what isn't on the player yet. Covers aren't counted.
    var total: (songs: Int, bytes: Int64, copy: Int64) {
        let states = s.log?.states, on = ticks(lists.shelves.map { ($0.by, $0.albums) }).on
        return lists.songs.reduce(into: (0, 0, 0)) { t, x in
            let b = x.bytes ?? 0, v = states?[x.path]
            guard on.contains(x.by + "\u{1}" + x.album) else { if v == "new" { t.copy += b }; return }  // a playlist's songs go along
            t.songs += 1; t.bytes += b
            if v == nil || v == "new" { t.copy += b }
        }
    }

    /// Ticks or unticks every album the list is showing. Albums hidden by the search or the filter keep their ticks.
    func tickBar(_ all: [Shelf]) -> some View {
        let mine = ticks(all.map { ($0.by, $0.albums) }), keys = mine.keys, on = mine.on.count
        let part = !store.search.trimmingCharacters(in: .whitespaces).isEmpty || (s.log != nil && show != "all")
        let t = total
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.songs == 0 ? "Nothing ticked" : "\(plural(t.songs, "song")), \(size(t.bytes))").font(.ui(size: 14)) + Text("  \(on) of \(plural(keys.count, "album")) ticked" + (part ? " in this list" : "")).font(.ui(size: 14)).foregroundStyle(.quiet)
                if let c = s.card {
                    let tight = t.copy > c.free
                    Text((s.log == nil || t.songs == 0 ? "" : t.copy == 0 ? "All of it is on your DAP. " : "About \(size(t.copy)) to copy. ") + "\(size(c.free)) free" + (tight ? ", so it may not fit" : "")).font(.ui(size: 13.5)).foregroundStyle(tight ? Color.coral : .quiet)
                }
            }.monospacedDigit().lineLimit(1)
            Spacer()
            Button("Check All") { s.picks.formUnion(keys) }.disabled(on == keys.count)
            Button("Uncheck All") { untick(mine) }.disabled(mine.free.isEmpty)
        }.controlSize(.small).disabled(s.busy != nil).padding(.horizontal, 20).padding(.vertical, 9)
    }

    /// One row of the list. Only the rows on screen are made, so a library with thousands of artists opens as fast as a small one.
    enum Row: Identifiable {
        case artist(Shelf), album(String, String, [Song]), others(Int), other(Int, [String])
        var id: String { switch self { case .artist(let x): "a" + x.by; case .album(let by, let name, _): "b" + by + "\u{1}" + name; case .others: "others"; case .other(let i, _): "o\(i)" } }
    }
    func rows(_ all: [Shelf]) -> [Row] {
        var l: [Row] = []
        for x in all {
            l.append(.artist(x))
            if unfolded.contains(x.by) { l += x.albums.map { .album(x.by, $0.name, $0.songs) } }
        }
        let others = s.log?.others ?? []
        if show != "waiting" && show != "off" && !others.isEmpty && store.search.isEmpty {
            l.append(.others(others.count))
            if unfoldedOthers { l += others.enumerated().map { .other($0.offset, $0.element) } }
        }
        return l
    }

    func fold(_ open: Bool, _ what: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: "chevron.right").font(.ui(size: 11)).rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.quiet).frame(width: 20, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(what).accessibilityValue(open ? "Open" : "Closed")
    }

    @ViewBuilder func chooseRow(_ row: Row) -> some View {
        switch row {
        case .artist(let shelf):
            let t = ticks([(shelf.by, shelf.albums)]), keys = t.keys, on = t.on.count
            let songs = shelf.albums.flatMap(\.songs), how = standing(songs), m = move(songs, shelf.by, shelf.by)
            HStack(spacing: 4) {
                fold(unfolded.contains(shelf.by), "Albums by \(shelf.by)") { if unfolded.remove(shelf.by) == nil { unfolded.insert(shelf.by) } }
                pick(t, shelf.by) {
                    entry(shelf.by, how.note + (!s.everything && on > 0 && on < keys.count ? ", \(on) of \(plural(keys.count, "album")) ticked" : ""), how.mark)
                        .takesArtist(shelf.by, store).draggable(m.text) { MoveLabel(name: m.name) }.contextMenu { ChangeArtist(store: store, move: m) }
                }
            }
        case .album(let by, let title, let songs):
            let how = standing(songs), name = title.isEmpty ? "Unknown Album" : title, m = move(songs, name, by)
            pick(ticks([(by, [(title, songs)])]), name) {
                entry(name, how.note, how.mark).draggable(m.text) { MoveLabel(name: m.name) }.contextMenu { ChangeArtist(store: store, move: m) }
            }.padding(.leading, 44)
        case .others(let n):
            HStack(spacing: 4) {
                fold(unfoldedOthers, "Songs on your DAP, not in your library") { unfoldedOthers.toggle() }
                Text("\(plural(n, "song")) on your DAP, not in your library")
                Spacer(minLength: 0)
            }
        case .other(_, let x):
            VStack(alignment: .leading) { Text(x.first ?? ""); Text(x.dropFirst().filter { !$0.isEmpty }.joined(separator: ", ")).font(.ui(size: 13.5)).foregroundStyle(.quiet) }.padding(.leading, 44)
        }
    }

    func chooseList(_ all: [Shelf]) -> some View {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows(all)) { row in
                VStack(alignment: .leading, spacing: 0) { chooseRow(row).padding(.vertical, 4); Divider().opacity(0.6) }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if show == "waiting", let l = s.log {
                let gone = l.leaving - l.states.values.reduce(0) { $0 + ($1 == "leaving" ? 1 : 0) }
                if gone > 0 && store.search.isEmpty { Text("\(plural(gone, "file")) to remove, no longer in your library").foregroundStyle(.quiet) }
            }
            if all.isEmpty && s.log != nil && !lists.songs.isEmpty {
                if !store.search.isEmpty { Text("Nothing here matches your search").foregroundStyle(.quiet) }
                else if show == "on" { Text("None of your library is on your DAP yet").foregroundStyle(.quiet) }
                else if show == "off" { Text("Your whole library is on your DAP").foregroundStyle(.quiet) }
                else if show == "waiting", let l = s.log, l.new + l.changed + l.leaving == 0 { Text("Nothing waiting to sync").foregroundStyle(.quiet) }
            }
          }.padding(.horizontal, 18).padding(.vertical, 8)
        }.font(.ui(size: 14))
    }

    // MARK: DAP playlists

    @State private var showLists = "all"

    /// The saved playlists. Of two with one name, only the one for this firmware is synced, so only that one is listed.
    var mine: [SavedList] {
        let own = Dictionary(grouping: lists.saved, by: \.name).compactMapValues { l in l.first { ($0.file as NSString).deletingLastPathComponent == firmware?.folder } ?? l.first }
        return lists.saved.filter { own[$0.name] == $0 }
    }
    func state(_ l: SavedList) -> String { s.log?.synced[l.name] ?? "off" }
    /// Those a sync would bring up to date. One that was left out, such as for a playlist of the card's own, doesn't keep asking.
    var due: [SavedList] { mine.filter { l in state(l) != "on" && s.log?.stuck.contains(l.name) != true && (!s.playlists || s.log?.lists.contains(l.name) != false) } }

    @ViewBuilder var playlists: some View {
        let all = mine, q = store.search.trimmingCharacters(in: .whitespaces)
        if all.isEmpty { ContentUnavailableView("No playlists yet", systemImage: "music.note.list", description: Text("Make one with New playlist in the sidebar.")) }
        else if firmware?.works != true { ContentUnavailableView("This firmware can't read playlists", systemImage: "music.note.list", description: Text("You can choose another one in Sync DAP.")) }
        else {
            let shown = all.filter { (s.log == nil || showLists == "all" || state($0) == showLists) && (q.isEmpty || $0.name.localizedStandardContains(q)) }
            VStack(spacing: 0) {
                if let l = s.log { listsHeading(l, all) } else { untracked("which playlists are on it") }
                Divider()
                listTicks(shown); Divider()
                List {
                    ForEach(shown) { l in
                        let state = state(l), stuck = s.log?.stuck.contains(l.name) == true, can = state != "on" && !stuck
                        HStack(spacing: 12) {
                            Toggle(isOn: Binding(get: { state == "on" || !stuck && s.ticked.contains(l.file) }, set: { if $0 { s.ticked.insert(l.file) } else { s.ticked.remove(l.file) } })) { EmptyView() }
                                .labelsHidden().toggleStyle(Tick()).disabled(stuck && state != "on" || s.working).accessibilityLabel(l.name)
                                .allowsHitTesting(state != "on").help(state == "on" ? "Already on your DAP" : "Sync it together with the other ticked ones")   // a synced one shows as ticked, and there's nothing left to choose
                            Image(systemName: "music.note.list").foregroundStyle(Color.amber).frame(width: 22)
                            entry(l.name, plural(l.paths.count, "song") + (l.missing.isEmpty ? "" : ", \(l.missing.count) not in your library") + (s.log?.why[l.name].map { ". \($0)." } ?? ""), s.log == nil ? nil : stuck ? .stuck : state == "on" ? .on : state == "changed" ? .part("Changed since sync") : .off("Not synced yet"), lines: 2)
                            Button("Sync") { sendToPlayer([l], store, lists, s) }.disabled(s.working).accessibilityLabel("Sync \(l.name)").opacity(can ? 1 : 0).accessibilityHidden(!can).allowsHitTesting(can)
                        }
                    }
                    if shown.isEmpty { Text(!q.isEmpty ? "Nothing here matches your search" : showLists == "on" ? "None of your playlists are up to date on your DAP" : showLists == "changed" ? "Nothing changed since the last sync" : "All your playlists have been synced").foregroundStyle(.quiet) }
                }.scrollContentBackground(.hidden).font(.ui(size: 14))
            }
        }
    }

    /// Whether a playlist can be ticked: it isn't on the player as it is now, and it can go there.
    func open(_ l: SavedList) -> Bool { state(l) != "on" && s.log?.stuck.contains(l.name) != true }
    /// The ticked playlists that the next sync takes.
    var picked: [SavedList] { mine.filter { s.ticked.contains($0.file) && open($0) } }

    /// Ticks or unticks every playlist the list is showing, and says how much the ticked ones take. A song in two of them counts once.
    func listTicks(_ shown: [SavedList]) -> some View {
        let keys = Set(shown.filter(open).map(\.file)), on = keys.intersection(s.ticked).count
        let l = picked, inside = Set(l.flatMap(\.paths)), states = s.log?.states
        let t = inside.isEmpty ? (songs: 0, bytes: Int64(0), copy: Int64(0)) : lists.songs.reduce(into: (songs: 0, bytes: Int64(0), copy: Int64(0))) { t, x in
            guard inside.contains(x.path) else { return }
            let b = x.bytes ?? 0, v = states?[x.path]
            t.songs += 1; t.bytes += b
            if v == nil || v == "new" { t.copy += b }
        }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(l.isEmpty ? keys.isEmpty ? "Nothing here is waiting to sync" : "Tick the playlists to sync together" : "\(plural(l.count, "playlist")) ticked, \(plural(t.songs, "song")), \(size(t.bytes))").font(.ui(size: 14))
                if let c = s.card {
                    let tight = !l.isEmpty && t.copy > c.free
                    Text((s.log == nil || l.isEmpty ? "" : t.copy == 0 ? "All their songs are on your DAP. " : "About \(size(t.copy)) to copy. ") + "\(size(c.free)) free" + (tight ? ", so it may not fit" : "")).font(.ui(size: 13.5)).foregroundStyle(tight ? Color.coral : .quiet)
                }
            }.monospacedDigit().lineLimit(1)
            Spacer()
            Button("Check All") { s.ticked.formUnion(keys) }.disabled(on == keys.count)
            Button("Uncheck All") { s.ticked.subtract(keys) }.disabled(on == 0)
        }.controlSize(.small).disabled(s.working).padding(.horizontal, 20).padding(.vertical, 9)
    }

    func listsHeading(_ l: SyncLog, _ all: [SavedList]) -> some View {
        let n = Dictionary(grouping: all, by: state).mapValues(\.count), on = n["on"] ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            DapTiles(show: $showLists, tiles: [
                .init(id: "all", name: "All playlists", n: all.count, color: .plain, help: "Every playlist you've saved", icon: "music.note.list"),
                .init(id: "on", name: "On your DAP", n: on, color: .mint2, help: "The same on your player as here"),
                .init(id: "changed", name: "Changed since sync", n: n["changed"] ?? 0, color: .amber, help: "Your player has an older version", icon: "arrow.triangle.2.circlepath"),
                .init(id: "off", name: "Not synced yet", n: n["off"] ?? 0, color: .quiet, help: "Playlists that aren't on your player")])
            Text("\(on) of your \(plural(all.count, "playlist")) \(on == 1 ? "is" : "are") up to date on \(store.dap.name). Last checked \(l.seen.formatted(date: .abbreviated, time: .shortened)).").font(.ui(size: 14)).foregroundStyle(.quiet)
        }.padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Preview

    func reasons(_ l: [(String, String)]) -> some View {
        ForEach(Array(l.enumerated()), id: \.offset) { x in VStack(alignment: .leading) { Text(x.element.0).font(.ui(size: 14)); Text(x.element.1).font(.ui(size: 13.5)).foregroundStyle(.quiet) } }
    }

    func preview(_ p: SyncPlan) -> some View {
        List {
            Section {
                if let l = s.only.first { line("music.note.list", .amber, s.only.count == 1 ? "Only \(l.name) and its songs" : "Only \(s.only.count) playlists and their songs", "Your other choices for this player stay as they are") }
                if !p.fits { line("exclamationmark.triangle.fill", .coral, "Not enough room", "The card needs \(size(p.short)) more. " + (s.only.count == 1 ? "Free some space on it, or make the playlist shorter."
                    : s.only.count > 1 ? "Free some space on it, or click Sync beside one playlist to copy just that one."
                    : p.playlists.isEmpty ? "Choose fewer albums." : "Choose fewer albums, or turn off Copy my playlists and sync only the playlists you want in DAP playlists.")) }
                if p.over > 0 { line("exclamationmark.triangle.fill", .amber, "More songs than this firmware lists", "It lists up to \(p.over.formatted()) songs, and the card would have \(p.total.formatted()).") }
                if !p.cant.isEmpty {
                    DisclosureGroup { reasons(p.cant) } label: { line("exclamationmark.triangle.fill", .coral, "\(plural(p.cant.count, "song")) \(store.dap.name) can't play", "Left out of this sync. Open to see which.") }
                }
                if !p.doubt.isEmpty {
                    DisclosureGroup { reasons(p.doubt) } label: { line("exclamationmark.triangle.fill", .amber, "\(plural(p.doubt.count, "song")) may not play on \(store.dap.name)", "Past the quality its maker lists. They're still copied. Open to see which.") }
                }
                if !store.needs.isEmpty { line("wand.and.stars", .amber, "\(plural(store.needs.count, "album")) not optimized yet", "Covers and names are fitted to \(store.dap.name) while copying. Optimize first for missing covers and even volume.") }
                if p.new > 0 { line("plus.circle.fill", .mint2, plural(p.new, "new song"), "Copied to the card") }
                if p.updated > 0 { line("arrow.triangle.2.circlepath", .amber, "\(plural(p.updated, "song")) to update", "The library's version replaces the one on the card") }
                if p.extras > 0 { line("photo", .quiet, plural(p.extras, "cover or lyrics file"), "Goes beside the songs") }
                ForEach(p.playlists, id: \.name) { l in line("music.note.list", .mint2, l.name, l.short > 0 ? "Playlist, without \(plural(l.short, "song")) that can't be copied" : "Playlist") }
                if p.remove > 0 {
                    DisclosureGroup { ForEach(p.removed, id: \.self) { Text($0).font(.ui(size: 13.5)).foregroundStyle(.quiet) } } label: { line("trash.fill", .coral, "\(plural(p.remove, "file")) to remove", "Copied here earlier, no longer synced") }
                }
                if p.theirs > 0 {
                    DisclosureGroup { ForEach(p.replaced, id: \.self) { Text($0).font(.ui(size: 13.5)).foregroundStyle(.quiet) } } label: { line("exclamationmark.circle", .amber, "\(plural(p.theirs, "file")) replaced that DAPtimizer didn't copy", "Open to see which. The card's versions can't be brought back.") }
                }
                if p.kept > 0 { line("lock.fill", .quiet, "\(plural(p.kept, "song")) differ from your library", "Left as they are") }
                if p.same > 0 { line("checkmark.circle.fill", .quiet, "\(plural(p.same, "song")) already up to date", "Left as they are") }
                if p.other > 0 { line("lock.fill", .quiet, "\(plural(p.other, "other song")) on the card", "Not part of this sync, so they're left alone") }
                if !p.skipped.isEmpty {
                    DisclosureGroup { reasons(p.skipped) } label: { line("minus.circle", .quiet, "\(p.skipped.count) skipped", "Open to see why") }
                }
            }.listRowSeparator(.hidden)
            if !p.albums.isEmpty {
                Section("Albums") {
                    ForEach(p.albums) { a in
                        HStack { Text(a.name).lineLimit(1); Spacer()
                            Text([a.new > 0 ? "\(a.new) new" : nil, a.updated > 0 ? "\(a.updated) updated" : nil, size(a.bytes)].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(.quiet).monospacedDigit()
                        }.font(.ui(size: 14))
                    }
                }.listRowSeparator(.hidden)
            }
        }.scrollContentBackground(.hidden)
    }

    func line(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.ui(size: 15)); Text(detail).font(.ui(size: 13.5)).foregroundStyle(.quiet) }
        }.padding(.vertical, 3)
    }

    var bar: some View {
        HStack(spacing: 16) {
            if s.working, let b = s.busy {
                VStack(alignment: .leading, spacing: 7) {
                    Text(s.stopping ? "Stopping" : b).font(.ui(size: 15)).lineLimit(1).monospacedDigit()
                    Meter(value: s.progress ?? 0.02)
                }
                if !s.erasing { Button("Stop") { s.stop() }.disabled(s.stopping).controlSize(.large) }
            } else if store.filter == .sync, let f = s.found {
                let picked = f.albums.filter { s.wanted.contains($0.id) }, n = picked.reduce(0) { $0 + $1.paths.count }
                VStack(alignment: .leading, spacing: 2) {
                    Text(n > 0 ? "\(plural(n, "song")) to bring in, \(size(picked.reduce(0) { $0 + $1.bytes }))" : "Tick the albums you want").font(.ui(size: 16))
                    Text("Into \(store.libraryName), with \(size(f.free)) free").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                Button("Back") { s.found = nil }.controlSize(.large)
                Button("Bring In") { bringIn() }.buttonStyle(WarmButton()).disabled(n == 0 || store.phase == .working)
            } else if s.plan == nil, let c = s.card, c.connected, let u = c.unfinished {
                VStack(alignment: .leading, spacing: 2) {
                    Text("The last sync stopped with \(plural(u.left, "file")) left").font(.ui(size: 16))
                    Text("Resume to pick up where it left off").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                Button("Eject") { s.eject() }.controlSize(.large)
                Button("Resume") { store.filter = .sync; Task { await s.resume(store.library, lists) } }.buttonStyle(WarmButton()).disabled(store.phase == .working)
            } else if store.filter == .dapMusic {
                let l = s.log, n = l.map { $0.new + $0.changed + $0.leaving } ?? 0, only = l.map { $0.leaving + $0.lists.count == 0 } ?? false  // a check covers playlists and removing too
                review(l?.brief ?? s.card?.name ?? "No card for this DAP yet", n > 0 && only ? "Review and Sync \(plural(n, "Song"))" : "Review and Sync", ready) {
                    guard let f = firmware else { return }
                    store.filter = .sync; Task { await s.check(store.library, f.id) }
                }
            } else if store.filter == .dapLists {
                let p = picked, l = p.isEmpty ? due : p   // without ticks, everything that's waiting
                review(!p.isEmpty ? "\(plural(p.count, "playlist")) ticked" : l.isEmpty ? "No playlists waiting to sync" : "\(plural(l.count, "playlist")) to sync", l.isEmpty ? "Review and Sync" : "Review and Sync \(plural(l.count, "Playlist"))",
                       !l.isEmpty && firmware?.works == true && s.card?.connected == true && store.phase != .working) { sendToPlayer(l, store, lists, s) }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.plan.map { !$0.fits ? "Not enough room on the card" : $0.work ? "\(size($0.bytes)) to copy" : "The card is up to date" } ?? s.log?.brief ?? s.card?.name ?? "No card for this DAP yet").font(.ui(size: 16)).lineLimit(1).minimumScaleFactor(0.75)
                    Text(s.card?.connected == false ? "Connect \(store.dap.name) to sync" : "For \(store.dap.name)").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                if s.plan != nil { Button("Back to Settings") { s.plan = nil }.controlSize(.large) }
                if s.card?.connected == true { Button("Eject") { s.eject() }.controlSize(.large) }
                if s.plan == nil { Button("Check the Card") { if let f = firmware { Task { await s.check(store.library, f.id) } } }.buttonStyle(WarmButton()).disabled(!ready) }
                else { Button("Sync") { if (s.plan?.remove ?? 0) + (s.plan?.theirs ?? 0) > 0 { ask = true } else { start() } }.buttonStyle(WarmButton())
                    .disabled(!ready || !(s.plan?.fits ?? false) || !(s.plan?.work ?? false)) }
            }
        }
        .padding(.horizontal, 24).frame(height: 66).background(BarBack()).overlay(alignment: .top) { Divider() }
    }

    /// The bar of DAP music and DAP playlists. Its button opens the preview.
    @ViewBuilder private func review(_ text: String, _ button: String, _ can: Bool, _ act: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.ui(size: 16)).lineLimit(1)
            Text(s.card?.connected == true ? "You see what will be copied first" : "Connect \(store.dap.name) to sync").font(.ui(size: 14)).foregroundStyle(.quiet)
        }
        Spacer()
        Button(button, action: act).buttonStyle(WarmButton()).disabled(!can)
    }
}

// MARK: - What's on the player

/// A small portable player with a mark beside it: a check, a minus or an arrow going in. Drawn on a 24 by 24 grid, the same as in the Windows and Linux app.
struct DapMark: Shape {
    let kind: String
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func line(_ points: [(CGFloat, CGFloat)]) { p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }) }
        if kind == "all" {
            for (x, y) in [(4, 4), (14, 4), (4, 14), (14, 14)] { p.addRoundedRect(in: CGRect(x: x, y: y, width: 6, height: 6), cornerSize: CGSize(width: 1, height: 1)) }
        } else {
            p.move(to: CGPoint(x: 12, y: 21.5))  // the body, open where the mark goes
            for (corner, next) in [((3, 21.5), (3, 12)), ((3, 2.5), (9, 2.5)), ((15, 2.5), (15, 13))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                p.addArc(tangent1End: CGPoint(x: corner.0, y: corner.1), tangent2End: CGPoint(x: next.0, y: next.1), radius: 2)
            }
            p.addLine(to: CGPoint(x: 15, y: 12.5))
            p.addRect(CGRect(x: 6, y: 5.5, width: 6, height: 5)); p.addEllipse(in: CGRect(x: 7, y: 13.5, width: 4, height: 4))
            switch kind {
            case "on": line([(14.5, 18.5), (17, 21), (22, 15.5)])
            case "off": line([(15.5, 18.5), (21.5, 18.5)])
            default: line([(18.5, 14), (18.5, 21.5)]); line([(15.5, 18.5), (18.5, 21.5), (21.5, 18.5)])
            }
        }
        let k = min(rect.width, rect.height) / 24
        return p.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: k, y: k))
    }
}

/// Four tiles that choose what the list below shows.
struct DapTiles: View {
    struct Tile: Identifiable { let id, name: String; let n: Int; let color: Color; let help: String; var icon: String? = nil }
    @Binding var show: String
    let tiles: [Tile]

    var body: some View {
        TileRows {
            ForEach(tiles) { t in
                CountTile(name: t.name, n: t.n, help: t.help, chosen: show == t.id) { show = t.id } icon: {
                    if let i = t.icon { Image(systemName: i).font(.ui(size: 18)).foregroundStyle(t.color) }
                    else { DapMark(kind: t.id).stroke(t.color, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)) }
                }
            }
        }
    }
}

/// Tiles in one row, or in rows of three or two when the page is too narrow for that. Each tile is made and measured just once.
struct TileRows: Layout {
    private let space: CGFloat = 8
    func makeCache(subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(.unspecified) } }

    private func wide(_ l: ArraySlice<CGSize>) -> CGFloat { l.reduce(0) { $0 + $1.width } + space * CGFloat(l.count - 1) }
    private func rows(_ all: [CGSize], _ width: CGFloat) -> [Range<Int>] {
        guard !all.isEmpty else { return [] }
        func split(_ n: Int) -> [Range<Int>] { stride(from: 0, to: all.count, by: n).map { $0..<min($0 + n, all.count) } }
        for n in all.count == 5 ? [5, 3] : [all.count] where split(n).allSatisfy({ wide(all[$0]) <= width }) { return split(n) }
        return split(2)
    }
    /// Equal widths, except that a tile with a long name gets what it needs.
    private func widths(_ l: ArraySlice<CGSize>, _ width: CGFloat) -> [CGFloat] {
        var left = width - space * CGFloat(l.count - 1), n = l.count, fixed: [Int: CGFloat] = [:]
        for i in l.indices.sorted(by: { l[$0].width > l[$1].width }) where n > 0 && l[i].width > left / CGFloat(n) { fixed[i] = l[i].width; left -= l[i].width; n -= 1 }
        return l.indices.map { fixed[$0] ?? left / CGFloat(max(1, n)) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let width = proposal.width ?? wide(cache[...]), r = rows(cache, width)
        return CGSize(width: max(width, r.map { wide(cache[$0]) }.max() ?? 0), height: r.reduce(0) { $0 + (cache[$1].map(\.height).max() ?? 0) } + space * CGFloat(max(0, r.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        var y = bounds.minY
        for r in rows(cache, bounds.width) {
            let height = cache[r].map(\.height).max() ?? 0
            var x = bounds.minX
            for (i, w) in zip(r, widths(cache[r], bounds.width)) {
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: w, height: height))
                x += w + space
            }
            y += height + space
        }
    }
}

/// An icon, a count and what it counts. The chosen one has a thick edge. DAP music, DAP playlists and Music health use it.
struct CountTile<Icon: View>: View {
    let name: String, n: Int, help: String, chosen: Bool, act: () -> Void
    @ViewBuilder let icon: Icon
    var body: some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    icon.frame(width: 24, height: 24)
                    Text(n.formatted()).font(.ui(size: 19)).monospacedDigit()
                }
                Text(name).font(.ui(size: 14)).fixedSize()
            }
            .padding(.horizontal, 11).padding(.vertical, 9).frame(minWidth: 128, maxWidth: .infinity, alignment: .leading)
            .background(chosen ? Color.amber.opacity(0.16) : Color.veil(0.05), in: Box(10))
            .overlay { Box(10).strokeBorder(chosen ? Color.amber : Color.veil(0.14), lineWidth: chosen ? 2 : 1) }
            .contentShape(Box(10))
        }
        .buttonStyle(.plain).help(help).accessibilityLabel("\(name), \(n)").accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
