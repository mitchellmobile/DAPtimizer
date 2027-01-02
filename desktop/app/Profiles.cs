using System.Text.Json.Serialization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Threading;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// One of the person's players, with everything the app needs to know to get music ready for it.
public record Dap
{
    public string Id { get; init; } = Guid.NewGuid().ToString();
    public string Name { get; init; } = "";
    public string Model { get; init; } = "shanling-q2";
    public string Firmware { get; init; } = "";
    public string Names { get; init; } = "main";  // main, guests or leave
    public bool Covers { get; init; } = true;
    public int CoverChoice { get; init; }  // 0 fits the player
    public bool Simple { get; init; }
    public string[] Cards { get; init; } = [];

    [JsonIgnore] public Player Player => Player.All.FirstOrDefault(p => p.Id == Model) ?? Player.All[0];
    [JsonIgnore] public int CoverSize => CoverChoice > 0 ? CoverChoice : Player.Cover;
    [JsonIgnore] public bool Tidy => Simple || Player.Tidy == true;
    [JsonIgnore] public PlaylistFormat? Format => Player.Playlists.FirstOrDefault(f => f.Id == Firmware) ?? Player.Playlists.FirstOrDefault();
    /// What a song has to look like on this player. Sync fits each copy to it.
    [JsonIgnore] public Dictionary<string, object> Fit => new() { ["covers"] = Covers, ["size"] = CoverSize, ["feat"] = Names switch { "guests" => "on", "leave" => "leave", _ => "off" }, ["tidy"] = Tidy };
    public override string ToString() => Name;
}

/// The saved DAPs. One of them is loaded, and all of them together decide what the library needs.
public static class Daps
{
    /// Whether the cards from before there were profiles still have to be given to one.
    static bool fresh;
    static readonly HashSet<string> answered = [];  // said just now, so it beats what's on the card

    public static Dap[] List
    {
        get
        {
            var o = Settings.Now;
            if (o.Daps.Length > 0) return o.Daps;
            // the player and settings from before there were profiles
            var p = new Dap { Model = o.Player, Names = o.Names, Covers = o.Covers, CoverChoice = o.CoverChoice, Simple = o.Simple };
            p = p with { Name = p.Player.Name, Firmware = p.Player.Playlists.FirstOrDefault(f => o.Firmware.Contains(f.Id))?.Id ?? "" };
            o.Daps = [p]; o.Loaded = p.Id; fresh = true;
            o.Save();
            return o.Daps;
        }
    }

    /// The loaded DAP. Setting it keeps a change to one there is.
    public static Dap Now
    {
        get => List.FirstOrDefault(d => d.Id == Settings.Now.Loaded) ?? List[0];
        set
        {
            foreach (var c in List.FirstOrDefault(d => d.Id == value.Id)?.Cards.Except(value.Cards) ?? []) { Settings.Now.Loose[c] = value.Id; Say_(c, false); }
            Change([.. List.Select(d => d.Id == value.Id ? value : d)]);
        }
    }

    /// Saves the list, then updates whatever depends on it.
    static void Change(Dap[] list, string? load = null)
    {
        var needs = Options(List); var sizes = Sizes;
        Settings.Now.Daps = list; Settings.Now.Loaded = load ?? Settings.Now.Loaded;
        Settings.Now.Save();
        if (!needs.SequenceEqual(Options(list))) App.Store.SettingsChanged();
        if (!sizes.SequenceEqual(Sizes)) _ = App.Store.MakeCovers();
        App.Changed();
    }

    public static void Load(string id) { if (id == Now.Id || List.All(d => d.Id != id)) return; Change(List, id); App.Cards.Follow(); }

    /// Saves a new DAP and loads it, or keeps the changes to one there is.
    public static void Keep(Dap d) { if (List.Any(x => x.Id == d.Id)) Now = d; else Change([.. List, d], d.Id); }

    public static void Remove(string id)
    {
        if (List.Length < 2) return;
        Dap[] left = [.. List.Where(d => d.Id != id)];
        Change(left, Now.Id == id ? left[0].Id : null);
    }

    // ---------- cards ----------
    public static Dap? Owner(string? card) => card == null ? null : List.FirstOrDefault(d => d.Cards.Contains(card));

    static void Say_(string card, bool yes)
    {
        Settings.Now.Said = [.. Settings.Now.Said.Where(x => x != card), .. yes ? new[] { card } : []];
        if (yes) answered.Add(card); else answered.Remove(card);
    }

