using System.Globalization;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using static DAPtimizer.Ui;

namespace DAPtimizer;

// Choosing a cover, joining discs, and the page with every optimization setting.

public record FoundCover(string Url, string Thumb, string Artist, string Album, string Site);

/// Discs to join, in their order.
public record Combine(List<Album> Albums, string Title)
{
    /// The other discs that belong with an album, or the album itself when it has several.
    public static Combine? Of(Album a)
    {
        List<Album> parts = [.. a.Apart.Select(id => App.Store.Albums.FirstOrDefault(x => x.Id == id)).OfType<Album>()];
        return parts.Count > 1 ? new(parts, a.Whole ?? a.Title) : a.Discs > 1 ? new([a], a.Title) : null;
    }
    public static Combine Of(IEnumerable<Album> l) { List<Album> s = [.. l.OrderBy(a => a.Title, Say.Order)]; return new(s, s.FirstOrDefault(a => a.Whole != null)?.Whole ?? s[0].Title); }
    /// Every album in the library that shows as separate discs.
    public static Combine[] Found() => [.. App.Store.Albums.Where(First).Select(a => Of(a)).OfType<Combine>().OrderBy(c => c.Title, Say.Order)];
    public static string Label => App.Store.Albums.Count(First) is > 0 and var n ? $"Combine Discs ({n})\u2026" : "Combine Discs\u2026";
    static bool First(Album a) => a.Apart.Length > 1 && a.Apart[0] == a.Id;
    public int Songs => Albums.Sum(a => a.Tracks);
    public int Discs => Albums.Sum(a => Math.Max(1, a.Discs));
}

