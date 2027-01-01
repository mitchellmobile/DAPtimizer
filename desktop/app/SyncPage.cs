using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// Three pages about the DAP: Sync DAP with the settings and the preview, DAP music, and DAP playlists. They share the bar below.
public class SyncPage : UserControl
{
    static SyncStore S => App.Cards;
    readonly RowList rows = new();
    readonly HashSet<string> open = [];
    string show = "all", showLists = "all"; int opened, wanted;
    string[] ticked = [];  // the albums the list is showing

    public SyncPage(Guide guide)
    {
        var page = new DockPanel();
        var bar = new Part(() => (S.Working, S.Stopping, S.Plan, S.Found, wanted, (S.Log, S.Playlists, S.Everything, S.Picks, S.Ticked), (S.Card, App.Store.Filter.Page), (App.Store.Phase, App.Lists.Saved), (Daps.Now, App.Format)), Bottom);
        DockPanel.SetDock(bar, Dock.Bottom);
        page.Children.Add(bar);
        settings = guide.Spot("options", Settings_(guide));
        page.Children.Add(new Part(() => (App.Store.Filter.Page, S.Copying && S.Plan == null && S.Found == null, S.Found, S.Plan, (S.Log, S.Everything, S.Picks, S.Ticked, S.Playlists, S.Busy == null, S.KeepLog), (S.Card, App.Format), (App.Lists.Songs, App.Lists.Saved, App.Store.Search, App.Store.Albums, show, showLists, opened + wanted)), Main));
        Content = page;
    }

    readonly Control settings;
    static bool Ready => S.Card?.Connected == true && !S.Working && App.Store.Phase != Phase.Working && (S.Everything || S.Picks.Count > 0);

    // ---------- Sync DAP ----------
    static Control Card_(string title, params Control?[] c) => new Border { Child = Col(14, [Text(title, 15), .. c]), Background = Fill, BorderBrush = Line, BorderThickness = new(1), CornerRadius = R(12), Padding = new(16) };
    static Control Set_(string title, string note, Control control) { control.VerticalAlignment = VerticalAlignment.Center; return Wide(Col(2, Text(title, 12.5), Note(note)), control); }

