import SwiftUI
import AppKit

// Draws the app's pages to picture files, without a screen, and walks through Gather music on made-up folders. Run it with shots.sh.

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
    /// The sidebar's own look. The Mac's list view can't be drawn without a screen, so this stacks its rows by hand.
    @MainActor static func side(_ store: Store, _ cards: SyncStore, _ name: String) {
        let row = { (text: String, icon: String, on: Bool) in
            Label(text, systemImage: icon).font(.ui(size: 16, weight: .medium)).labelStyle(SideLabel()).foregroundStyle(on ? Color.onChosen : .plain)
                .frame(maxWidth: .infinity, alignment: .leading).padding(6).background { if on { Box(7).fill(chosenRow) } }
        }
        let v = VStack(alignment: .leading, spacing: 4) {
            PlayerCard(store: store, cards: cards).padding(.bottom, 8)
            SideTitle("Library"); row("Needs work", "wand.and.stars", false); row("All albums", "square.grid.2x2", true); row("Gather music", "tray.and.arrow.down", false)
            Button("Change") {}.buttonStyle(PlainPlate()); Button("Apply to This Album") {}.buttonStyle(WarmButton())
        }.padding(10).frame(width: 260).background { if Look.retro { slate } else { Look.bright ? sideColor : Color.rgb(0x26242B) } }.environment(\.colorScheme, Look.bright ? .light : .dark)
        let r = ImageRenderer(content: v); r.scale = 2
        if let i = r.nsImage, let t = i.tiffRepresentation { try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + "/" + name + ".png")) }
    }
    @MainActor static func run() async {
        let home = CommandLine.arguments[1], lib = home + "/Library music", dest = home + "/All my music"
        UserDefaults.standard.set(true, forKey: "guideSeen"); UserDefaults.standard.removeObject(forKey: "gatherFolder"); UserDefaults.standard.removeObject(forKey: "daps")
        let store = Store(), lists = PlaylistStore(), cards = SyncStore(), g = GatherStore()
        store.library = lib
        let w = window(Main(store: store, lists: lists, cards: cards, gather: g), 1240, 800), s = window(SettingsPage(), 774, 290)
        for _ in 0..<200 where !(store.hasLoaded && store.phase == .idle && lists.loaded) { try? await Task.sleep(for: .milliseconds(100)) }
        check("the library loads", !store.albums.isEmpty)
        store.filter = .all; if let a = store.albums.first { store.selection = [a.id] }
        try? await Task.sleep(for: .seconds(1))
        let sheet = ReviewSheet(store: store, review: Review(store.needs))
        check("the review lists every album that needs work", !sheet.albums.isEmpty && sheet.albums == store.needs)
        for t in Theme.allCases { Look.shared.theme = t; await shot(window(sheet, 600, 720), "\(t) review") }
        Look.shared.theme = .dark
        g.target = dest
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
        log.new = log.states.values.filter { $0 == "new" }.count; log.changed = 1; log.leaving = 1; log.songs = lists.songs.count - log.new
        cards.cards = [card]; Daps.shared.give(card, to: store.dap.id); cards.open(card); try? await Task.sleep(for: .milliseconds(300)); cards.log = log
        check("songs on the player are told from new ones", lists.songs.filter { log.has($0.path) }.count == log.songs, log.songs)
        store.filter = .sync; try? await Task.sleep(for: .seconds(1))
        for (name, x) in [("on", 840.0), ("not on", 993), ("waiting", 1147)] {  // the tiles above the list
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: 640), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
            }
            await shot(w, "tile \(name)")
        }
        for t in Theme.allCases {
            Look.shared.theme = t
            store.filter = .all; await shot(w, "\(t.rawValue) albums")
            store.filter = .newPlaylist; await shot(w, "\(t.rawValue) playlist")
            store.filter = .sync; await shot(w, "\(t.rawValue) sync")
            w.setContentSize(NSSize(width: 960, height: 700)); await shot(w, "\(t.rawValue) sync narrow"); w.setContentSize(NSSize(width: 1240, height: 800))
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
            side(store, cards, "\(t.rawValue) sidebar")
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
