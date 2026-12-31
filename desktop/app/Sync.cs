using System.Text.Json;

namespace DAPtimizer;

/// The players, what goes on each of them, and copying.
public class SyncStore
{
    public Card[] Cards = [];
    public bool Everything = true, Playlists = true, Remove, Verify = true, KeepLog = true, Auto, Bring, Update = true;
    public HashSet<string> Picks = [];
    public string Layout = "";  // "" lets the app decide
    public string Firmware = "";
    public Found? Found;
    public HashSet<string> Wanted = [];
    SyncLog? log;
    public SyncLog? Log { get => log; set { log = value; Dropped = []; } }
    public HashSet<string> Dropped = [];  // albums unticked just now, until the log says how they stand
    public SavedList[] Only = [];  // syncing these playlists and their songs instead of everything chosen
    public string? Busy;
    public bool Copying, Stopping;
    /// Busy with more than a quick look at which drives are connected.
    public bool Erasing;
    public bool Working => Busy is not (null or "Looking for players");
    public double? Progress;
    SyncPlan? plan;
    string? cardId;
    readonly HashSet<string> announced = [];
    int saving;
    Action? stop;

    readonly HashSet<string> asked = [], here = [];
    bool watching;
    Dap? followed;
    /// The DAP the card belongs to.
    public Dap Dap => Daps.Owner(cardId) ?? Daps.Now;
    /// The cards the loaded DAP can use: its own, and connected ones that are nobody's.
    public Card[] Usable => [.. Cards.Where(c => Daps.Owner(c.Id) is { } d ? d.Id == Daps.Now.Id : c.Connected)];

    /// Shows the card and firmware of the loaded DAP, after it was loaded or changed.
    public void Follow()
    {
        var d = Daps.Now;
        if (d == followed) return;
        followed = d;
        if (!d.Cards.Contains(cardId ?? "")) CardId = Best(d);  // starts over with the choices for that card
        Firmware = d.Format?.Id ?? "";
        Plan = null;
        Refresh(true);
        App.Changed();
    }
    string? Best(Dap d) => Cards.Where(c => d.Cards.Contains(c.Id)).OrderBy(c => c.Connected).ThenBy(c => c.Seen).LastOrDefault()?.Id;

    /// Loads the DAP a card belongs to, with that card.
    public void Open(Card c)
    {
        if (Daps.Owner(c.Id) is { } d) Daps.Load(d.Id);
        CardId = c.Id;
        Follow();
    }

    /// The person said whose card this is.
    public void Claim(Card c, string id) { Daps.Give(c, id); Open(c); _ = Note(); }

