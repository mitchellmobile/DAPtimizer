using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Platform.Storage;
using static DAPtimizer.Ui;

namespace DAPtimizer;

public record Place(string Name, string Path, bool On);
public record Piece(string By, string Album, bool Tagged, long Bytes, string[] From, (string File, string Title)[] Songs) { public string Id => $"{By}\u0001{Album}\u0001{Tagged}"; }
public record Looked(Piece[] Albums, int Have, int Twice, Dictionary<string, int> Skipped, long Free);

/// Finds music in different places on the computer and copies it into one folder. The originals are only read.
public class GatherStore
{
    public Place[] Places = [];
    public Looked? Found;
    public HashSet<string> Wanted = [];
    public string? Busy;
    public double? Progress;
    public bool Stopping, Copying;
    public int UndoFiles, Edits;
    Action? stop;

    public string Target
    {
        get => Settings.Now.Gather ?? App.Store.Folder ?? System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyMusic) is { Length: > 0 } m ? m : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "My Music");
        set { Settings.Now.Gather = value; Settings.Now.Save(); Found = null; App.Changed(); }
    }
    public bool IsLibrary => Target == App.Store.Folder;
    public static string NameOf(string path) => System.IO.Path.GetFileName(path.TrimEnd('/', '\\')) is { Length: > 0 } n ? n : path;

    public async Task Open()
    {
        if (Busy != null) return;
        await Run("places", null, true, e =>
        {
            if (e.Str("type") != "places") return;
            Place[] now = [.. e.Items("places").Select(p => new Place(p.Str("name"), p.Str("path"), p.Yes("on")))]; var old = Places;
            Places = [.. now.Select(p => old.FirstOrDefault(o => o.Path == p.Path) is { } o ? p with { On = o.On } : p), .. old.Where(o => now.All(p => p.Path != o.Path))];
            UndoFiles = e.TryGetProperty("undo", out var u) ? u.Int("files") : 0;
        });
        App.Changed();
    }

    public void Add(IEnumerable<string> paths)
    {
        foreach (var p in paths) Places = Places.Any(x => x.Path == p) ? [.. Places.Select(x => x.Path == p ? x with { On = true } : x)] : [.. Places, new(NameOf(p), p, true)];
        App.Changed();
    }
    public void Tick(string path, bool on) { Places = [.. Places.Select(p => p.Path == path ? p with { On = on } : p)]; App.Changed(); }
    public void Want(IEnumerable<string> ids, bool on) { if (on) Wanted.UnionWith(ids); else Wanted.ExceptWith(ids); Edits++; App.Changed(); }

    public Task Look() => Run("look", new { places = Places.Where(p => p.On).Select(p => p.Path) }, false, e =>
    {
        if (e.Str("type") != "looked") return;
        Found = new([.. e.Items("albums").Select(a => new Piece(a.Str("by"), a.Str("album"), a.Yes("tagged"), a.Long("bytes"), a.Strs("from"), [.. a.Items("songs").Select(s => (s[0].ToString(), s[1].ToString()))]))],
            e.Int("have"), e.Int("twice"), e.GetProperty("skipped").As<Dictionary<string, int>>() ?? [], e.Long("free"));
        Wanted = [.. Found.Albums.Where(a => a.Tagged).Select(a => a.Id)];  // songs without tags may not be music, so they start unticked
    });

    public async Task Copy()
    {
        string[][] songs = [.. (Found?.Albums ?? []).Where(a => Wanted.Contains(a.Id)).SelectMany(a => a.Songs.Select(s => (string[])[s.File, a.By, a.Album]))];
        if (songs.Length == 0 || Busy != null) return;
        (int New, string[] Problems, bool Stopped)? done = null;
        Copying = true;
        await Run("gather", new { songs }, false, e => { if (e.Str("type") == "gathered") done = (e.Int("new"), e.Strs("problems"), e.Yes("stopped")); });
        Copying = false;
        App.Changed();
        if (done is not { } d) return;
        Found = null;
        _ = Open();
        if (App.Closing) return;
        if (IsLibrary && d.New > 0) App.Store.SettingsChanged();
        var use = IsLibrary ? "Show What Needs Work" : "Use as My Library";
        var text = $"{Say.Plural(d.New, "song")} copied to {NameOf(Target)}. Your original files are still where they were." + (d.Problems.Length == 0 ? "" : "\n\n" + string.Join("\n", d.Problems.Take(6)) + (d.Problems.Length > 6 ? $"\nand {d.Problems.Length - 6} more" : ""));
        if (await App.Ask(d.Stopped ? "Stopped" : "Your music is together", text, d.New > 0 ? [use, "OK"] : ["OK"]) != use) return;
        if (IsLibrary) App.Store.Filter = Filter.Needs; else App.Store.ChooseFolder(Target);
    }

    public async Task Undo()
    {
        if (Busy != null || await App.Ask("Remove the copies from the last run?", $"This deletes the {Say.Plural(UndoFiles, "file")} copied to {NameOf(Target)} last time. Copies you've changed since are kept, and so is any copy whose original is gone.", ["Remove Copies", "Cancel"]) != "Remove Copies") return;
        string? told = null;
        Copying = true;
        await Run("undo", null, false, e =>
        {
            if (e.Str("type") != "ungathered") return;
            int gone = e.Int("gone"), kept = e.Int("kept");
            told = $"{gone:N0} {(gone == 1 ? "copy" : "copies")} removed." + (kept > 0 ? $" {Say.Plural(kept, "file")} stayed, because {(kept == 1 ? "it" : "they")} changed since or the original is gone." : "") + " Your original files weren't touched.";
        });
        Copying = false;
        await Open();
        if (App.Closing) return;
        if (IsLibrary) App.Store.SettingsChanged();
        if (told != null) await App.Ask("Done", told, ["OK"]);
    }

    public void Stop() { Stopping = true; stop?.Invoke(); App.Changed(); }

    async Task Run(string what, object? request, bool quiet, Action<System.Text.Json.JsonElement> handle)
    {
        if (Busy != null) return;
        if (!quiet) Busy = what == "undo" ? "Removing the copies" : "Getting started";
        Progress = null; Stopping = false;
        App.Changed();
        string? failure;
        try
        {
            failure = await Engine.WithFile(Json.Write(request ?? new { }), "json", file => Engine.Run("organize.py", Target, request == null ? [what] : [what, "--list", file], s => stop = s, e =>
            {
                if (e.Str("type") != "progress") { handle(e); return; }
                if (quiet) return;
                Busy = e.Str("text"); Progress = e.Num("total") > 0 ? e.Num("n") / e.Num("total") : null;
                App.Changed();
            }));
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { failure = x.Message; }
        if (quiet) return;
        stop = null; Busy = null;
        App.Changed();
        if (failure is not (null or "Stopped.") && !App.Closing) await App.Tell(failure);
    }
}

