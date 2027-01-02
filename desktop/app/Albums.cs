using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using static DAPtimizer.Ui;

namespace DAPtimizer;

public class AlbumPage : UserControl
{
    readonly MainWindow window; readonly Guide guide;
    int columns = 4;
    readonly RowList grid = new() { Padding = new(14, 14) };
    readonly HashSet<string> open = [], more = [];
    SongInfo[] songs = []; string? songsOf, problem; bool loaded; int reading;

    string? picked; int shownColumns;  // the album whose details were open last, and how many covers were beside each other

    public AlbumPage(Guide guide, MainWindow window)
    {
        this.window = window; this.guide = guide;
        var page = new DockPanel();
        var bar = guide.Spot("bar", new Part(() => (App.Store.Phase, App.Store.Albums, App.Store.Folder, App.Store.Stopping), BottomBar));
        DockPanel.SetDock(bar, Dock.Bottom);
        page.Children.Add(bar);
        var g = new Grid { ColumnDefinitions = new("*,1,340") };
        var covers = new DockPanel();
        var head = new Part(() => (App.Store.Filter, App.Store.Albums, App.Store.Skipped, App.Store.Search, App.Store.HasLoaded, App.Store.Unavailable, App.Store.Folder, (Settings.Now.SortByArtist, App.Store.Phase)), Health); DockPanel.SetDock(head, Dock.Top); covers.Children.Add(head);
        covers.Children.Add(new Part(() => (App.Store.Filter, App.Store.Albums, App.Store.Skipped, App.Store.Search, App.Store.HasLoaded, (App.Store.Unavailable, App.Store.Folder), (columns, Settings.Now.SortByArtist), App.Store.Filter.Page == Page.Artist ? App.Lists.Songs : null), Albums));
        g.Children.Add(guide.Spot("albums", covers));
        g.Children.Add(Upright().In(1));
        g.Children.Add(new Part(() => (App.Store.Selection, App.Store.Albums, App.Store.Phase, songs, loaded, problem, (open.Count, more.Count), App.Store.Filter.Page == Page.Artist), () =>
        {
            // the covers have the whole width until an album is picked
            var none = App.Store.Selected.Length == 0;
            if (!none) picked = App.Store.Selected[0].Id;
            g.ColumnDefinitions[1].Width = new(none ? 0 : 1); g.ColumnDefinitions[2].Width = new(none ? 0 : 340);
            if (none) return null;
            var close = Button(new Border { Width = 26, Height = 26, CornerRadius = R(13), Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Colors.Black, .65), Child = Icon("close", 12, Avalonia.Media.Brushes.White) }, App.Store.Unpick, "plain").Named("Close the details", "Close the details (Esc)");
            close.HorizontalAlignment = HorizontalAlignment.Right; close.VerticalAlignment = VerticalAlignment.Top; close.Margin = new(8);
            return new Panel().With(Details(), close);
        }).In(2));
        page.Children.Add(g);
        Content = page;
        grid.SizeChanged += (_, e) => { var n = Math.Max(2, (int)((e.NewSize.Width - 44) / 178)); if (n != columns) { columns = n; App.Changed(); } };
    }

    // ---------- how the library is doing ----------
    /// Tiles that choose which albums show below, and how they're sorted.
    static Control? Health()
    {
        var s = App.Store; var page = s.Filter.Page;
        if (!s.Filter.IsHealth || s.Folder == null || s.Unavailable != null || !s.HasLoaded || s.Albums.Length + s.Skipped.Length == 0) return null;
        (string, IBrush, string, int, string, bool, Action) View(Page p, string icon, IBrush color, string name, int n, string tip) => (icon, color, name, n, tip, page == p, () => App.Store.Filter = new(p));
        List<(string, IBrush, string, int, string, bool, Action)> l = [View(Page.All, "grid", Bright, "All music", s.Albums.Length, "Every album in your library"), View(Page.Needs, "wand", Amber, "Needs work", s.Needs.Length, "Albums the app can optimize"), View(Page.Ready, "checked", Mint, "Ready", s.Ready.Length, "Albums with nothing left to do")];
        if (s.Attention.Length > 0) l.Add(View(Page.Attention, "warning", Coral, "Needs attention", s.Attention.Length, "Albums the app couldn't finish"));
        l.Add(View(Page.Skipped, "minus", Soft, "Not included", s.Skipped.Length, "Files the app leaves as they are"));
        void Sort(bool artist) { Settings.Now.SortByArtist = artist; Settings.Now.Save(); App.Changed(); }
        var by = Settings.Now.SortByArtist; var n = s.Visible.Length;
        var words = page == Page.Skipped ? s.Skipped.Length == 0 ? "" : "These were left as they are." : Say.Plural(n, "album") + (s.Search.Trim() == "" ? "" : " found");
        var line = Wide(Text(words, color: Soft), page == Page.Skipped ? null : Text("Sort by", color: Soft), page == Page.Skipped ? null : Segments([("Album title", !by, () => Sort(false)), ("Artist name", by, () => Sort(true))]));
        line.MinHeight = 34; line.SizeChanged += (_, e) => line.Children[0].IsVisible = page == Page.Skipped || e.NewSize.Width >= 340;  // sorting comes first in a small window
        var pick = page == Page.Skipped ? null : Wide(Text("Hold Ctrl to pick several albums", color: Soft, wrap: true), Button(Combine.Label, () => App.ShowDiscs(), "small").If(s.Phase == Phase.Idle));
        return new Border { Padding = new(24, 16, 24, 12), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), Child = Col(12, Tiles([.. l]), line, pick) };
    }

    // ---------- the covers ----------
    Control? Albums()
    {
        var s = App.Store;
        if (s.Folder == null) return Message("headphones", "Get your music ready for your player", "Choose the folder that holds your music. DAPtimizer checks it and shows what each album needs. Nothing changes until you optimize.",
            Col(10, Button("Choose Music Folder", window.ChooseFolder, "warm").Center(), Button("My Music Is in Several Places", () => App.Store.Filter = Filter.Gather, "link").Center(), Button("Show the Guide", guide.Start, "link").Center()));
        if (s.Unavailable is { } why) return Problem("Can't open this library", "drive", why);
        if (s.Filter.Page == Page.Skipped && s.Search == "" && s.HasLoaded) return s.Skipped.Length > 0 ? SkippedList() : Message("checked", "Nothing was left out", $"The app can update every song in {s.Name}.");
        if (s.HasLoaded && s.Albums.Length == 0) return Problem("No music found", "list", $"There are no songs this app can update in {s.Name}.");
        if (s.Filter.Page == Page.Artist && s.Albums.Any(a => a.Artist == s.Filter.Name)) return ArtistPage.Make(s.Filter.Name);
        var l = s.Visible;
        if (s.HasLoaded && l.Length == 0)
            return s.Search != "" ? Message("search", $"No results for \"{s.Search.Trim()}\"", "Check the spelling or try another search.")
                : s.Filter.Page == Page.Needs ? Message("checked", "Nothing left to optimize", s.Attention.Length == 0 ? $"Every album in your library is ready for {(Daps.List.Length > 1 ? "your DAPs" : Daps.Now.Name)}." : "Click Needs attention above for albums the app couldn't finish.")
                : Message("grid", "No albums here", "");
        grid.Show(l.Chunk(columns).Select(row => (Func<Control>)(() =>
        {
            var g = new Grid { ColumnSpacing = 22, Margin = new(0, 8, 0, 14) };
            for (var i = 0; i < columns; i++) g.ColumnDefinitions.Add(new(1, GridUnitType.Star));
            for (var i = 0; i < row.Length; i++) g.Children.Add(new Tile(row[i]).In(i));
            return g;
        })));
        // opening or closing the details changes how many covers fit beside each other, so the one that was clicked is kept in sight
        var at = Array.FindIndex(l, a => a.Id == picked);
        if (columns != shownColumns && at >= 0) { var row = at / columns; Avalonia.Threading.Dispatcher.UIThread.Post(() => grid.ScrollIntoView(row), Avalonia.Threading.DispatcherPriority.Loaded); }
        shownColumns = columns;
        return grid.Loose();
    }

    Control Problem(string title, string icon, string text) => Message(icon, title, text, Button("Choose Another Folder", window.ChooseFolder, "warm").Center());

    static Control SkippedList()
    {
        var l = new RowList();
        l.Show([.. App.Store.Skipped.Select(s => (Func<Control>)(() => new Border
        {
            Background = Fill, CornerRadius = R(10), Padding = new(12), Margin = new(0, 3), Child = Col(3, Text(s.Path), Text(s.Reason, 12, Soft, wrap: true)),
        }.Menu(() => [Show(Computer.Full(App.Store.Folder, s.Path))])))]);
        return l;
    }

    // ---------- the picked album ----------
    Control Details()
    {
        var chosen = App.Store.Selected;
        if (chosen.Length == 1) return One(chosen[0]);
        return Many(chosen);
    }

    Control One(Album a)
    {
        if (songsOf != a.Id + string.Join("|", a.Changes.Select(c => c.Title + c.Detail)) + App.Store.Phase.ToString().Replace("Scanning", "Idle")) Read(a);
        var d = new DockPanel();
        if (a.NeedsWork)
        {
            var b = Button("Apply to This Album", () => App.Store.Optimize([a]), "warm").Stretch().If(App.Store.Phase == Phase.Idle).At(new(16));
            DockPanel.SetDock(b, Dock.Bottom);
            d.Children.Add(b);
        }
        var col = Col(16, Cover(a.Thumb, 14),
            Col(4, new SelectableTextBlock { Text = a.Title, FontSize = 20, TextWrapping = TextWrapping.Wrap }, Text(a.Artist, 14, Soft, wrap: true), Text(Say.Plural(a.Tracks, "song") + (a.Discs > 1 ? $", {a.Discs} discs" : ""), 12, Faint)),
            a.NeedsWork || a.Warnings.Length > 0 ? null : Row(8, Icon("checked", 16, Mint), Text("Ready for your player", color: Mint)));
        if (a.Apart.Length > 1) col.Children.Add(new Border { Background = Fill, CornerRadius = R(10), Padding = new(12), Child = new Grid { ColumnDefinitions = new("28,*") }.With(Icon("disc", 17, Amber).LeftSide().Top(),
            Text($"This looks like disc {Array.IndexOf(a.Apart, a.Id) + 1} of {a.Apart.Length} of {a.Whole}. Your player shows the discs as separate albums.", 12, wrap: true).In(1)) });
        var idle = App.Store.Phase == Phase.Idle;
        col.Children.Add(Row(8, Button("Choose Cover\u2026", () => App.ShowCovers(a), "small").If(idle), Combine.Of(a) is { } c_ ? Button("Combine Discs\u2026", () => App.ShowCombine(c_), "small").If(idle) : null));
        col.Children.Add(Button("Edit Details\u2026", () => App.ShowDetails(a.Songs), "small").If(idle && a.Songs.Length > 0).LeftSide());
        foreach (var w in a.Warnings) col.Children.Add(new Grid { ColumnDefinitions = new("26,*") }.With(Icon("warning", 15, Coral).LeftSide(), Text(w, 12, Coral, bold: true, wrap: true).In(1)));
        foreach (var c in a.Changes) col.Children.Add(ChangeRow(c));
        col.Children.Add(Songs(a));
        d.Children.Add(new ScrollViewer { Content = col.At(new(20)) });
        return d;
    }

    public static Control ChangeRow(Change c)
    {
        var pair = c.Kind == "artist"
            ? Col(2, new TextBlock { Text = c.Title, FontSize = 13, Foreground = Soft, TextDecorations = TextDecorations.Strikethrough, TextWrapping = TextWrapping.Wrap }, Text(c.Detail, wrap: true))
            : Col(2, Text(c.Title, wrap: true), Text(c.Detail, 12, Soft, wrap: true));
        var icon = Icon(KindIcon(c.Kind), 14, Amber); icon.HorizontalAlignment = HorizontalAlignment.Center;
        return new Grid { ColumnDefinitions = new("40,*") }.With(new Border { Width = 28, Height = 28, CornerRadius = R(8), Background = Tint, Child = icon, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top }, pair.In(1));
    }

    static Control Many(Album[] l)
    {
        Album[] work = [.. l.Where(a => a.NeedsWork)];
        var pile = new Panel { Height = 210, Width = 220 };
        foreach (var (a, i) in l.Take(3).Select((a, i) => (a, i)).Reverse())
            pile.Children.Add(new Border { Child = Cover(a.Thumb, 10, 150), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, RenderTransform = new TransformGroup { Children = { new RotateTransform(i * 7 - 5), new TranslateTransform(i * 16 - 14, 0) } } });
        var d = new DockPanel();
        if (work.Length > 0)
        {
            var b = Button(Fixes.ReviewLabel(work.Length), () => App.ShowReview(work), "warm").Stretch().If(App.Store.Phase == Phase.Idle).At(new(16));
            DockPanel.SetDock(b, Dock.Bottom); d.Children.Add(b);
        }
        d.Children.Add(new StackPanel { Spacing = 14, VerticalAlignment = VerticalAlignment.Center }.With(pile, Text(Say.Plural(l.Length, "album") + " picked", 18).Center(), Text(work.Length == 0 ? "All of them are ready" : $"{work.Length} need work", color: Soft).Center(),
            Button("Combine into One Album\u2026", () => App.ShowCombine(Combine.Of(l))).Center().If(App.Store.Phase == Phase.Idle),
            Button("Edit Details\u2026", () => App.ShowDetails([.. l.SelectMany(a => a.Songs)])).Center().If(App.Store.Phase == Phase.Idle)));
        return d;
    }

    // ---------- its songs, with the tags that are in the files right now ----------
    async void Read(Album a)
    {
        songsOf = a.Id + string.Join("|", a.Changes.Select(c => c.Title + c.Detail)) + App.Store.Phase.ToString().Replace("Scanning", "Idle");
        if (App.Store.Phase == Phase.Working) return;
        var mine = ++reading;
        songs = []; loaded = false; problem = null; open.Clear(); more.Clear();
        await Task.Delay(200);  // clicking quickly through albums only reads the one you stop on
        if (mine != reading || App.Store.Folder is not { } library) return;
        SongInfo[] found = [];
        var failure = await Engine.WithFile(Json.Write(a.Songs), "json", f => Engine.Run("playlists.py", library, ["tags", "--list", f], null, e => { if (e.Str("type") == "tags") found = e.GetProperty("songs").As<SongInfo[]>() ?? []; }));
        if (mine != reading) return;
        songs = found; problem = failure; loaded = true;
        if (Settings.Now.ShowTags) open.UnionWith(found.Select(s => s.Path));
        App.Changed();
    }

    Control Songs(Album a)
    {
        var col = Col(8, Divider(), Wide(Text("Songs and tags"), songs.Length == 0 ? null : Button(open.Count == 0 ? "Show All" : "Hide All", () =>
        {
            Settings.Now.ShowTags = open.Count == 0; Settings.Now.Save();
            if (open.Count == 0) open.UnionWith(songs.Select(s => s.Path)); else open.Clear();
            App.Changed();
        }, "small")));
        if (!loaded) col.Children.Add(Text("Reading the tags", 12, Soft));
        else if (problem != null) col.Children.Add(Text(problem, 12, Soft, wrap: true));
        else
        {
            var odd = songs.Count(s => s.Notes.Length > 0);
            if (odd > 0) col.Children.Add(Row(8, Icon("warning", 14, Amber), Text(Say.Plural(odd, "song") + " to look at", 12, Amber)));
            foreach (var s in songs) col.Children.Add(SongView(a, s));
        }
        return col;
    }

    Control SongView(Album a, SongInfo s)
    {
        var isOpen = open.Contains(s.Path); var title = s.Title == "" ? s.File : s.Title;
        var number = s.Track == 0 ? "\u2013" : s.Disc > 1 || a.Discs > 1 ? $"{Math.Max(1, s.Disc)}-{s.Track}" : s.Track.ToString();
        var head = Button(new Grid { ColumnDefinitions = new("30,*") }.With(Text(number, 12, Soft).Top(), Wide(Col(1, Text(title, 12.5, wrap: true), isOpen ? null : Text(s.Value("Artist"), 11.5, Soft)),
            s.Notes.Length > 0 ? Icon("warning", 12, Amber) : null, Text(Say.Clock(s.Secs), 12, Soft), Icon(isOpen ? "down" : "right", 11, Faint, 2.4)).In(1)), () => { if (!open.Remove(s.Path)) open.Add(s.Path); App.Changed(); }, "plain").Stretch();
        head.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        head.Named($"{title}, {(isOpen ? "hide" : "show")} tags").Menu(() => [AddToPlaylist(() => [s.Path]), Item("Edit Details\u2026", () => App.ShowDetails([s.Path]), App.Store.Phase == Phase.Idle), Show(s.Path)]).Drags(() => new Move([s.Path], title, s.Value("Artist"), Song: true));
        var col = Col(6, head);
        if (isOpen)
        {
            foreach (var n in s.Notes) col.Children.Add(Text(n, 11.5, Amber, bold: true, wrap: true).At(new(6, 0)));
            string[][] lines = [.. s.Tags, ["File", s.File], .. more.Contains(s.Path) ? s.More : []];
            var g = new Grid { ColumnDefinitions = new("100,*"), RowSpacing = 3, Margin = new(6, 0) };
            foreach (var (x, i) in lines.Select((x, i) => (x, i)))
            {
                g.RowDefinitions.Add(new(GridLength.Auto));
                var name = Text(x[0], 11.5, Soft).Top(); var value = new SelectableTextBlock { Text = x[^1] == "" ? "Empty" : x[^1], FontSize = 12.7, TextWrapping = TextWrapping.Wrap, MaxLines = 6, Foreground = x[^1] == "" ? Faint : Bright }.In(1);
                Grid.SetRow(name, i); Grid.SetRow(value, i); g.Children.Add(name); g.Children.Add(value);
            }
            col.Children.Add(g);
            col.Children.Add(Row(16, Button("Edit", () => App.ShowDetails([s.Path]), "link").Named("Edit " + title).If(App.Store.Phase == Phase.Idle), s.More.Length == 0 ? null : Button(more.Contains(s.Path) ? "Fewer tags" : Say.Plural(s.More.Length, "more tag"), () => { if (!more.Remove(s.Path)) more.Add(s.Path); App.Changed(); }, "link"),
                Button(Computer.ShowWord, () => Computer.Reveal(s.Path), "link")).At(new(6, 0)));
        }
        return new Border { Child = col, Padding = new(4), CornerRadius = R(8), Background = isOpen ? Fill : Clear };
    }

    // ---------- the bar ----------
    Control BottomBar()
    {
        var s = App.Store;
        if (s.Phase != Phase.Idle) return Busy(() => s.Stopping ? "Stopping after this song" : s.ProgressText, () => s.Progress, s.Phase == Phase.Working ? Button("Stop", s.Stop).If(!s.Stopping) : null);
        if (s.Albums.Length == 0) return Bar(Text(s.Folder == null ? "Choose a music folder to start" : "No albums to show", 14));
        int needs = s.Needs.Length, odd = s.Attention.Length;
        return Bar(Wide(BarText(needs > 0 ? $"{Say.Plural(needs, "album")} to optimize" : odd == 0 ? "Your library is ready" : $"{Say.Plural(odd, "album")} still {(odd == 1 ? "needs" : "need")} attention", $"{s.Albums.Length - needs:N0} of {s.Albums.Length:N0} done"),
            needs == 0 ? null : Button(Fixes.ReviewLabel(needs), () => App.ShowReview(s.Needs), "warm")));
    }
}