public static class Fixes
{
    static bool Free => App.Store.Phase == Phase.Idle && !App.Cards.Working;
    static StackPanel Buttons(params Control?[] c) => new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Right }.With(c);
    static string Clean(string? s) => string.Join(' ', (s ?? "").Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));

    /// One of several answers, with a line about what it means.
    public static Control Choice(string group, string title, string note, bool on, Action pick)
    {
        var r = new RadioButton { GroupName = group, IsChecked = on, Content = Col(2, Text(title, 13, wrap: true), Note(note)), Padding = new(8, 2, 0, 2), VerticalContentAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Stretch }.Named(title);
        r.Click += (_, _) => pick();
        return r;
    }

    // ---------- choosing a cover ----------
    public static async Task ChooseCover(Album a, Window window, Func<Func<Action, Control>, double, Task> show)
    {
        List<FoundCover> found = []; FoundCover? picked = null; string? file = null; string? use = null; var turn = 0; var open = true;
        await show(close =>
        {
            var search = new TextBox { PlaceholderText = "Artist and album" }.Named("Artist and album");
            var left = new ContentControl(); var results = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
            var note = Note(""); note.IsVisible = false; var problem = Text("", 13, Coral, wrap: true); problem.IsVisible = false; var wait = Text("Wait for the sync page to finish first.", color: Amber); wait.IsVisible = App.Cards.Working;
            var go = Button("Use This Cover", () => { use = file ?? picked?.Url; close(); }, "warm").If(false);
            var cancel = Button("Cancel", close); cancel.IsCancel = true;
            void Say_(string? t) { problem.Text = t ?? ""; problem.IsVisible = t != null; }
            void Fresh()
            {
                go.IsEnabled = Free && (picked != null || file != null);
                left.Content = Col(8, Cover(file ?? picked?.Thumb ?? a.Thumb, 12, 180),
                    Text(file != null || picked != null ? "Your new cover" : a.Thumb == null || a.NoCover ? "No cover yet" : a.Changes.Any(c => c.Title == "Add this cover") ? "Found online" : "The cover now", 13),
                    Note(file != null ? Path.GetFileName(file) : picked != null ? $"{picked.Album}, from {picked.Site}" : "Pick one on the right, or use a picture of your own."),
                    Button("Use My Own Picture\u2026", Own), Note("You can also drag a picture here.")).Wid(180);
            }
            void Results(string? message, string more = "")
            {
                if (found.Count == 0) { results.Content = message == null ? null : new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center }.With(Text(message, 14).Center(), more == "" ? null : Text(more, 12, Soft).Center()); return; }
                var wrap = new WrapPanel { Margin = new(10, 10, 4, 4) };
                foreach (var c in found)
                {
                    var on = picked == c && file == null;
                    var b = Button(Col(4, new Border { Child = Cover(c.Thumb, 8, 128), BorderThickness = new(3), BorderBrush = on ? Amber : Clear_, CornerRadius = R(10) }, Text(c.Album, 12, wrap: true), Text(c.Artist, 11.5, Soft)).Wid(134),
                        () => { picked = c; file = null; Say_(null); Results(null); Fresh(); }, "plain").Named($"{c.Album} by {c.Artist}, from {c.Site}" + (on ? ", chosen" : ""), $"{c.Album} by {c.Artist}, from {c.Site}");
                    b.VerticalAlignment = VerticalAlignment.Top; b.Margin = new(0, 0, 4, 6);
                    wrap.Children.Add(b);
                }
                results.Content = new ScrollViewer { Content = wrap };
            }
            async Task Look(object request)
            {
                if (App.Store.Folder is not { } library) return;
                var mine = ++turn; found = []; picked = null; note.IsVisible = false; Say_(null);
                Results("Looking for covers", "On Apple Music and Deezer"); Fresh();
                var why = await Engine.WithFile(Json.Write(request), "json", f => Engine.Run("daptimizer.py", library, ["--app", "covers", "--list", f], null, e =>
                {
                    if (mine != turn || !open) return;  // a newer search has started, or the window is closed
                    if (e.Str("type") == "cover") found.Add(new(e.Str("url"), e.Str("thumb"), e.Str("artist"), e.Str("album"), e.Str("site")));
                    else if (e.Str("type") == "covers")
                    {
                        if (string.IsNullOrEmpty(search.Text)) search.Text = e.Str("text");
                        if (e.Strs("failed") is { Length: > 0 } f_) { note.Text = $"{string.Join(" and ", f_)} didn't answer. Try again in a minute for more covers."; note.IsVisible = true; }
                    }
                }));
                if (mine != turn || !open) return;
                Say_(why); Results("No covers found", "Try fewer words, or use a picture of your own.");
            }
            void Again() { if (Clean(search.Text) is { Length: > 0 } t) _ = Look(new { text = t }); }
            void Take(string path)
            {
                if (Path.GetExtension(path).ToLowerInvariant() is not (".jpg" or ".jpeg" or ".png" or ".webp")) { Say_($"{Path.GetFileName(path)} isn't a JPEG, PNG or WebP picture."); return; }
                file = path; Say_(null); Results(null); Fresh();
            }
            async Task Own()
            {
                var got = await window.StorageProvider.OpenFilePickerAsync(new() { Title = $"Choose a picture for {a.Title}", FileTypeFilter = [new("Pictures") { Patterns = ["*.jpg", "*.jpeg", "*.png", "*.webp", "*.JPG", "*.JPEG", "*.PNG", "*.WEBP"] }] });
                if (got.Count > 0 && got[0].TryGetLocalPath() is { } p) Take(p);
            }
            search.KeyDown += (_, e) => { if (e.Key == Key.Enter) { e.Handled = true; Again(); } };
            Fresh();
            var middle = new Grid { ColumnDefinitions = new("200,*"), Height = 380 }.With(left.Top().LeftSide(),
                new Grid { RowDefinitions = new("Auto,*,Auto"), RowSpacing = 10 }.With(Wide(search, Button("Search", Again)), Down(new Border { Child = results, Background = Fill, CornerRadius = R(10) }, 1), Down(note, 2)).In(1));
            var page = new Border { Background = Clear_, Child = Col(16, Col(3, Text("Choose a cover", 17), Text($"{a.Title} by {a.Artist}", 13, Soft)), middle, problem, wait,
                Text($"It goes into {(a.Tracks == 1 ? "the song" : $"all {a.Tracks} songs")}, sized for each DAP. You can undo this.", 12, Soft, wrap: true), Buttons(cancel, go)) };
            DragDrop.SetAllowDrop(page, true);
            page.AddHandler(DragDrop.DropEvent, (_, e) => { if (e.DataTransfer.TryGetFiles()?.FirstOrDefault()?.TryGetLocalPath() is { } p) { e.Handled = true; Take(p); } });
            _ = Look(new { artist = a.Artist, album = a.Title });
            return page;
        }, 760);
        open = false;
        if (use == null) return;
        await App.Store.Request("cover", file != null ? new { songs = a.Songs, file } : (object)new { songs = a.Songs, url = use }, "Getting the cover");
    }
    static readonly IBrush Clear_ = Brushes.Transparent;
    static T Down<T>(T c, int row) where T : Control { Grid.SetRow(c, row); return c; }

    // ---------- reviewing changes ----------
    public static string ReviewLabel(int n) => $"Review Changes for {Say.Plural(n, "Album")}";

    /// Shows what will change in several albums before anything happens.
    public static async Task Review(Album[] l, Func<Func<Action, Control>, double, Task> show)
    {
        var yes = false;
        await show(close =>
        {
            var go = Button($"Apply to {Say.Plural(l.Length, "Album")}", () => { yes = true; close(); }, "warm"); go.IsDefault = true; go.IsEnabled = l.Length > 0 && App.Store.Phase == Phase.Idle;
            var cancel = Button("Cancel", close); cancel.IsCancel = true;
            var kinds = new StackPanel { Spacing = 6 };
            foreach (var (kind, name) in new[] { ("cover", "Covers"), ("artist", "Artist names"), ("tags", "Tags"), ("volume", "Volume") })
                if (l.Count(a => a.Changes.Any(c => c.Kind == kind)) is > 0 and var n) kinds.Children.Add(Row(8, Icon(KindIcon(kind), 16, Amber), Text($"{name} in {Say.Plural(n, "album")}")));
            var rows = new RowList { Height = 340 };
            rows.Show(l.Select(a => (Func<Control>)(() =>
            {
                var changes = Col(10, Col(1, Text(a.Title, 14, wrap: true), Text(a.Artist, 12, Soft, wrap: true)));
                foreach (var c in a.Changes) changes.Children.Add(AlbumPage.ChangeRow(c));
                return new Grid { ColumnDefinitions = new("70,*"), Margin = new(0, 10) }.With(Cover(a.Thumb, 6, 56).LeftSide().Top(), changes.In(1));
            })));
            return Col(16, Text($"Changes for {Say.Plural(l.Length, "album")}", 17), kinds, new Border { Child = rows, Background = Fill, CornerRadius = R(10) },
                Text($"Close other music programs first so they don't hold songs open. {(Daps.List.Length > 1 ? "Covers are sized for the DAP that needs the largest, and syncing fits them to the others." : $"Covers are sized for {Daps.Now.Name}.")} The music itself is not changed, and you can undo the run afterwards.", color: Soft, wrap: true),
                Buttons(cancel, go));
        }, 600);
        if (yes) await App.Store.Optimize(l);
    }

    // ---------- joining discs ----------
    /// The albums that come as separate discs, to pick one to combine.
    public static async Task FindDiscs(Func<Func<Action, Control>, double, Task> show)
    {
        Combine? picked = null; var found = Combine.Found();
        await show(close =>
        {
            var done = Button("Close", close); done.IsCancel = true;
            var rows = new StackPanel();
            foreach (var c in found)
            {
                if (rows.Children.Count > 0) rows.Children.Add(Divider());
                rows.Children.Add(Wide(new Grid { ColumnDefinitions = new("60,*") }.With(Cover(c.Albums[0].Thumb, 5, 48).LeftSide(), Col(1, Text(c.Title, 13, wrap: true), Text($"{c.Albums[0].Artist}, {c.Albums.Count} discs", 12, Soft, wrap: true)).In(1)),
                    Button("Combine\u2026", () => { picked = c; close(); }, "small").Named($"Combine {c.Title}").If(App.Store.Phase == Phase.Idle)).At(new(10)));
            }
            var none = found.Length == 0;
            return Col(16, Text(none ? "No separate discs found" : "Combine discs", 17),
                none ? null : Text("Your player shows each disc of these as its own album. Choose one to check its order and name. Nothing changes until you confirm.", color: Soft, wrap: true),
                none ? null : new Border { Child = new ScrollViewer { Content = rows, MaxHeight = 340 }, Background = Fill, CornerRadius = R(10) },
                Text((none ? "To combine discs yourself" : "If an album is missing here") + ", close this, hold Ctrl and click each of its discs, then click Combine into One Album in the panel on the right.", color: Soft, wrap: true),
                Buttons(done));
        }, 540);
        if (picked != null) await Join(picked, show);
    }

    public static async Task Join(Combine c, Func<Func<Action, Control>, double, Task> show)
    {
        var l = c.Albums; var one = true; var yes = false; string title = c.Title, by = l[0].Artist;
        await show(close =>
        {
            var name = new TextBox { Text = title }.Named("Album"); var artist = new TextBox { Text = by }.Named("Artist"); var order = new StackPanel();
            var wait = Text("Wait for the sync page to finish first.", color: Amber); wait.IsVisible = App.Cards.Working;
            var go = Button("Combine", () => { yes = true; close(); }, "warm"); go.IsDefault = true;
            var cancel = Button("Cancel", close); cancel.IsCancel = true;
            void Fresh() { title = Clean(name.Text); by = Clean(artist.Text); go.IsEnabled = Free && title != "" && by != ""; }
            void Order()
            {
                order.Children.Clear();
                foreach (var (a, i) in l.Select((a, i) => (a, i)))
                {
                    if (i > 0) order.Children.Add(Divider());
                    order.Children.Add(Wide(new Grid { ColumnDefinitions = new("26,52,*") }.With(Text($"{i + 1}", 14, Amber), Cover(a.Thumb, 5, 40).LeftSide().In(1), Col(1, Text(a.Title, 13), Text(Say.Plural(a.Tracks, "song"), 12, Soft)).In(2)),
                        Button(Icon("up", 13), () => { (l[i], l[i - 1]) = (l[i - 1], l[i]); Order(); }, "small").Named($"Move {a.Title} up").If(i > 0),
                        Button(Icon("down", 13), () => { (l[i], l[i + 1]) = (l[i + 1], l[i]); Order(); }, "small").Named($"Move {a.Title} down").If(i < l.Count - 1)).At(new(10)));
                }
            }
            name.TextChanged += (_, _) => Fresh(); artist.TextChanged += (_, _) => Fresh();
            Order(); Fresh();
            var several = l.Count > 1;
            return Col(16, Text(several ? $"Combine {l.Count} discs into one album" : $"Make {c.Title} one disc", 17, wrap: true),
                several ? new Border { Child = new ScrollViewer { Content = order, MaxHeight = 250 }, Background = Fill, CornerRadius = R(10) } : null,
                several ? Col(8, new Grid { ColumnDefinitions = new("64,*") }.With(Text("Album"), name.In(1)), new Grid { ColumnDefinitions = new("64,*") }.With(Text("Artist"), artist.In(1))) : null,
                several ? Col(8, Choice("discs", "One disc", $"Songs are numbered 1 to {c.Songs}, in the order above.", true, () => one = true), Choice("discs", $"One album, {c.Discs} discs", "Each disc keeps its own song numbers.", false, () => one = false)) : null,
                Text((several ? "" : $"Its {c.Songs} songs will be numbered 1 to {c.Songs}, in disc order. ") + "Only the tags change. The files stay in their folders, and you can undo this." + (several ? " Optimize the album afterwards to give it one volume level." : ""), color: Soft, wrap: true),
                wait, Buttons(cancel, go));
        }, 480);
        if (!yes || App.Store.Folder is not { } folder) return;
        string[] all = [.. l.SelectMany(a => a.Songs)]; var paths = all.Select(p => Computer.Rel(folder, p)).ToHashSet(); var fresh = by + "\u0001" + title;
        string[] old = [.. App.Lists.Songs.Where(s => paths.Contains(s.Path)).Select(s => s.AlbumKey).Distinct()];
        await App.Store.Request("combine", new { discs = l.Select(a => a.Songs), title, artist = by, one = one || l.Count == 1, picks = old.Select(o => (string[])[o, fresh]) }, "Combining the discs");
        if (!App.Cards.Everything && old.Any(App.Cards.Picks.Contains)) App.Cards.Set(() => App.Cards.Picks = [.. App.Cards.Picks, fresh]);
        else { App.Cards.Plan = null; App.Cards.Refresh(); }
        if (App.Store.Albums.FirstOrDefault(a => a.Songs.Any(all.Contains)) is not { } now) return;
        if (App.Store.Visible.All(a => a.Id != now.Id)) { App.Store.Search = ""; App.Store.Filter = new(Page.Artist, now.Artist); }
        App.Store.Select(now.Id, false);
    }
}