    /// Everything that can be set for syncing, in four cards. They're beside each other where there's room.
    static Control Settings_(Guide guide)
    {
        var what = Card_("What to sync", new Part(() => (S.Everything, S.Picks.Count == 0), () => Col(10,
                Set_("Music", S.Everything ? "Everything in your library" : S.Picks.Count == 0 ? "Nothing new ticked yet" : "Only what you tick in DAP music", Segments([("Everything", S.Everything, () => S.Set(() => S.Everything = true)), ("Choose", !S.Everything, () => S.Set(() =>
                {
                    if (S.Picks.Count == 0) S.Picks = [.. App.Lists.Songs.Select(s => s.AlbumKey)];  // start with all of them ticked
                    S.Everything = false;
                }))])),
                S.Everything ? null : Button("Open DAP Music", () => App.Store.Filter = Filter.DapMusic, "small").LeftSide())),
            new Part(() => (S.Playlists, App.Format), () => Switch("Copy my playlists", App.Format is { Works: true } ? "With all of their songs" : "This firmware can't read playlists", S.Playlists, v => S.Set(() => S.Playlists = v)).If(App.Format is { Works: true })));
        (string Id, string Name)[] layouts = [("", "Automatic"), ("clean", "Artist, Album"), ("same", "Same as library")];
        var place = Card_("Card and firmware",
            new Part(() => (S.Cards, S.Card, S.Busy == null, Daps.Now), () => S.Usable.Length == 0
                ? Set_("Card", $"Connect {Daps.Now.Name} or its memory card. It has to be formatted as exFAT or FAT32.", Button("Look Again", S.Watch, "small").If(S.Busy == null))
                : Set_("Card", S.Card is { } c ? $"{Say.Size(c.Free)} free of {Say.Size(c.Total)}{(c.Connected ? "" : " when last connected")}{(c.Locked ? ". The card is read-only." : "")}" : "Choose the one to sync to",
                    Choose("Card", S.Usable, c => c.Id == S.CardId, c => { if (Daps.Owner(c.Id) == null) S.Claim(c, Daps.Now.Id); else S.Open(c); }).Wid(170))),
            new Part(() => (S.Usable.Length == 0, S.Card, S.Busy == null, App.Store.Phase == Phase.Working), () => S.Usable.Length == 0 ? null
                : Set_("Format", S.Card?.Locked == true ? "The card is read-only" : "Erases everything on the card",
                    Button("Format Card…", () => _ = S.Format(), "small").If(S.Card is { Connected: true, Locked: false } && S.Busy == null && App.Store.Phase != Phase.Working))),
            new Part(() => (Daps.Now, S.Layout, App.Store.Name), () => Col(14,
                Set_("Firmware", "Decides where playlists go", Choose("Firmware", App.Store.Player.Playlists, f => f.Id == App.Format?.Id, f => App.ChooseFormat(f.Id))),
                Set_("Folders", S.Layout == "clean" ? "Music, Artist, Album, 01 Title" : S.Layout == "same" ? $"The folders you have in {App.Store.Name}" : "Matches the card if it already has your music",
                    Choose("Folders", layouts.Select(l => l.Name), n => n == layouts.First(l => l.Id == S.Layout).Name, n => S.Set(() => S.Layout = layouts.First(l => l.Name == n).Id))))));
        var how = Card_("How it copies", new Part(() => (S.Update, S.Verify, S.Remove), () => Col(14,
            Switch("Update songs already on the card", "Off leaves songs you copied yourself as they are", S.Update, v => S.Set(() => S.Update = v)),
            Switch("Check each copy", "Slower, but finds failing cards", S.Verify, v => S.Set(() => S.Verify = v, false)).Tip("Reads every song back from the card."),
            Switch("Remove what I no longer sync", "Only files DAPtimizer copied to this card", S.Remove, v => S.Set(() => S.Remove = v)))));
        var player = guide.Spot("switches", Card_("For this player", new Part(() => (S.KeepLog, S.Auto, S.Bring, S.Card, App.Store.Phase == Phase.Working, S.Busy == null), () => Col(14,
            Switch("Track what's synced", "Remembers which songs are on this player", S.KeepLog, v => S.Set(() => S.KeepLog = v, false, true)).Tip("Turn it off for a friend's player."),
            Switch("Sync automatically", "Starts when you connect this player", S.Auto, v => S.Set(() => S.Auto = v, false, true)).Tip("It adds songs and updates its own copies, and never replaces or removes anything else."),
            Switch("Bring music in from this player", "Finds songs that aren't in your library", S.Bring, v => S.Set(() => S.Bring = v, false, true)).Tip("You can then copy and optimize them. The player isn't changed."),
            S.Card == null || !S.Bring && !(S.Card.Seen > 0) ? null : Row(8, S.Bring ? Button("Find New Music", S.Look, "small").If(S.Card.Connected && S.Busy == null && App.Store.Phase != Phase.Working) : null,
                S.Card.Seen > 0 ? Button("Forget This Player", S.Forget, "small").Tip("Deletes the log and choices kept on this computer. Nothing on the player changes.") : null)).If(S.Card != null))));
        Control[] four = [what, place, how, player];
        var g = new Grid { ColumnSpacing = 12, RowSpacing = 12, Margin = new(20) }.With(four);
        void Lay(int wide)
        {
            g.ColumnDefinitions = new(wide == 2 ? "*,*" : "*"); g.RowDefinitions = new(wide == 2 ? "Auto,Auto" : "Auto,Auto,Auto,Auto");
            for (var i = 0; i < 4; i++) { Grid.SetColumn(four[i], i % wide); Grid.SetRow(four[i], i / wide); }
        }
        Lay(2); g.SizeChanged += (_, e) => { var n = e.NewSize.Width >= 620 ? 2 : 1; if (g.ColumnDefinitions.Count != n) Lay(n); };
        var off = new Part(() => { g.IsEnabled = S.Busy is null or "Looking for players"; return null; }, () => null);
        return new DockPanel().With(off, new ScrollViewer { Content = g });
    }

    Control Main()
    {
        if (App.Store.Filter.Page == Page.DapMusic) return Music();
        if (App.Store.Filter.Page == Page.DapLists) return Playlists();
        if (S.Erasing) return Message("sync", "Formatting the card", "Keep it connected until this is done.");
        if (S.Copying && S.Plan == null && S.Found == null) return Message("sync", $"Syncing {Daps.Now.Name}", "Adding new songs and updating the ones the app copied. Keep the player connected.");
        if (S.Found is { } f) { rows.Show(Bringing(f)); return rows.Loose(); }
        if (S.Plan is { } p) { rows.Show(Preview(p)); return rows.Loose(); }
        return settings.Loose();
    }