    /// A card belongs to one DAP. `sure` is when the person said so, here or in the file on the card.
    public static void Give(Card card, string id, bool sure = true)
    {
        Settings.Now.Ignored = [.. Settings.Now.Ignored.Where(x => x != card.Id)]; Settings.Now.Loose.Remove(card.Id);
        if (sure) Say_(card.Id, true);
        Change([.. List.Select(d =>
        {
            string[] rest = [.. d.Cards.Where(c => c != card.Id)];
            if (d.Id != id) return rest.Length == d.Cards.Length ? d : d with { Cards = rest };
            var known = rest.Length == 0 && d.Firmware == "" && d.Player.Playlists.Any(f => f.Id == card.Settings?.Firmware) ? card.Settings!.Firmware! : d.Firmware;
            return d with { Cards = [.. rest, card.Id], Firmware = known };
        })]);
    }

    public static bool Ignored(string card) => Settings.Now.Ignored.Contains(card);
    public static void Ignore(Card card)
    {
        Settings.Now.Ignored = [.. Settings.Now.Ignored.Append(card.Id).Distinct()]; Say_(card.Id, false);
        if (card.Tag is { } t) Settings.Now.Loose[card.Id] = t.Id;
        Change([.. List.Select(d => d.Cards.Contains(card.Id) ? d with { Cards = [.. d.Cards.Where(c => c != card.Id)] } : d)]);
    }

    /// The saved DAP a card's file means. On another computer the same DAP has another ID, so its name and model count too.
    static Dap? Named(CardTag t) => List.FirstOrDefault(d => d.Id == t.Id) ?? List.FirstOrDefault(d => d.Model == t.Model && string.Equals(d.Name, t.Name, StringComparison.CurrentCultureIgnoreCase));
    static bool Stale(Card c, CardTag t) => Settings.Now.Loose.TryGetValue(c.Id, out var id) && (id == t.Id || id == Named(t)?.Id);
    /// What the card's file says, unless it's left over from before the card was unlinked.
    static CardTag? Says(Card c) => c.Tag is { } t && !Stale(c, t) ? t : null;

    /// Whether the person has to say whose card this is: nobody has yet, or the card and the app disagree.
    public static bool Unsure(Card c)
    {
        if (!c.Connected || Ignored(c.Id)) return false;
        if (Owner(c.Id) is not { } o) return true;
        var said = Settings.Now.Said.Contains(c.Id);
        if (answered.Contains(c.Id) || c.Locked && said) return false;
        if (Says(c) is { } t)
        {
            if (Named(t) is { } d) return d.Id != o.Id;
            if (!t.Copied) return true;
        }
        return !said;
    }

    /// Links the cards whose file names a DAP that's saved here.
    static void Welcome(Card[] cards)
    {
        foreach (var c in cards.Where(c => c.Connected && !Ignored(c.Id)))
        {
            if (Says(c) is not { } t || Named(t) is not { } d) continue;
            if (Owner(c.Id) is { } o) { if (o.Id == d.Id && !Settings.Now.Said.Contains(c.Id)) { Say_(c.Id, true); answered.Remove(c.Id); Settings.Now.Save(); } }
            else if (!t.Copied) { Give(c, d.Id); answered.Remove(c.Id); }
        }
    }

    /// Whether the file on a card has to be written, changed or taken off.
    public static bool Outdated(Card c)
    {
        if (c.Tag is { } left && Stale(c, left)) return Owner(c.Id) == null;
        if (!Settings.Now.Said.Contains(c.Id) || Unsure(c) || Owner(c.Id) is not { } d) return false;
        return c.Tag is not { } t || t.Copied || t.Name != d.Name || t.Model != d.Model || t.Firmware != d.Format?.Id;
    }

    /// The file on the card is right now. A card without an ID of its own also got one.
    public static void Noted(string old, string id)
    {
        var o = Settings.Now;
        answered.Remove(old); o.Loose.Remove(old);
        if (id != old)
        {
            o.Daps = [.. List.Select(d => d.Cards.Contains(old) ? d with { Cards = [.. d.Cards.Select(c => c == old ? id : c)] } : d)];
            o.Said = [.. o.Said.Select(c => c == old ? id : c)];
        }
        o.Save();
    }

