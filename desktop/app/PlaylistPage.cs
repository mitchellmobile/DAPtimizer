using System.Text;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Input.Platform;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using static DAPtimizer.Ui;

namespace DAPtimizer;

public class PlaylistPage : UserControl
{
    readonly MainWindow window;
    readonly RowList list = new();
    readonly HashSet<string> ticked = [];
    bool showMissing; int ticks; string lastSearch = "";
    static PlaylistStore P => App.Lists;
    static Filter F => App.Store.Filter;
    static Recipe R => App.Lists.Recipe;

    public PlaylistPage(Guide guide, MainWindow window)
    {
        this.window = window;
        var page = new DockPanel();
        var bar = Bottom(); DockPanel.SetDock(bar, Dock.Bottom);
        page.Children.Add(bar);
        var left = new Part(() => F.Page, () => F.Page switch { Page.NewPlaylist => Beside(Choices()), Page.ImportList => Beside(Import()), _ => null });
        DockPanel.SetDock(left, Dock.Left);
        page.Children.Add(left);
        page.Children.Add(new Border { Background = Clear, Child = new Part(() => (F, P.Loaded, P.Edits, App.Store.Search, App.Store.Albums, ticks, showMissing, P.Loaded ? null : P.Busy), Songs) }
            .Takes(x => x is Move, (x, _) => P.Add(((Move)x).Songs, F)));
        Content = guide.Spot("page", page);
        if (!P.Loaded && P.Busy == null) _ = P.Load();
    }

    static Control Beside(Control c) => new Border { Width = 291, Child = c, BorderBrush = Line, BorderThickness = new(0, 0, 1, 0) };
    static Control Head(string t) => Text(t, 12.5);
    int picks;  // goes up when a choice changes that other choices depend on
    void Chose() { picks++; App.Changed(); }

    // ---------- what to put in a new playlist ----------
    Control Choices()
    {
        var made = new Part(() => (picks, P.Songs, P.Draft(F).Entries.Count == 0), () =>
        {
            var fits = Mix.Eligible(P.Songs, R).Count;
            return Col(8, Text(fits == 0 ? "No songs fit these choices" : $"{Say.Plural(fits, "song")} to choose from", 12, fits == 0 ? Coral : Soft).Center(),
                Button(P.Draft(F).Entries.Count > 0 ? "Make Another Mix" : "Make Playlist", () => P.Make(F), "warm").Stretch().If(fits > 0)).At(new(16));
        });
        DockPanel.SetDock(made, Dock.Bottom);
        var length = new Part(() => (R.ByTime, App.Format), () =>
        {
            var most = App.Format is { Max: > 0 } f ? f.Max : 999;
            if (R.Count > most) R.Count = most;
            var n = new NumericUpDown { Minimum = R.ByTime ? 5 : 1, Maximum = R.ByTime ? 1440 : most, Increment = 5, Value = R.ByTime ? R.Minutes : R.Count, FormatString = "0", Width = 130, MinHeight = 32 }.Named(R.ByTime ? "Minutes" : "Songs");
            n.ValueChanged += (_, _) => { if (n.Value is not { } v) return; if (R.ByTime) R.Minutes = (int)v; else R.Count = (int)v; };
            return Col(8, Segments([("Songs", !R.ByTime, () => { R.ByTime = false; Chose(); }), ("Minutes", R.ByTime, () => { R.ByTime = true; Chose(); })]), Row(8, n, Text(R.ByTime ? "minutes" : "songs", 12, Soft)));
        });
        var slider = new Slider { Minimum = 0, Maximum = 1, Value = R.Depth, SmallChange = .05, LargeChange = .1 }.Named("Popularity, from hits to deep cuts");
        slider.ValueChanged += (_, _) => { R.Depth = slider.Value; Chose(); };
        var ends = new Grid { ColumnDefinitions = new("*,*,*") }.With(Text("Hits", 11.5, Soft), Text("Any", 11.5, Soft).Center().In(1), Text("Deep cuts", 11.5, Soft).End().In(2));
        var look = new Part(() => (P.LookingUp, P.Unknown, P.Busy == null), () => P.LookingUp ? Col(6, Wide(new Part(() => P.Progress, () => new ProgressBar { Maximum = 1, Value = P.Progress ?? 0, MinWidth = 50, VerticalAlignment = VerticalAlignment.Center }), Button("Stop", P.Stop, "small")), new Part(() => P.Busy, () => Note(P.Busy ?? "")))
            : P.Unknown == 0 ? null : Col(6, Note($"{Say.Plural(P.Unknown, "song")} not looked up yet. This sends artist, album and song names to Deezer."), Button("Look Up Popularity", () => P.Load(true), "small").If(P.Busy == null)));
        TextBox Year(string name, string value, Action<string> set)
        {
            var t = new TextBox { Text = value, PlaceholderText = name, Width = 66, MaxLength = 4 }.Named(name + " year");
            t.TextChanged += (_, _) => { set(t.Text ?? ""); Chose(); };
            return t;
        }
        var col = Col(16, Col(8, Head("Length"), length), Col(4, Head("Popularity"), slider, ends, look), Divider(),
            new Part(() => (picks, P.Songs), () => Col(10, PickList("Artists", PlaylistStore.Counts(P.Songs.Select(s => s.Artist)), R.Artists), R.Artists.Count > 0 ? null : GenreList())),
            Wide(Head("Years"), Year("From", R.From, v => R.From = v), Text("to", 12, Soft), Year("To", R.To, v => R.To = v)),
            new Part(() => R.Artists.Count == 1, () => R.Artists.Count == 1 ? null : Wide(Head("Most per artist"), Choose("Most per artist", ["1", "2", "3", "5", "10", "No limit"], x => x == (R.PerArtist == 0 ? "No limit" : R.PerArtist.ToString()), x => R.PerArtist = int.TryParse(x, out var n) ? n : 0))),
            Wide(Head("Order"), Choose("Order", ["Mixed", "Oldest first"], x => x == "Oldest first" == R.InOrder, x => R.InOrder = x == "Oldest first")), Divider(),
            Switch("Skip live versions and remixes", "", R.SkipVersions, v => { R.SkipVersions = v; Chose(); }), Switch("Skip intros, skits and full-album tracks", "", R.SkipShort, v => { R.SkipShort = v; Chose(); }));
        return new DockPanel().With(made, new ScrollViewer { Content = col.At(new(20)) });
    }

