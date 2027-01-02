using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Controls.Templates;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Platform.Storage;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using static DAPtimizer.Ui;

namespace DAPtimizer;

public class TheApp : Application
{
    public override void Initialize()
    {
        Styles.Add(new FluentTheme());
        Look.Set(Settings.Now.Theme, false);
    }
    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime d) { var w = new MainWindow(); d.MainWindow = w; w.Begin(); }
        base.OnFrameworkInitializationCompleted();
    }

    [STAThread]
    public static void Main(string[] args)
    {
        using var one = new Mutex(true, (OperatingSystem.IsLinux() ? "Global\\" : "") + "DAPtimizer-app", out var first);
        if (!first) return;  // it's open already, and two copies would get in each other's way
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Bugs.Crashing(e.ExceptionObject);
        AppBuilder.Configure<TheApp>().UsePlatformDetect().StartWithClassicDesktopLifetime(args);
    }
}

/// A row of the sidebar. One without a page is a title, and one that folds hides the rows under it.
record SideRow(string Label, string Icon, int Count, Filter? Filter, SavedList? List = null, bool Folds = false, bool Hidden = false, bool Nested = false)
{
    /// Music health stays the open row whichever of its tiles is chosen.
    public bool Opens(Filter f) => Filter == f || Filter == Filter.All && f.IsHealth;
}

public class MainWindow : Window
{
    readonly Action update;
    readonly Panel layers = new();
    readonly TextBox search = new() { Width = 230, VerticalAlignment = VerticalAlignment.Center };
    readonly ListBox side = new() { Background = Clear, BorderThickness = new(0), Padding = new(0, 0, 0, 10) };
    readonly Guide guide;
    bool queued;
    object? sideKey; bool filling, dapsOpen;
    DispatcherTimer? timer;

    public MainWindow()
    {
        Title = "DAPtimizer"; Background = Back; MinWidth = 960; MinHeight = 600; Foreground = Bright; FontSize = 14;
        Width = Settings.Now.Width; Height = Settings.Now.Height;
        try { Icon = new(AssetLoader.Open(new("avares://DAPtimizer/icon.png"))); } catch (Exception x) when (x is FileNotFoundException or InvalidOperationException) { }
        guide = new(this);
        App.Changed = () => { App.Themed?.Invoke(); if (queued) return; queued = true; Dispatcher.UIThread.Post(() => { queued = false; Show_(); }, DispatcherPriority.Background); };
        Bugs.Open = url => _ = Launcher.LaunchUriAsync(new(url));
        App.Ask = Ask; App.ShowReport = r => _ = Report(r); App.ShowMove = m => _ = AskMove(m);
        App.ShowCovers = a => _ = Fixes.ChooseCover(a, this, Show); App.ShowCombine = c => _ = Fixes.Join(c, Show); App.ShowDetails = l => _ = Details.Edit(l, Show); App.ShowReview = l => _ = Fixes.Review(l, Show);
        App.EditDap = (d, c) => Profiles.Edit(d, c, Show); App.AskWhose = c => Profiles.Whose(c, Show); App.OpenFirmware = d => Flash.Open(d, this, Show);
        (var root, update) = Part.Root(() => Look.Now, Window_);
        layers.Children.Add(root);
        layers.Children.Add(new Part(() => (App.Lists.Notice, Look.Now), NoticeView));
        layers.Children.Add(new Part(() => (Engine.Slow > 0, Look.Now), () => Engine.Slow == 0 ? null : SlowView()));
        layers.Children.Add(guide);
        notice = (Part)layers.Children[1]; slow = (Part)layers.Children[2];
        Content = layers;
        search.TextChanged += (_, _) => { if (App.Store.Search == (search.Text ?? "")) return; App.Store.Search = search.Text ?? ""; App.Changed(); };
        KeyDown += async (_, e) =>
        {
            if (dialog != null || Guide.Showing) return;
            var ctrl = e.KeyModifiers == KeyModifiers.Control;
            if (ctrl && e.Key == Key.O) { e.Handled = true; await ChooseFolder(); }
            else if (ctrl && e.Key == Key.F) { e.Handled = true; search.Focus(); }
            else if (e.Key == Key.Escape && App.Store.Selection.Count > 0) { e.Handled = true; App.Store.Unpick(); }
            else if (e.Key == Key.F5 && App.Store.Phase == Phase.Idle) { e.Handled = true; await App.Store.Scan(); }
        };
        Closing += OnClosing;
        side.Classes.Add("side");
        side.ItemTemplate = new FuncDataTemplate<SideRow>((r, _) => r == null ? null : SideView(r), false);
        side.ContainerPrepared += (_, e) => { if (e.Container is ListBoxItem i && side.Items[e.Index] is SideRow r) { i.IsEnabled = r.Filter != null || r.Folds; i.Opacity = 1; } };
        side.SelectionChanged += (_, _) =>
        {
            if (side.SelectedItem is SideRow { Filter: { } f }) { if (!((SideRow)side.SelectedItem).Opens(App.Store.Filter)) App.Store.Filter = f; return; }
            if (side.SelectedItem is not SideRow || filling) return;
            // the arrow keys skip titles
            var rows = side.Items.OfType<SideRow>().ToList(); int was = rows.FindIndex(r => r.Opens(App.Store.Filter)), at = side.SelectedIndex, step = at > was ? 1 : -1;
            while (at >= 0 && at < rows.Count && rows[at].Filter == null) at += step;
            Dispatcher.UIThread.Post(() => side.SelectedIndex = at >= 0 && at < side.ItemCount ? at : was);
        };
    }
    readonly Part notice, slow;

