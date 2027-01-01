using System.Globalization;
using System.Text.Json;

namespace DAPtimizer;

public enum Phase { Scanning, Idle, Working }

/// Everything the window shows lives in these three. Lists are replaced, never edited in place, so a view can tell that they changed.
public static class App
{
    public static Library Store = new();
    public static PlaylistStore Lists = new();
    public static SyncStore Cards = new();
    public static GatherStore Places = new();
    /// Set while Settings is open, so its cards follow the theme too.
    public static Action? Themed;
    /// Asks the window to show what changed.
    public static Action Changed = () => { };
    /// Shows a question and returns the button that was clicked, or null.
    public static Func<string, string, string[], Task<string?>> Ask = (_, _, _) => Task.FromResult<string?>(null);
    public static Action<Report> ShowReport = _ => { };
    public static Action<Move> ShowMove = _ => { };
    public static bool Closing;

    /// The firmware of the loaded DAP.
    public static PlaylistFormat? Format => Daps.Now.Format;
    public static void ChooseFormat(string id) { Daps.Now = Daps.Now with { Firmware = id }; Cards.Follow(); }

    /// Opens the panel for a new or saved DAP, maybe for a card that was just connected.
    public static Func<Dap, Card?, Task> EditDap = (_, _) => Task.CompletedTask;
    /// Opens the panel that installs a firmware, and returns the one that's installed afterwards.
    public static Func<Dap, Task<string?>> OpenFirmware = _ => Task.FromResult<string?>(null);
    public static Func<Card, Task> AskWhose = _ => Task.CompletedTask;

    public static Action<Album> ShowCovers = _ => { };
    public static Action<Combine> ShowCombine = _ => { };
    public static Action<string[]> ShowDetails = _ => { };
    public static Action<Album[]> ShowReview = _ => { };
    public static async Task Tell(string text) => await Ask("Something went wrong", text, ["OK"]);
}

public class Library
{
    Album[] albums = [], titled = [];
    public Album[] Albums { get => albums; set { albums = value; titled = [.. value.OrderBy(a => a.Title, Say.Order).ThenBy(a => a.Artist, Say.Order)]; } }  // by artist, and the same albums by title
    public Skipped[] Skipped = [];
    public string? Folder = Settings.Now.Library;
    public string? Unavailable;  // why the chosen folder can't be used
    string search = "";
    public string Search { get => search; set { if (search == value) return; search = value; KeepVisible(); } }
    public HashSet<string> Selection = [];
    public Phase Phase = Phase.Scanning;
    public string ProgressText = "Opening your library";
    public double? Progress;
    public bool Stopping, HasLoaded;
    public string? UndoDate;
    public int UndoFiles;
    public bool UndoOlder;  // from before the app could tell later edits apart
    public event Action? SelectionChanged;
    Filter filter = Filter.Needs;
    Action? stop;
    int turn;

    public string Name => Folder == null ? "" : Path.GetFileName(Folder.TrimEnd('\\', '/')) is { Length: > 0 } n ? n : Folder;
    public Player Player => Daps.Now.Player;
    public int Edits { get; private set; }  // goes up with every change to the settings
    string[] Options
    {
        get
        {
            var o = Settings.Now;
            List<string> l = [.. Daps.Options(Daps.List)];
            if (!o.Online) l.Add("--offline");
            if (!o.Level) l.Add("--no-volume");
            return [.. l];
        }
    }

    public Album[] Needs => [.. Albums.Where(a => a.NeedsWork)];
    public Album[] Ready => [.. Albums.Where(a => a.IsReady)];
    public Album[] Attention => [.. Albums.Where(a => a.Warnings.Length > 0)];
    public Album[] Selected => [.. Albums.Where(a => Selection.Contains(a.Id))];
    public string[] Artists => [.. Albums.Select(a => a.Artist).Distinct().Order(Say.Order)];

    public Filter Filter
    {
        get => filter;
        set
        {
            if (filter == value) return;
            if (filter.IsPlaylist != value.IsPlaylist || (filter.Page == Page.DapLists) != (value.Page == Page.DapLists)) Search = "";
            filter = value;
            KeepVisible();
            if (value.IsPlaylist) App.Lists.Open(value);
            if (value.IsDap) App.Cards.Shown();
            App.Changed();
        }
    }