    Control PickList(string title, (string Name, int Count)[] items, HashSet<string> chosen)
    {
        var b = Button(Row(6, Text(chosen.Count == 0 ? "All" : chosen.Count == 1 ? chosen.First() : $"{chosen.Count} chosen", 12).Most(130), Icon("down", 11, Look.Plates ? PlateText : Soft, 2.4)), () => { }, "small").Named($"{title}: {(chosen.Count == 0 ? "all" : string.Join(", ", chosen.Take(3)))}");
        var rows = new RowList { Height = 290, Padding = new(0) }; var find = new TextBox { PlaceholderText = "Find" }.Named("Find in " + title.ToLowerInvariant());
        void Fill() => rows.Show(items.Where(x => string.IsNullOrWhiteSpace(find.Text) || Say.Has(x.Name, find.Text.Trim())).Select(x => (Func<Control>)(() => Check(Wide(Text(x.Name, 12.5), Text(x.Count.ToString(), 12, Soft)), chosen.Contains(x.Name), on => { if (on) chosen.Add(x.Name); else chosen.Remove(x.Name); }).Named(x.Name))));
        find.TextChanged += (_, _) => Fill();
        var fly = new Flyout { Placement = PlacementMode.RightEdgeAlignedTop };
        find.KeyDown += (_, e) => { if (e.Key == Avalonia.Input.Key.Enter) { fly.Hide(); e.Handled = true; } };
        fly.Content = Col(8, find, rows, Wide(Button("Clear", () => { chosen.Clear(); Fill(); }, "small").LeftSide(), Button("OK", fly.Hide, "small"))).Wid(270);
        fly.Opening += (_, _) => Fill(); fly.Closed += (_, _) => Chose();
        b.Flyout = fly;
        return Wide(Head(title), b);
    }

    readonly HashSet<string> unfolded = [];  // broad genres that show their kinds