public class GatherPage : UserControl
{
    static GatherStore G => App.Places;
    readonly MainWindow window; readonly Guide guide;
    readonly RowList rows = new();
    readonly HashSet<string> open = []; int opened;

    public GatherPage(Guide guide, MainWindow window)
    {
        this.window = window; this.guide = guide;
        var page = new DockPanel();
        var bar = new Part(() => (G.Busy == null, G.Stopping, G.Found, G.Edits, G.Places, G.UndoFiles, G.Target, App.Store.Phase == Phase.Working), Bottom);
        DockPanel.SetDock(bar, Dock.Bottom);
        page.Children.Add(bar);
        page.Children.Add(guide.Spot("gather", new Part(() => (G.Found, G.Edits + opened, G.Places, G.Target, App.Store.Folder, G.Found == null ? "" : App.Store.Search, G.Busy == null, App.Store.Phase == Phase.Working), () => G.Found is { } f ? Results(f) : Setup())));
        Content = page;
        _ = G.Open();
    }

    static string Short(string p) { var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile); return !OperatingSystem.IsWindows() && home != "" && p.StartsWith(home + "/") ? "~" + p[home.Length..] : p; }

    // ---------- where to look ----------
    Control Setup()
    {
        var list = new StackPanel();
        foreach (var (p, i) in G.Places.Select((p, i) => (p, i)))
        {
            if (i > 0) list.Children.Add(Divider());
            var path = Text(Short(p.Path), 11.5, Soft); path.MaxWidth = 330;
            list.Children.Add(Check(Wide(Text(p.Name), path), p.On, on => G.Tick(p.Path, on)).Named(p.Name).Tip(p.Path).At(new(14, 5)));
        }
        Border Box(Control c, double pad) => new() { Background = Fill, CornerRadius = R(10), Padding = new(pad), Child = c };
        // a folder's name and place, with a button to pick another
        Border Where(string name, string place, Button change) => Box(Wide(Row(12, Icon("folder", 18, Amber), Col(1, Text(name), Text(place, 11.5, Soft))), change), 14);
        var library = App.Store.Folder;
        var col = Col(26,
            Col(10, Text("Library location", 22), Text("The folder that holds your music. DAPtimizer checks it, optimizes it and syncs it to your player.", color: Soft, wrap: true),
                guide.Spot("folder", Where(library == null ? "None yet" : App.Store.Name, library == null ? "Choose the folder that holds your music" : Short(library), Button(library == null ? "Choose" : "Change", window.ChooseFolder, "small").Named("Change library location")).If(App.Store.Phase != Phase.Working))),
            Divider(),
            Col(6, Text("Bring your music together", 22), Text("If your music is spread over several folders and drives, DAPtimizer can find it and copy it into one, sorted by artist and album. It skips songs you already have. The originals stay where they are.", color: Soft, wrap: true)),
            Col(10, Text("Look in"), G.Places.Length == 0 ? Note("Looking for the usual places") : Box(list, 0), Button("Add a Folder", AddFolder).LeftSide()),
            Col(10, Text("Copy what it finds to"), Where(GatherStore.NameOf(G.Target), Short(G.Target) + (G.IsLibrary ? ", your library" : ""), Button("Change", ChooseTarget, "small").Named("Change where music is copied to")),
                Note("New albums go in Artist, Album, 01 Title.")));
        col.MaxWidth = 620; col.Margin = new(30);
        return new ScrollViewer { Content = col.If(G.Busy == null) };
    }

    async Task AddFolder()
    {
        var got = await window.StorageProvider.OpenFolderPickerAsync(new() { Title = "Choose folders to look for music in", AllowMultiple = true });
        G.Add(got.Select(f => f.TryGetLocalPath()).OfType<string>());
    }
    async Task ChooseTarget()
    {
        var got = await window.StorageProvider.OpenFolderPickerAsync(new() { Title = "Choose the folder all your music should go into. It can be a new one." });
        if (got.Count == 0 || got[0].TryGetLocalPath() is not { } p) return;
        G.Target = p;
        await G.Open();
    }

    // ---------- what was found ----------
    Control Results(Looked f)
    {
        var q = App.Store.Search.Trim();
        Piece[] shown = [.. f.Albums.Where(a => q == "" || Say.Has(a.Album, q) || Say.Has(a.By, q))]; var tagged = f.Albums.Count(a => a.Tagged);
        var top = new Border { Padding = new(20, 11), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), Child = Wide(Col(2, Text(f.Albums.Length == 0 ? "Nothing new found" : Say.Plural(tagged, "album") + " found", 14), Text(Left(f), 11.5, Soft)),
            Button("Check All", () => G.Want(shown.Select(a => a.Id), true), "small").If(shown.Any(a => !G.Wanted.Contains(a.Id))), Button("Uncheck All", () => G.Want(shown.Select(a => a.Id), false), "small").If(shown.Any(a => G.Wanted.Contains(a.Id)))).If(G.Busy == null) };
        DockPanel.SetDock(top, Dock.Top);
        if (f.Albums.Length == 0) return new DockPanel().With(top, Message("checked", "Nothing new found", f.Have > 0 ? $"Everything in those places is already in {GatherStore.NameOf(G.Target)}." : "There's no music in those places that this app can read. Go back and add other folders."));
        if (shown.Length == 0) return new DockPanel().With(top, Message("search", $"No results for \"{q}\"", "Check the spelling or try another search."));
        var l = new List<Func<Control>>();
        foreach (var (title, part) in new[] { ("Albums", shown.Where(a => a.Tagged)), ("Songs without tags, sorted by folder", shown.Where(a => !a.Tagged)) })
        {
            if (!part.Any()) continue;
            l.Add(() => Text(title, 11.5, Soft).At(new(28, 10, 0, 4)));
            foreach (var a in part) l.AddRange(Rows(a));
        }
        rows.Show(l);
        rows.IsEnabled = G.Busy == null;
        return new DockPanel().With(top, rows.Loose());
    }

    IEnumerable<Func<Control>> Rows(Piece a)
    {
        var name = a.Album == "" ? "Unknown Album" : a.Album; var on = open.Contains(a.Id);
        yield return () => new Grid { ColumnDefinitions = new("28,*") }.With(Button(Icon(on ? "down" : "right", 12, Soft, 2.4), () => { if (!open.Remove(a.Id)) open.Add(a.Id); opened++; App.Changed(); }, "plain").Named((on ? "Hide " : "Show ") + name),
            Check(Wide(Col(1, Text(name, 12.5), Text((a.By == "" ? "" : a.By + ", ") + "from " + string.Join(" and ", a.From.Take(2).Select(Short)) + (a.From.Length > 2 ? $" and {a.From.Length - 2} more" : ""), 11.5, Soft)), Text($"{Say.Plural(a.Songs.Length, "song")}, {Say.Size(a.Bytes)}", 12, Soft)), G.Wanted.Contains(a.Id), x => G.Want([a.Id], x)).Named(name).In(1));
        if (on) foreach (var s in a.Songs) yield return () => new Border { Background = Clear, Padding = new(60, 2, 4, 2), Child = Text(s.Title == "" ? System.IO.Path.GetFileName(s.File) : s.Title, 12, Soft) }.Tip(s.File).Menu(() => [Ui.Show(s.File)]);
    }

    static string Left(Looked f)
    {
        int N(string k) => f.Skipped.GetValueOrDefault(k);
        string?[] l = [f.Have > 0 ? $"{Say.Plural(f.Have, "song")} already there" : null, f.Twice > 0 ? $"{f.Twice:N0} extra {(f.Twice == 1 ? "copy" : "copies")} left out" : null, N("unfinished") > 0 ? $"{Say.Plural(N("unfinished"), "song")} in unfinished downloads" : null,
            N("cloud") > 0 ? $"{N("cloud"):N0} only in the cloud" : null, N("unreadable") > 0 ? $"{N("unreadable"):N0} couldn't be read" : null];
        var t = string.Join(", ", l.OfType<string>());
        return t != "" ? t : f.Albums.Length == 0 ? "" : "Untick anything you don't want";
    }

    // ---------- the bar ----------
    Control Bottom()
    {
        if (G.Busy != null) return Busy(() => G.Stopping ? "Stopping" : G.Busy ?? "", () => G.Progress, Button("Stop", G.Stop).If(!G.Stopping));
        var free = App.Store.Phase != Phase.Working;
        if (G.Found is { } f)
        {
            Piece[] picked = [.. f.Albums.Where(a => G.Wanted.Contains(a.Id))]; var n = picked.Sum(a => a.Songs.Length); var bytes = picked.Sum(a => a.Bytes); var tight = bytes > f.Free;
            return Bar(Wide(BarText(n == 0 ? "Nothing ticked" : $"{Say.Plural(n, "song")} to copy, {Say.Size(bytes)}", $"Into {GatherStore.NameOf(G.Target)}, with {Say.Size(f.Free)} free", tight ? Coral : null),
                Button("Back", () => { G.Found = null; App.Changed(); }), Button("Copy Into One Folder", G.Copy, "warm").If(n > 0 && !tight && free)));
        }
        var on = G.Places.Count(p => p.On);
        return Bar(Wide(BarText(on == 0 ? "Tick at least one place" : $"{Say.Plural(on, "place")} to look in", "You'll see what it finds before anything is copied"), G.UndoFiles > 0 ? Button("Undo Last Copy", G.Undo).If(free) : null, Button("Look for Music", G.Look, "warm").If(on > 0)));
    }
}