    static Control SlowView() => new Border
    {
        Width = 420, Padding = new(14), Margin = new(0, 12, 0, 0), CornerRadius = R(12), Background = Raised, BorderBrush = Line, BorderThickness = new(1),
        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top,
        Child = new Grid { ColumnDefinitions = new("30,*") }.With(Icon("warning", 17, Amber).At(new(0, 1, 0, 0)), Col(3, Text("Waiting for a drive", 13),
            Text("Your music folder or card is slow to answer. It may be waking up, or files kept in the cloud may still be downloading.", 12, Soft, wrap: true)).In(1)),
    };

    public async void Begin()
    {
        if (!Settings.Now.GuideSeen) guide.Start();
        App.Store.SettingsChanged();
        _ = Bugs.AskAboutCrash();
        await App.Cards.Watch();
        var drives = await Task.Run(Computer.Drives); var looking = false;
        timer = new(TimeSpan.FromSeconds(3), DispatcherPriority.Background, async (_, _) =>
        {
            if (looking) return;
            looking = true;
            var now = await Task.Run(Computer.Drives);
            looking = false;
            if (now == drives && (now == App.Cards.DrivesThen || App.Cards.Busy != null)) return;
            drives = now;
            await Task.Delay(1000);
            while (App.Cards.Busy != null) await Task.Delay(300);
            await App.Cards.Watch();
        });
        timer.Start();
    }

    /// Finishes the song it's on before the app closes, so nothing is left half done.
    async void OnClosing(object? _, WindowClosingEventArgs e)
    {
        if (WindowState == WindowState.Normal) { Settings.Now.Width = Width; Settings.Now.Height = Height; Settings.Now.Save(); }
        if (App.Store.Phase != Phase.Working && !App.Cards.Copying && !App.Places.Copying && !Flash.Copying) return;
        e.Cancel = true;
        if (App.Closing) return;
        App.Closing = true;
        App.Store.Stop(); App.Cards.Stop(); App.Places.Stop(); Flash.Stop();
        while (App.Store.Phase == Phase.Working || App.Cards.Copying || App.Places.Copying || Flash.Copying) await Task.Delay(100);
        Close();
    }

