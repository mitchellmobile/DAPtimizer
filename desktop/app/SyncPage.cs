using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using static DAPtimizer.Ui;

namespace DAPtimizer;

public class SyncPage : UserControl
{
    static SyncStore S => App.Cards;
    readonly RowList rows = new();
    readonly HashSet<string> open = [];
    string show = "all"; int opened, wanted;
    string[] ticked = [];  // the albums the list is showing

    public SyncPage(Guide guide)
    {
        var page = new DockPanel();
        var bar = new Part(() => (S.Busy == null, S.Stopping, S.Plan, S.Found, wanted, S.Log, S.Card, App.Store.Phase, Daps.Now), Bottom);
        DockPanel.SetDock(bar, Dock.Bottom);
        page.Children.Add(bar);
        var left = guide.Spot("options", new Border { Width = 311, BorderBrush = Line, BorderThickness = new(0, 0, 1, 0), Child = Options(guide) });
        DockPanel.SetDock(left, Dock.Left);
        page.Children.Add(left);
        page.Children.Add(new Part(() => (S.Copying && S.Plan == null && S.Found == null, S.Found, S.Plan, (S.Log, S.Everything, S.Picks, S.Playlists, S.Busy == null), S.Card, (App.Lists.Songs, App.Lists.Saved, App.Store.Search, App.Store.Albums), show, opened + wanted), Main));
        Content = page;
    }

    static bool Ready => S.Card?.Connected == true && !S.Working && App.Store.Phase != Phase.Working && (S.Everything || S.Picks.Count > 0);
    static Control Head(string t) => Text(t, 12.5, medium: true);

    // ---------- the choices ----------
    Control Options(Guide guide)
    {
        var check = new Part(() => (Ready, S.Plan == null, App.Format), () => Button(S.Plan == null ? "Check the Card" : "Check Again", () => App.Format is { } f ? S.Check(f.Id, S.Only) : Task.CompletedTask, "warm").Stretch().If(Ready).At(new(16)));
        DockPanel.SetDock(check, Dock.Bottom);
        var card = new Part(() => (S.Cards, S.Card, S.Busy == null, Daps.Now), () => S.Usable.Length == 0
            ? Col(8, Head("Card"), Note($"Connect {Daps.Now.Name} or its memory card. It has to be formatted as exFAT or FAT32."), Button("Look Again", S.Watch, "small").If(S.Busy == null))
            : Col(8, Head("Card"), Choose("Card", S.Usable, c => c.Id == S.CardId, c => { if (Daps.Owner(c.Id) == null) S.Claim(c, Daps.Now.Id); else S.Open(c); }).Wide_(), S.Card is { } c ? Note($"{Say.Size(c.Free)} free of {Say.Size(c.Total)}{(c.Connected ? "" : " when last connected")}{(c.Locked ? ". The card is read-only." : "")}") : null));
        var music = new Part(() => (S.Everything, S.Plan == null), () => Col(8, Head("Music"), Segments([("Everything", S.Everything, () => S.Set(() => S.Everything = true)), ("Choose", !S.Everything, () => S.Set(() =>
        {
            if (S.Picks.Count == 0) S.Picks = [.. App.Lists.Songs.Select(s => s.AlbumKey)];  // start with all of them ticked
            S.Everything = false;
        }))]), S.Plan == null ? null : Button("Back to the List", () => { S.Plan = null; App.Changed(); }, "small")));
        (string Id, string Name)[] layouts = [("", "Automatic"), ("clean", "Artist, Album"), ("same", "Same as library")];
        var how = new Part(() => (Daps.Now, S.Layout, App.Store.Name), () => Col(10,
            Wide(Head("Firmware"), Choose("Firmware", App.Store.Player.Playlists, f => f.Id == App.Format?.Id, f => App.ChooseFormat(f.Id))),
            Wide(Head("Folders"), Choose("Folders", layouts.Select(l => l.Name), n => n == layouts.First(l => l.Id == S.Layout).Name, n => S.Set(() => S.Layout = layouts.First(l => l.Name == n).Id))),
            Note(S.Layout == "clean" ? "Music, Artist, Album, 01 Title" : S.Layout == "same" ? $"The folders you have in {App.Store.Name}" : "Matches the card if it already has your music")));
        var ticks = new Part(() => (S.Playlists, S.Update, S.Verify, S.Remove, App.Format), () => Col(10,
            Switch("Copy my playlists", "", S.Playlists, v => S.Set(() => S.Playlists = v)).If(App.Format is { Works: true }), App.Format is { Works: true } ? null : Note("This firmware can't read playlists."),
            Switch("Update songs already on the card", "", S.Update, v => S.Set(() => S.Update = v)).Tip("Off leaves songs you copied yourself as they are."),
            Switch("Check each copy", "", S.Verify, v => S.Set(() => S.Verify = v, false)).Tip("Reads every song back from the card. Slower, but finds failing cards."),
            Switch("Remove what I no longer sync", "", S.Remove, v => S.Set(() => S.Remove = v)).Tip("Only removes files DAPtimizer copied to this card.")));
        var switches = guide.Spot("switches", new Part(() => (S.KeepLog, S.Auto, S.Bring, S.Card, App.Store.Phase == Phase.Working, S.Busy == null), () => Col(12,
            Switch("Track what's synced", "Remembers which artists and songs are on this player and which aren't. Turn it off for a friend's player.", S.KeepLog, v => S.Set(() => S.KeepLog = v, false, true)),
            Switch("Sync automatically", "Starts when you connect this player. It adds songs and updates its own copies, and never replaces or removes anything else.", S.Auto, v => S.Set(() => S.Auto = v, false, true)),
            Switch("Bring music in from this player", "Finds songs on it that aren't in your library, so you can copy and optimize them. The player isn't changed.", S.Bring, v => S.Set(() => S.Bring = v, false, true)),
            S.Bring ? Button("Find New Music", S.Look, "small").If(S.Card?.Connected == true && S.Busy == null && App.Store.Phase != Phase.Working) : null).If(S.Card != null)));
        var forget = new Part(() => S.Card?.Seen > 0, () => S.Card?.Seen > 0 ? Button("Forget This Player", S.Forget, "small").Tip("Deletes the log and choices kept on this computer. Nothing on the player changes.") : null);
        var all = Col(16, card, music, Divider(), how, Divider(), ticks, Divider(), switches, forget).At(new(20));
        var off = new Part(() => { all.IsEnabled = S.Busy is null or "Looking for players"; return null; }, () => null);
        return new DockPanel().With(check, off, new ScrollViewer { Content = all });
    }