    public Album[] Visible
    {
        get
        {
            var all = Settings.Now.SortByArtist ? albums : titled;
            Album[] l = Filter.Page switch { Page.All => all, Page.Needs => [.. all.Where(a => a.NeedsWork)], Page.Ready => [.. all.Where(a => a.IsReady)], Page.Attention => [.. all.Where(a => a.Warnings.Length > 0)], Page.Artist => [.. Albums.Where(a => a.Artist == Filter.Name)], _ => [] };
            var q = Search.Trim();
            return q == "" ? l : [.. l.Where(a => Say.Has(a.Title, q) || Say.Has(a.Artist, q))];
        }
    }

    /// Lets go of albums that aren't on the page anymore, so the details on the right are never about another artist's album.
    void KeepVisible()
    {
        if (Selection.Count == 0) return;
        var shown = Visible.Select(a => a.Id).ToHashSet();
        if (Selection.IsSubsetOf(shown)) return;
        Selection = [.. Selection.Where(shown.Contains)];
        SelectionChanged?.Invoke();
    }

    public void Unpick() { Selection = []; SelectionChanged?.Invoke(); App.Changed(); }

    /// A second click closes the details.
    public void Select(string id, bool also, bool closes = false)
    {
        var s = also ? new HashSet<string>(Selection) : [];
        if (closes && !also && Selection.SetEquals([id])) { }
        else if (!also || !s.Remove(id)) s.Add(id);
        Selection = s;
        SelectionChanged?.Invoke();
        App.Changed();
    }

    public void ChooseFolder(string path)
    {
        if (Phase == Phase.Working) return;
        if (path == Folder) { _ = Scan(); return; }
        Albums = []; Skipped = []; Selection = []; UndoDate = null; HasLoaded = false; Unavailable = null; Search = "";
        Filter = Filter.Needs;
        if (Phase == Phase.Scanning) stop?.Invoke();  // nobody needs the old folder's albums anymore
        Phase = Phase.Scanning; Progress = null; ProgressText = "Opening your library";  // until its songs and then its albums are read
        if (Settings.Now.Gather is { } to && to == Folder) Settings.Now.Gather = null;  // copies kept going into the library, so they follow it to its new folder
        if (Settings.Now.Gather == null) App.Places.Found = null;
        Folder = Settings.Now.Library = path;
        Settings.Now.Save();
        SettingsChanged(true);
    }

    /// Changes one of the settings for the whole library.
    public void Set(Action change) { change(); Settings.Now.Save(); Edits++; SettingsChanged(); }

    /// Checks the library again once the person has stopped changing things.
    public async void SettingsChanged(bool folder = false)
    {
        var mine = ++turn;
        App.Cards.Plan = null;
        App.Changed();
        if (folder) _ = App.Cards.Watch();
        if (Folder != null) await App.Lists.Load();
        if (HasLoaded) await Task.Delay(400);
        while (Phase != Phase.Idle && HasLoaded && mine == turn) await Task.Delay(150);
        if (mine == turn) await Scan();
    }

    public async Task Scan()
    {
        if (Folder == null) { Phase = Phase.Idle; App.Changed(); return; }
        if (HasLoaded && Phase == Phase.Scanning) return;
        Phase = Phase.Scanning; Progress = null; ProgressText = "Looking through your library"; Unavailable = null;
        App.Changed();
        var found = new List<Album>(); var ok = false; var folder = Folder;
        var failure = await Run(["--app", "scan", .. Options], e =>
        {
            if (e.Str("type") == "album")
                found.Add(new(e.Str("id"), e.Strs("keys"), e.Int("discs"), e.Str("base"), e.Str("album"), e.Str("artist"), e.Int("tracks"),
                    [.. e.Lists("changes").Where(c => c.Length >= 3).Select(c => new Change(c[0], c[1], c[2]))], e.Strs("warnings"), e.Str("thumb") is { Length: > 0 } t ? t : null, e.Strs("songs"),
                    e.Yes("nocover"), Apart(e, out var whole), whole));
            else if (e.Str("type") == "scanned" && folder == Folder)
            {
                Albums = [.. found.OrderBy(a => a.Artist, Say.Order).ThenBy(a => a.Title, Say.Order)];
                Skipped = [.. e.Lists("skipped").Where(s => s.Length == 2).Select(s => new Skipped(s[0], s[1]))];
                if (Skipped.Length == 0 && Filter.Page == Page.Skipped) Filter = Filter.All;
                if (e.TryGetProperty("undo", out var u) && u.ValueKind == JsonValueKind.Object) { UndoDate = u.Str("date"); UndoFiles = u.Int("files"); UndoOlder = u.Yes("older"); }
                else { UndoDate = null; UndoFiles = 0; }
                Selection = [.. Selection.Where(id => found.Any(a => a.Id == id))];
                if (Filter.Page == Page.Artist) KeepVisible();  // an album may have moved to another artist
                if (!HasLoaded && Needs.Length == 0 && Filter.Page == Page.Needs) Filter = Filter.All;
                HasLoaded = ok = true;
            }
        });
        if (folder != Folder) return;  // another folder was chosen meanwhile, and its own check follows
        if (!ok)  // show the reason in the window, with a way to pick another folder
        {
            Albums = []; Skipped = []; Selection = []; UndoDate = null;
            Unavailable = failure ?? "Your library couldn't be read.";
        }
        Phase = Phase.Idle;
        SelectionChanged?.Invoke();
        App.Changed();
    }