    public void Show_()
    {
        reshape?.Invoke();
        update(); notice.Update(); slow.Update(); guide.Update();
        if ((search.Text ?? "") != App.Store.Search) search.Text = App.Store.Search;
        search.PlaceholderText = App.Store.Filter.IsPlaylist ? "Add a song" : App.Store.Filter.Page == Page.DapLists ? "Playlist" : "Album or artist";
        ShowSide();
    }

    public async Task ChooseFolder()
    {
        if (App.Store.Phase == Phase.Working) return;
        var start = await StorageProvider.TryGetFolderFromPathAsync(App.Store.Folder ?? Environment.GetFolderPath(Environment.SpecialFolder.MyMusic));
        var got = await StorageProvider.OpenFolderPickerAsync(new() { Title = "Choose the folder that holds your music. Don't choose your player.", SuggestedStartLocation = start });
        if (got.Count > 0 && got[0].TryGetLocalPath() is { } p) App.Store.ChooseFolder(p);
    }

    // ---------- the window ----------
    Control Window_()
    {
        var g = new Grid { ColumnDefinitions = new("284,*") };
        var left = new DockPanel { Background = Side };
        var card = PlayerCard(); DockPanel.SetDock(card, Dock.Top);
        left.Children.Add(card); left.Children.Add(guide.Spot("sidebar", side.Loose()));
        sideKey = null;  // its rows are made again, in the shapes of the theme
        var right = new DockPanel();
        var top = TopBar(); DockPanel.SetDock(top, Dock.Top);
        right.Children.Add(top);
        right.Children.Add(new Part(() => App.Store.Filter.IsPlaylist ? 1 : App.Store.Filter.Page switch { Page.Sync or Page.DapMusic or Page.DapLists => 2, Page.Gather => 3, Page.Options => 4, _ => 0 }, () => App.Store.Filter.IsPlaylist ? new PlaylistPage(guide, this) : App.Store.Filter.IsDap ? new SyncPage(guide) : App.Store.Filter.Page == Page.Gather ? new GatherPage(guide, this) : App.Store.Filter.Page == Page.Options ? new OptimizePage(guide) : new AlbumPage(guide, this)));
        Grid.SetColumn(right, 1);
        g.Children.Add(left); g.Children.Add(right);
        return g;
    }