    /// Cards that were taken out may have been changed elsewhere, so what was said before no longer beats them.
    public static void Forget(string[] here) => answered.IntersectWith(here);

    /// The DAP this card is most likely for, and why.
    public static (Dap? Dap, string? Why) Guess(Card c)
    {
        var o = Owner(c.Id); var has = o == null ? "" : $", but the app has it down as {o.Name}";
        if (Says(c) is { } t)
        {
            var d = Named(t);
            if (t.Copied) return (d ?? o, $"The file on this card came from another card, so check that it's right. It says {t.Name}.");
            return (d, $"A file on this card says it's for {t.Name}" + (d == null ? ", which isn't saved in this app." : has + "."));
        }
        if (Player.All.FirstOrDefault(p => p.Id == c.Looks) is { } p)
            return o?.Model == p.Id ? (o, null) : (List.FirstOrDefault(d => d.Model == p.Id), $"It has a folder that a {p.Name} makes{has}.");
        return (o ?? List.FirstOrDefault(d => d.Player.Playlists.Any(f => f.Id == c.Settings?.Firmware)), null);
    }

    /// A new DAP for a card, filled in with what the card says about it.
    public static Dap Fresh(Card c)
    {
        var d = new Dap { Model = c.Looks ?? Now.Model }; var name = d.Player.Name;
        if (Says(c) is { } t && Named(t) == null)
        {
            d = d with { Id = t.Id }; name = t.Name;
            if (t.Model != "") d = d with { Model = t.Model, Firmware = t.Firmware };
        }
        return d with { Name = Free(name) };
    }

    /// Gives the first DAP the card it was used with before there were profiles, so its music shows. The app still asks when that card is connected.
    public static void Settle(Card[] cards)
    {
        Welcome(cards);
        var d = List[0]; var first = fresh; fresh = false;
        if (List.Length != 1 || d.Cards.Length > 0) return;
        Card[] free = [.. cards.Where(c => !Ignored(c.Id))], known = [.. free.Where(c => d.Player.Playlists.Any(f => f.Id == c.Settings?.Firmware))];
        if (first && known.Length > 0) Give(known.OrderBy(c => c.Connected).ThenBy(c => c.Seen).Last(), d.Id, false);
    }

    // ---------- what the library needs ----------
    public static int Size(Dap[] l) => l.Any(d => d.Covers) ? l.Where(d => d.Covers).Max(d => d.CoverSize) : l.Max(d => d.CoverSize);

    /// Songs in the library suit every DAP: covers as large as the largest any of them needs, and names that each can be made from.
    public static string[] Options(Dap[] l)
    {
        string[] all = [.. l.Select(d => d.Names).Distinct()]; var names = all.Contains("guests") ? "guests" : all.Length == 1 ? all[0] : "leave";
        List<string> o = ["--size", Size(l).ToString(System.Globalization.CultureInfo.InvariantCulture), "--feat", names == "main" ? "off" : "on"];
        if (names == "leave") o.Add("--no-artist");
        if (l.All(d => !d.Covers)) o.Add("--no-covers");
        if (l.All(d => d.Tidy)) o.Add("--tidy");
        return [.. o];
    }
    /// The sizes covers are made in ahead of time.
    public static int[] Sizes => [.. List.Where(d => d.Covers).Select(d => d.CoverSize).Distinct().Order()];

    /// A name nothing else has yet.
    public static string Free(string name) { var n = name; for (var i = 2; Taken(n); i++) n = $"{name} {i}"; return n; }
    public static bool Taken(string name, string? but = null) => List.Any(d => d.Id != but && string.Equals(d.Name, name, StringComparison.CurrentCultureIgnoreCase));
    public static Dap Another(string? model = null) { var d = new Dap { Model = model ?? Now.Model }; return d with { Name = Free(d.Player.Name) }; }
}

public static class Profiles
{
    record Pick(string Id, string Name) { public override string ToString() => Name; }
    static Control Line(string name, Control c) => new Grid { ColumnDefinitions = new("120,*") }.With(Text(name).Middle(), c.In(1));
    static T Loose_<T>(this T c) where T : Control { (c.Parent as Panel)?.Children.Remove(c); return c; }
    static T Middle<T>(this T c) where T : Layoutable { c.VerticalAlignment = VerticalAlignment.Center; return c; }