    Control GenreList()
    {
        var chosen = R.Genres; var label = Genres.Label(P.Genres, chosen);
        var b = Button(Row(6, Text(label, 12).Most(130), Icon("down", 11, Look.Plates ? PlateText : Soft, 2.4)), () => { }, "small").Named("Genres: " + (chosen.Count == 0 ? "all" : label));
        var rows = new RowList { Height = 290, Padding = new(0) }; var find = new TextBox { PlaceholderText = "Find" }.Named("Find in genres");
        Control Tick(string name, string says, int songs, string[] tags) =>
            Check(Wide(Text(name, 12.5), Text(songs.ToString(), 12, Soft)), tags.All(chosen.Contains) ? true : tags.Any(chosen.Contains) ? null : false, _ =>
            {
                if (tags.All(chosen.Contains)) chosen.ExceptWith(tags); else chosen.UnionWith(tags);  // one that's partly chosen becomes whole
                Fill();
            }).Named(says);
        IEnumerable<Func<Control>> Group(Genre shown)
        {
            var g = P.Genres.First(x => x.Name == shown.Name);  // ticking a broad genre takes all of it, even while finding shows a part
            var open = unfolded.Contains(g.Name) || !string.IsNullOrWhiteSpace(find.Text);
            var fold = g.Kinds.Length < 2 ? null : Button(Icon(open ? "down" : "right", 12, Soft, 2.2), () => { if (!unfolded.Remove(g.Name)) unfolded.Add(g.Name); Fill(); }, "plain").Named($"{(open ? "Hide" : "Show")} kinds of {g.Name}");
            yield return () => new Grid { ColumnDefinitions = new("26,*") }.With(fold, Tick(g.Name, g.Name, g.Songs, [.. g.Tags]).In(1));
            if (fold == null || !open) yield break;
            foreach (var k in shown.Kinds) yield return () => Tick(k.Name, k.Name == "General" ? g.Name + ", general" : k.Name, k.Songs, k.Tags).At(new(52, 0, 0, 0));
        }
        void Fill() => rows.Show(Genres.Found(P.Genres, find.Text).SelectMany(Group));
        find.TextChanged += (_, _) => Fill();
        var fly = new Flyout { Placement = PlacementMode.RightEdgeAlignedTop };
        find.KeyDown += (_, e) => { if (e.Key == Avalonia.Input.Key.Enter) { fly.Hide(); e.Handled = true; } };
        fly.Content = Col(8, find, rows, Wide(Button("Clear", () => { chosen.Clear(); Fill(); }, "small").LeftSide(), Button("OK", fly.Hide, "small"))).Wid(290);
        fly.Opening += (_, _) => Fill(); fly.Closed += (_, _) => Chose();
        b.Flyout = fly;
        return Wide(Head("Genres"), b);
    }

    // ---------- importing ----------
    Control Import()
    {
        var box = new TextBox { Text = P.Pasted, AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, FontSize = 13, VerticalContentAlignment = VerticalAlignment.Top }.Named("Song list");
        box.TextChanged += (_, _) => { P.Pasted = box.Text ?? ""; App.Changed(); };
        var foot = Col(10, Button("Open a File", async () =>
        {
            var got = await window.StorageProvider.OpenFilePickerAsync(new() { Title = "Choose an M3U or text file", FileTypeFilter = [new("Song lists") { Patterns = ["*.txt", "*.m3u", "*.m3u8"] }, FilePickerFileTypes.All] });
            if (got.Count == 0 || got[0].TryGetLocalPath() is not { } path) return;
            byte[] data;
            try { data = await File.ReadAllBytesAsync(path); } catch (Exception x) when (x is IOException or UnauthorizedAccessException) { await App.Tell(x.Message); return; }
            try { P.Pasted = new UTF8Encoding(false, true).GetString(data).TrimStart('\uFEFF'); } catch (DecoderFallbackException) { P.Pasted = Encoding.Latin1.GetString(data); }
            box.Text = P.Pasted;
            await P.Match(System.IO.Path.GetFileNameWithoutExtension(path));
        }), new Part(() => (P.Busy, string.IsNullOrWhiteSpace(P.Pasted)), () => Button(P.Busy == "Finding the songs" ? "Finding the songs" : "Find in My Library", () => P.Match(), "warm").Stretch().If(P.Busy == null && !string.IsNullOrWhiteSpace(P.Pasted))));
        var head = Col(10, Text("Paste a song list", 15), Text("One song per line, like Artist - Title. A link to a public Deezer playlist works too. Only songs you already have can be added.", 12, Soft, wrap: true));
        DockPanel.SetDock(head, Dock.Top); DockPanel.SetDock(foot, Dock.Bottom);
        return new DockPanel { Margin = new(20) }.With(head, foot, box.At(new(0, 12)));
    }

