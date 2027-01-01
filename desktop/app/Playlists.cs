using System.Text;
using System.Text.Json;
using Words = DAPtimizer.Say;

namespace DAPtimizer;

public class Notice(string text, Action? undo) { public string Text => text; public Action? Undo => undo; }

public class PlaylistStore
{
    public Song[] Songs = [];
    public Genre[] Genres = [];  // broad ones, with their kinds
    SavedList[] saved = [];
    /// A playlist that was changed isn't up to date on the player anymore, so what's known about that is read again.
    public SavedList[] Saved { get => saved; private set { saved = value; if (App.Cards is { Busy: null, Plan: null } c) c.Refresh(); } }
    public int Unknown;
    public bool Loaded, LookingUp;
    public string? Busy;  // what it is doing, or null
    public double? Progress;
    public Recipe Recipe = new();
    public string Pasted = "";
    public Notice? Notice;
    /// Goes up whenever a playlist being made changes.
    public int Edits;
    readonly Dictionary<Filter, Draft> drafts = [];
    readonly HashSet<string> waiting = [];  // playlists about to be saved
    Dictionary<string, Song> byPath = [];
    string? library;
    Action? stop;
    bool again;
    string? running;  // the library the current job is for
    int visit;        // goes up when another library is chosen, so late answers can be told apart
    bool reading;     // the current job only reads, so it can be cut short

    record Got(Song[] Songs, Genre[] Genres, SavedList[] Saved, int Unknown, bool Reached);

    public static (string Name, int Count)[] Counts(IEnumerable<string> l) => [.. l.GroupBy(x => x).Select(g => (g.Key, g.Count())).OrderBy(x => x.Key, Words.Order)];
    public Draft Draft(Filter f) => drafts.GetValueOrDefault(f) ?? new();
    Draft Edit(Filter f) { Edits++; App.Changed(); return drafts.TryGetValue(f, out var d) ? d : drafts[f] = new(); }

    public async Task Load(bool lookUp = false)
    {
        var folder = App.Store.Folder;
        if (folder == null) return;
        if (folder != library)
        {
            Songs = []; Genres = []; Saved = []; byPath = []; drafts.Clear(); Edits++; Recipe = new(); Loaded = false; Pasted = ""; library = folder;
            visit++; running = null; again = false;
            if (reading) stop?.Invoke();
            App.Changed();
        }
        if (Busy != null && running == folder) { again |= !lookUp; return; }  // read once more when this is done
        while (Busy != null)  // a job on the library that was open before
        {
            await Task.Delay(50);
            if (running == folder) return;
        }
        if (folder != library) return;
        var mine = visit;
        LookingUp = lookUp; reading = true;
        var offline = false;
        var failure = await Run(lookUp ? "Looking up popularity" : "Reading your songs", [lookUp ? "popularity" : "songs"], e =>
        {
            if (e.Str("type") != "songs" || e.As<Got>() is not { } g || folder != App.Store.Folder) return;
            DAPtimizer.Genres.Keep(Recipe.Genres, Genres, g.Genres); Genres = g.Genres;
            Songs = g.Songs; Saved = [.. g.Saved.OrderBy(s => s.Name, Words.Order)]; Unknown = g.Unknown; Loaded = true; offline = !g.Reached;
            byPath = g.Songs.DistinctBy(s => s.Path).ToDictionary(s => s.Path);
            foreach (var d in drafts.Values) d.Entries = [.. d.Entries.Select(x => byPath.TryGetValue(x.Song.Path, out var s) ? new Entry(s) : null).OfType<Entry>()];
            Edits++;
            Open(App.Store.Filter);
        });
        if (mine != visit) return;
        LookingUp = reading = false;
        App.Changed();
        if (again) { again = false; await Load(); }
        else if (failure != null && failure != App.Store.Unavailable && folder == App.Store.Folder && Loaded) await App.Tell(failure);
        else if (offline) await App.Tell("Deezer can't be reached right now. Try again later.");
    }

    public void Stop() => stop?.Invoke();

    public void Open(Filter f)
    {
        if (f.Page != Page.Playlist || drafts.ContainsKey(f) || Saved.FirstOrDefault(s => s.File == f.Name) is not { } s) return;
        drafts[f] = new() { Name = s.Name, Entries = Entries(s.Paths), Missing = s.Missing, File = s.File };
        Edits++;
    }

    List<Entry> Entries(IEnumerable<string> paths) => [.. paths.Where(byPath.ContainsKey).Select(p => new Entry(byPath[p]))];

    public void Make(Filter f)
    {
        var format = App.Format;
        Edit(f).Entries = [.. Mix.Pick(Mix.Eligible(Songs, Recipe), Recipe, format?.Max ?? 0, format?.Folders ?? 0, Random.Shared).Select(s => new Entry(s))];
    }