    bool noting;
    /// Brings the small file on the connected cards up to date, so each says whose it is. Only for cards the person has said that about.
    public async Task Note()
    {
        if (noting) return;  // the one that's going sees later changes too
        noting = true;
        try
        {
            HashSet<string> tried = [];
            while (App.Store.Folder is { } library && Cards.FirstOrDefault(c => c.Connected && !c.Locked && !tried.Contains(c.Id) && Daps.Outdated(c)) is { } c)
            {
                while (Busy != null) await Task.Delay(100);
                if (!Cards.Contains(c) || !Daps.Outdated(c)) continue;
                tried.Add(c.Id);
                object ask = Daps.Owner(c.Id) is { } d ? new { card = c.Path, id = c.Id, dap = d.Id, name = d.Name, model = d.Model, firmware = d.Format?.Id ?? "" } : new { card = c.Path, id = c.Id, remove = true };
                Busy = "Noting whose card it is"; App.Changed();
                JsonElement? got = null;
                try { got = await Ask("tag", library, ask); }
                catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }  // if it can't be written, the app still has its own notes
                finally { Busy = null; App.Changed(); }
                if (got is not { } e || e.Str("type") != "tagged") continue;
                var id = e.Str("id"); var mine = cardId == c.Id;
                Daps.Noted(c.Id, id); tried.Add(id);
                Cards = [.. Cards.Select(x => x.Id == c.Id ? x with { Id = id, Tag = e.GetProperty("tag").As<CardTag>() } : x)];
                if (mine) cardId = id;  // a card without an ID of its own just got one
                App.Changed();
            }
        }
        finally { noting = false; }
    }

    public Card? Card => Cards.FirstOrDefault(c => c.Id == cardId);
    public HashSet<string> Ticked = [];  // the files of playlists ticked in DAP playlists, to sync together. Replaced when it changes, so the page notices
    public SyncPlan? Plan { get => plan; set { plan = value; if (value == null) Only = []; } }
    public string? CardId { get => cardId; set { if (cardId == value) return; cardId = value; Recall(); } }

    Dictionary<string, object?> Choices => new()
    {
        ["firmware"] = Firmware, ["layout"] = Layout, ["picks"] = Everything ? null : Picks.ToArray(), ["playlists"] = Playlists, ["remove"] = Remove, ["verify"] = Verify,
        ["update"] = Update, ["log"] = KeepLog, ["auto"] = Auto, ["bring"] = Bring, ["fit"] = Dap.Fit,
    };

    /// Puts back what was chosen for this card last time.
    void Recall()
    {
        var s = Card?.Settings;
        Everything = s?.Picks == null; Picks = [.. s?.Picks ?? []]; Layout = s?.Layout ?? "";
        Playlists = s?.Playlists ?? true; Remove = s?.Remove ?? false; Verify = s?.Verify ?? true; Update = s?.Update ?? true;
        KeepLog = s?.Log ?? true; Auto = s?.Auto ?? false; Bring = s?.Bring ?? false;
        Firmware = Dap.Format?.Id ?? "";
        Plan = null; Log = null; Found = null;
        Refresh();
        App.Changed();
    }

    /// Changes a choice. `replan` is for choices that change what would be copied, `keep` remembers them for a player that's new too.
    public void Set(Action change, bool replan = true, bool keep = false)
    {
        change();
        if (replan) Plan = null;
        if (!Bring) Found = null;
        Refresh(true, keep);
        App.Changed();
    }

    public async void Shown() { if (App.Lists.Busy == null) await App.Lists.Load(); Refresh(); }

    public async void Refresh(bool keep = false, bool force = false)
    {
        var mine = ++saving;
        if (App.Store.Folder is not { } library || Card is not { } card || Copying || !(card.Seen > 0 || card.Settings != null || force)) return;
        var chosen = Choices;
        if (keep) await Task.Delay(400);
        if (mine != saving || Copying) return;
        if (keep) await Ask("choose", library, new { id = card.Id, settings = chosen });
        var l = await ReadLog(library, card.Id, chosen);
        if (mine == saving && cardId == card.Id) { Log = l; App.Changed(); }
    }

    static async Task<JsonElement?> Ask(string what, string library, object request)
    {
        JsonElement? got = null;
        var failure = await Engine.WithFile(Json.Write(request), "json", file => Engine.Run("sync.py", library, [what, "--list", file], null, e => { if (e.Str("type") != "progress") got = e; }));
        return failure == null ? got : null;
    }

    static async Task<SyncLog?> ReadLog(string library, string id, object? chosen)
    {
        if (await Ask("log", library, chosen == null ? new { id, fit = (Daps.Owner(id) ?? Daps.Now).Fit } : new { id, settings = chosen }) is not { } e || e.Num("seen") <= 0) return null;
        return new()
        {
            Seen = DateTimeOffset.FromUnixTimeSeconds(e.Long("seen")).LocalDateTime, Songs = e.Int("songs"), New = e.Int("new"), Changed = e.Int("changed"), Leaving = e.Int("leaving"),
            States = e.GetProperty("states").As<Dictionary<string, string>>() ?? [], Lists = e.Strs("lists"), Others = e.Lists("others"), Synced = e.GetProperty("synced").As<Dictionary<string, string>>() ?? [],
            Why = e.GetProperty("why").As<Dictionary<string, string>>() ?? [], Stuck = e.Strs("stuck"),
        };
    }

    public async Task Forget()
    {
        if (App.Store.Folder is not { } library || Card is not { } card) return;
        saving++;
        await Ask("choose", library, new { id = card.Id, forget = true });
        CardId = null;
        await FindCards();
    }

    /// Looks for cards, and says so once when a player it knows is connected with something waiting.
    public async Task Watch()
    {
        if (watching) return;  // the one that's waiting sees this card too
        watching = true;
        while (Busy != null) await Task.Delay(200);  // a look that already started may have missed this card
        watching = false;
        await FindCards();
        while (Busy != null) await Task.Delay(200);  // something else started meanwhile, and the card still has to be noticed
        if (App.Store.Folder is not { } library || Guide.Showing) return;
        Daps.Forget([.. Cards.Where(c => c.Connected).Select(c => c.Id)]);
        await Note();
        var now = Cards.Where(c => c.Connected).ToArray(); string[] ids = [.. now.Select(c => c.Id)];
        announced.IntersectWith(ids); asked.IntersectWith(ids);
        Card[] fresh = [.. now.Where(c => !here.Contains(c.Id) && Daps.Owner(c.Id) != null && !Daps.Unsure(c))];
        here.Clear(); here.UnionWith(ids);
        if (Plan == null && fresh.Length > 0 && !fresh.Any(c => Daps.Now.Cards.Contains(c.Id))) Open(fresh[0]);
        foreach (var c in now.Where(Daps.Unsure))
            if (asked.Add(c.Id)) await App.AskWhose(c);
        foreach (var c in now.Where(c => Daps.Owner(c.Id) != null && !Daps.Unsure(c) && (c.Seen > 0 || c.Settings?.Auto == true || c.Unfinished != null) && !announced.Contains(c.Id)))
        {
            announced.Add(c.Id);
            if (c.Settings?.Auto == true && Daps.Owner(c.Id)?.Format is { } format && !c.Locked && !Copying && App.Store.Phase != Phase.Working)
            {
                Open(c);
                App.Store.Filter = Filter.Sync;
                await Sync(format.Id, true);
                continue;
            }
            if (Plan != null && c.Id == cardId) continue;  // the person is looking at what would be copied right now
            if (c.Unfinished is { } u)
            {
                if (await App.Ask($"{c.Name} is connected", u.Text + ". Pick up where it left off? It only does what you already agreed to. If anything else has changed, you'll see it first.", ["Resume", "Later"]) == "Resume")
                {
                    Open(c);
                    App.Store.Filter = Filter.Sync;
                    await Resume();
                }
                continue;
            }
            if (await ReadLog(library, c.Id, null) is { Waiting: true } l && !Copying
                && await App.Ask($"{c.Name} is connected", l.Text + ". You'll see what changes before anything is copied.", ["Review and Sync", "Later"]) == "Review and Sync")
            {
                Open(c);
                App.Store.Filter = Filter.Sync;
                if (App.Format is { } f) await Check(f.Id);
            }
        }
    }

    /// The drives there were at the last look, so a card that was out for just a moment is noticed when it's back.
    public string? DrivesThen;

    public async Task FindCards()
    {
        if (App.Store.Folder is not { } library || Busy != null) return;
        Busy = "Looking for players"; App.Changed();
        Card[] found = [];
        DrivesThen = await Task.Run(Computer.Drives);
        var failure = await Engine.Run("sync.py", library, ["cards"], s => stop = s, e => { if (e.Str("type") == "cards") found = e.GetProperty("cards").As<Card[]>() ?? []; });
        Busy = null; stop = null;
        App.Changed();
        if (failure != null) return;  // the album page already says why the library can't be used
        var was = Card;
        Cards = found;
        Daps.Settle(found);
        if (Daps.Owner(cardId) is { } d && d.Id != Daps.Now.Id) CardId = null;
        if (Card == null || !Card.Connected && was?.Connected != false) Plan = null;
        if (Card?.Connected != true && Best(Daps.Now) is var best && best != cardId) CardId = best;
        else Refresh();
        App.Changed();
    }

    async Task Run(string what, string start, object request, Action<JsonElement> handle)
    {
        Busy = start; Progress = null; Stopping = false; App.Changed();
        Computer.StayAwake(true);
        string? failure;
        try
        {
            failure = await Engine.WithFile(Json.Write(request), "json", file => Engine.Run("sync.py", App.Store.Folder!, [what, "--list", file], s => stop = s, e =>
            {
                if (e.Str("type") != "progress") { handle(e); return; }
                Busy = e.Str("text");
                Progress = e.Num("total") > 0 ? e.Num("n") / e.Num("total") : null;
                App.Changed();
            }));
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { failure = x.Message; }
        Computer.StayAwake(false);
        Busy = null; Progress = null; stop = null;
        App.Changed();
        if (failure != null && !(Stopping && failure == "Stopped.") && !App.Closing) await App.Tell(failure);
    }

    Dictionary<string, object?> Request(string firmware, bool itself)
    {
        var r = Choices;
        r["card"] = Card!.Path; r["firmware"] = firmware; r["by_itself"] = itself;
        r["agreed"] = itself ? 0 : Plan?.Remove ?? 0; r["agreed_replace"] = itself ? 0 : Plan?.Theirs ?? 0;
        r["only"] = itself ? Array.Empty<string>() : [.. Only.Select(l => l.File)];
        return r;
    }

    /// A look for players takes a moment and starts by itself, so a click during one waits for it.
    async Task Looked() { while (Busy == "Looking for players") await Task.Delay(50); }

    public async Task Check(string firmware, params SavedList[] only)
    {
        await Looked();
        if (Busy != null || Card == null || App.Store.Folder == null) return;
        Plan = null; Only = only;
        SyncPlan? got = null;
        await Run("plan", "Reading your songs", Request(firmware, false), e =>
        {
            if (e.Str("type") != "plan") return;
            got = new()
            {
                Layout = e.Str("layout"), New = e.Int("new"), Updated = e.Int("updated"), Same = e.Int("same"), Other = e.Int("other"), Extras = e.Int("extras"), Remove = e.Int("remove"),
                Total = e.Int("total"), Over = e.Int("over"), Theirs = e.Int("theirs"), Kept = e.Int("kept"), Replaced = e.Strs("replaced"), Removed = e.Strs("removed"),
                Playlists = [.. e.Items("playlists").Select(x => (x[0].ToString(), x[1].GetInt32()))],
                Albums = [.. e.Items("albums").Select(x => new PlanRow(x[0].ToString(), x[1].GetInt32(), x[2].GetInt32(), x[3].GetInt64()))],
                Skipped = e.Lists("skipped"), Cant = e.Lists("cant"), Doubt = e.Lists("doubt"), Bytes = e.Long("bytes"), Short = e.Long("short"), Fits = e.Yes("fits"), Approved = e.Yes("approved"),
            };
        });
        if (got == null) { Only = []; App.Changed(); return; }
        Found = null;
        if (only.Length == 0) Layout = got.Layout;
        plan = got;
        App.Changed();
        await FindCards();
    }

    /// `itself` is a sync nobody pressed a button for. It only adds songs and updates the app's own copies.
    public async Task Sync(string firmware, bool itself = false)
    {
        await Looked();
        if (Busy != null || Card == null || App.Store.Folder == null || Plan == null && !itself) return;
        Copying = true;
        var id = Card.Id; string[] sent = itself ? [] : [.. Only.Select(l => l.File)];
        SyncDone? d = null;
        await Run("sync", "Getting started", Request(firmware, itself), e =>
        {
            if (e.Str("type") == "synced") d = new(e.Int("new"), e.Int("updated"), e.Int("removed"), e.Int("playlists"), e.Strs("problems"), e.Yes("stopped"), e.Str("after"), e.Int("held"));
        });
        Copying = false;
        Plan = null;
        App.Changed();
        if (App.Closing) return;
        await FindCards();
        if (d?.Stopped == false) { Ticked = [.. Ticked.Except(sent)]; App.Changed(); }
        if (d?.Stopped != false) announced.Remove(id);  // so connecting it again is noticed
        if (d == null || itself && d.New + d.Updated + d.Playlists == 0 && d.Problems.Length == 0) return;  // nothing to say
        var t = $"{Say.Plural(d.New, "new song")}, {Say.Plural(d.Updated, "updated song")} and {Say.Plural(d.Playlists, "playlist")} copied.";
        if (d.Removed > 0) t += $" {Say.Plural(d.Removed, "song")} removed.";
        if (d.Held > 0) t += $" {Say.Plural(d.Held, "song")} already on the player {(d.Held == 1 ? "differs" : "differ")} from your library and {(d.Held == 1 ? "was" : "were")} left alone. Check the card to update {(d.Held == 1 ? "it" : "them")}.";
        if (d.Problems.Length > 0) t += "\n\n" + string.Join("\n", d.Problems.Take(6)) + (d.Problems.Length > 6 ? $"\nand {d.Problems.Length - 6} more" : "");
        t += d.Stopped ? d.Problems.Any(x => x.Contains("pick up where")) ? "" : "\n\nSync again to finish." : "\n\nEject the card before you unplug it. " + d.After;
        if (await App.Ask(d.Stopped ? "Stopped" : "Sync finished", t, Card?.Connected == true ? ["OK", "Eject Card"] : ["OK"]) == "Eject Card") await Eject();
    }

    /// Finishes a sync that was cut short. If that would now replace or remove anything new, the preview is shown instead.
    public async Task Resume()
    {
        await Looked();
        if (Busy != null || Card?.Unfinished is not { } u) return;
        if (u.Only.Length > 0 && !App.Lists.Loaded) await App.Lists.Load();
        var f = u.Firmware ?? Firmware;
        await Check(f, [.. App.Lists.Saved.Where(l => u.Only.Contains(l.File))]);
        if (Plan is { Approved: true, Fits: true }) await Sync(f);
    }

    /// Looks for music on the player that isn't in the library. Only reads the card.
    public async Task Look()
    {
        await Looked();
        if (Busy != null || Card == null || App.Store.Folder == null) return;
        Found? got = null;
        await Run("find", "Looking for new music", new { card = Card.Path, log = KeepLog }, e =>
        {
            if (e.Str("type") != "found") return;
            got = new([.. e.Items("albums").Select(a =>
            {
                var songs = a.Items("songs").ToArray();
                return new FoundAlbum(a.Str("by"), a.Str("album"), [.. songs.Select(s => s[0].ToString())], [.. songs.Select(s => s[1].ToString())], a.Long("bytes"));
            })], e.Int("have"), e.Int("unreadable"), e.Long("free"));
        });
        if (got != null) { Plan = null; Wanted = []; Found = got; App.Changed(); }
    }

    /// Copies the ticked albums from the player to the library.
    public async Task BringIn()
    {
        await Looked();
        if (Busy != null || Card == null || Found == null || App.Store.Folder == null) return;
        Copying = true;
        Brought? b = null;
        await Run("bring", "Getting started", new { card = Card.Path, songs = Found.Albums.Where(a => Wanted.Contains(a.Id)).SelectMany(a => a.Paths) }, e =>
        {
            if (e.Str("type") == "brought") b = new(e.Int("new"), e.Strs("problems"), e.Yes("stopped"));
        });
        Copying = false;
        App.Changed();
        if (App.Closing || b == null) return;
        Found = null;
        if (b.New > 0) { _ = App.Store.Scan(); await App.Lists.Load(); Refresh(); }
        var text = $"{Say.Plural(b.New, "song")} added to {App.Store.Name}." + (b.New > 0 ? " Optimize the new albums before you sync them." : "") + (b.Problems.Length == 0 ? "" : "\n\n" + string.Join("\n", b.Problems.Take(6)));
        if (await App.Ask(b.Stopped ? "Stopped" : "Music brought in", text, b.New > 0 ? ["OK", "Show What Needs Work"] : ["OK"]) == "Show What Needs Work") App.Store.Filter = Filter.Needs;
    }

    /// Looks at what formatting the card would erase, asks, and then formats it. The card keeps its DAP and settings.
    public async Task Format()
    {
        await Looked();
        if (Busy != null || Card is not { Connected: true } card || App.Store.Folder == null) return;
        JsonElement? got = null;
        await Run("contents", "Looking at the card", new { card = card.Path, id = card.Id }, e => { if (e.Str("type") == "contents") got = e.Clone(); });
        if (got is not { } w || App.Closing) return;
        int songs = w.Int("songs"), files = w.Int("files"), only = w.Int("only"), unread = w.Int("unread");
        var t = songs + files == 0 ? $"The app found no songs or other files. Formatting also erases anything hidden, such as app data. {Say.Size(w.Long("used"))} is in use."
            : $"Everything on it is erased: {string.Join(" and ", new[] { songs > 0 ? Say.Plural(songs, "song") : "", files > 0 ? Say.Plural(files, songs > 0 ? "other file" : "file") : "" }.Where(x => x != ""))}, {Say.Size(w.Long("used"))} in all.";
        if (only > 0) t += $"\n\n{Say.Plural(only, "song")} {(only == 1 ? "isn't" : "aren't")} in your library, so you'd lose {(only == 1 ? "it" : "them")}. To keep {(only == 1 ? "it" : "them")}, cancel, and then use Bring music in from this player.";
        if (unread > 0) t += $"\n\n{Say.Plural(unread, "song")} couldn't be read, so the app can't tell if you have {(unread == 1 ? "it" : "them")}.";
        var kind = w.Str("fs") == "exfat" ? "exFAT" : "FAT32";
        t += $"\n\nThe {Say.Size(w.Long("total"))} card " + (OperatingSystem.IsWindows() ? $"is {kind} now. Windows opens its own Format window next, where you choose {kind} and click Start." : $"stays {kind}.") + " Your library isn't changed. This can't be undone.";
        if (await App.Ask($"Erase {w.Str("name")}?", t, ["Cancel", "Erase Card"]) != "Erase Card") return;
        await Looked();
        if (Busy != null) return;
        saving++;
        Copying = Erasing = true;
        string? name = null;
        await Run("erase", "Formatting " + w.Str("name"), new { card = card.Path, id = card.Id, mark = w.Str("mark") }, e =>
        {
            if (e.Str("type") != "erased") return;
            name = e.Str("name");
            Daps.Noted(card.Id, e.Str("id"));  // it has a new ID now, and is still this DAP's
            announced.Add(e.Str("id")); here.Add(e.Str("id"));  // so an automatic sync waits for the next connection
        });
        Copying = Erasing = false; Plan = null; Found = null; Log = null;
        App.Changed();
        if (App.Closing) return;
        await FindCards();
        await Note();
        if (name != null) await App.Ask($"{name} is formatted", $"It's empty now, and still belongs to {Dap.Name}. To copy your music, click Check the Card.", ["OK"]);
    }

    public void Stop() { Stopping = true; stop?.Invoke(); App.Changed(); }

    public async Task Eject()
    {
        var id = cardId;
        await Looked();
        if (Card is not { Connected: true } card || card.Id != id || Busy != null) return;
        Busy = "Ejecting " + card.Name; App.Changed();
        var gone = await Computer.Eject(card.Path);
        Busy = null; Plan = null; App.Changed();
        if (!gone) await App.Tell("The card couldn't be ejected. Something may still be using it. Close windows and programs that have it open, then try again.");
        await FindCards();
    }

    /// Opens the Sync page with what copying these playlists would do. Nothing is copied before the person clicks Sync there.
    public async Task Send(params SavedList[] l)
    {
        await Looked();
        if (Busy != null || App.Store.Phase == Phase.Working) { App.Lists.Say("Wait until the app has finished what it's doing."); return; }
        if (Card?.Connected != true) CardId = Cards.FirstOrDefault(c => c.Connected && Daps.Now.Cards.Contains(c.Id))?.Id ?? cardId;
        if (Card?.Connected != true)
        {
            // Each firmware reads its own folder, so never guess when the DAP that's loaded isn't the one plugged in.
            var other = Cards.Where(c => c.Connected).Select(c => Daps.Owner(c.Id)).FirstOrDefault(d => d != null);
            App.Lists.Say(other == null ? $"Connect {Daps.Now.Name} first, then try again." : $"{other.Name} is connected, but {Daps.Now.Name} is loaded. Load {other.Name} at the top left, then try again.");
            return;
        }
        if (App.Format is not { Works: true } format) { App.Lists.Say("This firmware can't read playlists, so there's no folder to put them in."); return; }
        App.Store.Filter = Filter.Sync;
        await Check(format.Id, l);
    }
}