/// Everything that decides what optimizing does.
public class OptimizePage : UserControl
{

    public OptimizePage(Guide guide)
    {
        var page = new DockPanel();
        var bar = new Part(() => (App.Store.Phase, App.Store.Albums, App.Store.Stopping, Daps.List), Bottom);
        DockPanel.SetDock(bar, Dock.Bottom);
        page.Children.Add(bar);
        page.Children.Add(guide.Spot("optimize", new ScrollViewer { Content = new Part(() => (App.Store.Edits, Daps.List, Daps.Now, App.Store.Phase == Phase.Working, App.Store.Albums.Length == 0, custom), Form) { MaxWidth = 760, Margin = new(24) } }));
        Content = page;
    }

    static Control Bottom()
    {
        var s = App.Store;
        if (s.Phase != Phase.Idle) return Busy(() => s.Stopping ? "Stopping after this song" : s.ProgressText, () => s.Progress, s.Phase == Phase.Working ? Button("Stop", s.Stop).If(!s.Stopping) : null);
        var n = s.Needs.Length;
        return Bar(Wide(BarText(n == 0 ? "Nothing to optimize with these settings" : $"{Say.Plural(n, "album")} to optimize with these settings", Daps.List.Length > 1 ? $"For your {Daps.List.Length} DAPs" : $"For {Daps.Now.Name}"), n == 0 ? null : Button("Review Albums", () => s.Filter = Filter.Needs, "warm")));
    }

