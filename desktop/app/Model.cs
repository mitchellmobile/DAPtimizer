using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace DAPtimizer;

public record Change(string Kind, string Title, string Detail);

public record Album(string Id, string[] Keys, int Discs, string Base, string Title, string Artist, int Tracks, Change[] Changes, string[] Warnings, string? Thumb, string[] Songs,
    bool NoCover, string[] Apart, string? Whole)  // Apart: the discs that belong together, itself included, but show as separate albums
{
    public bool NeedsWork => Changes.Length > 0;
    public bool IsReady => !NeedsWork && Warnings.Length == 0;
}

public record PlaylistFormat(string Id, string Name, string Folder, string Style, int Max, int Folders, string Note, string? Ext = null)
{
    public bool Works => Folder != "";
    public override string ToString() => Name;
}

public record Player(string Id, string Maker, string Name, string Screen, int Cover, bool? Tidy, string Note, PlaylistFormat[] Playlists, Firmwares? Firmware = null, bool? Tested = null)
{
    public override string ToString() => Name;
    /// The name without the company in front, for a list that only has that company's players. "Android with Poweramp" stays whole.
    public string Short => Name.StartsWith(Maker + " ") && !char.IsLower(Name[Maker.Length + 1]) ? Name[(Maker.Length + 1)..] : Name;
    /// What to say when nobody has tried its settings on a real one yet.
    public string? Untested => Tested == true ? null : "Not yet tested on a real player.";
    static Player[]? all;
    public static Player[] All => all ??= Json.Read<Player[]>(File.ReadAllText(Path.Combine(Engine.Folder, "players.json"))) ?? [];
}

public record Skipped(string Path, string Reason);
public record Report(int Changed, int Covers, string[] Problems, bool Stopped, bool Undone);

public enum Page { All, Needs, Ready, Attention, Skipped, Artist, NewPlaylist, ImportList, Playlist, Sync, DapMusic, DapLists, Gather, Options }

/// What the window shows. `Name` is the artist, or the file of a playlist.
public record Filter(Page Page, string Name = "")
{
    /// The pages behind the tiles of Music health.
    public bool IsHealth => Page is Page.All or Page.Needs or Page.Ready or Page.Attention or Page.Skipped;
    /// Sync DAP and the two pages under it.
    public bool IsDap => Page is Page.Sync or Page.DapMusic or Page.DapLists;
    public bool IsPlaylist => Page is Page.NewPlaylist or Page.ImportList or Page.Playlist;
    public static readonly Filter All = new(Page.All), Needs = new(Page.Needs), New = new(Page.NewPlaylist), Import = new(Page.ImportList), Sync = new(Page.Sync), DapMusic = new(Page.DapMusic), DapLists = new(Page.DapLists), Gather = new(Page.Gather), Options = new(Page.Options);
}

public record Song(string Path, string Title, string Artist, string Album, string By, string[] Genres, int Year, int Secs, int Disc, int Track, string Key, double? Depth, int Prefer, long Bytes = 0, double? Hit = null)
{
    public string Folder => Path.Contains('/') ? Path[..Path.LastIndexOf('/')] : "";
    public string AlbumKey => By + "\u0001" + Album;
}

public record SavedList(string Name, string File, string[] Paths, string[] Missing);

/// One song in a playlist being made. The same song can be in there twice, so each has its own identity.
public class Entry(Song song) { public Song Song { get; } = song; }

public class Draft
{
    public string Name = "";
    public List<Entry> Entries = [];
    public string[] Missing = [];
    public string? File;
}

public record SongInfo(string Path, string File, string Title, int Secs, int Disc, int Track, string[][] Tags, string[][] More, string[] Notes)
{
    public string Value(string k) => Tags.FirstOrDefault(t => t[0] == k)?[^1] ?? "";
}

/// An artist, album or song on its way somewhere else.
public record Move(string[] Songs, string Name, string From, string? To = null, bool Song = false)
{
    public static Move Of(Album a) => new(a.Songs, a.Title == "" ? "Unknown Album" : a.Title, a.Artist);
}

public record CardSettings(string? Firmware, string? Layout, string[]? Picks, bool? Playlists, bool? Remove, bool? Verify, bool? Update, bool? Log, bool? Auto, bool? Bring);
/// A sync that was cut short.
public record Unfinished(int Left, string[] Only, string? Firmware)
{
    public string Text => $"The last sync stopped with {Say.Plural(Left, "file")} left";
}

/// What the small file on a card says about whose it is. Copied: the file came from another card.
public record CardTag(string Id, string Name, string Model, string Firmware, bool Copied);

/// Looks is the model that left its own folder on the card.
public record Card(string Id, string Name, string Path, string Fs, long Free, long Total, bool Locked, bool Connected, double Seen, CardSettings? Settings, Unfinished? Unfinished = null, CardTag? Tag = null, string? Looks = null)
{
    public override string ToString() => Name + (Connected ? "" : " (not connected)");
}

public record PlanRow(string Name, int New, int Updated, long Bytes);

public class SyncPlan
{
    public string Layout = "";
    public int New, Updated, Same, Other, Extras, Remove, Total, Over, Theirs, Kept;
    public string[] Removed = [], Replaced = [];
    public (string Name, int Short)[] Playlists = [];
    public PlanRow[] Albums = [];
    public string[][] Skipped = [], Cant = [], Doubt = [];  // Cant is left out, Doubt is copied
    public long Bytes, Short;
    public bool Fits = true, Approved;
    public bool Work => New + Updated + Extras + Remove + Playlists.Length > 0;
}