    /// Trades one song for another that fits the same choices.
    public void Swap(Entry e, Filter f)
    {
        var d = Draft(f); var i = d.Entries.IndexOf(e);
        if (i < 0) return;
        var used = d.Entries.Select(x => x.Song.Key).ToHashSet();
        var one = Recipe.Copy(); one.Count = 1; one.ByTime = false; one.PerArtist = 0;
        var pool = Mix.Eligible(Songs, Recipe).Where(s => !used.Contains(s.Key));
        if (Recipe.PerArtist > 0 && Recipe.Artists.Count != 1)
        {
            var n = d.Entries.Where(x => x != e).GroupBy(x => x.Song.Artist).ToDictionary(g => g.Key, g => g.Count());
            pool = pool.Where(s => n.GetValueOrDefault(s.Artist) < Recipe.PerArtist);
        }
        if (Recipe.Artists.Count > 1 && !d.Entries.Any(x => x != e && x.Song.Artist == e.Song.Artist))  // the only song of an artist who was chosen
        {
            Song[] same = [.. pool.Where(s => s.Artist == e.Song.Artist)];
            if (same.Length > 0) pool = same;
        }
        if (Recipe.OnlyHits) { pool = Mix.Biggest(pool).Take(10); one.Depth = 0.5; }  // any of the next biggest, or two swaps would only trade back
        if (Mix.Pick(pool, one, 0, 0, Random.Shared).FirstOrDefault() is { } s) Edit(f).Entries = [.. d.Entries.Select((x, k) => k == i ? new Entry(s) : x)];
        else Say("No other song fits these choices.");
    }

    public void Rename(Filter f, string name) { if (Draft(f).Name != name) Edit(f).Name = name; }
    public void Remove(Filter f, Entry e) => Edit(f).Entries = [.. Draft(f).Entries.Where(x => x != e)];
    public void Append(Filter f, Song s) => Edit(f).Entries = [.. Draft(f).Entries, new(s)];
    public void Shift(Filter f, Entry e, int to)
    {
        var l = Draft(f).Entries.ToList(); var from = l.IndexOf(e);
        if (from < 0) return;
        l.RemoveAt(from);
        l.Insert(Math.Clamp(from < to ? to - 1 : to, 0, l.Count), e);
        Edit(f).Entries = l;
    }

    public async Task Match(string? fallbackName = null)
    {
        var failure = await Engine.WithFile(Pasted, "txt", file => Run("Finding the songs", ["import", "--list", file], e =>
        {
            if (e.Str("type") != "matched") return;
            var name = e.Str("name");
            drafts[Filter.Import] = new() { Name = name == "" ? fallbackName ?? "" : name, Entries = Entries(e.Strs("paths")), Missing = e.Strs("missing") };
            Edits++;
        }));
        if (failure != null) await App.Tell(failure);
    }

    /// Saves the playlist, asking first when that would replace another one. Returns it once it's on disk.
    public async Task<SavedList?> Save(Filter f, bool quiet = false)
    {
        if (App.Format is not { } format || !drafts.TryGetValue(f, out var d)) return null;
        var renames = f.Page == Page.Playlist;
        var (file, exists, failure) = await Write(d, format, false, renames);
        if (exists)
        {
            if (await App.Ask("Replace this playlist?", $"There is already a playlist called {d.Name}.", ["Replace", "Cancel"]) != "Replace") return null;
            (file, _, failure) = await Write(d, format, true, renames);
        }
        if (file == null) { if (failure != null) await App.Tell(failure); return null; }
        var there = new Filter(Page.Playlist, file);
        if (f != there) drafts.Remove(there);
        d.File = file;
        d.Name = Path.GetFileNameWithoutExtension(file);  // some characters can't be in a file's name
        Edits++;
        await Load();
        if (renames && f != there)  // the old row, if it's still there, shows its own songs again
        {
            drafts.Remove(f);
            Open(there);
            if (App.Store.Filter == f) App.Store.Filter = there;
        }
        if (!quiet && await App.Ask("Playlist saved", "It's in your music folder. " + format.Note, ["OK", Computer.ShowWord]) == Computer.ShowWord) Computer.Reveal(Computer.Full(library, file));
        return Saved.FirstOrDefault(s => s.File == file);
    }

    async Task<(string? File, bool Exists, string? Failure)> Write(Draft d, PlaylistFormat format, bool replace, bool rename = false)
    {
        string? ok = null; var exists = false;
        var ask = Json.Write(new { name = d.Name, paths = d.Entries.Select(e => e.Song.Path), format = format.Id, replace, old = d.File ?? "", rename });
        var failure = await Engine.WithFile(ask, "json", file => Run("Saving", ["save", "--list", file], e =>
        {
            if (e.Str("type") == "exists") exists = true;
            if (e.Str("type") == "saved") ok = e.Str("file");
        }));
        return (ok, exists, failure);
    }