    /// Adds a DAP or changes one. `card` is the connected card it's added for.
    public static async Task Edit(Dap d, Card? card, Func<Func<Action, Control>, double, Task> show)
    {
        var fresh = Daps.List.All(x => x.Id != d.Id); var save = false; var remove = false; var flash = false;
        await show(close =>
        {
            var name = new TextBox { Text = d.Name, PlaceholderText = "Such as Gym Q2" }.Named("Name");
            var rest = new StackPanel { Spacing = 12 }; var taken = Text("You already have a DAP with this name.", 12, Coral, wrap: true);
            var go = Button("Save", () => { d = d with { Name = Clean() }; save = true; close(); }, "warm"); go.IsDefault = true;
            var cancel = Button("Cancel", close); cancel.IsCancel = true;
            var custom = d.Covers && CoverSize.IsCustom(d.CoverChoice); string? size = null; var wrong = Text(CoverSize.Wrong, 12, Coral, wrap: true);
            var given = d.Name;  // the name the app filled in
            string Clean() => string.Join(' ', (name.Text ?? "").Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
            void Check() { taken.IsVisible = Daps.Taken(Clean(), d.Id); go.IsEnabled = Clean() != "" && !(custom && CoverSize.Read(size ?? $"{d.CoverSize}") == null) && !taken.IsVisible && !App.Cards.Copying && App.Store.Phase != Phase.Working; }
            void Set(Dap now) { d = now; Dispatcher.UIThread.Post(Fresh); }  // the box that was clicked is still busy
            void Model(Player p)
            {
                Set(d with { Model = p.Id, Firmware = "" });
                if (fresh && name.Text == given) name.Text = given = Daps.Free(p.Name);  // a new DAP is named after its model until a name is typed
            }
            void Fresh()
            {
                Pick[] names = [new("main", "Main artist only"), new("guests", "Show featured artists"), new("leave", "Leave as they are")];
                Pick[] covers = [new("0", $"Fit the player ({d.Player.Cover} px)"), .. CoverSize.Common.Select(n => new Pick($"{n}", $"{n} px")), new("-2", "Custom size"), new("-1", "Same as in my library")];
                rest.Children.Clear();
                rest.Children.Add(Line("Company", Choose("Company", Player.All.Select(p => p.Maker).Distinct(), m => m == d.Player.Maker, m => Model(Player.All.First(p => p.Maker == m))).Wide_()));
                rest.Children.Add(Line("Model", Choose("Model", Player.All.Where(p => p.Maker == d.Player.Maker).Select(p => new Pick(p.Id, p.Short)), p => p.Id == d.Player.Id, p => Model(Player.All.First(x => x.Id == p.Id))).Wide_()));
                if (d.Player.Untested is { } untested) rest.Children.Add(Line("", Note(untested)));
                rest.Children.Add(Line("Firmware", Choose("Firmware", d.Player.Playlists, f => f.Id == d.Format?.Id, f => Set(d with { Firmware = f.Id })).Wide_()));
                if (d.Player.Firmware != null) rest.Children.Add(Line("", Wide(Note("Choose what's on the player now, or install another one."), Button("Install Firmware\u2026", () => { d = d with { Name = Clean() }; flash = true; close(); }, "small"))));
                rest.Children.Add(Line("Covers", Choose("Covers", covers, p => p.Id == (!d.Covers ? "-1" : custom ? "-2" : $"{d.CoverChoice}"), p =>
                {
                    custom = p.Id == "-2"; size = null;
                    Set(d with { Covers = p.Id != "-1", CoverChoice = custom ? d.CoverSize : Math.Max(0, int.Parse(p.Id)) });
                }).Wide_()));
                if (custom)
                {
                    var box = new TextBox { Text = size ?? $"{d.CoverSize}", Width = 90, MaxLength = 5 }.Named("Cover size in pixels");
                    wrong.IsVisible = CoverSize.Read(box.Text) == null;
                    box.TextChanged += (_, _) => { size = box.Text; if (CoverSize.Read(size) is { } n) d = d with { CoverChoice = n }; wrong.IsVisible = CoverSize.Read(size) == null; Check(); };
                    rest.Children.Add(Line("", Col(4, Row(8, box, Text($"px, from {CoverSize.Least} to {CoverSize.Most}", 12, Soft)), wrong.Loose_())));
                }
                rest.Children.Add(Line("Artist names", Choose("Artist names", names, p => p.Id == d.Names, p => Set(d with { Names = p.Id })).Wide_()));
                foreach (var id in d.Cards)
                    rest.Children.Add(Line("Card", Wide(Text(App.Cards.Cards.FirstOrDefault(c => c.Id == id)?.Name ?? "A card that isn't connected"), Button("Unlink", () => Set(d with { Cards = [.. d.Cards.Where(c => c != id)] }), "small"))));
                rest.Children.Add(Note(d.Player.Note));
                Dap[] after = fresh ? [.. Daps.List, d] : [.. Daps.List.Select(x => x.Id == d.Id ? d : x)]; var now = Daps.Size(Daps.List);
                if (d.Covers && d.CoverSize > now)
                    rest.Children.Add(new Border { Background = Tint, CornerRadius = R(10), Padding = new(12), Child = Text($"Your library's covers are {now} px now, and this DAP needs larger ones. After you save it, optimize your library once. Your other DAPs keep getting their own size.", 12, wrap: true) });
                else if (!Daps.Options(after).SequenceEqual(Daps.Options(Daps.List))) rest.Children.Add(Note("This changes what your library needs. The app shows which albums to optimize after you save."));
                Check();
            }
            name.TextChanged += (_, _) => Check();
            Fresh();
            return Col(16, Col(3, Text(fresh ? "Add a DAP" : "Edit your DAP", 17), Note("Songs are fitted to each DAP as they're copied to it. Your library stays the same when you load another one.")),
                Line("Name", name), new ScrollViewer { Content = rest, MaxHeight = 400 }, taken,
                Wide(fresh || Daps.List.Length < 2 ? new Panel() : Button("Remove\u2026", () => { remove = true; close(); }).LeftSide(), cancel, go));
        }, 520);
        if (flash)
        {
            var got = await App.OpenFirmware(d);
            await Edit(got == null ? d : d with { Firmware = got }, card, show);  // back to the settings, with the new firmware chosen
            return;
        }
        if (remove)
        {
            if (await App.Ask($"Remove {d.Name}?", "This removes its name and settings from the app. The music on it and in your library stays.", ["Remove", "Cancel"]) == "Remove") { Daps.Remove(d.Id); App.Cards.Follow(); }
            return;
        }
        if (!save) return;
        Daps.Keep(d);
        if (card != null) App.Cards.Claim(card, d.Id); else { App.Cards.Follow(); _ = App.Cards.Note(); }
    }

    /// Asks whose card this is, when nobody knows it yet.
    public static async Task Whose(Card card, Func<Func<Action, Control>, double, Task> show)
    {
        var add = false; var (likely, why) = Daps.Guess(card);
        await show(close =>
        {
            var later = Button("Not Now", close); later.IsCancel = true;
            var list = Col(8, [.. Daps.List.OrderBy(d => d.Id != likely?.Id).Select(d => Button(new Grid { ColumnDefinitions = new("32,*,Auto") }.With(Icon("headphones", 18, Amber).LeftSide(), Col(1, Text(d.Name, 14), Text(d.Player.Name, 12, Soft)).In(1), d.Id == likely?.Id ? Text("Most likely", 12, Amber).Middle().At(new(16, 0, 0, 0)).In(2) : new Panel().In(2)),
                () => { App.Cards.Claim(card, d.Id); close(); }).Named(d.Name).Stretch_())]);
            return Col(16, Col(3, Text($"Which DAP is {card.Name} for?", 17, wrap: true), Note("The app remembers it, and loads that DAP whenever you connect this card. It also puts a small file on the card, DAPtimizer.txt, that says whose it is. No music is copied yet.")),
                why == null ? null : new Border { Background = Tint, CornerRadius = R(10), Padding = new(12), Child = Text(why, 12.5, wrap: true) },
                new ScrollViewer { Content = list, MaxHeight = 320 },
                Wide(Button("It's Not a DAP", () => { Daps.Ignore(card); App.Cards.Follow(); _ = App.Cards.Note(); close(); }).Tip("Don't ask about this card or drive again").LeftSide(), later, Button(why != null && likely == null ? $"Add {Daps.Fresh(card).Name}\u2026" : "Add a New DAP\u2026", () => { add = true; close(); })));
        }, 490);
        if (add) await Edit(Daps.Fresh(card), card, show);
    }
    static Button Stretch_(this Button b) { b.HorizontalAlignment = HorizontalAlignment.Stretch; b.HorizontalContentAlignment = HorizontalAlignment.Left; b.Padding = new(12, 10); return b; }
}
