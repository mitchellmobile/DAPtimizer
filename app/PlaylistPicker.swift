import Foundation

// Chooses songs for a playlist. No window code here, so it can be tested by itself.

struct Song: Decodable, Identifiable, Hashable {
    let path, title, artist, album, by: String
    let genres: [String]
    let year, secs, disc, track: Int
    let key: String      // the same for every copy of a song
    let depth: Double?   // 0 is the artist's biggest hit, 1 the least played
    let prefer: Int      // lower is the better copy
    var hit: Double? = nil  // how big a hit it is next to other artists' songs, up to 1
    var bytes: Int64? = nil
    var version: Bool? = nil, filler: Bool? = nil   // worked out once when the songs are read, since looking takes long
    var id: String { path }
    var folder: String { (path as NSString).deletingLastPathComponent }
}

struct Recipe: Equatable {
    var artists: Set<String> = []  // once any are chosen, genres don't count
    var genres: Set<String> = []
    var from = "", to = ""
    var byTime = false
    var count = 25, minutes = 60
    var depth = 0.5
    var perArtist = 3
    var skipVersions = true, skipShort = true
    var inOrder = false

    /// How far the slider is from the middle, 0 to 1. Near the middle popularity is ignored.
    var pull: Double { max(0, abs(depth - 0.5) * 2 - 0.1) / 0.9 }
    var usesDepth: Bool { pull > 0 }
    /// All the way at Hits the biggest songs are taken in order. Anywhere else there's some chance in it.
    var onlyHits: Bool { depth <= 0.05 }
}

private func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

func isVersion(_ s: Song) -> Bool {
    has(s.title, #"[\(\[][^\)\]]*\b(live|remix|mix|instrumental|a ?cappella|demo|karaoke|alternate|rehearsal|take|outtakes?|rmx)\b"#)
        || has(s.title, #"\s[-–]\s.*\b(live|remix|instrumental|demo)\b"#)
        || has(s.album, #"\blive (at|in|from|on)\b|[\(\[]live\b|\bunplugged\b|^live$|\balive \d{4}"#)
}

func isFiller(_ s: Song) -> Bool { s.secs < 60 || s.secs > 1200 || has(s.title, #"\b(intro|outro|skit|interlude)\b"#) }

/// One copy of each song that fits the choices.
func eligible(_ songs: [Song], _ r: Recipe) -> [Song] {
    let from = Int(r.from) ?? 0, to = Int(r.to) ?? 0
    var best: [String: Song] = [:]
    for s in songs {
        if !r.artists.isEmpty && !r.artists.contains(s.artist) { continue }
        if r.artists.isEmpty && !r.genres.isEmpty && r.genres.isDisjoint(with: s.genres) { continue }
        if from > 0 && s.year < from { continue }
        if to > 0 && (s.year == 0 || s.year > to) { continue }
        if r.skipVersions && s.version ?? isVersion(s) { continue }
        if r.skipShort && s.filler ?? isFiller(s) { continue }
        if let b = best[s.key], b.prefer < s.prefer { continue }
        best[s.key] = s
    }
    let all = best.values.sorted { $0.path < $1.path }
    return r.usesDepth ? rightDepth(all, r) : all
}

/// The songs near the slider's end. An artist who was chosen always keeps some, even without a song that fits.
private func rightDepth(_ songs: [Song], _ r: Recipe) -> [Song] {
    let reach = r.pull * 0.6, deep = r.depth > 0.5
    let known = songs.filter { $0.depth != nil }, fits = known.filter { deep ? $0.depth! >= reach : $0.depth! <= 1 - reach }
    if r.artists.isEmpty { return fits }
    let ranked = Dictionary(grouping: known, by: \.artist), good = Dictionary(grouping: fits, by: \.artist)
    return Dictionary(grouping: songs, by: \.artist).flatMap { artist, own -> [Song] in
        guard let ranked = ranked[artist] else { return own }  // Deezer has none of these
        if r.onlyHits { return ranked }  // taken in order, so the lesser ones only fill up
        return good[artist] ?? Array(ranked.sorted { deep ? $0.depth! > $1.depth! : $0.depth! < $1.depth! }.prefix(3))
    }.sorted { $0.path < $1.path }
}

/// Every artist's biggest hit, then everyone's second and so on, the best-known artists first each time. Songs that aren't hits come last.
func biggest(_ songs: [Song]) -> [Song] {
    var turn: [String: Int] = [:]
    let rows = songs.sorted { ($1.hit ?? 0, $0.depth ?? 1, $0.path) < ($0.hit ?? 0, $1.depth ?? 1, $1.path) }.enumerated().map { i, s -> (Song, Int, Int, Int) in
        let n = turn[s.artist, default: 0]; turn[s.artist] = n + 1
        return (s, n > 0 && (s.depth ?? 1) > 0.4 ? 1 : 0, n, i)
    }
    return rows.sorted { ($0.1, $0.2, $0.3) < ($1.1, $1.2, $1.3) }.map { $0.0 }
}

func pick<G: RandomNumberGenerator>(_ pool: [Song], _ r: Recipe, maxSongs: Int, maxFolders: Int, using g: inout G) -> [Song] {
    var drawn = r.onlyHits ? biggest(pool) : pool.map { s -> (Song, Double) in
        let d = s.depth ?? 0.5, w = r.usesDepth ? pow(max(0.02, r.depth > 0.5 ? d : 1 - d), r.pull * 5) : 1
        return (s, -log(Double.random(in: 1e-9..<1, using: &g)) / w)
    }.sorted { $0.1 < $1.1 }.map { $0.0 }
    if r.artists.count > 1 {  // everyone who was chosen gets a song before anyone gets a second
        var seen: Set<String> = [], first: [Song] = [], rest: [Song] = []
        for s in drawn { if seen.insert(s.artist).inserted { first.append(s) } else { rest.append(s) } }
        drawn = first + rest
    }
    let limit = maxSongs > 0 ? maxSongs : Int.max, goal = r.minutes * 60
    var out: [Song] = [], total = 0, artists: [String: Int] = [:], folders: Set<String> = []
    for s in drawn {
        if out.count >= limit || (r.byTime ? total >= goal - 60 : out.count >= r.count) { break }
        if r.byTime && total + s.secs > goal + 60 { continue }
        if r.perArtist > 0 && r.artists.count != 1 && artists[s.artist, default: 0] >= r.perArtist { continue }
        if maxFolders > 0 && folders.count >= maxFolders && !folders.contains(s.folder) { continue }
        out.append(s); total += s.secs; artists[s.artist, default: 0] += 1; folders.insert(s.folder)
    }
    return r.inOrder ? out.sorted { ($0.year, $0.album, $0.disc, $0.track, $0.path) < ($1.year, $1.album, $1.disc, $1.track, $1.path) } : spread(out, using: &g)
}

/// Mixes the songs so the same artist doesn't play twice in a row when that can be avoided.
func spread<G: RandomNumberGenerator>(_ songs: [Song], using g: inout G) -> [Song] {
    var left = Dictionary(grouping: songs.shuffled(using: &g), by: \.artist), out: [Song] = []
    while out.count < songs.count {
        let rest = songs.count - out.count, last = out.last?.artist
        let names = left.keys.sorted().filter { $0 != last }
        let crowded = names.first { left[$0]!.count * 2 > rest }
        // Choose by songs left, so big and small artists are spread evenly
        let name = crowded ?? names.flatMap { n in Array(repeating: n, count: left[n]!.count) }.randomElement(using: &g) ?? last!
        out.append(left[name]!.removeLast())
        if left[name]!.isEmpty { left[name] = nil }
    }
    return out
}