    static string[] Apart(JsonElement e, out string? whole)
    {
        whole = null;
        if (!e.TryGetProperty("apart", out var a) || a.ValueKind != JsonValueKind.Object) return [];
        whole = a.Str("title");
        return a.Strs("ids");
    }

    public Task Optimize(IEnumerable<Album> list)
    {
        string[] keys = [.. list.Where(a => a.NeedsWork).SelectMany(a => a.Keys)];
        return keys.Length == 0 ? Task.CompletedTask : Request("apply", keys, "Getting started");
    }

    /// Measures the volume of every song, also where there are tags already.
    public Task MeasureAgain() => Request("apply", Albums.SelectMany(a => a.Keys).ToArray(), "Getting started", "--relevel");

    /// Gives songs a new artist in the library.
    public Task ChangeArtist(Move m, string name, string[][] picks) => Request("artist", new { songs = m.Songs, artist = name, picks }, "Changing the artist");

    /// Runs one of the engine's commands that change music.
    public Task Request(string command, object request, string starting, params string[] more) =>
        Phase != Phase.Idle ? Task.CompletedTask : Change(Json.Write(request), f => ["--app", command, "--list", f, .. Options, .. more], starting);

    public Task Undo() => Phase != Phase.Idle || UndoDate == null ? Task.CompletedTask : Change("", _ => ["--app", "undo"], "Putting files back");

    async Task Change(string request, Func<string, string[]> args, string starting)
    {
        Phase = Phase.Working; Stopping = false; Progress = null; ProgressText = starting;
        App.Changed();
        Report? result = null; string? failure;
        try
        {
            failure = await Engine.WithFile(request, "json", file => Run(args(file), e =>
            {
                var undone = e.Str("type") == "undone";
                if (undone || e.Str("type") == "done") result = new(e.Int(undone ? "done" : "changed"), e.Int("covers"), e.Strs("problems"), e.Yes("stopped"), undone);
            }));
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { failure = x.Message; }
        Phase = Phase.Idle;
        if (App.Closing) { App.Changed(); return; }
        await Scan();
        if (App.Lists.Loaded) await App.Lists.Load();
        _ = MakeCovers();
        if (failure != null) await App.Tell(failure);
        if (result != null) App.ShowReport(result);
    }

    /// Keeps covers ready in every size the DAPs need, so syncing doesn't have to make them.
    public async Task MakeCovers()
    {
        if (Folder is not { } folder || Daps.Sizes is not { Length: > 0 } sizes) return;
        try { await Engine.WithFile(Json.Write(new { sizes }), "json", f => Engine.Run("sync.py", folder, ["covers", "--list", f], null, _ => { })); }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }  // syncing makes the ones that are missing
    }

    /// Finishes the song it is on, then stops.
    public void Stop() { Stopping = true; stop?.Invoke(); App.Changed(); }

    async Task<string?> Run(string[] args, Action<JsonElement> handle)
    {
        var failure = await Engine.Run("daptimizer.py", Folder!, args, s => stop = s, e =>
        {
            if (e.Str("type") != "progress") { handle(e); return; }
            ProgressText = e.Str("text");
            Progress = e.Num("total") > 0 ? e.Num("n") / e.Num("total") : null;
            App.Changed();
        });
        stop = null;
        return failure;
    }

    public string UndoneWhen => DateTime.TryParseExact(UndoDate, "yyyy-MM-dd HH.mm.ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? Say.When(d) : "the last run";
}
