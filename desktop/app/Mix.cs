using System.Text.RegularExpressions;

namespace DAPtimizer;

/// Chooses songs for a playlist. No window code here, so it can be tested by itself.
public class Recipe
{
    public HashSet<string> Artists = [], Genres = [];
    public string From = "", To = "";
    public bool ByTime, InOrder, SkipVersions = true, SkipShort = true;
    public int Count = 25, Minutes = 60, PerArtist = 3;
    public double Depth = 0.5;
    /// How far the slider is from the middle, 0 to 1. Near the middle popularity is ignored.
    public double Pull => Math.Max(0, Math.Abs(Depth - 0.5) * 2 - 0.1) / 0.9;
    public bool UsesDepth => Pull > 0;
    /// All the way at Hits the biggest songs are taken in order. Anywhere else there's some chance in it.
    public bool OnlyHits => Depth <= 0.05;
    public Recipe Copy() => (Recipe)MemberwiseClone();
}

public static partial class Mix
{
    const RegexOptions I = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
    [GeneratedRegex(@"[\(\[][^\)\]]*\b(live|remix|mix|instrumental|a ?cappella|demo|karaoke|alternate|rehearsal|take|outtakes?|rmx)\b|\s[-–]\s.*\b(live|remix|instrumental|demo)\b", I)] private static partial Regex VersionTitle();
    [GeneratedRegex(@"\blive (at|in|from|on)\b|[\(\[]live\b|\bunplugged\b|^live$|\balive \d{4}", I)] private static partial Regex VersionAlbum();
    [GeneratedRegex(@"\b(intro|outro|skit|interlude)\b", I)] private static partial Regex Filler();

    public static bool IsVersion(Song s) => VersionTitle().IsMatch(s.Title) || VersionAlbum().IsMatch(s.Album);
    public static bool IsFiller(Song s) => s.Secs is < 60 or > 1200 || Filler().IsMatch(s.Title);

    /// One copy of each song that fits the choices.
    public static List<Song> Eligible(IEnumerable<Song> songs, Recipe r)
    {
        int from = int.TryParse(r.From, out var a) ? a : 0, to = int.TryParse(r.To, out var b) ? b : 0;
        var best = new Dictionary<string, Song>();
        foreach (var s in songs)
        {
            if (r.Artists.Count > 0 && !r.Artists.Contains(s.Artist)) continue;
            if (r.Genres.Count > 0 && !s.Genres.Any(r.Genres.Contains)) continue;
            if (from > 0 && s.Year < from) continue;
            if (to > 0 && (s.Year == 0 || s.Year > to)) continue;
            if (r.SkipShort && IsFiller(s) || r.SkipVersions && IsVersion(s)) continue;
            if (best.TryGetValue(s.Key, out var other) && other.Prefer < s.Prefer) continue;
            best[s.Key] = s;
        }
        return [.. (r.UsesDepth ? RightDepth([.. best.Values], r) : best.Values).OrderBy(s => s.Path, StringComparer.Ordinal)];
    }

    /// The songs near the slider's end. An artist who was chosen always keeps some, even without a song that fits.
    static IEnumerable<Song> RightDepth(Song[] songs, Recipe r)
    {
        var reach = r.Pull * 0.6; var deep = r.Depth > 0.5;
        bool Fits(Song s) => s.Depth is { } d && (deep ? d >= reach : d <= 1 - reach);
        if (r.Artists.Count == 0 || songs.All(s => s.Depth == null)) return songs.Where(Fits);
        return songs.GroupBy(s => s.Artist).SelectMany(own =>
        {
            Song[] ranked = [.. own.Where(s => s.Depth != null)], good = [.. own.Where(Fits)];
            if (ranked.Length == 0) return own;  // Deezer has none of these
            if (r.OnlyHits) return ranked;  // taken in order, so the lesser ones only fill up
            return good.Length > 0 ? good : (IEnumerable<Song>)ranked.OrderBy(s => deep ? -s.Depth : s.Depth).Take(3);
        });
    }