    // ---------- the songs ----------
    static Control SongRow(Song s, string? thumb, params Control?[] right)
    {
        Control? mark = s.Depth is { } d && d is <= .15 or >= .6 ? new Border { CornerRadius = R(9), Padding = new(7, 2), Background = Fill, Child = Text(s.Depth <= .15 ? "Hit" : "Deep cut", 11, s.Depth <= .15 ? Amber : Mint), VerticalAlignment = VerticalAlignment.Center } : null;
        return new Grid { ColumnDefinitions = new("50,*") }.With(Cover(thumb, 6, 38).LeftSide(), Wide(new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center }.With(Text(s.Title, 13, Look.Retro ? Amber : null), Text($"{s.Artist}, {s.Album}", 11.5, Soft)), [mark, Text(Say.Clock(s.Secs), 11.5, Soft), .. right]).In(1));
    }

    Control Songs()
    {
        if (!P.Loaded) return Message("list", P.Busy ?? "Reading your songs", "");
        var thumbs = App.Store.Albums.Where(a => a.Thumb != null).DistinctBy(a => a.Base).ToDictionary(a => a.Base, a => a.Thumb);
        string? Thumb(Song s) { var f = Computer.Full(App.Store.Folder, s.Folder); return thumbs.GetValueOrDefault(f) ?? thumbs.GetValueOrDefault(System.IO.Path.GetDirectoryName(f) ?? ""); }
        var q = App.Store.Search.Trim(); var d = P.Draft(F);
        if (q != lastSearch) { lastSearch = q; ticked.Clear(); }
        if (q != "")
        {
            Song[] hits = [.. P.Songs.Where(s => Say.Has(s.Title, q) || Say.Has(s.Artist, q) || Say.Has(s.Album, q)).Take(200)];
            if (hits.Length == 0) return Message("search", $"No results for \"{q}\"", "Check the spelling or try another search.");
            Song[] picked = [.. hits.Where(s => ticked.Contains(s.Path))]; var have = d.Entries.Select(e => e.Song.Key).ToHashSet();
            var top = new Border { Padding = new(20, 10), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), Child = Wide(Text(picked.Length > 0 ? $"{picked.Length} ticked" : Say.Plural(hits.Length, "song") + (hits.Length == 200 ? " shown" : ""), 12, Soft),
                picked.Length == 0 ? null : Button("Clear", () => { ticked.Clear(); ticks++; App.Changed(); }, "small"),
                Button(picked.Length == 0 ? "Add All" : $"Add {Say.Plural(picked.Length, "Song")}", () => { P.Add((picked.Length == 0 ? hits : picked).Select(s => s.Path), F); ticked.Clear(); ticks++; }, "small")) };
            DockPanel.SetDock(top, Dock.Top);
            list.Show(hits.Select(s => (Func<Control>)(() =>
            {
                var inside = have.Contains(s.Key);
                var tick = Check("", ticked.Contains(s.Path), on => { if (on) ticked.Add(s.Path); else ticked.Remove(s.Path); ticks++; App.Changed(); }).Named("Tick " + s.Title).Wid(30);
                return new Grid { ColumnDefinitions = new("34,*") }.With(tick, SongRow(s, Thumb(s), Button(Icon(inside ? "checked" : "add", 19, inside ? Mint : Amber), () => P.Append(F, s), "plain").If(!inside).Named(inside ? "Already added" : "Add " + s.Title)).In(1));
            })));
            return new DockPanel().With(top, list.Loose());
        }
        if (d.Entries.Count == 0 && d.Missing.Length == 0) return F.Page == Page.ImportList ? Message("list", "Your matches show up here", "Only songs you already have can be added.")
            : Message("list", "No songs yet", "Pick what you want and make a playlist, or add songs yourself: search at the top, or drag songs, albums and artists onto a playlist in the sidebar.");
        var rows = new List<Func<Control>>();
        if (d.Missing.Length > 0)
        {
            rows.Add(() => Wide(Button(Row(8, Icon(showMissing ? "down" : "right", 11, Amber, 2.4), Text($"{Say.Plural(d.Missing.Length, "song")} not in your library", 12.5, Amber)), () => { showMissing = !showMissing; App.Changed(); }, "plain").Named("Songs not in your library"),
                Button("Copy List", async () => { if (TopLevel.GetTopLevel(this)?.Clipboard is { } c) await c.SetTextAsync(string.Join(Environment.NewLine, d.Missing)); }, "small")));
            if (showMissing) rows.AddRange(d.Missing.Select(m => (Func<Control>)(() => new SelectableTextBlock { Text = m, FontSize = 13, Foreground = Soft, Margin = new(26, 1) })));
        }
        foreach (var (e, i) in d.Entries.Select((e, i) => (e, i)))
            rows.Add(() => new Border { Background = Clear, CornerRadius = R(6), Padding = new(2, 1), Child = SongRow(e.Song, Thumb(e.Song),
                    F.Page == Page.NewPlaylist ? Button(Icon("sync", 14, Soft), () => P.Swap(e, F), "plain").Named("Swap " + e.Song.Title, "Swap for another song") : null,
                    Button(Icon("close", 14, Soft), () => P.Remove(F, e), "plain").Named("Remove " + e.Song.Title, "Remove")) }
                .Menu(() => [i > 0 ? Item("Move Up", () => P.Shift(F, e, i - 1)) : null, i < d.Entries.Count - 1 ? Item("Move Down", () => P.Shift(F, e, i + 2)) : null, Item("Remove", () => P.Remove(F, e)), Show(Computer.Full(App.Store.Folder, e.Song.Path))])
                .Takes(x => x is Move || x is Entry o && o != e, (x, a) => { var at = i + (a.GetPosition(list.ContainerFromIndex(list.ItemCount - d.Entries.Count + i) ?? list).Y > 22 ? 1 : 0); if (x is Entry o) P.Shift(F, o, at); else P.Add(((Move)x).Songs, F, at); })
                .Drags(() => e));
        list.Show(rows);
        return list.Loose();
    }

    // ---------- saving ----------
    Control Bottom()
    {
        var name = new TextBox { PlaceholderText = "Playlist name", Width = 150, VerticalAlignment = VerticalAlignment.Center }.Named("Playlist name");
        name.TextChanged += (_, _) => { if (name.IsFocused) P.Rename(F, name.Text ?? ""); };
        var text = new Part(() => (F, P.Edits, App.Format), () =>
        {
            if (!name.IsFocused || name.Text != P.Draft(F).Name) name.Text = P.Draft(F).Name;
            var l = P.Draft(F).Entries; var f = App.Format; var folders = l.Select(e => e.Song.Folder).Distinct().Count();
            var bad = f is { Works: false } ? "This firmware can't read playlists" : f is { Max: > 0 } && l.Count > f.Max ? $"{f.Name} reads up to {f.Max} songs" : f is { Folders: > 0 } && folders > f.Folders ? $"{f.Name} reads songs from up to {f.Folders} folders" : null;
            return BarText(l.Count == 0 ? "Empty playlist" : $"{Say.Plural(l.Count, "song")}, {Say.Duration(l.Sum(e => e.Song.Secs))}", bad ?? $"For {Daps.Now.Name}", bad == null ? null : Coral);
        });
        var firmware = new Part(() => Daps.Now, () => Choose("Firmware", App.Store.Player.Playlists, f => f.Id == App.Format?.Id, f => App.ChooseFormat(f.Id)).Tip(App.Format?.Note ?? "").Mid());
        var go = new Part(() => (F, P.Edits, P.Busy == null, App.Format), () =>
        {
            var ok = P.Draft(F).Entries.Count > 0 && !string.IsNullOrWhiteSpace(P.Draft(F).Name) && P.Busy == null && App.Format is { Works: true };
            return Row(10, Button("Save", () => P.Save(F)).If(ok), Button("Sync to Player", Send, "warm").If(ok).Tip("Saves this playlist, then shows what will be copied to your player"));
        });
        return Bar(Wide(text, firmware, name, go));
    }

    /// Saves what's on screen if it changed, then shows what syncing it would do.
    static async Task Send()
    {
        var d = P.Draft(F);
        var l = F.Page == Page.Playlist ? P.Saved.FirstOrDefault(s => s.File == F.Name && s.Name == d.Name && s.Paths.SequenceEqual(d.Entries.Select(e => e.Song.Path))) : null;
        if ((l ?? await P.Save(F, true)) is { } saved) await App.Cards.Send(saved);
    }
}

static class Extra
{
    public static T End<T>(this T c) where T : Layoutable { c.HorizontalAlignment = HorizontalAlignment.Right; return c; }
    public static T Mid<T>(this T c) where T : Layoutable { c.VerticalAlignment = VerticalAlignment.Center; return c; }
    public static T Most<T>(this T c, double w) where T : Layoutable { c.MaxWidth = w; return c; }
}