/// What was on a player when it was last connected, against the library and the choices of today.
public class SyncLog
{
    public DateTime Seen;
    public int Songs, New, Changed, Leaving;
    public Dictionary<string, string> States = [];
    public string[] Lists = [];
    public string[][] Others = [];
    public Dictionary<string, string> Synced = [];  // playlists on the player: "on", or "changed" if the one in the library is different now
    public Dictionary<string, string> Why = [];  // why a playlist isn't synced
    public string[] Stuck = [];  // those that can't be, not even by themselves
    public int Here => States.Values.Count(v => v != "new");  // songs of the library that are on it
    public int ListsHere => Synced.Values.Count(v => v == "on");
    /// Whether a song of the library is on the player.
    public bool Has(string path) => States.GetValueOrDefault(path) is { } v && v != "new";
    public bool Waiting => New + Changed + Leaving + Lists.Length > 0;
    public string Text
    {
        get
        {
            var t = new List<string>();
            if (New > 0) t.Add(Say.Plural(New, "new song"));
            if (Changed > 0) t.Add(Say.Plural(Changed, "changed song"));
            if (Leaving > 0) t.Add(Say.Plural(Leaving, "file") + " to remove");
            if (Lists.Length > 0) t.Add(Say.Plural(Lists.Length, "playlist"));
            return t.Count == 0 ? "Nothing waiting to sync" : Say.List(t) + " waiting to sync";
        }
    }
    /// The same in a few words, for the bar at the bottom.
    public string Brief
    {
        get
        {
            var n = New + Changed + Leaving; string[] t = [.. n > 0 ? [Say.Plural(n, "song")] : Array.Empty<string>(), .. Lists.Length > 0 ? [Say.Plural(Lists.Length, "playlist")] : Array.Empty<string>()];
            return t.Length == 0 ? "Nothing waiting to sync" : string.Join(" and ", t) + " to sync";
        }
    }
}

public record SyncDone(int New, int Updated, int Removed, int Playlists, string[] Problems, bool Stopped, string After, int Held);
public record FoundAlbum(string By, string Name, string[] Paths, string[] Titles, long Bytes) { public string Id => By + "\u0001" + Name; }
public record Found(FoundAlbum[] Albums, int Have, int Unreadable, long Free);
public record Brought(int New, string[] Problems, bool Stopped);

public static class Json
{
    static readonly JsonSerializerOptions options = new() { PropertyNameCaseInsensitive = true, NumberHandling = JsonNumberHandling.AllowReadingFromString };
    public static T? Read<T>(string s) => JsonSerializer.Deserialize<T>(s, options);
    public static T? As<T>(this JsonElement e) => e.Deserialize<T>(options);
    public static string Write(object o) => JsonSerializer.Serialize(o);
    static bool Has(this JsonElement e, string k, out JsonElement v) { v = default; return e.ValueKind == JsonValueKind.Object && e.TryGetProperty(k, out v) && v.ValueKind != JsonValueKind.Null; }
    public static string Str(this JsonElement e, string k) => e.Has(k, out var v) ? v.ToString() : "";
    public static int Int(this JsonElement e, string k) => (int)e.Num(k);
    public static long Long(this JsonElement e, string k) => (long)e.Num(k);
    public static double Num(this JsonElement e, string k) => e.Has(k, out var v) && v.ValueKind == JsonValueKind.Number ? v.GetDouble() : 0;
    public static bool Yes(this JsonElement e, string k) => e.Has(k, out var v) && v.ValueKind == JsonValueKind.True;
    public static string[] Strs(this JsonElement e, string k) => e.Has(k, out var v) ? v.As<string[]>() ?? [] : [];
    public static string[][] Lists(this JsonElement e, string k) => e.Has(k, out var v) ? v.As<string[][]>() ?? [] : [];
    public static IEnumerable<JsonElement> Items(this JsonElement e, string k) => e.Has(k, out var v) && v.ValueKind == JsonValueKind.Array ? v.EnumerateArray() : [];
}

/// Words, numbers and sorting the way people expect them.
public static class Say
{
    public static readonly IComparer<string> Order = Comparer<string>.Create((a, b) => CultureInfo.CurrentCulture.CompareInfo.Compare(a, b, CompareOptions.IgnoreCase | CompareOptions.NumericOrdering));
    public static bool Has(string text, string find) => CultureInfo.CurrentCulture.CompareInfo.IndexOf(text, find, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) >= 0;
    public static string Plural(int n, string word) => $"{n:N0} {word}{(n == 1 ? "" : "s")}";
    public static string List(IReadOnlyList<string> t) => t.Count < 2 ? string.Concat(t) : t.Count == 2 ? $"{t[0]} and {t[1]}" : string.Join(", ", t.SkipLast(1)) + ", and " + t[^1];
    public static string Size(long n)
    {
        string[] units = ["bytes", "KB", "MB", "GB", "TB"];
        double v = n; var i = 0;
        while (v >= 1024 && i < 4) { v /= 1024; i++; }  // the way File Explorer counts
        return i == 0 ? $"{n} bytes" : $"{v.ToString(v < 10 ? "0.##" : v < 100 ? "0.#" : "0")} {units[i]}";
    }
    public static string Clock(int secs) => $"{secs / 60}:{secs % 60:00}";
    public static string Duration(int secs) { var m = (int)Math.Round(secs / 60.0); return m < 60 ? $"{m} min" : $"{m / 60} hr" + (m % 60 > 0 ? $" {m % 60} min" : ""); }
    public static string When(DateTime d) => d.ToString("d MMM yyyy", CultureInfo.CurrentCulture) + ", " + d.ToString("t", CultureInfo.CurrentCulture);
}
