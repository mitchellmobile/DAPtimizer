import SwiftUI
import AppKit

// Draws the app's pages to picture files, without a screen, and walks through Music location on made-up folders. Run it with shots.sh.

@MainActor var failed = 0
@MainActor func check(_ what: String, _ good: Bool, _ more: Any = "") { if !good { failed += 1 }; print(good ? "  ok  " : "  FAIL", what, good ? "" : "  [\(more)]") }

@main struct Shots {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in await run(); exit(failed == 0 ? 0 : 1) }
        app.run()
    }
    @MainActor static func window(_ v: some View, _ w: CGFloat, _ h: CGFloat) -> NSWindow {
        let n = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        n.isReleasedWhenClosed = false; n.animationBehavior = .none
        n.contentViewController = NSHostingController(rootView: v); n.setContentSize(NSSize(width: w, height: h)); n.orderBack(nil); return n
    }
    @MainActor static func shot(_ n: NSWindow, _ name: String) async {
        n.appearance = NSAppearance(named: Look.bright ? .aqua : .darkAqua)
        try? await Task.sleep(for: .milliseconds(900))
        guard let v = n.contentView?.superview, let layer = v.layer else { return }
        let url = URL(fileURLWithPath: CommandLine.arguments[2] + "/" + name + ".png")
        // Drawn from the layers, so it also works while the screen is asleep
        guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width), pixelsHigh: Int(v.bounds.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let g = NSGraphicsContext(bitmapImageRep: r) else { return }
        if layer.isGeometryFlipped || v.isFlipped { g.cgContext.translateBy(x: 0, y: v.bounds.height); g.cgContext.scaleBy(x: 1, y: -1) }
        layer.render(in: g.cgContext)
        try? r.representation(using: .png, properties: [:])?.write(to: url)
    }
    /// Clicks a place in the window, counted from its top left.
    @MainActor static func click(_ w: NSWindow, _ x: CGFloat, _ y: CGFloat) async {
        let at = NSPoint(x: x, y: (w.contentView?.bounds.height ?? 800) - y)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
        }
        try? await Task.sleep(for: .milliseconds(500))
    }
    /// The sidebar, with its menu of DAPs open. What scrolls can't be drawn without a screen, so this draws the rows by themselves.
    @MainActor static func side(_ store: Store, _ lists: PlaylistStore, _ cards: SyncStore, _ name: String) {
        let v = VStack(alignment: .leading, spacing: 8) {
            PlayerCard(store: store, cards: cards)
            DapMenu(store: store, open: true).padding(14).modifier(Panel()).padding(.horizontal, 10)
            Sidebar(store: store, lists: lists, cards: cards).rows.padding(.horizontal, 10)
        }.padding(.vertical, 10).frame(width: 280).background { if Look.retro { slate } else { sideColor } }
        picture(v, name)
    }
    @MainActor static func picture(_ v: some View, _ name: String) {
        let r = ImageRenderer(content: v.buttonStyle(PlainPlate()).font(.ui(size: 15)).environment(\.colorScheme, Look.bright ? .light : .dark)); r.scale = 2
        if let i = r.nsImage, let t = i.tiffRepresentation { try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + "/" + name + ".png")) }
    }
    /// Every palette, and colors nobody should choose, must leave words that can be read.
    @MainActor static func colors() {
        var bad: [String] = []
        for t in Theme.allCases {
            for c in t.style.palettes + [0xFFFF00, 0x000000, 0xFFFFFF, 0x0000FF, 0x7F7F7F, 0xFF0000].map({ ColorSet(String($0, radix: 16), $0) }) {
                let x = Tones(t, c)
                for (what, a, b) in [("text", x.text, x.page), ("text on the sidebar", x.text, x.side), ("quiet", x.quiet, x.side), ("faint", x.faint, x.page), ("accent", x.accent, x.page), ("accent on the sidebar", x.accent, x.side), ("the open row", x.onChosen, x.chosen), ("trouble", x.coral, x.page), ("done", x.mint, x.page), ("the title bar", t == .retro ? 0xFFFFFF : x.text, x.title)] + (t == .retro ? [] : [("the main button", x.onWarm, x.accent), ("buttons", x.text, x.plate)])
                where Tones.contrast(a, b) < 4.5 { bad.append("\(t) \(c.name): \(what) \(Tones.contrast(a, b))") }
            }
        }
        check("words can be read in every palette", bad.isEmpty, bad)
    }
    @MainActor static func run() async {
        let home = CommandLine.arguments[1], lib = home + "/Library music", dest = home + "/All my music"
        UserDefaults.standard.set(true, forKey: "guideSeen"); UserDefaults.standard.removeObject(forKey: "gatherFolder"); UserDefaults.standard.removeObject(forKey: "gatherLibrary"); UserDefaults.standard.removeObject(forKey: "daps"); UserDefaults.standard.removeObject(forKey: "hidePlaylists"); UserDefaults.standard.removeObject(forKey: "hideMaintenance"); UserDefaults.standard.removeObject(forKey: "sortByArtist"); UserDefaults.standard.removeObject(forKey: "hideArtists")
        let store = Store(), lists = PlaylistStore(), cards = SyncStore(), g = GatherStore()
        store.library = lib
        try? FileManager.default.createDirectory(atPath: lib + "/_explaylist_data", withIntermediateDirectories: true)
        for n in ["Evening", "Workout", "New Finds"] {  // one is synced, one has changed since, and one is new
            let songs = (FileManager.default.enumerator(atPath: lib)?.compactMap { $0 as? String } ?? []).filter { $0.hasSuffix(".flac") || $0.hasSuffix(".mp3") || $0.hasSuffix(".m4a") }.sorted().prefix(4)
            try? songs.map { "../" + $0 }.joined(separator: "\n").write(toFile: lib + "/_explaylist_data/\(n).m3u", atomically: true, encoding: .utf8)
        }
        let w = window(Main(store: store, lists: lists, cards: cards, gather: g), 1240, 800), s = window(SettingsPage(), 680, 470)
        for _ in 0..<200 where !(store.hasLoaded && store.phase == .idle && lists.loaded) { try? await Task.sleep(for: .milliseconds(100)) }
        check("the library loads", !store.albums.isEmpty)
        store.filter = .all; if let a = store.albums.first { store.selection = [a.id] }
        try? await Task.sleep(for: .seconds(1))
        colors()
        // The details on the right follow the page on the left
        if let a = store.albums.first, let b = store.albums.first(where: { $0.artist != a.artist }) {
            store.filter = .artist(b.artist)
            check("opening an artist lets go of another artist's album", store.selection.isEmpty, store.selection)
            let shelves = ArtistPage(store: store, lists: lists, name: b.artist).shelves
            check("an artist's page has all of their songs, with names", shelves.flatMap(\.songs).count == store.albums.filter { $0.artist == b.artist }.flatMap(\.songs).count && shelves.flatMap(\.songs).allSatisfy { $0.secs > 0 }, shelves.flatMap(\.songs).map(\.title))
            store.selection = [b.id]; store.filter = .all
            check("an album that's still on the page stays open", store.selection == [b.id])
            store.search = a.title + " zzz"; check("a search lets go of what it hides", store.selection.isEmpty); store.search = ""; store.selection = [a.id]
        }
        store.filter = .needs; check("Needs work shows only albums that need it", store.visible.count == store.needs.count && store.visible.allSatisfy(\.needsWork))
        store.filter = .all; store.byArtist = false; let titles = store.visible.map(\.title)
        check("albums are sorted by title", zip(titles, titles.dropFirst()).allSatisfy { $0.localizedStandardCompare($1) != .orderedDescending }, titles)
        store.byArtist = true; let names = store.visible.map(\.artist)
        check("or by artist", names.count == titles.count && zip(names, names.dropFirst()).allSatisfy { $0.localizedStandardCompare($1) != .orderedDescending }, names); store.byArtist = false
        // clicks in the sidebar: a row, then the menu of DAPs
        if let list = Tour.shared.spots["sidebar"] { await click(w, list.midX, list.minY + 46); check("a row of the sidebar opens its page", store.filter == .gather, store.filter) }
        if let menu = Tour.shared.spots["player"] {
            await click(w, menu.midX, menu.minY + 16)
            let open = Tour.shared.spots["player"] ?? .zero
            check("the DAP menu opens", open.height > menu.height + 80, open)
            await click(w, open.midX, open.maxY - 77); check("and can add a DAP", store.editing != nil && !Daps.shared.list.contains { $0.id == store.editing?.id })
            store.editing = nil; try? await Task.sleep(for: .seconds(1))
            check("then it closes", Tour.shared.spots["player"]?.height == menu.height, Tour.shared.spots["player"] ?? .zero)
        }
        store.filter = .all
        let sheet = ReviewSheet(store: store, review: Review(store.needs))
        check("the review lists every album that needs work", !sheet.albums.isEmpty && sheet.albums == store.needs)
        for t in Theme.allCases { Look.shared.theme = t; await shot(window(sheet, 600, 720), "\(t.rawValue) review") }
        Look.shared.theme = .dark
        g.target = lib; await g.open(lib); await g.open(home + "/Other library"); check("copies follow the music folder when it changes", g.target == home + "/Other library", g.target)
        g.target = dest; await g.open(lib); check("but a folder chosen for them stays", g.target == dest, g.target)
        store.filter = .gather; try? await Task.sleep(for: .seconds(1))
        while g.busy != nil { try? await Task.sleep(for: .milliseconds(50)) }
        for _ in 0..<50 where g.places.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        check("the usual places are listed", g.places.contains { $0.path == home + "/Music" && $0.on } && g.places.contains { $0.name.hasPrefix("Your whole") && !$0.on }, g.places)
        for i in g.places.indices { g.places[i].on = g.places[i].path == home + "/Music" || g.places[i].path == home + "/Downloads" }
        // a player that has some of the library: every third song is new, one changed, one leaves
        let card = Card(id: "shots", name: "Shanling Q2", path: "/nowhere", fs: "exfat", free: 40_000_000_000, total: 128_000_000_000, locked: false, connected: false, seen: 0, settings: nil, unfinished: nil)
        let odd = Card(id: "odd", name: "FLAC FILES", path: "/nowhere", fs: "exfat", free: 40_000_000_000, total: 128_000_000_000, locked: false, connected: true, seen: 0, settings: nil, unfinished: nil, looks: "shanling-q2")
        var neo = store.newDap(); neo.name = "DAP Neo"; neo.model = "fosi-dap-neo"; neo.cards = ["odd"]
        while cards.busy != nil { try? await Task.sleep(for: .milliseconds(50)) }
        var log = SyncLog(); log.seen = .now
        for (i, x) in lists.songs.enumerated() { log.states[x.path] = i % 3 == 0 ? "new" : i == 1 ? "changed" : i == 2 ? "leaving" : "on" }
        log.new = log.states.values.filter { $0 == "new" }.count; log.changed = 1; log.leaving = 1; log.synced = ["Evening": "on", "Workout": "changed"]; log.lists = ["Workout", "New Finds"]; log.songs = lists.songs.count - log.new
        cards.cards = [card]; Daps.shared.give(card, to: store.dap.id); cards.open(card); try? await Task.sleep(for: .milliseconds(300)); cards.log = log
        check("songs on the player are told from new ones", lists.songs.filter { log.has($0.path) }.count == log.songs, log.songs)
        let dap = SyncPage(store: store, lists: lists, s: cards)
        check("the sidebar counts what's on the player", log.here == log.songs && log.listsHere == 1, "\(log.here) \(log.listsHere)")
        check("each playlist says how it stands", dap.mine.map { dap.state($0) } == ["on", "off", "changed"], dap.mine.map { "\($0.name) \(dap.state($0))" })
        check("the button syncs only those that aren't up to date", dap.due.map(\.name) == ["New Finds", "Workout"], dap.due.map(\.name))
        cards.log?.lists = ["Workout"]
        check("one that was left out doesn't keep asking", dap.due.map(\.name) == ["Workout"], dap.due.map(\.name)); cards.log = log
        // Opening a page looks for real players, which lets go of the made-up one.
        func plug() async { try? await Task.sleep(for: .milliseconds(600)); while cards.busy != nil { try? await Task.sleep(for: .milliseconds(50)) }; cards.cards = [card]; cards.cardID = card.id; cards.log = log }
        store.filter = .dapMusic; await plug()
        for (name, x) in [("on", 644.0), ("not on", 876), ("waiting", 1108)] { await click(w, x, 96); await shot(w, "tile \(name)") }  // the tiles above the list
        await click(w, 412, 96)
        for style in Style.allCases {  // the other palettes, and a color of one's own
            for i in 1...style.palettes.count {
                for bright in style == .original ? [false] : [true, false] {
                    Look.shared.theme = Theme(style, bright: bright); Look.shared.choose(palette: i, for: style)
                    side(store, lists, cards, "\(Look.now.rawValue) palette \(i)"); await shot(s, "\(Look.now.rawValue) settings \(i)")
                }
            }
            Look.shared.choose(palette: 0, for: style)
        }
        for t in Theme.allCases {
            Look.shared.theme = t
            store.filter = .all; await shot(w, "\(t.rawValue) albums"); store.filter = .skipped; await shot(w, "\(t.rawValue) not included"); store.filter = .needs; await shot(w, "\(t.rawValue) needs work")
            store.filter = .newPlaylist; await shot(w, "\(t.rawValue) playlist")
            for (f, name) in [(Filter.sync, "sync"), (.dapMusic, "dap music"), (.dapLists, "dap playlists")] {
                store.filter = f; await plug(); await shot(w, "\(t.rawValue) \(name)")
                w.setContentSize(NSSize(width: 960, height: 700)); await shot(w, "\(t.rawValue) \(name) narrow"); w.setContentSize(NSSize(width: 1240, height: 800))
            }
            for wide in [920.0, 560] { let o = window(SyncPage(store: store, lists: lists, s: cards).settings.padding(20).frame(maxHeight: .infinity, alignment: .top).background(Backdrop()), wide, wide > 600 ? 480 : 900); await shot(o, "\(t.rawValue) sync settings \(Int(wide))"); o.close() }
            store.filter = .gather; await shot(w, "\(t.rawValue) gather")
            await shot(s, "\(t.rawValue) settings")
            let o = window(OptimizePage(store: store).form.background(Backdrop()), 800, 900); await shot(o, "\(t.rawValue) optimization"); o.close()
            store.filter = .all
            if let a = store.albums.first(where: \.nocover) ?? store.albums.first { store.selection = [a.id]; let d = window(Details(store: store, lists: lists).info(a).frame(maxHeight: .infinity, alignment: .top).background(Backdrop()), 340, 760); await shot(d, "\(t.rawValue) no cover"); d.close() }
            if let a = store.albums.first(where: { $0.apart.count > 1 }), let c = Combine(a, store) {
                store.selection = [a.id]; let d = window(Details(store: store, lists: lists).info(a).frame(maxHeight: .infinity, alignment: .top).background(Backdrop()), 340, 760); await shot(d, "\(t.rawValue) disc"); d.close()
                let n = window(CombineSheet(store: store, lists: lists, cards: cards, c: c).background(Backdrop()), 500, 560); await shot(n, "\(t.rawValue) combine"); n.close()
                let m = window(CoverSheet(store: store, cards: cards, album: a).background(Backdrop()), 780, 570); try? await Task.sleep(for: .seconds(5)); await shot(m, "\(t.rawValue) cover"); m.close()
            }
            if let a = store.albums.first { let n = window(EditSheet(store: store, lists: lists, cards: cards, e: Editing(songs: a.songs)).background(Backdrop()), 560, 480); try? await Task.sleep(for: .seconds(1)); await shot(n, "\(t.rawValue) edit"); n.close() }
            side(store, lists, cards, "\(t.rawValue) sidebar")
            if let a = store.albums.max(by: { x, y in store.albums.filter { $0.artist == x.artist }.count < store.albums.filter { $0.artist == y.artist }.count }) { store.filter = .artist(a.artist); await shot(w, "\(t.rawValue) artist"); let p = ArtistPage(store: store, lists: lists, name: a.artist); picture(p.page(p.shelves).frame(width: 700).background(Backdrop()), "\(t.rawValue) artist page"); store.filter = .all }
            var gym = store.newDap(); gym.name = "Living room"; gym.model = "android-poweramp"
            let e = window(DapSheet(store: store, cards: cards, d: gym).background(Backdrop()), 500, 520); await shot(e, "\(t.rawValue) add dap"); e.close()
            let was = Daps.shared.current; Daps.shared.keep(neo); Daps.shared.load(was)
            let k = window(WhoseCard(store: store, cards: cards, card: odd).background(Backdrop()), 490, 420); await shot(k, "\(t.rawValue) whose card"); k.close(); Daps.shared.remove(neo.id)
        }
        // joining discs, choosing a cover, and the settings, on the made-up library
        if let a = store.albums.first(where: { $0.apart.count > 1 }), let c = Combine(a, store) {
            let songs = c.albums.reduce(0) { $0 + $1.tracks }
            await store.request("combine", ["discs": c.albums.map(\.songs), "title": c.title, "artist": a.artist, "one": true, "picks": [[String]]()] as [String: Any], starting: "")
            let now = store.albums.first { $0.title == c.title }
            check("two discs become one album", now?.tracks == songs && now?.discs == 1 && now?.apart.isEmpty == true && store.error == nil, store.error ?? "")
            store.report = nil; await store.undo()
            check("undo takes the discs apart", store.albums.contains { $0.id == a.id && $0.apart.count == 2 }); store.report = nil
        }
        if let bare = store.albums.first(where: \.nocover) {
            let mine = home + "/mine.png", i = NSImage(size: NSSize(width: 600, height: 600), flipped: false) { r in NSColor.systemTeal.setFill(); r.fill(); return true }
            try? NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: mine))
            await store.request("cover", ["songs": bare.songs, "file": mine] as [String: Any], starting: "")
            let now = store.albums.first { $0.title == bare.title }
            check("a picture of your own becomes the cover", now?.nocover == false && now?.thumb != nil && store.error == nil, store.error ?? ""); store.report = nil
        }
        let had = { (k: String) in store.albums.filter { $0.changes.contains { $0.kind == k } }.count }
        store.names = "leave"; store.level = false; store.covers = false; await store.scan()
        check("settings turn work off", had("artist") + had("volume") + had("cover") == 0)
        store.names = "main"; store.level = true; store.covers = true; await store.scan()
        check("and on again", had("artist") > 0 && had("volume") > 0 && had("cover") > 0)
        Look.shared.theme = .retro
        await g.look()
        check("music is found", (g.found?.albums.count ?? 0) > 0 && g.error == nil, g.error ?? "")
        check("the same songs twice are taken once", (g.found?.twice ?? 0) > 0)
        await shot(w, "retro found")
        Look.shared.theme = .light; await shot(w, "light found")
        let songs = g.picked.reduce(0) { $0 + $1.songs.count }
        let copy = Task { await g.gather() }
        g.busy.map { _ in }; await copy.value
        check("every ticked song is copied", g.done?.new == songs && g.done?.problems.isEmpty == true, "\(g.done?.new ?? -1) of \(songs)")
        g.done = nil; await g.open(lib)
        check("the copy can be undone", g.undoFiles > 0, g.undoFiles)
        await g.look(); check("a second look finds nothing new", g.found?.albums.isEmpty == true && (g.found?.have ?? 0) > 0)
        g.found = nil; await g.undo(); check("undo takes the copies away", g.note?.contains("removed") == true, g.note ?? "")
        let left = FileManager.default.enumerator(atPath: dest)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".flac") } ?? []
        check("and nothing else", left.isEmpty, left)
        Look.shared.theme = .dark
        print(failed == 0 ? "\nall good" : "\n\(failed) failed")
    }
}
