using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// What saving the typed details would do to one song: rows of name, old and new.
public record Edited(string Path, string File, string[][] Changes);

/// Changing the details of one song or many.
public static class Details
{
    static readonly (string Key, string Name)[] fields = [("title", "Title"), ("artist", "Artist"), ("album", "Album"), ("albumartist", "Album artist"), ("track", "Track"), ("disc", "Disc"), ("year", "Year"), ("genre", "Genre")];
    static string Clean(string? s) => string.Join(' ', (s ?? "").Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
    /// "3/12" is track 3 of 12. Only the 3 can be changed.
    static string Now(SongInfo s, string name) => name is "Track" or "Disc" ? s.Value(name).Split('/')[0].Trim() : s.Value(name);

    public static async Task Edit(string[] paths, Func<Func<Action, Control>, double, Task> show)
    {
        if (paths.Length == 0 || App.Store.Folder is not { } library) return;
        SongInfo[] songs = []; Dictionary<string, string> set = []; var save = false; var open = true;
        await show(close =>
        {
            var body = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch }; var problem = Text("", 13, Coral, wrap: true); problem.IsVisible = false;
            var foot = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
            var boxes = new Dictionary<string, (TextBox Box, string Was, bool Mixed)>();
            void Say_(string? t) { problem.Text = t ?? ""; problem.IsVisible = t != null; }
            void Foot(params Control?[] c) => foot.Content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Right }.With(c);
            Button Cancel() { var b = Button("Cancel", close); b.IsCancel = true; return b; }

            async Task Load()
            {
                body.Content = Text("Reading the tags", 13, Soft); Foot(Cancel());
                var why = await Engine.WithFile(Json.Write(paths), "json", f => Engine.Run("playlists.py", library, ["tags", "--list", f], null, e => { if (e.Str("type") == "tags") songs = e.GetProperty("songs").As<SongInfo[]>() ?? []; }));
                if (!open) return;
                if (why != null || songs.Length == 0) { body.Content = null; Say_(why ?? "These songs can't be read."); return; }
                foreach (var (key, name) in fields)
                {
                    if (key == "title" && songs.Length > 1) continue;
                    var values = songs.Select(s => Now(s, name)).Distinct().ToArray(); var was = values.Length == 1 ? values[0] : "";
                    boxes[key] = (new TextBox { Text = was, PlaceholderText = values.Length > 1 ? "Different in these songs" : "Empty" }.Named(name), was, values.Length > 1);
                }
                Form();
            }
            void Form()
            {
                var look = Button("Preview Changes", Preview, "warm"); look.IsDefault = true;
                Control Line(string key) => new Grid { ColumnDefinitions = new("110,*") }.With(Text(fields.First(f => f.Key == key).Name), Loose(boxes[key].Box).In(1));
                var page = Col(9);
                foreach (var key in boxes.Keys) page.Children.Add(Line(key));
                void Check() => look.IsEnabled = Typed().Count > 0 && App.Store.Phase == Phase.Idle && !App.Cards.Working;
                foreach (var (box, _, _) in boxes.Values) { box.TextChanged += (_, _) => { Say_(null); Check(); }; }
                Check();
                body.Content = Col(12, page, songs.Length > 1 ? Note("Only what you type is changed. Fields you leave alone keep each song's own details.") : null,
                    App.Cards.Working ? Text("Wait for the sync page to finish first.", color: Amber) : null);
                Foot(Cancel(), look);
                Dispatcher.UIThread.Post(() => boxes.Values.First().Box.Focus());
            }
            // a box can be shown again after the preview, so it has to leave its old row first
            TextBox Loose(TextBox b) { (b.Parent as Panel)?.Children.Remove(b); return b; }
            Dictionary<string, string> Typed() => boxes.Where(b => Clean(b.Value.Box.Text) != b.Value.Was).ToDictionary(b => b.Key, b => Clean(b.Value.Box.Text));
            async Task Preview()
            {
                set = Typed(); Say_(null);
                if (set.Count == 0) return;
                Edited[] rows = []; string[] odd = []; var same = 0;
                body.IsEnabled = false; Foot(Cancel());
                var why = await Engine.WithFile(Json.Write(new { songs = paths, set, preview = true }), "json", f => Engine.Run("daptimizer.py", library, ["--app", "edit", "--list", f], null, e =>
                {
                    if (e.Str("type") == "edits") { rows = e.GetProperty("songs").As<Edited[]>() ?? []; odd = e.Strs("problems"); same = e.Int("same"); }
                }));
                if (!open) return;
                body.IsEnabled = true;
                if (why != null || rows.Length == 0) { Form(); Say_(why ?? (odd.Length > 0 ? odd[0] : "These songs already have those details.")); return; }
                var list = new RowList { Height = Math.Min(360, 60 + rows.Length * 70) };
                list.Show(rows.Select(r => (Func<Control>)(() =>
                {
                    var col = Col(3, Text(r.File, 13, medium: true, wrap: true));
                    foreach (var c in r.Changes) col.Children.Add(new Grid { ColumnDefinitions = new("110,*") }.With(Text(c[0], 12, Soft).Top(),
                        Col(0, c[1] == "" ? null : new TextBlock { Text = c[1], FontSize = 13.5, Foreground = Soft, TextDecorations = TextDecorations.Strikethrough, TextWrapping = TextWrapping.Wrap }, Text(c[2] == "" ? "Empty" : c[2], 12.5, c[2] == "" ? Soft : null, medium: true, wrap: true)).In(1)));
                    return col.At(new(4, 6));
                })));
                body.Content = Col(10, new Border { Child = list, Background = Fill, CornerRadius = R(10) }, same > 0 ? Note($"{Say.Plural(same, "song")} already {(same == 1 ? "has" : "have")} these details.") : null,
                    odd.Length > 0 ? Text($"{Say.Plural(odd.Length, "song")} can't be changed: {odd[0]}", 12, Coral, wrap: true) : null,
                    Note("Only the tags change. The files keep their names and folders, and you can undo this."));
                var go = Button($"Save to {Say.Plural(rows.Length, "Song")}", () => { save = true; close(); }, "warm"); go.IsDefault = true; go.IsEnabled = App.Store.Phase == Phase.Idle && !App.Cards.Working;
                Foot(Cancel(), Button("Back", Form), go);
            }
            _ = Load();
            return Col(16, Text(paths.Length == 1 ? "Edit song details" : $"Edit details of {Say.Plural(paths.Length, "song")}", 17, bold: true), body, problem, foot);
        }, 560);
        open = false;
        if (!save) return;
        // albums ticked for a player stay ticked under their new name
        var mine = paths.Select(p => Computer.Rel(library, p)).ToHashSet(); string by = set.GetValueOrDefault("albumartist")!, album = set.GetValueOrDefault("album")!;
        string[][] picks = by == null && album == null ? [] : [.. App.Lists.Songs.Where(s => mine.Contains(s.Path)).Select(s => (Old: s.AlbumKey, New: (by ?? s.By) + "\u0001" + (album ?? s.Album))).Where(x => x.Old != x.New).Distinct().Select(x => (string[])[x.Old, x.New])];
        await App.Store.Request("edit", new { songs = paths, set, picks }, "Changing the details");
        string[] add = [.. picks.Where(x => App.Cards.Picks.Contains(x[0])).Select(x => x[1])];
        if (!App.Cards.Everything && add.Length > 0) App.Cards.Set(() => App.Cards.Picks = [.. App.Cards.Picks, .. add]);
        else { App.Cards.Plan = null; App.Cards.Refresh(); }
        if (App.Store.Albums.FirstOrDefault(a => a.Songs.Any(paths.Contains)) is not { } now) return;
        if (App.Store.Visible.All(a => a.Id != now.Id)) { App.Store.Search = ""; App.Store.Filter = new(Page.Artist, now.Artist); }
        App.Store.Select(now.Id, false);
    }
}

/// Choosing how large covers are: the sizes most players need, or any other.
public static class CoverSize
{
    public const int Least = 100, Most = 3000;  // what the engine takes
    public static readonly int[] Common = [170, 240, 320, 500, 720, 1000];
    public static readonly string Wrong = $"Type a size from {Least} to {Most:N0} pixels.";
    public static int? Read(string? t) => int.TryParse((t ?? "").Trim(), System.Globalization.NumberStyles.None, null, out var n) && n is >= Least and <= Most ? n : null;
    public static bool IsCustom(int n) => n > 0 && !Common.Contains(n);
}
