namespace DAPtimizer;

// Broad genres for a new playlist, each with its own kinds. The engine sorts them (genres.py); the tags in the music files stay as they are.

/// One genre inside a broad one, with every way the files write it.
public record GenreKind(string Name, int Songs, string[] Tags);

public record Genre(string Name, int Songs, GenreKind[] Kinds)
{
    public IEnumerable<string> Tags => Kinds.SelectMany(k => k.Tags);
}

public static class Genres
{
    /// What the button says: the one genre that's chosen, or how many are.
    public static string Label(Genre[] genres, HashSet<string> chosen)
    {
        if (chosen.Count == 0) return "All";
        string[] names = [.. genres.SelectMany(g => chosen.IsSupersetOf(g.Tags) ? [g.Name] : g.Kinds.Where(k => chosen.IsSupersetOf(k.Tags)).Select(k => k.Name == "General" ? g.Name + ", general" : k.Name))];
        return names.Length == 1 ? names[0] : $"{names.Length} chosen";
    }

    /// The genres with this in their name. A broad one that fits keeps all its kinds, any other only the kinds that fit.
    public static IEnumerable<Genre> Found(Genre[] genres, string? text)
    {
        var t = (text ?? "").Trim();
        return t == "" ? genres : genres.Select(g => Say.Has(g.Name, t) ? g : g with { Kinds = [.. g.Kinds.Where(k => k.Tags.Append(k.Name).Any(x => Say.Has(x, t)))] }).Where(g => g.Kinds.Length > 0);
    }

    /// What stays chosen after the songs were read again. A whole broad genre stays whole, and genres that are gone don't count.
    public static void Keep(HashSet<string> chosen, Genre[] old, Genre[] now)
    {
        var whole = old.Where(g => chosen.IsSupersetOf(g.Tags)).Select(g => g.Name).ToHashSet();
        string[] stay = [.. now.SelectMany(g => whole.Contains(g.Name) ? g.Tags : g.Tags.Where(chosen.Contains))];
        chosen.Clear(); chosen.UnionWith(stay);
    }
}