    // ---------- DAP music and DAP playlists ----------
    static Control Top(Control c) { var b = new Border { Padding = new(20, 14), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), Child = c }; DockPanel.SetDock(b, Dock.Top); return b; }
    /// Said instead of the tiles while there's nothing to go by.
    static Control Untracked(string what) => Top(Note(S.Card == null ? $"Connect {Daps.Now.Name} to see {what}." : !S.KeepLog ? $"Turn on Track what's synced in Sync DAP to see {what}." : $"Check the card in Sync DAP once to see {what}."));

    Control Music()
    {
        if (App.Lists.Songs.Length == 0) return Message("note", "No music yet", "Choose your music folder on the Music location page first.");
        rows.Show(Shelves());
        int all = App.Lists.Songs.Length, here = App.Lists.Songs.Count(s => S.Log?.Has(s.Path) == true);
        (string, IBrush, string, int, string, bool, Action) View(string id, string icon, IBrush color, string name, int n, string tip) => (icon, color, name, n, tip, show == id, () => { show = id; App.Changed(); });
        var d = new DockPanel().With(S.Log is not { } l ? Untracked("what's on it") : Top(Col(12,
            Tiles([View("all", "grid", Bright, "All music", all, "Everything in your library"), View("on", "dap on", Mint, "On your DAP", here, "Songs already on your player"),
                View("off", "dap off", Soft, "Not on your DAP", all - here, "Songs that are only in your library"), View("waiting", "dap waiting", Amber, "Waiting to sync", l.New + l.Changed + l.Leaving, "What the next sync would add, update or remove")]),
            Text($"{here:N0} of your {Say.Plural(all, "song")} {(here == 1 ? "is" : "are")} on {Daps.Now.Name}. As of {Say.When(l.Seen)}.", 12, Soft, wrap: true))));
        if (!S.Everything) { var b = TickBar(); DockPanel.SetDock(b, Dock.Top); d.Children.Add(b); }
        d.Children.Add(rows.Loose());
        return d;
    }

    /// The saved playlists. Of two with one name, only the one for this firmware is synced, so only that one is listed.
    static SavedList[] Mine => [.. App.Lists.Saved.GroupBy(l => l.Name).Select(g => g.FirstOrDefault(l => l.File.StartsWith(App.Format?.Folder + "/")) ?? g.First())];
    static string State(SavedList l) => S.Log?.Synced.GetValueOrDefault(l.Name) ?? "off";
    /// Those a sync would bring up to date. One that was left out, such as for a playlist of the card's own, doesn't keep asking.
    static SavedList[] Due => [.. Mine.Where(l => State(l) != "on" && S.Log?.Stuck.Contains(l.Name) != true && (!S.Playlists || S.Log?.Lists.Contains(l.Name) != false))];

    Control Playlists()
    {
        var all = Mine; var q = App.Store.Search.Trim();
        if (all.Length == 0) return Message("list", "No playlists yet", "Make one with New playlist in the sidebar.");
        if (App.Format is not { Works: true }) return Message("list", "This firmware can't read playlists", "You can choose another one in Sync DAP.");
        SavedList[] shown = [.. all.Where(l => (S.Log == null || showLists == "all" || State(l) == showLists) && (q == "" || Say.Has(l.Name, q)))];
        rows.Show(shown.Length == 0 ? [() => Text(q != "" ? "Nothing here matches your search" : showLists switch { "on" => "None of your playlists are up to date on your DAP", "changed" => "Nothing changed since the last sync", _ => "All your playlists have been synced" }, 12.5, Soft).At(new(8))]
            : shown.Select(l => (Func<Control>)(() =>
            {
                var state = State(l); var stuck = S.Log?.Stuck.Contains(l.Name) == true; var why = S.Log?.Why.GetValueOrDefault(l.Name);
                (string, string, IBrush)? how = S.Log == null ? null : stuck ? ("warning", "Can't sync", Coral) : state == "on" ? OnDap : state == "changed" ? ("sync", "Changed since sync", Amber) : ("minus", "Not synced yet", Soft);
                return new Grid { ColumnDefinitions = new("34,34,*,70") }.With(
                    Check("", state == "on" || !stuck && S.Ticked.Contains(l.File), v => { S.Ticked = v ? [.. S.Ticked, l.File] : [.. S.Ticked.Where(f => f != l.File)]; App.Changed(); }, (state == "on" || !stuck) && !S.Working).Named("Tick " + l.Name, state == "on" ? "Already on your DAP" : null).Fixed(state == "on"), Icon("list", 18, Amber).LeftSide().In(1), Entry(l.Name, Say.Plural(l.Paths.Length, "song") + (l.Missing.Length == 0 ? "" : $", {l.Missing.Length} not in your library") + (why == null ? "" : $". {why}."), how).In(2),
                    state == "on" || stuck ? null : Button("Sync", () => S.Send(l), "small").If(!S.Working).Named("Sync " + l.Name).In(3)).At(new(8, 5));
            })));
        (string, IBrush, string, int, string, bool, Action) View(string id, string icon, IBrush color, string name, int n, string tip) => (icon, color, name, n, tip, showLists == id, () => { showLists = id; App.Changed(); });
        var on = all.Count(l => State(l) == "on");
        return new DockPanel().With(S.Log is not { } log ? Untracked("which playlists are on it") : Top(Col(12,
            Tiles([View("all", "list", Bright, "All playlists", all.Length, "Every playlist you've saved"), View("on", "dap on", Mint, "On your DAP", on, "The same on your player as here"),
                View("changed", "sync", Amber, "Changed since sync", all.Count(l => State(l) == "changed"), "Your player has an older version"), View("off", "dap off", Soft, "Not synced yet", all.Count(l => State(l) == "off"), "Playlists that aren't on your player")]),
            Text($"{on} of your {Say.Plural(all.Length, "playlist")} {(on == 1 ? "is" : "are")} up to date on {Daps.Now.Name}. Last checked {Say.When(log.Seen)}.", 12, Soft, wrap: true))), ListTicks(shown), rows.Loose());
    }

    /// Whether a playlist can be ticked: it isn't on the player as it is now, and it can go there.
    static bool Can(SavedList l) => State(l) != "on" && S.Log?.Stuck.Contains(l.Name) != true;
    /// The ticked playlists that the next sync takes.
    static SavedList[] Picked => [.. Mine.Where(l => S.Ticked.Contains(l.File) && Can(l))];

    /// Ticks or unticks every playlist the list is showing, and says how much the ticked ones take. A song in two of them counts once.
    static Control ListTicks(SavedList[] shown)
    {
        string[] keys = [.. shown.Where(Can).Select(l => l.File)]; var on = keys.Count(S.Ticked.Contains); var l = Picked;
        var inside = l.SelectMany(x => x.Paths).ToHashSet(); Song[] mine = l.Length == 0 ? [] : [.. App.Lists.Songs.Where(s => inside.Contains(s.Path))];
        var copy = mine.Where(s => S.Log?.States.GetValueOrDefault(s.Path) is null or "new").Sum(s => s.Bytes); var tight = l.Length > 0 && S.Card is { } k && copy > k.Free;
        var b = new Border { Padding = new(20, 9), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), IsEnabled = S.Busy is null or "Looking for players", Child = Wide(
            Col(2, Text(l.Length == 0 ? keys.Length == 0 ? "Nothing here is waiting to sync" : "Tick the playlists to sync together" : $"{Say.Plural(l.Length, "playlist")} ticked, {Say.Plural(mine.Length, "song")}, {Say.Size(mine.Sum(s => s.Bytes))}", 12),
                S.Card is not { } c ? null : Text((S.Log == null || l.Length == 0 ? "" : copy == 0 ? "All their songs are on your DAP. " : $"About {Say.Size(copy)} to copy. ") + $"{Say.Size(c.Free)} free" + (tight ? ", so it may not fit" : ""), 11, tight ? Coral : Soft)),
            Button("Check All", () => { S.Ticked = [.. S.Ticked, .. keys]; App.Changed(); }, "small").If(on < keys.Length),
            Button("Uncheck All", () => { S.Ticked = [.. S.Ticked.Except(keys)]; App.Changed(); }, "small").If(on > 0)) };
        DockPanel.SetDock(b, Dock.Top);
        return b;
    }

    static (string, string, IBrush) OnDap => ("checked", "On your DAP", Mint);
    /// Two lines on the left, and how it stands on the right.
    static Control Entry(string name, string note, (string Icon, string Text, IBrush Color)? how) => Wide(Col(1, Text(name, 13), Text(note, 11.5, Soft)), how is not { } h ? null : Row(7, Icon(h.Icon, 15, h.Color), Text(h.Text, 12, h.Color)).Wid(160));

    /// Ticks or unticks every album the list is showing. Albums hidden by the search or the filter keep their ticks.
    Control TickBar()
    {
        var t = TicksOf(App.Lists.Songs); var keys = ticked; var on = keys.Count(t.On.Contains); string[] free = [.. keys.Where(k => t.On.Contains(k) && !t.Fixed.Contains(k))]; var part = App.Store.Search.Trim() != "" || (S.Log != null && show != "all");
        // every ticked song, also those the list is hiding, and what isn't on the player yet. Covers aren't counted
        Song[] mine = [.. App.Lists.Songs.Where(s => t.On.Contains(s.AlbumKey))]; var copy = App.Lists.Songs.Where(s => S.Log?.States.GetValueOrDefault(s.Path) is var v && (v == "new" || v == null && t.On.Contains(s.AlbumKey))).Sum(s => s.Bytes);  // a playlist's songs go along
        var tight = S.Card is { } k && copy > k.Free;
        return new Border { Padding = new(20, 9), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), IsEnabled = S.Busy is null or "Looking for players", Child = Wide(
            Col(2, Row(10, Text(mine.Length == 0 ? "Nothing ticked" : $"{Say.Plural(mine.Length, "song")}, {Say.Size(mine.Sum(s => s.Bytes))}", 12), Text($"{on} of {Say.Plural(keys.Length, "album")} ticked{(part ? " in this list" : "")}", 12, Soft)),
                S.Card is not { } c ? null : Text((S.Log == null || mine.Length == 0 ? "" : copy == 0 ? "All of it is on your DAP. " : $"About {Say.Size(copy)} to copy. ") + $"{Say.Size(c.Free)} free" + (tight ? ", so it may not fit" : ""), 11, tight ? Coral : Soft)),
            Button("Check All", () => S.Set(() => S.Picks = [.. S.Picks, .. keys]), "small").If(on < keys.Length),
            Button("Uncheck All", () => Untick(free), "small").If(free.Length > 0)) };
    }

    static Control Line_(string icon, IBrush color, string title, string detail) => new Grid { ColumnDefinitions = new("32,*"), Margin = new(0, 4) }.With(Icon(icon, 17, color).LeftSide(), Col(1, Text(title, 13, wrap: true), Text(detail, 11.5, Soft, wrap: true)).In(1));

    /// A row that opens to show more. The arrow and the row can both be clicked.
    IEnumerable<Func<Control>> Opens(string id, Func<Control> head, IEnumerable<Func<Control>> inside)
    {
        void Flip() { if (!open.Remove(id)) open.Add(id); opened++; App.Changed(); }
        yield return () => new Grid { ColumnDefinitions = new("28,*") }.With(Button(Icon(open.Contains(id) ? "down" : "right", 12, Soft, 2.4), Flip, "plain").Named(open.Contains(id) ? "Hide" : "Show"), head().In(1));
        if (open.Contains(id)) foreach (var r in inside) yield return () => new Border { Child = r(), Padding = new(28, 0, 0, 0) };
    }
    static Func<Control> Small(string t) => () => Text(t, 11.5, Soft, wrap: true).At(new(4, 2));

    IEnumerable<Func<Control>> Preview(SyncPlan p)
    {
        var l = new List<Func<Control>>();
        void Add(bool when, string icon, IBrush color, string title, string detail) { if (when) l.Add(() => Line_(icon, color, title, detail).At(new(28, 4, 0, 4))); }
        var needs = App.Store.Needs.Length;
        Add(S.Only.Length > 0, "list", Amber, S.Only.Length == 1 ? $"Only {S.Only[0].Name} and its songs" : $"Only {S.Only.Length} playlists and their songs", "Your other choices for this player stay as they are");
        Add(!p.Fits, "warning", Coral, "Not enough room", $"The card needs {Say.Size(p.Short)} more. " + S.Only.Length switch {
            1 => "Free some space on it, or make the playlist shorter.",
            > 1 => "Free some space on it, or click Sync beside one playlist to copy just that one.",
            _ => p.Playlists.Length == 0 ? "Choose fewer albums." : "Choose fewer albums, or turn off Copy my playlists and sync only the playlists you want in DAP playlists." });
        Add(p.Over > 0, "warning", Amber, "More songs than this firmware lists", $"It lists up to {p.Over:N0} songs, and the card would have {p.Total:N0}.");
        Add(needs > 0, "wand", Amber, $"{Say.Plural(needs, "album")} not optimized yet", $"Covers and names are fitted to {Daps.Now.Name} while copying. Optimize first for missing covers and even volume.");
        IEnumerable<Func<Control>> Why(string[][] songs) => songs.Take(300).Select(x => (Func<Control>)(() => Col(1, Text(x[0], 12, wrap: true), Text(x[^1], 11.5, Soft, wrap: true)).At(new(4, 2))));
        if (p.Cant.Length > 0) l.AddRange(Opens("cant", () => Line_("warning", Coral, $"{Say.Plural(p.Cant.Length, "song")} {Daps.Now.Name} can't play", "Left out of this sync. Open to see which."), Why(p.Cant)));
        if (p.Doubt.Length > 0) l.AddRange(Opens("doubt", () => Line_("warning", Amber, $"{Say.Plural(p.Doubt.Length, "song")} may not play on {Daps.Now.Name}", "Past the quality its maker lists. They're still copied. Open to see which."), Why(p.Doubt)));
        Add(p.New > 0, "add", Mint, Say.Plural(p.New, "new song"), "Copied to the card");
        Add(p.Updated > 0, "sync", Amber, $"{Say.Plural(p.Updated, "song")} to update", "The library's version replaces the one on the card");
        Add(p.Extras > 0, "picture", Soft, Say.Plural(p.Extras, "cover or lyrics file"), "Goes beside the songs");
        foreach (var x in p.Playlists) Add(true, "list", Mint, x.Name, x.Short > 0 ? $"Playlist, without {Say.Plural(x.Short, "song")} that can't be copied" : "Playlist");
        if (p.Remove > 0) l.AddRange(Opens("remove", () => Line_("trash", Coral, $"{Say.Plural(p.Remove, "file")} to remove", "Copied here earlier, no longer synced"), p.Removed.Select(Small)));
        if (p.Theirs > 0) l.AddRange(Opens("theirs", () => Line_("warning", Amber, $"{Say.Plural(p.Theirs, "file")} replaced that DAPtimizer didn't copy", "Open to see which. The card's versions can't be brought back."), p.Replaced.Select(Small)));
        Add(p.Kept > 0, "lock", Soft, $"{Say.Plural(p.Kept, "song")} {(p.Kept == 1 ? "differs" : "differ")} from your library", "Left as they are");
        Add(p.Same > 0, "checked", Soft, $"{Say.Plural(p.Same, "song")} already up to date", "Left as they are");
        Add(p.Other > 0, "lock", Soft, $"{Say.Plural(p.Other, "other song")} on the card", "Not part of this sync, so they're left alone");
        if (p.Skipped.Length > 0) l.AddRange(Opens("skipped", () => Line_("minus", Soft, $"{p.Skipped.Length} skipped", "Open to see why"), Why(p.Skipped)));
        if (p.Albums.Length > 0) l.Add(() => Text("Albums", 11.5, Soft).At(new(28, 14, 0, 4)));
        l.AddRange(p.Albums.Select(a => (Func<Control>)(() => Wide(Text(a.Name, 12.5), Text(string.Join(", ", ((string?[])[a.New > 0 ? $"{a.New} new" : null, a.Updated > 0 ? $"{a.Updated} updated" : null, Say.Size(a.Bytes)]).OfType<string>()), 12, Soft)).At(new(28, 2, 0, 2)))));
        return l;
    }

    IEnumerable<Func<Control>> Bringing(Found f)
    {
        var l = new List<Func<Control>>();
        void Want(IEnumerable<string> ids, bool on) { if (on) S.Wanted.UnionWith(ids); else S.Wanted.ExceptWith(ids); wanted++; App.Changed(); }
        if (f.Albums.Length == 0) l.Add(() => Line_("checked", Mint, "Nothing new here", $"Every song this app can read on {S.Card?.Name ?? "the player"} is already in your library"));
        else l.Add(() => Check(Text($"All {Say.Plural(f.Albums.Length, "album")}", 12.5), S.Wanted.Count == f.Albums.Length ? true : S.Wanted.Count == 0 ? false : null, on => Want(f.Albums.Select(a => a.Id), on)).Named("All albums").At(new(28, 0, 0, 0)));
        if (f.Have > 0) l.Add(() => Line_("checked", Soft, $"{Say.Plural(f.Have, "song")} you already have", "Matched by title, artist and length").At(new(28, 4, 0, 4)));
        if (f.Unreadable > 0) l.Add(() => Line_("minus", Soft, $"{Say.Plural(f.Unreadable, "file")} couldn't be read", "Left out").At(new(28, 4, 0, 4)));
        foreach (var a in f.Albums) l.AddRange(Opens("bring" + a.Id, () => Check(Wide(Col(1, Text(a.Name == "" ? "Unknown Album" : a.Name, 12.5), Text(a.By, 11.5, Soft)), Text($"{Say.Plural(a.Paths.Length, "song")}, {Say.Size(a.Bytes)}", 12, Soft)), S.Wanted.Contains(a.Id), on => Want([a.Id], on)).Named(a.Name), a.Titles.Select(Small)));
        return l;
    }

    // ---------- your artists and albums ----------
    /// How an artist or album stands: its songs in words, and whether they're on the player.
    static (string Note, (string, string, IBrush)? How) Standing(IReadOnlyCollection<Song> songs)
    {
        var t = Say.Plural(songs.Count, "song");
        if (S.Log?.States is not { } states) return (t, null);
        var n = songs.GroupBy(s => states.GetValueOrDefault(s.Path) ?? "new").ToDictionary(g => g.Key, g => g.Count());
        int off = n.GetValueOrDefault("new"), changed = n.GetValueOrDefault("changed"), leaving = n.GetValueOrDefault("leaving");
        t += (off > 0 && off < songs.Count ? $", {off} not on your DAP" : "") + (changed > 0 ? $", {changed} changed" : "") + (leaving > 0 ? $", {leaving} to remove" : "");
        return (t, off == 0 ? OnDap : off == songs.Count ? ("minus", "Not on your DAP", Soft) : ("sync", "Partly on your DAP", Amber));
    }

    /// Which albums show a tick: the chosen ones, and those already on the player with all their songs. That second kind isn't saved as a choice.
    /// Fixed ones can't be unticked, because that wouldn't take them off the player.
    static (HashSet<string> On, HashSet<string> Fixed) TicksOf(IEnumerable<Song> songs)
    {
        HashSet<string> on = [], stay = []; var states = S.Log?.States;
        foreach (var a in songs.GroupBy(s => s.AlbumKey))
        {
            var chosen = S.Picks.Contains(a.Key); var there = states != null && !S.Dropped.Contains(a.Key) && a.All(s => states.GetValueOrDefault(s.Path) == "on");
            if (chosen || there) on.Add(a.Key);
            if (there && !(chosen && S.Remove)) stay.Add(a.Key);
        }
        return (on, stay);
    }
    static void Untick(string[] free) => S.Set(() => { S.Dropped = [.. S.Dropped, .. free]; S.Picks = [.. S.Picks.Except(free)]; });

    static Control Pick(string[] keys, IEnumerable<Song> songs, string name, Control label)
    {
        if (S.Everything) return new Border { Child = label, Padding = new(0, 4), Background = Clear };
        var t = TicksOf(songs); string[] free = [.. t.On.Except(t.Fixed)];
        var c = Check(label, t.On.Count == keys.Length ? true : t.On.Count == 0 ? false : null, v => { if (v || free.Length == 0 && t.On.Count < keys.Length) S.Set(() => S.Picks = [.. S.Picks, .. keys]); else if (free.Length > 0) Untick(free); });
        if (t.Fixed.Count == keys.Length) { c.Click += (_, _) => c.IsChecked = true; return c.Named(name, "Already on your DAP"); }  // not greyed out, and the row can still be dragged
        return c.Named(name);
    }

    /// Everything of theirs in the library, also songs the list is hiding right now.
    static Move MoveOf(IEnumerable<Song> shown, string name, string by)
    {
        var albums = shown.Select(s => s.Album).ToHashSet();
        return new([.. App.Lists.Songs.Where(s => s.By == by && albums.Contains(s.Album)).Select(s => Computer.Full(App.Store.Folder, s.Path))], name, by);
    }

    IEnumerable<Func<Control>> Shelves()
    {
        var q = App.Store.Search.Trim(); var states = S.Log?.States; var l = new List<Func<Control>>(); var seen = new List<string>();
        bool Fits(Song s)
        {
            if (states != null && show != "all")
            {
                var v = states.GetValueOrDefault(s.Path);
                if (show == "on" ? v is null or "new" : show == "off" ? v is not (null or "new") : v is null or "on") return false;
            }
            return q == "" || Say.Has(s.By, q) || Say.Has(s.Album, q);
        }
        var fits = App.Lists.Songs.Where(Fits).Select(s => s.AlbumKey).ToHashSet();  // an album is listed with all of its songs
        foreach (var shelf in App.Lists.Songs.Where(s => fits.Contains(s.AlbumKey)).GroupBy(s => s.By).OrderBy(g => g.Key, Say.Order))
        {
            Song[] all = [.. shelf]; var albums = all.GroupBy(s => s.Album).OrderBy(g => g.Key, Say.Order).ToArray(); string[] keys = [.. albums.Select(g => shelf.Key + "\u0001" + g.Key)];
            seen.AddRange(keys);
            l.AddRange(Opens("artist" + shelf.Key, () =>
            {
                var on = TicksOf(all).On.Count; var (note, how) = Standing(all); if (!S.Everything && on > 0 && on < keys.Length) note += $", {on} of {Say.Plural(keys.Length, "album")} ticked";
                return new Border { CornerRadius = R(6), Background = Clear, Child = Pick(keys, all, shelf.Key, Entry(shelf.Key, note, how)) }
                    .TakesArtist(shelf.Key).Drags(() => MoveOf(all, shelf.Key, shelf.Key)).Menu(() => [ChangeArtist(() => MoveOf(all, shelf.Key, shelf.Key))]);
            }, albums.Select(a => (Func<Control>)(() =>
            {
                Song[] mine = [.. a]; var name = a.Key == "" ? "Unknown Album" : a.Key; var (note, how) = Standing(mine);
                return new Border { Background = Clear, Child = Pick([shelf.Key + "\u0001" + a.Key], mine, name, Entry(name, note, how)) }
                    .Drags(() => MoveOf(mine, name, shelf.Key)).Menu(() => [ChangeArtist(() => MoveOf(mine, name, shelf.Key))]);
            }))));
        }
        ticked = [.. seen];
        var nothing = l.Count == 0;
        if (show is not ("off" or "waiting") && q == "" && S.Log?.Others is { Length: > 0 } others)
            l.AddRange(Opens("others", () => Text($"{Say.Plural(others.Length, "song")} on your DAP, not in your library", 12.5).At(new(0, 6)), others.Select(o => (Func<Control>)(() => Col(1, Text(o.FirstOrDefault() ?? "", 12.5), Text(string.Join(", ", o.Skip(1).Where(t => t != "")), 11.5, Soft)).At(new(4, 2))))));
        var gone = show == "waiting" && q == "" && S.Log is { } g ? g.Leaving - g.States.Values.Count(v => v == "leaving") : 0;
        if (gone > 0) l.Add(() => Text($"{Say.Plural(gone, "file")} to remove, no longer in your library", 12.5, Soft).At(new(28, 3)));
        if (l.Count == 0 && nothing) l.Add(() => Text(q != "" ? "Nothing here matches your search" : App.Lists.Songs.Length == 0 ? "Nothing to show" : show switch { "waiting" => "Nothing waiting to sync", "on" => "None of your library is on your DAP yet", "off" => "Your whole library is on your DAP", _ => "Nothing to show" }, 12.5, Soft).At(new(8)));
        return l;
    }

    // ---------- the bar ----------
    Control Bottom()
    {
        if (S.Working) return Busy(() => S.Stopping ? "Stopping" : S.Busy ?? "", () => S.Progress, S.Erasing ? null : Button("Stop", S.Stop).If(!S.Stopping));
        if (App.Store.Filter == Filter.Sync && S.Found is { } f)
        {
            FoundAlbum[] picked = [.. f.Albums.Where(a => S.Wanted.Contains(a.Id))]; var n = picked.Sum(a => a.Paths.Length);
            return Bar(Wide(BarText(n > 0 ? $"{Say.Plural(n, "song")} to bring in, {Say.Size(picked.Sum(a => a.Bytes))}" : "Tick the albums you want", $"Into {App.Store.Name}, with {Say.Size(f.Free)} free"), Button("Back", () => { S.Found = null; App.Changed(); }), Button("Bring In", S.BringIn, "warm").If(n > 0 && App.Store.Phase != Phase.Working)));
        }
        if (S.Plan == null && S.Card is { Connected: true, Unfinished: { } u })
            return Bar(Wide(BarText(u.Text, "Resume to pick up where it left off"), Button("Eject", S.Eject), Button("Resume", () => { App.Store.Filter = Filter.Sync; return S.Resume(); }, "warm").If(App.Store.Phase != Phase.Working)));
        // The bar of DAP music and DAP playlists. Its button opens the preview.
        Control Review(string text, string button, bool can, Func<Task> act) => Bar(Wide(BarText(text, S.Card?.Connected == true ? "You see what will be copied first" : $"Connect {Daps.Now.Name} to sync"), Button(button, act, "warm").If(can)));
        if (App.Store.Filter.Page == Page.DapMusic)
        {
            var n = S.Log is { } g ? g.New + g.Changed + g.Leaving : 0; var only = n > 0 && S.Log is { Leaving: 0, Lists.Length: 0 };  // a check covers playlists and removing too
            return Review(S.Log?.Brief ?? S.Card?.Name ?? "No card for this DAP yet", only ? $"Review and Sync {Say.Plural(n, "Song")}" : "Review and Sync", Ready, () => { App.Store.Filter = Filter.Sync; return App.Format is { } f ? S.Check(f.Id) : Task.CompletedTask; });
        }
        if (App.Store.Filter.Page == Page.DapLists)
        {
            var picked = Picked; var due = picked.Length > 0 ? picked : Due; var can = due.Length > 0 && App.Format is { Works: true } && S.Card?.Connected == true && App.Store.Phase != Phase.Working;
            return Review(picked.Length > 0 ? $"{Say.Plural(picked.Length, "playlist")} ticked" : due.Length == 0 ? "No playlists waiting to sync" : $"{Say.Plural(due.Length, "playlist")} to sync", due.Length == 0 ? "Review and Sync" : $"Review and Sync {Say.Plural(due.Length, "Playlist")}", can, () => S.Send(due));
        }
        var big = S.Plan is { } p ? !p.Fits ? "Not enough room on the card" : p.Work ? $"{Say.Size(p.Bytes)} to copy" : "The card is up to date" : S.Log?.Brief ?? S.Card?.Name ?? "No card for this DAP yet";
        return Bar(Wide(BarText(big, S.Card?.Connected == false ? $"Connect {Daps.Now.Name} to sync" : $"For {Daps.Now.Name}"), S.Plan == null ? null : Button("Back to Settings", () => { S.Plan = null; App.Changed(); }), S.Card?.Connected == true ? Button("Eject", S.Eject) : null,
            S.Plan == null ? Button("Check the Card", () => App.Format is { } f ? S.Check(f.Id) : Task.CompletedTask, "warm").If(Ready) : Button("Sync", Go, "warm").If(Ready && S.Plan is { Fits: true, Work: true })));
    }

    static async Task Go()
    {
        if (S.Plan is not { } p || App.Format is not { } f) return;
        var t = (p.Theirs > 0 ? $"{Say.Plural(p.Theirs, "file")} that DAPtimizer didn't put there, or that changed since, will be replaced with your library's version. " : "") + (p.Remove > 0 ? $"{Say.Plural(p.Remove, "file")} copied there earlier will be removed. " : "");
        if (t != "" && await App.Ask("Change files already on the card?", t + "This can't be undone on the card. Your library isn't changed.", ["Sync", "Cancel"]) != "Sync") return;
        await S.Sync(f.Id);
    }
}