    static Control Card(string icon, string title, params Control?[] c) =>
        Col(10, Row(9, Icon(icon, 18, Amber), Text(title, 15)), new Border { Child = Col(12, c), Background = Fill, BorderBrush = Line, BorderThickness = new(1), CornerRadius = R(12), Padding = new(16) });
    static Control Words(string title, string note) => Col(2, Text(title, 12.5), Note(note));

    static Control Part_(string title, string note, Control? more = null) => Wide(Col(2, Text(title, 18), Note(note)), more);

    static string? custom;  // the DAP whose cover size is being typed in

    static Control Form()
    {
        var s = App.Store; var o = Settings.Now; var d = Daps.Now; var own = d.Player.Cover; var must = d.Player.Tidy == true; var several = Daps.List.Length > 1; var typing = custom == d.Id || CoverSize.IsCustom(d.CoverChoice);
        void Set(Dap now) { Daps.Now = now; App.Cards.Follow(); }
        Control Name(string id, string title, string note) => Fixes.Choice("names", title, note, d.Names == id, () => Set(d with { Names = id }));
        var size = Choose("Cover size", (int[])[0, .. CoverSize.Common, -1], n => n == (typing ? -1 : d.CoverChoice), n => { if (n < 0) { custom = d.Id; App.Changed(); } else { custom = null; Set(d with { CoverChoice = n }); App.Changed(); } });
        size.ItemTemplate = new Avalonia.Controls.Templates.FuncDataTemplate<int>((n, _) => Text(n == 0 ? $"Fit my DAP ({own} px)" : n < 0 ? "Custom size" : $"{n} px"), false);
        Control? Own()
        {
            if (!typing) return null;
            var box = new TextBox { Text = $"{d.CoverSize}", Width = 90, MaxLength = 5 }.Named("Cover size in pixels"); var wrong = Text(CoverSize.Wrong, 12, Coral, wrap: true); wrong.IsVisible = false;
            void Use() { if (CoverSize.Read(box.Text) is { } n) { custom = d.Id; Set(d with { CoverChoice = n }); } else wrong.IsVisible = true; }
            box.TextChanged += (_, _) => wrong.IsVisible = false;
            box.KeyDown += (_, e) => { if (e.Key == Avalonia.Input.Key.Enter) { e.Handled = true; Use(); } };
            return Col(4, Row(8, box, Text($"px, from {CoverSize.Least} to {CoverSize.Most}", 12, Soft), Button("Use This Size", Use, "small")), wrong);
        }
        return Col(20,
            Text("Changing a setting only updates what the app suggests. Your music changes when you apply the changes or sync.", color: Soft, wrap: true),
            Part_($"For {d.Name}", several ? "Songs get these as they're copied to it. Your other DAPs have their own." : "Songs on this DAP get these.", Button("Edit DAP\u2026", () => App.EditDap(Daps.Now, null))),
            Card("picture", "Covers",
                Switch("Fit covers to this DAP", "Songs get a cover in the size below.", d.Covers, on => Set(d with { Covers = on })), Divider(),
                Wide(Words("Cover size", d.CoverSize > own ? $"Larger than the {d.Player.Name} needs. Files grow, and very large covers can restart some players." : "The longest side. Smaller covers are never enlarged."), size).If(d.Covers), Own()?.If(d.Covers)),
            Card("people", "Artist names",
                Name("main", "Main artist only", "\"Artist feat. Guest\" shows as \"Artist\", so your DAP's artist list stays short."),
                Name("guests", "Show featured artists", "Brings back guests that were hidden before."),
                Name("leave", "Leave names as they are", "Uses the names in your library.")),
            Card("tag", "Tags",
                Switch("Make tags simple to read", must ? $"The {d.Player.Name} needs this, so it stays on." : "For small players that show garbled text or restart on long tags. Yours doesn't need it.", must || d.Simple, on => Set(d with { Simple = on })).If(!must)),
            Part_("For your whole library", several ? $"Covers in your library are kept at {Daps.Size(Daps.List)} px, the largest any of your DAPs needs." : "The same for every DAP you add."),
            Card("search", "Missing covers",
                Switch("Look for missing covers online", "Searches Apple Music and Deezer. When it isn't sure, it leaves the choice to you.", o.Online, on => s.Set(() => o.Online = on)).If(Daps.Sizes.Length > 0)),
            Card("volume", "Volume",
                Switch("Level the volume", "Adds ReplayGain tags so albums play about equally loud. The sound itself isn't changed.", o.Level, on => s.Set(() => o.Level = on)), Divider(),
                Wide(Words("Measure everything again", "Replaces volume tags made by other programs too. This can take a while."), Button("Measure Again\u2026", Measure)).If(o.Level && s.Albums.Length > 0))
        ).If(s.Phase != Phase.Working);
    }

    static async Task Measure()
    {
        if (await App.Ask("Measure every song again?", $"This measures the volume of {Say.Plural(App.Store.Albums.Length, "album")} and replaces their volume tags. Albums that need other work are optimized too. You can undo it afterwards.", ["Measure Again", "Cancel"]) == "Measure Again") await App.Store.MeasureAgain();
    }
}