    /// Every artist's biggest hit, then everyone's second and so on, the best-known artists first each time. Songs that aren't hits come last.
    public static IEnumerable<Song> Biggest(IEnumerable<Song> songs)
    {
        var turn = new Dictionary<string, int>();
        var rows = songs.OrderByDescending(s => s.Hit ?? 0).ThenBy(s => s.Depth ?? 1).ThenBy(s => s.Path, StringComparer.Ordinal).Select(s =>
        {
            var n = turn.GetValueOrDefault(s.Artist); turn[s.Artist] = n + 1;
            return (s, lesser: n > 0 && (s.Depth ?? 1) > 0.4, n);
        }).ToList();
        return rows.OrderBy(x => x.lesser).ThenBy(x => x.n).Select(x => x.s);
    }

    public static List<Song> Pick(IEnumerable<Song> pool, Recipe r, int maxSongs, int maxFolders, Random g)
    {
        var drawn = r.OnlyHits ? Biggest(pool) : pool.Select(s =>
        {
            var d = s.Depth ?? 0.5;
            var w = r.UsesDepth ? Math.Pow(Math.Max(0.02, r.Depth > 0.5 ? d : 1 - d), r.Pull * 5) : 1;
            return (s, score: -Math.Log(1 - g.NextDouble()) / w);
        }).OrderBy(x => x.score).Select(x => x.s);
        if (r.Artists.Count > 1)  // everyone who was chosen gets a song before anyone gets a second
        {
            var seen = new HashSet<string>();
            drawn = drawn.ToList().Select(s => (s, again: !seen.Add(s.Artist))).ToList().OrderBy(x => x.again).Select(x => x.s);
        }
        int limit = maxSongs > 0 ? maxSongs : int.MaxValue, goal = r.Minutes * 60, total = 0;
        var picked = new List<Song>(); var artists = new Dictionary<string, int>(); var folders = new HashSet<string>();
        foreach (var s in drawn)
        {
            if (picked.Count >= limit || (r.ByTime ? total >= goal - 60 : picked.Count >= r.Count)) break;
            if (r.ByTime && total + s.Secs > goal + 60) continue;
            var n = artists.GetValueOrDefault(s.Artist);
            if (r.PerArtist > 0 && r.Artists.Count != 1 && n >= r.PerArtist) continue;
            if (maxFolders > 0 && folders.Count >= maxFolders && !folders.Contains(s.Folder)) continue;
            picked.Add(s); total += s.Secs; artists[s.Artist] = n + 1; folders.Add(s.Folder);
        }
        return r.InOrder ? [.. picked.OrderBy(s => s.Year).ThenBy(s => s.Album, StringComparer.Ordinal).ThenBy(s => s.Disc).ThenBy(s => s.Track).ThenBy(s => s.Path, StringComparer.Ordinal)] : Spread(picked, g);
    }

    /// Mixes the songs so the same artist doesn't play twice in a row when that can be avoided.
    public static List<Song> Spread(List<Song> songs, Random g)
    {
        var shuffled = songs.ToArray(); g.Shuffle(shuffled);
        var left = shuffled.GroupBy(s => s.Artist).ToDictionary(x => x.Key, x => new Stack<Song>(x));
        var picked = new List<Song>();
        while (picked.Count < songs.Count)
        {
            int rest = songs.Count - picked.Count; var last = picked.LastOrDefault()?.Artist;
            var names = left.Keys.Where(n => n != last).Order(StringComparer.Ordinal).ToList();
            var name = names.FirstOrDefault(n => left[n].Count * 2 > rest);
            if (name == null)
            {
                var at = g.Next(Math.Max(1, names.Sum(n => left[n].Count)));  // by songs left, so big and small artists are spread evenly
                foreach (var n in names) { if (at < left[n].Count) { name = n; break; } at -= left[n].Count; }
                name ??= last!;
            }
            picked.Add(left[name].Pop());
            if (left[name].Count == 0) left.Remove(name);
        }
        return picked;
    }
}
