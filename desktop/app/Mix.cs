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
        var reach = r.Pull * 0.6;
        var best = new Dictionary<string, Song>();
        foreach (var s in songs)
        {
            if (r.Artists.Count > 0 && !r.Artists.Contains(s.Artist)) continue;
            if (r.Genres.Count > 0 && !s.Genres.Any(r.Genres.Contains)) continue;
            if (from > 0 && s.Year < from) continue;
            if (to > 0 && (s.Year == 0 || s.Year > to)) continue;
            if (r.UsesDepth && (s.Depth is not { } d || (r.Depth > 0.5 ? d < reach : d > 1 - reach))) continue;
            if (r.SkipShort && IsFiller(s) || r.SkipVersions && IsVersion(s)) continue;
            if (best.TryGetValue(s.Key, out var other) && other.Prefer < s.Prefer) continue;
            best[s.Key] = s;
        }
        return [.. best.Values.OrderBy(s => s.Path, StringComparer.Ordinal)];
    }

    /// The biggest hits first.
    public static IEnumerable<Song> Biggest(IEnumerable<Song> songs) => songs.OrderByDescending(s => s.Hit ?? 0).ThenBy(s => s.Depth ?? 1).ThenBy(s => s.Path, StringComparer.Ordinal);

    public static List<Song> Pick(IEnumerable<Song> pool, Recipe r, int maxSongs, int maxFolders, Random g)
    {
        var drawn = r.OnlyHits ? Biggest(pool) : pool.Select(s =>
        {
            var d = s.Depth ?? 0.5;
            var w = r.UsesDepth ? Math.Pow(Math.Max(0.02, r.Depth > 0.5 ? d : 1 - d), r.Pull * 5) : 1;
            return (s, score: -Math.Log(1 - g.NextDouble()) / w);
        }).OrderBy(x => x.score).Select(x => x.s);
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