public class Tile : UserControl
{
    readonly Album album; readonly Border ring;
    public string Id => album.Id;
    /// Small ones are for an artist's own page, where the artist doesn't need to be named again.
    public Tile(Album a, bool small = false)
    {
        album = a;
        var badge = Row(6);
        if (a.Warnings.Length > 0) badge.Children.Add(Icon("warning", 13, Coral, 2.2));
        foreach (var k in (string[])["cover", "artist", "tags", "volume"]) if (a.Changes.Any(c => c.Kind == k)) badge.Children.Add(Icon(KindIcon(k), 13, Amber, 2.2));
        if (badge.Children.Count == 0) badge.Children.Add(Icon("check", 13, Mint, 2.8));
        var cover = new Panel().With(Cover(a.Thumb), new Border { Child = badge, Background = Badge, CornerRadius = R(12), Padding = new(8, 5), Margin = new(8), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom });
        ring = new Border { Child = cover, BorderThickness = new(3), Padding = new(2), CornerRadius = Look.Retro ? default : R(14), BorderBrush = Clear };
        Content = new Border { Background = Clear, Child = Col(6, ring, Col(2, Text(a.Title), small ? null : Text(a.Artist, 12, Soft)).At(new(5, 0))) };
        Focusable = true; Cursor = new(StandardCursorType.Hand); VerticalAlignment = VerticalAlignment.Top;
        this.Named($"{a.Title}, {a.Artist}, {(a.NeedsWork ? "needs work" : "ready")}", $"{a.Title} by {a.Artist}");
        PointerReleased += (_, e) => { if (e.InitialPressMouseButton == MouseButton.Left && new Rect(Bounds.Size).Contains(e.GetPosition(this))) App.Store.Select(a.Id, e.KeyModifiers.HasFlag(KeyModifiers.Control), true); };
        KeyDown += (_, e) => { if (e.Key is Key.Enter or Key.Space) { App.Store.Select(a.Id, e.KeyModifiers.HasFlag(KeyModifiers.Control), true); e.Handled = true; } };
        PointerEntered += (_, _) => cover.Opacity = .88; PointerExited += (_, _) => cover.Opacity = 1;
        // A right-click on one of several picked albums means all of them.
        this.Drags(() => Move.Of(a)).Menu(() => [a.NeedsWork ? Item("Apply Changes to This Album", () => _ = App.Store.Optimize([a]), App.Store.Phase == Phase.Idle) : null,
            AddToPlaylist(() => App.Store.Selection.Contains(a.Id) ? App.Store.Visible.Where(x => App.Store.Selection.Contains(x.Id)).SelectMany(x => x.Songs) : a.Songs), ChangeArtist(() => Move.Of(a)),
            Item("Edit Details\u2026", () => App.ShowDetails(App.Store.Selection.Contains(a.Id) ? [.. App.Store.Visible.Where(x => App.Store.Selection.Contains(x.Id)).SelectMany(x => x.Songs)] : a.Songs), App.Store.Phase == Phase.Idle),
            Item("Choose Cover\u2026", () => App.ShowCovers(a), App.Store.Phase == Phase.Idle), Combine.Of(a) is { } c ? Item("Combine Discs\u2026", () => App.ShowCombine(c), App.Store.Phase == Phase.Idle) : null, Show(a.Base)]);
    }
    void Ring() => ring.BorderBrush = App.Store.Selection.Contains(album.Id) ? Warm : IsFocused ? Line : Clear;
    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e) { base.OnAttachedToVisualTree(e); App.Store.SelectionChanged += Ring; GotFocus += (_, _) => Ring(); LostFocus += (_, _) => Ring(); Ring(); }
    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e) { base.OnDetachedFromVisualTree(e); App.Store.SelectionChanged -= Ring; }
}

static class More
{
    public static T Center<T>(this T c) where T : Layoutable { c.HorizontalAlignment = HorizontalAlignment.Center; return c; }
    public static T Top<T>(this T c) where T : Layoutable { c.VerticalAlignment = VerticalAlignment.Top; return c; }
}