    public async Task Trash(SavedList s)
    {
        if (await App.Ask($"Move {s.Name} to the {Computer.Bin}?", "Only the playlist is removed. Its songs stay in your library.", ["Move to " + Computer.Bin, "Cancel"]) != "Move to " + Computer.Bin) return;
        var f = new Filter(Page.Playlist, s.File);
        if (Computer.Recycle(Computer.Full(library, s.File)) is { } why) { await App.Tell(why); return; }
        if (App.Store.Filter == f) App.Store.Filter = Filter.New;
        Saved = [.. Saved.Where(x => x != s)]; drafts.Remove(f);
        App.Changed();
    }

    // ---------- adding songs from anywhere in the app ----------

    /// `paths` are full paths, or paths inside the library. Saved playlists are written right away when that can't lose anything.
    public void Add(IEnumerable<string> paths, Filter f, int? at = null)
    {
        if (!Loaded || library == null) { Say("Your songs are still being read. Try again in a moment."); return; }
        Open(f);
        var now = Draft(f);
        var asked = paths.Select(p => byPath.GetValueOrDefault(Computer.Rel(library, p))).OfType<Song>().ToList();
        var have = now.Entries.Select(e => e.Song.Key).ToHashSet();
        var added = asked.Where(s => have.Add(s.Key)).Select(s => new Entry(s)).ToList();
        var file = f.Page == Page.Playlist ? f.Name : null;
        var name = file == null ? "the new playlist" : Saved.FirstOrDefault(s => s.File == file)?.Name ?? now.Name;
        if (added.Count == 0) { Say(asked.Count == 0 ? "Those songs can't go in a playlist." : $"Already in {name}."); return; }
        // Only what is on disk already may be saved without asking.
        var settled = file != null && (waiting.Contains(file) || Saved.FirstOrDefault(s => s.File == file)?.Paths.SequenceEqual(now.Entries.Select(e => e.Song.Path)) == true);
        var l = now.Entries.ToList();
        l.InsertRange(Math.Min(at ?? l.Count, l.Count), added);
        Edit(f).Entries = l;
        var skipped = asked.Count - added.Count;
        var text = $"Added {Words.Plural(added.Count, "song")} to {name}." + (skipped > 0 ? $" {skipped} already there." : "");
        void Back() { if (drafts.ContainsKey(f)) Edit(f).Entries = [.. Draft(f).Entries.Where(e => !added.Contains(e))]; }  // it may have been renamed or closed since
        if (file == null) { Say(text + " Give it a name and save it when you're done.", Back); return; }
        if (!settled || now.Missing.Length > 0 || App.Format is not { Works: true } format || file != $"{format.Folder}/{now.Name}.{format.Ext ?? "m3u"}") { Say(text + " Open it and click Save to keep the change.", Back); return; }
        Say(text, () => { Back(); Keep(f, file, format); });
        Keep(f, file, format);
    }

    /// Saves a playlist quietly. Adding again while it waits goes into the same save.
    async void Keep(Filter f, string file, PlaylistFormat format)
    {
        if (!waiting.Add(file)) return;
        while (Busy != null) await Task.Delay(100);
        waiting.Remove(file);
        if (!drafts.TryGetValue(f, out var d)) return;
        string[] paths = [.. d.Entries.Select(e => e.Song.Path)];
        var (ok, _, failure) = await Write(d, format, true);
        if (ok == file) Saved = [.. Saved.Select(s => s.File == file ? new SavedList(d.Name, file, paths, []) : s)];
        else Say($"{d.Name} couldn't be saved. " + (failure ?? "Open it and click Save."));
        App.Changed();
    }

    public async void Say(string text, Action? undo = null)
    {
        var n = Notice = new(text, undo);
        App.Changed();
        await Task.Delay(undo == null ? 4000 : 8000);
        if (Notice == n) { Notice = null; App.Changed(); }
    }

    async Task<string?> Run(string what, string[] args, Action<JsonElement> handle)
    {
        if (library == null) return null;
        var mine = visit;
        while (Busy != null) await Task.Delay(100);
        if (mine != visit) return null;  // another library was chosen since
        Busy = what; Progress = null; running = library; App.Changed();
        var failure = await Engine.Run("playlists.py", library, args, s => stop = s, e =>
        {
            if (mine != visit) return;
            if (e.Str("type") != "progress") { handle(e); return; }
            Busy = e.Str("text");
            Progress = e.Num("total") > 0 ? e.Num("n") / e.Num("total") : null;
            App.Changed();
        });
        stop = null; Busy = null; Progress = null; running = null;
        if (mine != visit) { reading = LookingUp = false; failure = null; }
        App.Changed();
        return failure;
    }
}