    // ---------- the right side ----------
    Control Main()
    {
        if (S.Copying && S.Plan == null && S.Found == null) return Message("sync", $"Syncing {Daps.Now.Name}", "Adding new songs and updating the ones the app copied. Keep the player connected.");
        if (S.Found is { } f) { rows.Show(Bringing(f)); return rows.Loose(); }
        if (S.Plan is { } p) { rows.Show(Preview(p)); return rows.Loose(); }
        if (S.Everything && S.Log == null) return S.Card is not { } c ? Message("sync", "No card connected", "Your player's card shows up here when you connect it. After that you can change what syncs without it.")
            : Message("sync", $"Ready to check {c.Name}", "Check the card to see what would be copied. Nothing changes until you sync.");
        rows.Show(Shelves());
        var d = new DockPanel();
        if (S.Log is { } l)
        {
            var by = App.Lists.Songs.GroupBy(s => s.By).ToArray(); var on = by.Count(g => g.Any(s => l.Has(s.Path)));
            int all = App.Lists.Songs.Length, here = App.Lists.Songs.Count(s => l.Has(s.Path));
            (string, IBrush, string, int, string, bool, Action) View(string id, string icon, IBrush color, string name, int n, string tip) => (icon, color, name, n, tip, show == id, () => { show = id; App.Changed(); });
            var head = new Border { Padding = new(20, 12), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), Child = Col(10, Col(2, Text($"{here:N0} of your {Say.Plural(all, "song")} {(here == 1 ? "is" : "are")} on {Daps.Now.Name}", 14, medium: true),
                Text((by.Length == 0 ? "" : $"{on} of your {Say.Plural(by.Length, "artist")}. ") + "As of " + Say.When(l.Seen), 11.5, Soft)),
                Share(here, all),
                Tiles([View("all", "grid", Bright, "All music", all, "Everything in your library"), View("on", "dap on", Mint, "On your DAP", here, "Songs already on your player"),
                    View("off", "dap off", Soft, "Not on your DAP", all - here, "Songs that are only in your library"), View("waiting", "dap waiting", Amber, "Waiting to sync", l.New + l.Changed + l.Leaving + l.Lists.Length, "What the next sync would add, update or remove")])) };
            DockPanel.SetDock(head, Dock.Top); d.Children.Add(head);
        }
        if (!S.Everything) { var b = TickBar(); DockPanel.SetDock(b, Dock.Top); d.Children.Add(b); }
        d.Children.Add(rows.Loose());
        return d;
    }

    /// Ticks or unticks every album the list is showing. Albums hidden by the search or the filter keep their ticks.
    Control TickBar()
    {
        var keys = ticked; var on = keys.Count(S.Picks.Contains); var part = App.Store.Search.Trim() != "" || (S.Log != null && show != "all");
        // every ticked song, also those the list is hiding, and what isn't on the player yet. Covers aren't counted
        Song[] mine = [.. App.Lists.Songs.Where(s => S.Picks.Contains(s.AlbumKey))]; var copy = mine.Where(s => S.Log?.States.GetValueOrDefault(s.Path) is null or "new").Sum(s => s.Bytes);
        var tight = S.Card is { } k && copy > k.Free;
        return new Border { Padding = new(20, 9), BorderBrush = Line, BorderThickness = new(0, 0, 0, 1), IsEnabled = S.Busy is null or "Looking for players", Child = Wide(
            Col(2, Row(10, Text(mine.Length == 0 ? "Nothing ticked" : $"{Say.Plural(mine.Length, "song")}, {Say.Size(mine.Sum(s => s.Bytes))}", 12, medium: true), Text($"{on} of {Say.Plural(keys.Length, "album")} ticked{(part ? " in this list" : "")}", 12, Soft)),
                S.Card is not { } c ? null : Text((S.Log == null || mine.Length == 0 ? "" : copy == 0 ? "All of it is on your DAP. " : $"About {Say.Size(copy)} to copy. ") + $"{Say.Size(c.Free)} free" + (tight ? ", so it may not fit" : ""), 11, tight ? Coral : Soft)),
            Button("Check All", () => S.Set(() => S.Picks = [.. S.Picks, .. keys]), "small").If(on < keys.Length),
            Button("Uncheck All", () => S.Set(() => S.Picks = [.. S.Picks.Except(keys)]), "small").If(on > 0)) };
    }

    static Control Line_(string icon, IBrush color, string title, string detail) => new Grid { ColumnDefinitions = new("32,*"), Margin = new(0, 4) }.With(Icon(icon, 17, color).LeftSide(), Col(1, Text(title, 13, medium: true, wrap: true), Text(detail, 11.5, Soft, wrap: true)).In(1));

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
        Add(S.Only != null, "list", Amber, $"Only {S.Only?.Name} and its songs", "Your other choices for this player stay as they are");
        Add(!p.Fits, "warning", Coral, "Not enough room", $"The card needs {Say.Size(p.Short)} more. " + (S.Only == null ? "Choose fewer albums." : "Free some space on it, or make the playlist shorter."));
        Add(p.Over > 0, "warning", Amber, "More songs than this firmware lists", $"It lists up to {p.Over:N0} songs, and the card would have {p.Total:N0}.");
        Add(needs > 0, "wand", Amber, $"{Say.Plural(needs, "album")} not optimized yet", $"Covers and names are fitted to {Daps.Now.Name} while copying. Optimize first for missing covers and even volume.");
        IEnumerable<Func<Control>> Why(string[][] songs) => songs.Take(300).Select(x => (Func<Control>)(() => Col(1, Text(x[0], 12, wrap: true), Text(x[^1], 11.5, Soft, wrap: true)).At(new(4, 2))));
        if (p.Cant.Length > 0) l.AddRange(Opens("cant", () => Line_("warning", Coral, $"{Say.Plural(p.Cant.Length, "song")} {Daps.Now.Name} can't play", "Left out of this sync. Open to see which."), Why(p.Cant)));
        if (p.Doubt.Length > 0) l.AddRange(Opens("doubt", () => Line_("warning", Amber, $"{Say.Plural(p.Doubt.Length, "song")} may not play on {Daps.Now.Name}", "Past the quality its maker lists. They're still copied. Open to see which."), Why(p.Doubt)));
        Add(p.New > 0, "add", Mint, Say.Plural(p.New, "new song"), "Copied to the card");
        Add(p.Updated > 0, "sync", Amber, $"{Say.Plural(p.Updated, "song")} to update", "The library's version replaces the one on the card");
        Add(p.Extras > 0, "picture", Soft, Say.Plural(p.Extras, "cover or lyrics file"), "Goes beside the songs");
        foreach (var x in p.Playlists) Add(true, "list", Mint, x.Name, x.Short > 0 ? $"Playlist, without {Say.Plural(x.Short, "song")} you're not syncing" : "Playlist");
        if (p.Remove > 0) l.AddRange(Opens("remove", () => Line_("trash", Coral, $"{Say.Plural(p.Remove, "file")} to remove", "Copied here earlier, no longer synced"), p.Removed.Select(Small)));
        if (p.Theirs > 0) l.AddRange(Opens("theirs", () => Line_("warning", Amber, $"{Say.Plural(p.Theirs, "file")} replaced that DAPtimizer didn't copy", "Open to see which. The card's versions can't be brought back."), p.Replaced.Select(Small)));
        Add(p.Kept > 0, "lock", Soft, $"{Say.Plural(p.Kept, "song")} {(p.Kept == 1 ? "differs" : "differ")} from your library", "Left as they are");
        Add(p.Same > 0, "checked", Soft, $"{Say.Plural(p.Same, "song")} already up to date", "Left as they are");
        Add(p.Other > 0, "lock", Soft, $"{Say.Plural(p.Other, "other song")} on the card", "Not part of this sync, so they're left alone");
        if (p.Skipped.Length > 0) l.AddRange(Opens("skipped", () => Line_("minus", Soft, $"{p.Skipped.Length} skipped", "Open to see why"), Why(p.Skipped)));
        if (p.Albums.Length > 0) l.Add(() => Text("Albums", 11.5, Soft, medium: true).At(new(28, 14, 0, 4)));
        l.AddRange(p.Albums.Select(a => (Func<Control>)(() => Wide(Text(a.Name, 12.5), Text(string.Join(", ", ((string?[])[a.New > 0 ? $"{a.New} new" : null, a.Updated > 0 ? $"{a.Updated} updated" : null, Say.Size(a.Bytes)]).OfType<string>()), 12, Soft)).At(new(28, 2, 0, 2)))));
        return l;
    }

    IEnumerable<Func<Control>> Bringing(Found f)
    {
        var l = new List<Func<Control>>();
        void Want(IEnumerable<string> ids, bool on) { if (on) S.Wanted.UnionWith(ids); else S.Wanted.ExceptWith(ids); wanted++; App.Changed(); }
        if (f.Albums.Length == 0) l.Add(() => Line_("checked", Mint, "Nothing new here", $"Every song this app can read on {S.Card?.Name ?? "the player"} is already in your library"));
        else l.Add(() => Check(Text($"All {Say.Plural(f.Albums.Length, "album")}", 12.5, medium: true), S.Wanted.Count == f.Albums.Length ? true : S.Wanted.Count == 0 ? false : null, on => Want(f.Albums.Select(a => a.Id), on)).Named("All albums").At(new(28, 0, 0, 0)));
        if (f.Have > 0) l.Add(() => Line_("checked", Soft, $"{Say.Plural(f.Have, "song")} you already have", "Matched by title, artist and length").At(new(28, 4, 0, 4)));
        if (f.Unreadable > 0) l.Add(() => Line_("minus", Soft, $"{Say.Plural(f.Unreadable, "file")} couldn't be read", "Left out").At(new(28, 4, 0, 4)));
        foreach (var a in f.Albums) l.AddRange(Opens("bring" + a.Id, () => Check(Wide(Col(1, Text(a.Name == "" ? "Unknown Album" : a.Name, 12.5, medium: true), Text(a.By, 11.5, Soft)), Text($"{Say.Plural(a.Paths.Length, "song")}, {Say.Size(a.Bytes)}", 12, Soft)), S.Wanted.Contains(a.Id), on => Want([a.Id], on)).Named(a.Name), a.Titles.Select(Small)));
        return l;
    }

    // ---------- your artists and albums ----------
    static (string, IBrush)? Standing(IReadOnlyCollection<Song> songs)
    {
        if (S.Log?.States is not { } states) return null;
        var n = songs.Select(s => states.GetValueOrDefault(s.Path)).OfType<string>().GroupBy(x => x).ToDictionary(g => g.Key, g => g.Count());
        var waiting = ((string, string)[])[("new", "new"), ("changed", "changed"), ("leaving", "to remove")];
        var t = string.Join(", ", waiting.Where(w => n.ContainsKey(w.Item1)).Select(w => $"{n[w.Item1]} {w.Item2}"));
        if (t != "") return (t, Amber);
        return n.TryGetValue("on", out var on) ? (on == songs.Count ? "On your DAP" : $"{on} of {songs.Count} on your DAP", Mint) : ("Not on your DAP", Soft);
    }

    static Control Pick(string[] keys, string name, Control label)
    {
        if (S.Everything) return new Border { Child = label, Padding = new(0, 4), Background = Clear };
        var on = keys.Count(S.Picks.Contains);
        return Check(label, on == keys.Length ? true : on == 0 ? false : null, v => S.Set(() => S.Picks = v ? [.. S.Picks, .. keys] : [.. S.Picks.Except(keys)])).Named(name);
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
        var songs = App.Lists.Songs.Where(s =>
        {
            if (states != null && show != "all")
            {
                var v = states.GetValueOrDefault(s.Path);
                if (show == "on" ? v is null or "new" : show == "off" ? v is not (null or "new") : v is null or "on") return false;
            }
            return q == "" || Say.Has(s.By, q) || Say.Has(s.Album, q);
        });
        foreach (var shelf in songs.GroupBy(s => s.By).OrderBy(g => g.Key, Say.Order))
        {
            Song[] all = [.. shelf]; var albums = all.GroupBy(s => s.Album).OrderBy(g => g.Key, Say.Order).ToArray(); string[] keys = [.. albums.Select(g => shelf.Key + "\u0001" + g.Key)];
            seen.AddRange(keys);
            l.AddRange(Opens("artist" + shelf.Key, () =>
            {
                var on = keys.Count(S.Picks.Contains); var how = Standing(all) ?? (on > 0 && on < keys.Length ? $"{on} of {Say.Plural(keys.Length, "album")}" : Say.Plural(keys.Length, "album"), on > 0 && !S.Everything ? Amber : Soft);
                return new Border { CornerRadius = R(6), Background = Clear, Child = Pick(keys, shelf.Key, Wide(Text(shelf.Key, 12.5, medium: true), Text(how.Item1, 12, how.Item2))) }
                    .TakesArtist(shelf.Key).Drags(() => MoveOf(all, shelf.Key, shelf.Key)).Menu(() => [ChangeArtist(() => MoveOf(all, shelf.Key, shelf.Key))]);
            }, albums.Select(a => (Func<Control>)(() =>
            {
                Song[] mine = [.. a]; var name = a.Key == "" ? "Unknown Album" : a.Key; var how = Standing(mine) ?? (Say.Plural(mine.Length, "song"), Soft);
                return new Border { Background = Clear, Child = Pick([shelf.Key + "\u0001" + a.Key], name, Wide(Text(name, 12.5), Text(how.Item1, 12, how.Item2))) }
                    .Drags(() => MoveOf(mine, name, shelf.Key)).Menu(() => [ChangeArtist(() => MoveOf(mine, name, shelf.Key))]);
            }))));
        }
        ticked = [.. seen];
        var nothing = l.Count == 0;
        if (show is not ("off" or "waiting") && q == "" && App.Lists.Saved.Length > 0)
        {
            l.Add(() => Text("Playlists", 11.5, Soft, medium: true).At(new(28, 14, 0, 4)));
            foreach (var x in App.Lists.Saved)
                l.Add(() =>
                {
                    var late = S.Log?.Lists.Contains(x.Name) == true;
                    return Wide(Row(10, Icon("list", 14, Soft), Text(x.Name, 12.5)), S.Log == null || !S.Playlists ? null : Text(late ? "Not synced yet" : "On your DAP", 12, late ? Amber : Mint), Button("Sync", () => S.Send(x), "small").If(S.Busy == null).Named("Sync " + x.Name)).At(new(28, 2, 0, 2));
                });
        }
        if (show == "waiting" && S.Log != null) l.AddRange(S.Log.Lists.Select(n => (Func<Control>)(() => Row(10, Icon("list", 14, Soft), Text(n, 12.5)).At(new(28, 3)))));
        if (show is not ("off" or "waiting") && q == "" && S.Log?.Others is { Length: > 0 } others)
            l.AddRange(Opens("others", () => Text($"{Say.Plural(others.Length, "song")} on your DAP, not in your library", 12.5, medium: true).At(new(0, 6)), others.Select(o => (Func<Control>)(() => Col(1, Text(o.FirstOrDefault() ?? "", 12.5), Text(string.Join(", ", o.Skip(1).Where(t => t != "")), 11.5, Soft)).At(new(4, 2))))));
        var gone = show == "waiting" && q == "" && S.Log is { } g ? g.Leaving - g.States.Values.Count(v => v == "leaving") : 0;
        if (gone > 0) l.Add(() => Text($"{Say.Plural(gone, "file")} to remove, no longer in your library", 12.5, Soft).At(new(28, 3)));
        if (l.Count == 0 && nothing) l.Add(() => Text(q != "" ? "Nothing here matches your search" : App.Lists.Songs.Length == 0 ? "Nothing to show" : show switch { "waiting" => "Nothing waiting to sync", "on" => "None of your library is on your DAP yet", "off" => "Your whole library is on your DAP", _ => "Nothing to show" }, 12.5, Soft).At(new(8)));
        return l;
    }

    // ---------- the bar ----------
    Control Bottom()
    {
        if (S.Busy != null) return Busy(() => S.Stopping ? "Stopping" : S.Busy ?? "", () => S.Progress, Button("Stop", S.Stop).If(!S.Stopping));
        if (S.Found is { } f)
        {
            FoundAlbum[] picked = [.. f.Albums.Where(a => S.Wanted.Contains(a.Id))]; var n = picked.Sum(a => a.Paths.Length);
            return Bar(Wide(BarText(n > 0 ? $"{Say.Plural(n, "song")} to bring in, {Say.Size(picked.Sum(a => a.Bytes))}" : "Tick the albums you want", $"Into {App.Store.Name}, with {Say.Size(f.Free)} free"), Button("Back", () => { S.Found = null; App.Changed(); }), Button("Bring In", S.BringIn, "warm").If(n > 0 && App.Store.Phase != Phase.Working)));
        }
        if (S.Plan == null && S.Card is { Connected: true, Unfinished: { } u })
            return Bar(Wide(BarText(u.Text, "Resume to pick up where it left off"), Button("Eject", S.Eject), Button("Resume", S.Resume, "warm").If(App.Store.Phase != Phase.Working)));
        var big = S.Plan is { } p ? !p.Fits ? "Not enough room on the card" : p.Work ? $"{Say.Size(p.Bytes)} to copy" : "The card is up to date" : S.Log?.Text ?? S.Card?.Name ?? "No card for this DAP yet";
        return Bar(Wide(BarText(big, S.Card?.Connected == false ? $"Connect {Daps.Now.Name} to sync" : $"For {Daps.Now.Name}"), S.Card?.Connected == true ? Button("Eject", S.Eject) : null,
            Button("Sync", Go, "warm").If(Ready && S.Plan is { Fits: true, Work: true })));
    }

    static async Task Go()
    {
        if (S.Plan is not { } p || App.Format is not { } f) return;
        var t = (p.Theirs > 0 ? $"{Say.Plural(p.Theirs, "file")} that DAPtimizer didn't put there, or that changed since, will be replaced with your library's version. " : "") + (p.Remove > 0 ? $"{Say.Plural(p.Remove, "file")} copied there earlier will be removed. " : "");
        if (t != "" && await App.Ask("Change files already on the card?", t + "This can't be undone on the card. Your library isn't changed.", ["Sync", "Cancel"]) != "Sync") return;
        await S.Sync(f.Id);
    }
}