    Control TopBar()
    {
        var title = new Part(() => (App.Store.Filter, App.Lists.Saved), () => Text(App.Store.Filter.Page switch
        {
            Page.All or Page.Needs or Page.Ready or Page.Attention or Page.Skipped => "Music health", Page.Artist => "Artist",
            Page.NewPlaylist => "New playlist", Page.ImportList => "Import a list", Page.Sync => "Sync DAP", Page.DapMusic => "DAP music", Page.DapLists => "DAP playlists", Page.Gather => "Gather music", Page.Options => "Optimization settings", _ => App.Lists.Saved.FirstOrDefault(s => s.File == App.Store.Filter.Name)?.Name ?? "Playlist",
        }, 17));
        var tools = new Part(() => (App.Store.Filter.IsPlaylist || App.Store.Filter.IsDap || App.Store.Filter.Page is Page.Gather or Page.Options, App.Store.Phase, App.Store.UndoDate, App.Store.Folder), () => App.Store.Filter.IsPlaylist || App.Store.Filter.IsDap || App.Store.Filter.Page is Page.Gather or Page.Options ? null : Row(4,
            Ui.Button(Icon("undo"), ConfirmUndo, "plain").Named("Undo last run", "Undo the last run").If(App.Store.UndoDate != null && App.Store.Phase == Phase.Idle),
            Ui.Button(Icon("refresh"), App.Store.Scan, "plain").Named("Check again", "Check the library again (F5)").If(App.Store.Phase == Phase.Idle && App.Store.Folder != null)));
        var help = Ui.Button(Icon("info"), guide.Start, "plain").Named("Show the guide", "Show the guide");
        var gear = guide.Spot("settings", Ui.Button(Icon("gear"), OpenSettings, "plain").Named("Settings", "Settings"));
        return new Border { Background = Look.Now.Bright || Look.Retro ? BarBack : Clear, Height = 56, Padding = new(24, 0, 16, 0), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), Child = Wide(title, tools, search.Loose().Named("Search"), help, gear) };
    }

    public async Task OpenSettings() { await Show(Look.Page, 860); App.Themed = null; }

    async Task ConfirmUndo()
    {
        if (await Ask("Undo the last run?", $"This puts back {Say.Plural(App.Store.UndoFiles, "file")} from {App.Store.UndoneWhen}. " + (App.Store.UndoOlder ? "This run is from an older version of the app, so any later edits to the same covers and tags are lost." : "Covers and tags you've changed since then are kept."), ["Undo", "Cancel"]) == "Undo") await App.Store.Undo();
    }

    Control PlayerCard()
    {
        var info = Ui.Button(Icon("info", 15, Soft), () => { }, "plain").Named("About this DAP's settings");
        info.Flyout = new Flyout { Placement = PlacementMode.RightEdgeAlignedTop };
        ((Flyout)info.Flyout).Opening += (_, _) => ((Flyout)info.Flyout).Content = Col(8, Text(App.Store.Player.Name, 14), App.Store.Player.Untested is { } untested ? Note(untested) : null, Text(App.Store.Player.Note, 13, wrap: true)).At(new(6)).Wid(290);
        return new Border
        {
            Background = Look.Retro ? Avalonia.Media.Brushes.Black : Look.Now.Bright ? Raised : Fill, BorderBrush = Line, BorderThickness = new(Look.Now.Bright || Look.Retro ? 1 : 0), [Avalonia.Controls.Documents.TextElement.ForegroundProperty] = Look.Retro ? Amber : Bright, CornerRadius = R(12), Padding = new(14), Margin = new(10, 12, 10, 8),
            Child = new Part(() => (App.Store.Phase == Phase.Working, App.Cards.Copying, Daps.List, Daps.Now, App.Store.Folder, dapsOpen, App.Store.Filter.IsDap ? App.Store.Filter.Page : Page.All, App.Cards.Log), () => Col(11,
                Wide(Text("Your DAP", 12.6, Soft), info.Loose()),
                guide.Spot("player", DapMenu().If(!App.Cards.Copying && App.Store.Phase != Phase.Working)),
                App.Store.Folder == null ? null : Col(1, DapRow(Filter.Sync, "sync", "Sync DAP", 0, "Copy your music and playlists to your player"),
                    DapRow(Filter.DapMusic, "note", "DAP music", App.Cards.Log?.Here ?? 0, "Which songs are on your player"), DapRow(Filter.DapLists, "list", "DAP playlists", App.Cards.Log?.ListsHere ?? 0, "Which playlists are on your player")),
                Divider(),
                guide.Spot("folder", Wide(Col(2, Text("Music folder", 12.6, Soft), Text(App.Store.Folder == null ? "None yet" : App.Store.Name, 13.6)), Ui.Button("Change", ChooseFolder, "small").Named("Change music folder")).Tip(App.Store.Folder ?? "Choose the folder that holds your music").If(App.Store.Phase != Phase.Working)))),
        };
    }

    /// Sync DAP and the two pages under it. Filled in and bold when it's open, like the rows below the card.
    static Control DapRow(Filter f, string icon, string text, int count, string tip)
    {
        var on = App.Store.Filter == f;
        var b = Ui.Button(new Border { Background = on ? Picked : Clear, CornerRadius = Look.Material ? R(20) : R(7), Padding = new(f == Filter.Sync ? 8 : 18, 6, 8, 6), Child = new Grid { ColumnDefinitions = new("30,*,Auto") }.With(Icon(icon, 18, on ? OnPicked : Amber).LeftSide(), Text(text, 16, on ? OnPicked : null, bold: on).In(1),
            count == 0 ? null : Text(count.ToString("N0"), 12.6, on ? OnPicked : Soft).In(2)) }, () => App.Store.Filter = f, "plain").Stretch().Named(text, tip);
        b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.Padding = new(0); return b;
    }

    static async Task Install()
    {
        var d = Daps.Now;
        if (await App.OpenFirmware(d) is { } f && Daps.List.FirstOrDefault(x => x.Id == d.Id) is { } x) { Daps.Now = x with { Firmware = f }; App.Cards.Follow(); _ = App.Cards.Note(); }
    }

    /// The DAPs that are set up, to switch between them, change the one in use or add another. It opens in place.
    Control DapMenu()
    {
        Control Line_(string name, string text, string? icon, Action act, bool on = false)
        {
            var b = Ui.Button(new Grid { ColumnDefinitions = new("26,*") }.With(icon == null ? null : Icon(icon, 15, Amber).LeftSide(), Text(text, 13.2, bold: on).In(1)), () => { dapsOpen = false; act(); App.Changed(); }, "plain").Named(name).Stretch();
            b.HorizontalContentAlignment = HorizontalAlignment.Stretch; return b;
        }
        var head = Ui.Button(Wide(Text(Daps.Now.Name, 14.2), Icon(dapsOpen ? "up" : "down", 13)), () => { dapsOpen = !dapsOpen; App.Changed(); }, "plain").Stretch().Named("Your DAP", "Switch to another DAP, or add one");
        head.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        var box = new Border { Child = head, Background = Fill, BorderBrush = Line, BorderThickness = new(1), CornerRadius = R(8), Padding = new(4, 1) };
        if (!dapsOpen) return box;
        var list = Col(1); foreach (var d in Daps.List) list.Children.Add(Line_(d.Name + (d.Id == Daps.Now.Id ? ", chosen" : ""), d.Name, d.Id == Daps.Now.Id ? "check" : null, () => Daps.Load(d.Id), d.Id == Daps.Now.Id));
        return Col(5, box, new ScrollViewer { Content = list, MaxHeight = 250 }, Divider(), Col(1, Line_("Add a DAP", "Add a DAP\u2026", "plus", () => App.EditDap(Daps.Another(), null)), Line_("Edit this DAP", $"Edit {Daps.Now.Name}\u2026", "sliders", () => App.EditDap(Daps.Now, null)),
            Daps.Now.Player.Firmware == null ? null : Line_("Firmware", "Install firmware\u2026", "import", () => _ = Install())));
    }

    // ---------- the sidebar ----------
    const string Care = "Library maintenance";
    static bool InCare(Filter f) => f.IsHealth || f.Page is Page.Gather or Page.Options;

    void ShowSide()
    {
        var s = App.Store; var draft = App.Lists.Draft(Filter.New).Entries.Count;
        bool noCare = Settings.Now.HideMaintenance, noLists = Settings.Now.HidePlaylists, noArtists = Settings.Now.HideArtists;
        // a folded part shows in bold that the open page is inside
        var key = (s.Albums, s.Skipped, s.Folder, App.Lists.Saved, draft, (noCare, noLists, noArtists), (noCare && InCare(s.Filter), noLists && s.Filter.IsPlaylist, noArtists && s.Filter.Page == Page.Artist));
        if (!Equals(key, sideKey))
        {
            sideKey = key;
            List<SideRow> l = [new(Care, "", 0, null, Folds: true, Hidden: noCare)];
            if (!noCare) l.AddRange([new("Gather music", "gather", 0, Filter.Gather, Nested: true), new("Music health", "health", s.Albums.Length, Filter.All, Nested: true), new("Optimization settings", "sliders", 0, Filter.Options, Nested: true)]);
            if (s.Folder != null)
            {
                l.Add(new("Playlists", "", App.Lists.Saved.Length, null, Folds: true, Hidden: noLists));
                if (!noLists) l.AddRange([new("New playlist", "plus", draft, Filter.New), new("Import a list", "import", 0, Filter.Import)]);
                if (!noLists) l.AddRange(App.Lists.Saved.Select(x => new SideRow(x.Name, "list", x.Paths.Length, new(Page.Playlist, x.File), x)));
            }
            if (s.Albums.Length > 0) l.Add(new("Artists", "", s.Artists.Length, null, Folds: true, Hidden: noArtists));
            if (!noArtists) l.AddRange(s.Artists.Select(a => new SideRow(a, "", 0, new(Page.Artist, a))));
            var at = side.Scroll?.Offset ?? default;
            filling = true; side.ItemsSource = l; filling = false;
            if (at.Y > 0) Dispatcher.UIThread.Post(() => { if (side.Scroll is ScrollViewer v) v.Offset = at; }, DispatcherPriority.Loaded);
        }
        var row = side.Items.OfType<SideRow>().FirstOrDefault(r => r.Opens(s.Filter));
        if (!Equals(side.SelectedItem, row)) side.SelectedItem = row;
    }

    Control SideView(SideRow r)
    {
        if (r.Folds)
        {
            var holds = r.Hidden && (r.Label == Care ? InCare(App.Store.Filter) : r.Label == "Artists" ? App.Store.Filter.Page == Page.Artist : App.Store.Filter.IsPlaylist);
            var f = Ui.Button(Wide(Text(r.Label, 12.6, holds ? null : Soft, bold: holds), r.Hidden && r.Count > 0 ? Text(r.Count.ToString("N0"), 12.6, Soft) : null, Icon(r.Hidden ? "right" : "down", 13, Soft)), () =>
            {
                if (r.Label == Care) Settings.Now.HideMaintenance = !r.Hidden; else if (r.Label == "Artists") Settings.Now.HideArtists = !r.Hidden; else Settings.Now.HidePlaylists = !r.Hidden;
                Settings.Now.Save(); App.Changed();
            }, "plain").Stretch().Named((r.Hidden ? "Show " : "Hide ") + r.Label.ToLowerInvariant());
            f.HorizontalContentAlignment = HorizontalAlignment.Stretch; f.Padding = new(8, 5); f.Margin = new(0, 8, 0, 0);
            return f;
        }
        // the style of the open row sets the color and weight, see Ui.Styles
        TextBlock Word(string text, double size, string part) { var t = new TextBlock { Text = text, FontSize = size, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis }; t.Classes.Add(part); return t; }
        var name = Word(r.Label, 16, "name"); var picture = r.Icon == "" ? null : new Border { Child = Icon(r.Icon, 18), HorizontalAlignment = HorizontalAlignment.Left }; picture?.Classes.Add("icon");
        var row = Wide(r.Icon == "" ? name : new Grid { ColumnDefinitions = new("30,*") }.With(picture, name.In(1)), r.Count > 0 ? Word(r.Count.ToString("N0"), 14.4, "count") : null);
        var b = new Border { Child = row, Padding = new(r.Nested ? 18 : 8, 6, 8, 6), CornerRadius = R(7), Background = Clear };
        if (r.Filter == Filter.All) b.Tapped += (_, _) => App.Store.Filter = Filter.All;  // back to all music from one of the tiles
        if (r.Filter!.Page == Page.Artist)
        {
            Move All() => new([.. App.Store.Albums.Where(a => a.Artist == r.Label).SelectMany(a => a.Songs)], r.Label, r.Label);
            b.TakesArtist(r.Label).Drags(All).Menu(() => [AddToPlaylist(() => All().Songs), ChangeArtist(All)]);
        }
        else if (r.Filter.Page is Page.NewPlaylist or Page.Playlist) b.Takes(x => x is Move, (x, _) => App.Lists.Add(((Move)x).Songs, r.Filter));
        if (r.List is { } l) b.Menu(() => [Item("Sync to Player", () => _ = App.Cards.Send(l)), Ui.Show(Computer.Full(App.Store.Folder, l.File)), Item("Move to " + Computer.Bin, () => _ = App.Lists.Trash(l))]);
        return b;
    }

    Control? NoticeView()
    {
        if (App.Lists.Notice is not { } n) return null;
        return new Border
        {
            Background = Raised, BorderBrush = Line, BorderThickness = new(1), CornerRadius = R(20), Padding = new(18, 12), Margin = new(20, 0, 20, 84), MaxWidth = 560, BoxShadow = BoxShadows.Parse("0 6 16 0 #80000000"),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom,
            Child = Wide(Text(n.Text, wrap: true), n.Undo == null ? null : Ui.Button("Undo", () => { n.Undo(); App.Lists.Notice = null; App.Changed(); }, "link")),
        };
    }

    // ---------- questions ----------
    Control? dialog; Action? reshape;
    readonly Queue<(Control, TaskCompletionSource)> later = [];

    /// Shows a panel in the middle of the window. One at a time, the rest wait.
    async Task Show(Func<Action, Control> make, double width = 430)
    {
        while (dialog != null) await Task.Delay(100);
        var done = new TaskCompletionSource();
        var before = FocusManager?.GetFocusedElement();
        var box = new Border { Child = make(() => done.TrySetResult()), Width = width, Padding = new(26), Background = Raised, CornerRadius = R(14), BorderBrush = Line, BorderThickness = new(1), BoxShadow = BoxShadows.Parse("0 12 40 0 #A0000000"), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var was = Look.Now;
        void Reshape() { if (was == Look.Now) return; was = Look.Now; box.CornerRadius = R(14); }  // the theme can change while Settings is open
        reshape = Reshape;
        dialog = new Panel { Background = new SolidColorBrush(Color.Parse("#99000000")), Children = { box } };
        KeyboardNavigation.SetTabNavigation(dialog, KeyboardNavigationMode.Cycle);
        layers.Children[0].IsEnabled = false;
        layers.Children.Add(dialog);
        Dispatcher.UIThread.Post(() => FirstButton(box)?.Focus(), DispatcherPriority.Loaded);
        await done.Task;
        layers.Children.Remove(dialog); dialog = null; reshape = null;
        layers.Children[0].IsEnabled = true;
        before?.Focus();
    }
    static Control? FirstButton(Control c) => Avalonia.LogicalTree.LogicalExtensions.GetLogicalDescendants(c).OfType<Control>().FirstOrDefault(x => x is TextBox or Avalonia.Controls.Button);

    /// The first button is the main one. Escape picks Cancel, Later or Not Now, or the only button.
    async Task<string?> Ask(string title, string text, string[] buttons)
    {
        string? picked = null;
        await Show(close =>
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Right };
            foreach (var b in buttons.Reverse())
            {
                var x = Ui.Button(b, () => { picked = b; close(); }, b == buttons[0] ? "warm" : "");
                x.IsDefault = b == buttons[0]; x.IsCancel = buttons.Length == 1 || b is "Cancel" or "Later" or "Not Now" || b == "OK";
                row.Children.Add(x);
            }
            return Col(14, Text(title, 17, wrap: true), new ScrollViewer { MaxHeight = 300, Content = new SelectableTextBlock { Text = text, TextWrapping = TextWrapping.Wrap, LineHeight = 18, Foreground = Soft } }, row);
        });
        return picked;
    }

    async Task Report(Report r) => await Show(close =>
    {
        var s = r.Undone ? $"{Say.Plural(r.Changed, "file")} put back." + (r.Stopped ? " Undo again to put back the rest." : "")
            : $"{Say.Plural(r.Changed, "song")} updated." + (r.Covers > 0 ? $" {Say.Plural(r.Covers, "new cover")} found." : "") + (r.Stopped ? " The rest are unchanged." : "");
        var ok = Ui.Button("Done", close, "warm"); ok.IsDefault = ok.IsCancel = true; ok.HorizontalAlignment = HorizontalAlignment.Center;
        var head = Message(r.Problems.Length == 0 ? "checked" : "warning", r.Stopped ? "Stopped" : r.Undone ? "Changes undone" : "All done", s).At(new(0));
        return Col(16, head, r.Problems.Length == 0 ? null : new Border { Background = Fill, CornerRadius = R(10), Child = new ScrollViewer { MaxHeight = 190, Content = new SelectableTextBlock { Text = string.Join("\n\n", r.Problems), FontSize = 13, TextWrapping = TextWrapping.Wrap, Margin = new(12) } } }, ok);
    });

    /// Says what will change before anything does.
    async Task AskMove(Move m)
    {
        if (m.Songs.Length == 0) return;
        string? to = null;
        await Show(close =>
        {
            var name = new TextBox { PlaceholderText = "Artist" }.Named("Artist");
            var known = new StackPanel(); var what = Text("", color: Soft, wrap: true); var wait = Text("Wait for the sync page to finish first.", color: Amber, wrap: true);
            string To() => (m.To ?? name.Text ?? "").Trim();
            var go = Ui.Button("Change Artist", () => { to = To(); close(); }, "warm"); go.IsDefault = true;
            var cancel = Ui.Button("Cancel", close); cancel.IsCancel = true;
            void Fresh()
            {
                var t = To();
                what.Text = $"The artist and album artist of {Say.Plural(m.Songs.Length, "song")} will change from {m.From}{(t == "" ? "" : " to " + t)}. Guests in the artist tag and song titles are kept. The files stay in their folders, and you can undo this.";
                wait.IsVisible = App.Cards.Working;
                go.IsEnabled = t != "" && t != m.From && !App.Cards.Working && App.Store.Phase == Phase.Idle;
                known.Children.Clear();
                if (m.To == null && t != "") foreach (var a in App.Store.Artists.Where(a => Say.Has(a, t) && a != t && a != m.From).Take(4)) known.Children.Add(Ui.Button(a, () => name.Text = a, "link"));
            }
            name.TextChanged += (_, _) => Fresh();
            Fresh();
            var tick = new DispatcherTimer(TimeSpan.FromMilliseconds(300), DispatcherPriority.Background, (_, _) => { if (wait.IsVisible != (App.Cards.Working) || !go.IsEnabled) Fresh(); });
            what.AttachedToVisualTree += (_, _) => tick.Start(); what.DetachedFromVisualTree += (_, _) => tick.Stop();
            return Col(14, Text(m.To == null ? $"Change the artist of {m.Name}" : $"Move {m.Name} to {m.To}?", 17, wrap: true), m.To == null ? name : null, m.To == null ? known : null, what, wait,
                new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Right }.With(cancel, go));
        });
        if (to == null || App.Store.Folder is not { } folder) return;
        var paths = m.Songs.Select(p => Computer.Rel(folder, p)).ToHashSet();
        string[][] albums = [.. App.Lists.Songs.Where(s => paths.Contains(s.Path)).Select(s => (s.AlbumKey, New: to + "\u0001" + s.Album)).Distinct().Select(x => (string[])[x.AlbumKey, x.New])];
        var was = App.Store.Filter;
        await App.Store.ChangeArtist(m, to, albums);
        string[] add = [.. albums.Where(a => App.Cards.Picks.Contains(a[0])).Select(a => a[1])];
        if (!App.Cards.Everything && add.Length > 0) App.Cards.Set(() => App.Cards.Picks = [.. App.Cards.Picks, .. add]);
        else { App.Cards.Plan = null; App.Cards.Refresh(); }
        if (was.Page == Page.Artist && App.Store.Filter == was && !App.Store.Artists.Contains(was.Name)) App.Store.Filter = new(Page.Artist, to);
    }
}

static class Lay
{
    public static T Wid<T>(this T c, double w) where T : Layoutable { c.Width = w; return c; }
    public static T Wide_<T>(this T c) where T : Layoutable { c.HorizontalAlignment = HorizontalAlignment.Stretch; return c; }
    public static T LeftSide<T>(this T c) where T : Layoutable { c.HorizontalAlignment = HorizontalAlignment.Left; return c; }
    public static T In<T>(this T c, int column) where T : Control { Grid.SetColumn(c, column); return c; }
    /// Takes a control that is used again out of where it was before.
    public static T Loose<T>(this T c) where T : Control { switch (c.Parent) { case Panel p: p.Children.Remove(c); break; case Decorator d: d.Child = null; break; } return c; }
}
