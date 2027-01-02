import Foundation

// Checks the app's playlist code against bugs that were fixed, with the real engine and made-up songs. Run it with app_checks.sh.

@MainActor var failed = 0
@MainActor func check(_ what: String, _ good: Bool, _ more: Any = "") {
    if !good { failed += 1 }
    print(good ? "  ok  " : "  FAIL", what, good ? "" : "  [\(more)]")
}

@main struct Checks {
    @MainActor static func main() async {
        let root = CommandLine.arguments[1], a = root + "/A", b = root + "/B"
        let pod = PlaylistFormat(id: "q2-pod", name: "Q2 Pod", folder: "_explaylist_data", style: "relative", max: 0, folders: 0, note: "")
        let echo = PlaylistFormat(id: "echo-pod", name: "EchoPod", folder: "Playlists", style: "relative", max: 0, folders: 0, note: "")

        print("\nstuck a card that doesn't answer holds nothing else up")
        var pipe: FileHandle?, over = false
        Waiting.patience = .seconds(2)
        let stuck = Task { _ = await launch("stuck.py", a, [], started: { pipe = $0 }) { _, _ in }; over = true }
        while pipe == nil { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(300))
        let w = PlaylistStore(), loading = Task { await w.load(a) }
        for _ in 0..<200 where !w.loaded { try? await Task.sleep(for: .milliseconds(100)) }
        check("the library loads while a helper is stuck", w.loaded && w.songs.count == 400 && !over, "loaded \(w.loaded), \(w.songs.count) songs")
        try? await Task.sleep(for: .milliseconds(2300))
        check("it says macOS may be asking for permission", Waiting.shared.on)
        try? pipe?.close(); await stuck.value; await loading.value
        check("the stuck helper ends when it's let go", over)
        check("the message goes away", !Waiting.shared.on)
        Waiting.patience = .seconds(6)
        var words: [String] = []
        let why = await launch("talk.py", a, [], started: { _ in }) { e, _ in words.append(e["text"] as? String ?? "") }
        check("every line arrives whole and in order", words.count == 3001 && words[0].count == 300_000 && words[1] == "é\u{2028}0" && words.last == "é\u{2028}2999", words.count)
        check("what went wrong is passed on", why?.contains("it broke") == true, why ?? "nothing")

        print("\nbugs a report says what broke and where, and nothing private")
        var opened = ""
        Bugs.open = { opened = $0.absoluteString.removingPercentEncoding ?? "" }
        Bugs.report(why)
        check("a program that broke", opened.hasPrefix(Bugs.form + "&title=talk.py: ") && opened.contains("macOS ") && !opened.contains("it broke") && !opened.contains(root), opened)
        Bugs.note("sync.py", ["plan", "--list", "/Secret Folder/x"], text: "Secret Song", detail: "KeyError\nsync.py:12 plan", said: "", code: 0)
        Bugs.report("Secret Song")
        check("an error of the engine", opened.contains("sync.py plan: KeyError") && opened.contains("sync.py:12 plan") && !opened.contains("Secret"), opened)
        Bugs.report("Secret Name")
        check("another message isn't mixed up with the last error", !opened.contains("sync.py") && !opened.contains("Secret"), opened)
        Bugs.report()
        check("from the Help menu, it's about the last error", opened.contains("sync.py plan: KeyError"), opened)
        check("what Python prints when it breaks", Bugs.trace("Traceback (most recent call last):\n  File \"/Secret Folder/sync.py\", line 3, in <module>\n    look()\nKeyError: 'Secret Song'\n") == "KeyError\nsync.py:3 <module>", Bugs.trace("") ?? "nothing")
        check("a link is never too long", Bugs.link(String(repeating: "x", count: 500), Array(repeating: String(repeating: "é", count: 300), count: 50).joined(separator: "\n")).absoluteString.count <= Bugs.longest)
        let logs = URL(fileURLWithPath: root).appendingPathComponent("logs"), ips = logs.appendingPathComponent("DAPtimizer-2027-01-01-120000.ips")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try? #"""
            {"app_name":"DAPtimizer","app_version":"1.0 RC 1.3.3","bug_type":"309","bundleID":"local.daptimizer"}
            {"userID":501,"procPath":"/Users/Secret Name/DAPtimizer.app","exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"faultingThread":1,
             "usedImages":[{"name":"DAPtimizer","path":"/Users/Secret Name"}],"threads":[{"frames":[]},{"frames":[{"imageOffset":5,"symbol":"Store.scan()","imageIndex":0},{"imageOffset":77,"imageIndex":0}]}]}
            """#.write(to: ips, atomically: true, encoding: .utf8)
        let crash = Bugs.newest(in: logs, after: .distantPast)?.0
        check("a crash, from what macOS wrote down", crash == "EXC_BREAKPOINT SIGTRAP\nVersion 1.0 RC 1.3.3\nDAPtimizer Store.scan()\nDAPtimizer +77", crash ?? "nothing")
        check("an old crash isn't brought up again", Bugs.newest(in: logs, after: Date().addingTimeInterval(60)) == nil)

        print("\nhits all the way at Hits")
        func made(_ artist: String, _ i: Int, _ size: Double) -> Song {
            Song(path: "\(artist)/\(i)", title: "\(i)", artist: artist, album: "", by: artist, genres: [], year: 2000, secs: 200, disc: 1, track: i, key: "\(artist)|\(i)", depth: Double(i) / 40, prefer: 0, hit: (1 - Double(i) / 40) * size)
        }
        func picked(_ from: [Song], _ r: Recipe) -> Set<String> {
            var g = SystemRandomNumberGenerator()
            return Set(pick(eligible(from, r), r, maxSongs: 0, maxFolders: 0, using: &g).map(\.path))
        }
        let band = (0..<40).map { made("Band", $0, 0.8) }, small = (0..<40).map { made("Small", $0, 0.3) }
        var hits = Recipe(); hits.depth = 0; hits.count = 10; hits.artists = ["Band"]
        check("the ten biggest are picked every time", (0..<20).allSatisfy { _ in picked(band, hits) == Set((0..<10).map { "Band/\($0)" }) })
        var mixed = Recipe(); mixed.depth = 0; mixed.count = 4
        check("artists take turns", picked(band + small, mixed) == ["Band/0", "Band/1", "Small/0", "Small/1"], picked(band + small, mixed))
        var many = band
        for a in 0..<8 { for i in 0..<40 { many.append(made("Small\(a)", i, 0.1)) } }
        for i in 20..<25 { many.append(made("Minor", i, 0.1)) }
        many.append(Song(path: "Unknown/1", title: "1", artist: "Unknown", album: "", by: "Unknown", genres: [], year: 2000, secs: 200, disc: 1, track: 1, key: "Unknown|1", depth: nil, prefer: 0))
        var all = Recipe(); all.artists = Set(many.map(\.artist)); all.count = 11
        for d in [0, 0.1, 0.25, 0.5, 0.9, 1] {
            all.depth = d
            check("every chosen artist gets a song with the slider at \(d)", (0..<20).allSatisfy { _ in Set(picked(many, all).map { String($0.split(separator: "/")[0]) }) == all.artists })
        }
        func tagged(_ artist: String, _ i: Int, _ genre: String, _ depth: Double?) -> Song {
            Song(path: "\(artist)/\(i)", title: "\(i)", artist: artist, album: "", by: artist, genres: [genre], year: 2000, secs: 200, disc: 1, track: i, key: "\(artist)|\(i)", depth: depth, prefer: 0)
        }
        let shelf = (0..<10).flatMap { [tagged("Fusion", $0, "Jazz", Double($0) / 10), tagged("Rapper", $0, "Hip-Hop", Double($0) / 10), tagged("Obscure", $0, "Electronic", nil)] }
        var some = Recipe(); some.genres = ["Hip-Hop"]
        check("a genre alone picks only its songs", Set(eligible(shelf, some).map(\.artist)) == ["Rapper"])
        for d in [0, 0.5, 1] {
            some.depth = d; some.artists = ["Fusion"]
            check("a genre doesn't rule out a chosen artist with the slider at \(d)", !eligible(shelf, some).isEmpty && eligible(shelf, some).allSatisfy { $0.artist == "Fusion" })
            some.artists = ["Obscure"]
            check("an artist Deezer doesn't have can be chosen with the slider at \(d)", eligible(shelf, some).count == 10)
        }
        hits.depth = 0.25
        check("nearer the middle there's still some chance", Set((0..<20).map { _ in picked(band, hits) }).count > 1)

        print("\nbroad genres and their kinds")
        let rap = Genre(name: "Hip-Hop & Rap", songs: 3, kinds: [GenreKind(name: "General", songs: 2, tags: ["Hip-Hop", "Rap"]), GenreKind(name: "Boom Bap", songs: 1, tags: ["Boom Bap"])])
        let jazz = Genre(name: "Jazz", songs: 1, kinds: [GenreKind(name: "General", songs: 1, tags: ["Jazz"])]), both = [rap, jazz]
        check("the button names the one genre, or counts them", [[], Set(rap.tags), ["Boom Bap"], ["Hip-Hop", "Rap"], ["Boom Bap", "Jazz"]].map { genreLabel(both, $0) } == ["All", "Hip-Hop & Rap", "Boom Bap", "Hip-Hop & Rap, general", "2 chosen"])
        check("finding a kind shows only that kind", found(both, "boom").map { $0.kinds.map(\.name) } == [["Boom Bap"]] && found(both, "rap") == [rap])
        let more = Genre(name: "Hip-Hop & Rap", songs: 4, kinds: rap.kinds + [GenreKind(name: "Trap", songs: 1, tags: ["Trap"])])
        check("a whole genre stays whole when songs are added", kept(Set(rap.tags), both, [more]) == Set(more.tags) && kept(["Boom Bap", "Jazz"], both, [more]) == ["Boom Bap"])

        print("\nbug9 switching library while songs are loading")
        let p = PlaylistStore()
        var first = Task { await p.load(a) }
        while p.busy == nil { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(20))
        check("the first library is still loading", !p.loaded)
        await p.load(b); await first.value
        check("only the new library's songs are shown", p.loaded && p.songs.count == 2 && p.songs.allSatisfy { $0.title.hasPrefix("B") }, "\(p.songs.count) songs, library \(p.library ?? "")")
        check("no error is shown", p.error == nil, p.error ?? "")
        let q = PlaylistStore()
        first = Task { await q.load(a) }
        while q.busy == nil { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(20))
        let second = Task { await q.load(b) }
        try? await Task.sleep(for: .milliseconds(10))
        await q.load(a); await first.value; await second.value
        check("going back to the first one shows all of it", q.songs.count == 400 && q.library == a, "\(q.songs.count) songs")

        print("\nbug8 renaming saved playlists")
        let s = PlaylistStore()
        await s.load(b)
        func names() -> [String] { s.saved.map(\.file).sorted() }
        s.drafts[.newPlaylist] = Draft(name: "AC/DC", entries: s.songs.map { Entry(song: $0) })
        await s.save(.newPlaylist, pod)
        check("a name with a slash is saved", names() == ["_explaylist_data/AC-DC.m3u"], names())
        s.askReplace = false
        await s.save(.newPlaylist, pod)
        check("saving it again doesn't ask to replace its own file", !s.askReplace)
        var row = Filter.playlist("_explaylist_data/AC-DC.m3u")
        s.open(row)
        s.drafts[row]?.name = "Rock/Pop"; s.drafts[row]?.entries.removeLast()
        s.askReplace = false
        let l = await s.save(row, pod)
        check("renaming leaves one playlist with the new songs", names() == ["_explaylist_data/Rock-Pop.m3u"] && s.saved.first?.paths.count == 1 && l?.name == "Rock-Pop", names())
        check("the old row's changes are gone", s.drafts[row] == nil)
        row = .playlist("_explaylist_data/Rock-Pop.m3u")
        check("the new row is ready to show", s.drafts[row]?.name == "Rock-Pop" && s.drafts[row]?.entries.count == 1, s.drafts[row]?.name ?? "nothing")
        await s.save(row, pod)
        check("saving the renamed one doesn't ask", !s.askReplace)
        s.drafts[row]?.entries = s.songs.map { Entry(song: $0) }
        await s.save(row, echo)
        s.open(row)
        check("saving for another player leaves the first as it was", names() == ["Playlists/Rock-Pop.m3u", "_explaylist_data/Rock-Pop.m3u"] && s.drafts[row]?.entries.count == 1, "\(names()) \(s.drafts[row]?.entries.count ?? -1)")
        s.drafts[.newPlaylist]?.name = "Another"
        await s.save(.newPlaylist, pod)
        check("a second playlist from New playlist keeps the first", names().count == 3, names())
        check("no error is shown", s.error == nil, s.error ?? "")
        await profiles(b, CommandLine.arguments[2], CommandLine.arguments[3])
        print(failed == 0 ? "\nEverything passed." : "\n\(failed) failed.")
        exit(failed == 0 ? 0 : 1)
    }
}

/// Named DAPs, with two pretend cards that take turns being connected.
@MainActor func profiles(_ lib: String, _ one: String, _ two: String) async {
    print("\nnamed DAPs")
    let u = UserDefaults.standard, id = Bundle.main.bundleIdentifier!
    u.removePersistentDomain(forName: id)
    u.set("shanling-q2", forKey: "player"); u.set("guests", forKey: "names"); u.set("q2-shanling,echo-pod", forKey: "firmware"); u.set(500, forKey: "coverChoice")
    let firms = Player.all[0].playlists.map(\.id)
    u.set(firms.last!, forKey: "firmware")
    let old = Daps()
    check("the player and settings from before become the first DAP", old.list.count == 1 && old.dap.name == "Shanling Q2" && old.dap.names == "guests" && old.dap.coverSize == 500 && old.dap.format?.id == firms.last, old.list)
    check("and the library needs the same as before", old.options == ["--size", "500", "--feat", "on"], old.options)
    u.removePersistentDomain(forName: id)

    let all = Daps.shared, s = SyncStore(), store = Store()
    let q2 = all.current
    check("one DAP for a new person", all.list.count == 1 && all.options == ["--size", "320", "--feat", "off"], all.options)
    func plug(_ path: String?) async { setenv("DAPTIMIZER_TEST_CARD", path ?? "/nowhere", 1); await s.watch(lib) }
    await plug(one)
    let file = URL(fileURLWithPath: one + "/DAPtimizer.txt"), file2 = URL(fileURLWithPath: two + "/DAPtimizer.txt")
    func text(_ f: URL) -> String { (try? String(contentsOf: f, encoding: .utf8)) ?? "" }
    func written() async { try? await Task.sleep(for: .milliseconds(200)); for _ in 0..<100 where s.busy != nil || s.cards.contains(where: { $0.connected && all.outdated($0) }) { try? await Task.sleep(for: .milliseconds(50)) } }
    check("even the first card asks whose it is", s.asking?.path == one && all.dap.cards.isEmpty && s.card == nil, s.cards.map(\.path))
    check("and nothing is written before the answer", text(file).isEmpty)
    if let c = s.asking { s.asking = nil; s.claim(c, for: q2) }
    await written()
    check("after the answer the card says whose it is", s.card?.path == one && all.dap.cards == [s.cardID ?? ""] && text(file).contains("belongs to: Shanling Q2") && text(file).contains("ID: \(q2)"), text(file))
    s.follow()
    await s.check(lib, s.firmware); await s.sync(lib, s.firmware)
    check("its songs are copied", s.done?.new == 2 && s.done?.problems.isEmpty == true, s.done.map { "\($0)" } ?? s.error ?? "nothing"); s.done = nil
    s.everything = false; s.picks = []; s.auto = false
    try? await Task.sleep(for: .milliseconds(900))

    var d = store.newDap(); check("a new DAP gets a name of its own", d.name == "Shanling Q2 2", d.name)
    d.name = "Gym Echo"; d.model = "echo-mini"; d.names = "leave"; all.keep(d); s.follow()
    check("a new DAP is loaded, without a card", store.dap.name == "Gym Echo" && s.card == nil && s.everything && s.firmware == d.format?.id, s.cardID ?? "none")
    check("the library keeps the largest covers and all names", all.options == ["--size", "320", "--feat", "on", "--no-artist"], all.options)
    check("covers are made for both", all.sizes == [170, 320], all.sizes)
    check("the first DAP's settings are its own", all.list[0].names == "main" && all.list[0].fit["size"] as? Int == 320 && all.list[0].fit["tidy"] as? Bool == false && d.fit["tidy"] as? Bool == true)

    await plug(nil)
    await plug(two)
    check("an unknown card asks whose it is", s.asking?.path == two && store.dap.name == "Gym Echo" && s.card == nil, s.asking?.path ?? "nothing")
    if let c = s.asking { s.asking = nil; s.claim(c, for: d.id) }
    await written()
    check("after the answer it's that DAP's card", s.card?.path == two && all.dap.cards.count == 1)
    await plug(nil)
    await plug(one)
    check("connecting the other card loads its DAP", all.current == q2 && s.card?.path == one, all.dap.name)
    check("with the music chosen for it", !s.everything && s.picks.isEmpty)
    check("and its firmware", s.firmware == all.dap.format?.id)
    all.load(d.id); s.follow()
    check("loading a DAP shows its own card, not the connected one", s.card?.path != one && s.everything, s.card?.path ?? "none")
    await s.findCards(lib)
    check("and it stays that way", s.card?.path != one && all.current == d.id)
    await plug(nil)
    await plug(two)
    check("the same card isn't asked about twice", s.asking == nil && s.card?.path == two)
    // a new name reaches the card, here or the next time it's connected
    var named = all.dap; named.name = "Pool Echo"; all.keep(named); await s.note()
    check("a new name is written on the card", text(file2).contains("belongs to: Pool Echo"), text(file2))
    named.name = "Gym Echo"; all.keep(named); await s.note()
    // the file and the app disagree
    let mine = text(file2)
    await plug(nil)
    try? mine.replacingOccurrences(of: d.id, with: q2).replacingOccurrences(of: "Gym Echo", with: "Shanling Q2").write(to: file2, atomically: true, encoding: .utf8)
    all.load(q2); s.follow(); await plug(two)
    check("a card that disagrees with the app asks", s.asking?.path == two && s.card?.path != two, s.asking?.path ?? "nothing")
    if let c = s.asking { let g = all.guess(c); check("and says why", g.dap?.id == q2 && g.why?.contains("Gym Echo") == true, g.why ?? "no reason"); s.asking = nil; s.claim(c, for: d.id) }
    await written()
    check("the answer puts the file right", text(file2) == mine && all.current == d.id, text(file2))
    // a card from another computer
    var gone = all.dap; let kept = gone.cards; gone.cards = []; all.keep(gone); s.follow(); await s.note(); await plug(nil)
    try? mine.replacingOccurrences(of: d.id, with: "from-another-computer").write(to: file2, atomically: true, encoding: .utf8)
    all.load(q2); s.follow(); await plug(two); await written()
    check("a DAP with the same name and model gets its card without asking", s.asking == nil && all.owner(kept[0])?.id == d.id && all.current == d.id, all.dap.name)
    // unlinking
    gone = all.dap; gone.cards = []; all.keep(gone); s.follow(); await s.note()
    check("unlinking takes the file off", text(file2).isEmpty && !all.dap.cards.contains(kept[0]))
    await plug(nil); await plug(two)
    check("and the card asks again", s.asking?.path == two)
    // a card the app had down for the wrong player, like one linked before there was a file
    if let c = s.asking { s.asking = nil; all.give(c, to: d.id, sure: false) }
    try? FileManager.default.createDirectory(atPath: two + "/.q2", withIntermediateDirectories: true)
    await plug(nil); all.load(q2); s.follow(); await plug(two)
    check("a Q2's folder on a card that's down for another player asks", s.asking?.path == two && all.current == q2 && text(file2).isEmpty)
    if let c = s.asking { let g = all.guess(c); check("and suggests the Q2", g.dap?.id == q2 && g.why?.contains("Gym Echo") == true, g.why ?? "no reason"); s.asking = nil; s.claim(c, for: d.id) }
    await written()
    await plug(nil); await plug(two)
    check("the answer beats the folder", s.asking == nil && all.current == d.id && s.card?.path == two)
    // a DAP that isn't saved here
    let c0 = Card(id: "new", name: "X", path: "/nowhere", fs: "exfat", free: 1, total: 1, locked: false, connected: true, seen: 0, settings: nil, unfinished: nil, tag: .init(id: "abcdefgh-1", name: "Car", model: "echo-mini", firmware: "", copied: false))
    let made = all.fresh(for: c0)
    check("a DAP that's only on the card can be added from it", all.unsure(c0) && made.id == "abcdefgh-1" && made.name == "Car" && made.model == "echo-mini" && all.guess(c0).dap == nil, made)
    let again = Daps()
    check("everything is remembered", again.list == all.list && again.current == all.current)
    all.remove(d.id); s.follow()
    check("removing a DAP loads the other", all.list.count == 1 && all.current == q2 && all.options == ["--size", "320", "--feat", "off"])
    all.remove(q2); check("the last one stays", all.list.count == 1)
    await plug(nil); await plug(two)
    check("its card asks again", s.asking?.path == two)
    if let c = s.asking { all.ignore(c); s.asking = nil }
    await s.note(); check("a drive that isn't a DAP loses the file", text(file2).isEmpty)
    await plug(nil); await plug(two)
    check("a drive that isn't a DAP is left alone", s.asking == nil && s.card?.path != two)
    check("no error is shown", s.error == nil, s.error ?? "")
    u.removePersistentDomain(forName: id)
}
