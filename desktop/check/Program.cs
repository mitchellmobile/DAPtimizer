// Opens the real window without a screen, clicks through it on a made-up library and saves pictures.
using Avalonia; using Avalonia.Controls; using Avalonia.Headless; using Avalonia.Input; using Avalonia.Threading; using Avalonia.VisualTree; using Avalonia.LogicalTree;
using DAPtimizer; using Page = DAPtimizer.Page;

var dir = args[0]; var shots = Path.Combine(dir, "shots"); Directory.CreateDirectory(shots);
Settings.Path = Path.Combine(dir, "app.json"); Engine.Folder = Path.Combine(dir, "engine"); Engine.Python = Path.Combine(Engine.Folder, "python", "bin", "python3");
if (!(Environment.GetEnvironmentVariable("HOME") ?? "").StartsWith(dir)) { Console.WriteLine("Set HOME to a folder inside " + dir + " first, so this never looks at real music."); return 1; }
File.WriteAllText(Settings.Path, Json.Write(new Settings { Library = Path.Combine(dir, "Music"), GuideSeen = args.Length > 1 }));
if (args.Length > 1 && args[1] == "daps") File.WriteAllText(Settings.Path, Json.Write(new { Library = Path.Combine(dir, "Music"), GuideSeen = true, Player = "shanling-q2", Names = "guests", CoverChoice = 500, Firmware = new[] { "q2-fake", Player.All.First(p => p.Id == "shanling-q2").Playlists[^1].Id } }));
AppBuilder.Configure<TheApp>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false }).SetupWithoutStarting();
int bad = 0, n = 0; var clock = System.Diagnostics.Stopwatch.StartNew();
void Ok(bool ok, string what) { Console.WriteLine($"{(ok ? "ok  " : "BAD ")} {what}"); if (!ok) bad++; }
if (args.Length > 1 && args[1] == "mix")  // choosing songs, without the window
{
    Song Made(string artist, int i, double size) => new($"{artist}/{i:00}", $"{i}", artist, "", artist, [], 2000, 200, 1, i, $"{artist}|{i}", i / 40.0, 0, 0, (1 - i / 40.0) * size);
    Song[] band = [.. Enumerable.Range(0, 40).Select(i => Made("Band", i, .8))], both = [.. band, .. Enumerable.Range(0, 40).Select(i => Made("Small", i, .3))];
    string Picked(Song[] from, Recipe r) => string.Join(" ", Mix.Pick(Mix.Eligible(from, r), r, 0, 0, Random.Shared).Select(s => s.Path).Order(StringComparer.Ordinal));
    string Top(string artist, int count) => string.Join(" ", Enumerable.Range(0, count).Select(i => $"{artist}/{i:00}"));
    Ok(Enumerable.Range(0, 20).All(_ => Picked(band, new() { Depth = 0, Count = 10, Artists = ["Band"] }) == Top("Band", 10)), "all the way at Hits picks the ten biggest, every time");
    Ok(Picked(both, new() { Depth = 0, Count = 4 }) == Top("Band", 2) + " " + Top("Small", 2), "artists take turns at Hits");
    Song[] many = [.. band, .. Enumerable.Range(0, 8).SelectMany(a => Enumerable.Range(0, 40).Select(i => Made($"Small{a}", i, .1))), .. Enumerable.Range(20, 5).Select(i => Made("Minor", i, .1)), Made("Unknown", 1, 1) with { Depth = null, Hit = null }];
    var chosen = many.Select(s => s.Artist).ToHashSet();
    foreach (var depth in new[] { 0, .1, .25, .5, .9, 1 })
        Ok(Enumerable.Range(0, 20).All(_ => Mix.Pick(Mix.Eligible(many, new() { Depth = depth, Count = 11, Artists = chosen }), new() { Depth = depth, Count = 11, Artists = chosen }, 0, 0, Random.Shared).Select(s => s.Artist).ToHashSet().SetEquals(chosen)), $"every chosen artist gets a song with the slider at {depth}");
    Song[] shelf = [.. Enumerable.Range(0, 10).SelectMany(i => new[] { Made("Fusion", i, 1) with { Genres = ["Jazz"] }, Made("Rapper", i, 1) with { Genres = ["Hip-Hop"] }, Made("Obscure", i, 1) with { Genres = ["Electronic"], Depth = null, Hit = null } })];
    Ok(Mix.Eligible(shelf, new() { Genres = ["Hip-Hop"] }) is { Count: 10 } rap && rap.All(s => s.Artist == "Rapper"), "a genre alone picks only its songs");
    foreach (var depth in new[] { 0, .5, 1 })
    {
        Ok(Mix.Eligible(shelf, new() { Depth = depth, Genres = ["Hip-Hop"], Artists = ["Fusion"] }) is { Count: > 0 } own && own.All(s => s.Artist == "Fusion"), $"a genre doesn't rule out a chosen artist with the slider at {depth}");
        Ok(Mix.Eligible(shelf, new() { Depth = depth, Genres = ["Hip-Hop"], Artists = ["Obscure"] }).Count == 10, $"an artist Deezer doesn't have can be chosen with the slider at {depth}");
    }
    Ok(Enumerable.Range(0, 20).Select(_ => Picked(band, new() { Depth = .25, Count = 10, Artists = ["Band"] })).Distinct().Count() > 1, "nearer the middle there's still some chance");
    Genre rap2 = new("Hip-Hop & Rap", 3, [new("General", 2, ["Hip-Hop", "Rap"]), new("Boom Bap", 1, ["Boom Bap"])]), jazz = new("Jazz", 1, [new("General", 1, ["Jazz"])]), more = rap2 with { Kinds = [.. rap2.Kinds, new("Trap", 1, ["Trap"])] };
    string Label(params string[] c) => Genres.Label([rap2, jazz], [.. c]);
    HashSet<string> Kept(params string[] c) { HashSet<string> h = [.. c]; Genres.Keep(h, [rap2, jazz], [more]); return h; }
    Ok((Label(), Label([.. rap2.Tags]), Label("Boom Bap"), Label("Hip-Hop", "Rap"), Label("Boom Bap", "Jazz")) == ("All", "Hip-Hop & Rap", "Boom Bap", "Hip-Hop & Rap, general", "2 chosen"), "the button names the one genre, or counts them");
    Ok(Genres.Found([rap2, jazz], "boom").Single().Kinds.Single().Name == "Boom Bap" && Genres.Found([rap2, jazz], "rap").Single() == rap2, "finding a kind shows only that kind");
    Ok(Kept([.. rap2.Tags]).SetEquals(more.Tags) && Kept("Boom Bap", "Jazz").SetEquals(["Boom Bap"]), "a whole genre stays whole when songs are added");
    Console.WriteLine($"{bad} bad"); return bad > 0 ? 1 : 0;
}
var w = new MainWindow(); w.Show();
IEnumerable<Control> All() => w.GetVisualDescendants().OfType<Control>().Where(c => c.IsEffectivelyVisible);
async Task Wait(Func<bool> until, string what, int secs = 40) { var t = DateTime.Now; while (!until() && (DateTime.Now - t).TotalSeconds < secs) await Task.Delay(50); if (!until()) Ok(false, "waiting for " + what); await Task.Delay(350); }
async Task Shot(string name) { await Task.Delay(150); using var f = w.CaptureRenderedFrame(); f?.Save(Path.Combine(shots, $"{++n:00} {name}.png"), new Avalonia.Media.Imaging.PngBitmapEncoderOptions()); }
Button? Find(string name) => All().OfType<Button>().LastOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == name);
async Task Press(string name) { for (var i = 0; i < 100 && Find(name) is not { IsEffectivelyEnabled: true }; i++) await Task.Delay(40); await Click(Find(name), name); }
async Task Click(Control? c, string name, RawInputModifiers m = 0, MouseButton b = MouseButton.Left)
{
    if (c == null) { Ok(false, "no control " + name); return; }
    if (!c.IsEffectivelyEnabled) Ok(false, name + " is disabled");
    c.BringIntoView(); await Task.Delay(60);
    if (c.TranslatePoint(new(c.Bounds.Width / 2, c.Bounds.Height / 2), w) is not { } p)  // the page was made again meanwhile
    {
        if (Find(name) is not { } again || again.TranslatePoint(new(again.Bounds.Width / 2, again.Bounds.Height / 2), w) is not { } q) { Ok(false, name + " is gone"); return; }
        p = q;
    }
    w.MouseMove(p, m); w.MouseDown(p, b, m); w.MouseUp(p, b, m); await Task.Delay(250);
}
async Task GenresPart()  // needs songs tagged Hip-Hop, Rap, Boom Bap, Jazz and Jazz Fusion
{
    CheckBox? Box(string name) => All().OfType<CheckBox>().LastOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == name);
    int Fits() => Mix.Eligible(App.Lists.Songs, App.Lists.Recipe).Count;
    var chosen = App.Lists.Recipe.Genres; App.Lists.Recipe.SkipShort = false;
    App.Store.Filter = Filter.New; await Wait(() => Find("Genres: all") != null, "the playlist page"); var all = Fits();
    await Press("Genres: all"); await Task.Delay(400); var opened = Find("OK") != null; w.KeyPress(Key.Enter, 0, PhysicalKey.Enter, null); await Task.Delay(400); Ok(opened && Find("OK") == null, "Return closes the list");
    await Press("Genres: all"); await Wait(() => Box("Hip-Hop & Rap") != null, "the broad genres"); Ok(Box("Boom Bap") == null, "only broad genres are listed at first"); await Shot("broad genres");
    await Click(Box("Hip-Hop & Rap"), "Hip-Hop & Rap"); Ok(chosen.SetEquals(["Hip-Hop", "Rap", "Boom Bap"]), "a broad genre takes everything in it"); var broad = Fits();
    await Press("Show kinds of Hip-Hop & Rap"); Ok(Box("Boom Bap")?.IsChecked == true, "its kinds unfold, all ticked"); await Shot("kinds of a genre");
    await Click(Box("Hip-Hop & Rap, general"), "general"); Ok(chosen.SetEquals(["Boom Bap"]) && Fits() is > 0 and var narrow && narrow < broad && broad < all, $"unticking a kind narrows it down ({all}, {broad}, {Fits()})");
    Ok(Box("Hip-Hop & Rap") is { IsChecked: null }, "the broad genre shows it's partly chosen"); await Shot("narrowed down");
    await Click(Box("Hip-Hop & Rap"), "Hip-Hop & Rap"); Ok(chosen.Count == 3, "clicking it again takes all of it");
    await Press("Hide kinds of Hip-Hop & Rap"); Ok(Box("Boom Bap") == null, "and the kinds fold away");
    var find = All().OfType<TextBox>().Last(t => Avalonia.Automation.AutomationProperties.GetName(t) == "Find in genres"); find.Text = "fusion"; await Task.Delay(300);
    Ok(Box("Jazz Fusion") != null && Box("Hip-Hop & Rap") == null, "finding a kind shows it under its broad genre"); await Shot("finding a kind"); await Press("Clear"); await Click(Box("Jazz Fusion"), "Jazz Fusion"); await Press("OK"); await Task.Delay(400);
    Ok(Find("Genres: Jazz Fusion") != null, "the button names the genre"); await Press("Make Playlist"); Ok(App.Lists.Draft(Filter.New).Entries is { Count: > 0 } made && made.All(e => e.Song.Genres.Contains("Jazz Fusion")), "and the playlist holds only that"); await Shot("made by genre");
}
async Task Main_()
{
    w.Begin(); await Task.Delay(500);
    var short_ = args.Length > 1 && args[1] == "sync"; if (short_) { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await SyncPart(); return; }
    if (args.Length > 1 && args[1] == "fixes") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await FixesPart(); return; }
    if (args.Length > 1 && args[1] == "format") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await FormatPart(args[2]); return; }
    if (args.Length > 1 && args[1] == "daps") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await DapsPart(args[2], args[3]); return; }
    if (args.Length > 1 && args[1] == "details") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await DetailsPart(); return; }
    if (args.Length > 1 && args[1] == "firmware") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await FirmwarePart(args[2]); return; }
    if (args.Length > 1 && args[1] == "browse") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await BrowsePart(); return; }
    if (args.Length > 1 && args[1] == "genres") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await GenresPart(); return; }
    if (args.Length > 1 && args[1] == "bugs") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await BugsPart(); return; }
    if (args.Length > 1 && args[1] == "looks") { await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded && App.Cards.Busy == null, "the first scan"); await Looks(); return; }
    var steps = new[] { "welcome", "player", "folder", "gather", "optimize", "albums", "bar", "sidebar", "playlists", "sync", "switches", "settings", "ready" };
    await Wait(() => App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Lists.Loaded, "the first scan");
    for (var i = 0; i < steps.Length; i++) { Ok(Guide.Showing, $"guide step {steps[i]}"); if (i is 0 or 1 or 3 or 4 or 6 or 8 or 10 or 11) await Shot("guide " + steps[i]); await Press(i == 0 ? "Start" : i == 12 ? "Done" : "Next"); }
    Ok(!Guide.Showing && Settings.Now.GuideSeen, "the guide ends and won't come back");
    await Wait(() => App.Cards.Busy == null, "the card search");
    Ok(App.Store.Albums.Length == 12, $"12 albums ({App.Store.Albums.Length})");
    await Shot("albums");
    var tiles = All().OfType<Tile>().ToArray(); Ok(tiles.Length > 0, "covers are shown");
    Ok(App.Store.Selection.Count == 0 && All().OfType<Tile>().Select(t => t.TranslatePoint(new(), w)?.X).Distinct().Count() > 3, "the covers have the whole width until one is picked");
    await Click(tiles[0], "first album"); await Task.Delay(400); await Click(All().OfType<Tile>().First(), "first album again"); await Task.Delay(400); Ok(App.Store.Selection.Count == 0, "a second click closes the details");
    await Click(All().OfType<Tile>().First(), "first album"); await Task.Delay(400); await Press("Close the details"); await Task.Delay(300); Ok(App.Store.Selection.Count == 0, "so does the X");
    await Click(All().OfType<Tile>().First(), "first album"); await Task.Delay(400); w.KeyPress(Key.Escape, 0, PhysicalKey.Escape, null); await Task.Delay(300); Ok(App.Store.Selection.Count == 0, "and Esc");
    await Click(All().OfType<Tile>().First(), "first album"); await Wait(() => All().OfType<Button>().Any(x => (Avalonia.Automation.AutomationProperties.GetName(x) ?? "").EndsWith("hide tags")), "the tags"); await Shot("one album");
    await Click(All().OfType<Tile>().ElementAt(1), "second album", RawInputModifiers.Control); Ok(App.Store.Selection.Count == 2, "Ctrl picks several"); await Shot("two albums");
    var tile = All().OfType<Tile>().First();
    await Click(tile, "right-click", 0, MouseButton.Right); await Shot("menu"); w.KeyPress(Key.Escape, 0, PhysicalKey.Escape, null); await Task.Delay(200);
    await Press(Fixes.ReviewLabel(App.Store.Needs.Length)); await Shot("review"); Ok(All().OfType<TextBlock>().Any(t => t.Text == $"Changes for {Say.Plural(App.Store.Needs.Length, "album")}"), "the changes are listed first"); var before = App.Store.Needs.Length; await Press("Cancel"); Ok(App.Store.Phase == Phase.Idle && App.Store.Needs.Length == before, "Cancel changes nothing");
    await Press(Fixes.ReviewLabel(App.Store.Needs.Length)); await Press($"Apply to {Say.Plural(App.Store.Needs.Length, "Album")}"); await Task.Delay(700); await Shot("optimizing");
    await Wait(() => Find("Done") != null, "optimizing", 90); await Shot("report"); await Press("Done");
    Ok(App.Store.Needs.Length == 0, $"nothing left to do ({App.Store.Needs.Length})"); await Shot("after");
    await Press("Undo last run"); await Press("Undo"); await Wait(() => Find("Done") != null, "undo", 60); await Press("Done"); Ok(App.Store.Needs.Length > 0, "undo brings the work back");
    await Press(Fixes.ReviewLabel(App.Store.Needs.Length)); await Press($"Apply to {Say.Plural(App.Store.Needs.Length, "Album")}"); await Task.Delay(400); await Press("Stop"); await Wait(() => Find("Done") != null, "stopping", 60); Console.WriteLine("     needs after stop: " + App.Store.Needs.Length); await Press("Done");
    // playlists
    App.Store.Filter = Filter.New; await Wait(() => Find("Make Playlist") != null, "the playlist page"); await Press("Genres: all"); await Task.Delay(500); await Shot("genre picker"); await Press("OK"); await Task.Delay(400); Ok(Find("Find in genres") == null && Find("OK") == null, "OK closes the list of genres"); await Press("Genres: all"); await Task.Delay(400); var opened = Find("OK") != null; w.KeyPress(Key.Enter, 0, PhysicalKey.Enter, null); await Task.Delay(400); Ok(opened && Find("OK") == null, "so does Return"); await Press("Make Playlist"); Ok(App.Lists.Draft(Filter.New).Entries.Count > 0, "a playlist is made"); await Shot("new playlist");
    var slider = All().OfType<Slider>().First(); Ok(Find("Genres: all") != null, "genres can be chosen while no artist is");
    App.Lists.Recipe.Artists.Add(App.Lists.Songs[0].Artist); slider.Value = 1; await Task.Delay(300); Ok(Find("Genres: all") == null, "with an artist chosen, genres are out of the way"); await Shot("artist chosen");
    App.Lists.Recipe.Artists.Clear(); slider.Value = .5; await Task.Delay(300); Ok(Find("Genres: all") != null, "genres come back without one");
    var name = All().OfType<TextBox>().First(t => t.PlaceholderText == "Playlist name"); await Click(name, "name"); w.KeyTextInput("Road Mix"); await Task.Delay(300); Ok(App.Lists.Draft(Filter.New).Name == "Road Mix", "the name is kept");
    var made = App.Lists.Draft(Filter.New).Entries; var first = made.First(e => made.Count(x => x.Song.Title == e.Song.Title) == 1); await Press("Remove " + first.Song.Title); Ok(!App.Lists.Draft(Filter.New).Entries.Contains(first), "remove works");
    await Press("Save"); await Wait(() => Find("OK") != null, "saving"); await Shot("saved"); await Press("OK"); Ok(App.Lists.Saved.Any(s => s.Name == "Road Mix"), "it's in the sidebar");
    App.Lists.Add([App.Lists.Songs.First(s => App.Lists.Saved[0].Paths.All(p => p != s.Path)).Path], new(Page.Playlist, App.Lists.Saved[0].File)); var had = App.Lists.Saved[0].Paths.Length;
    await Wait(() => App.Lists.Saved[0].Paths.Length == had + 1, "adding to a saved playlist"); await Shot("notice");
    App.Store.Filter = new(Page.Playlist, App.Lists.Saved[0].File); await Task.Delay(400); await Shot("saved playlist");
    App.Store.Search = "glass"; App.Changed(); await Task.Delay(400); await Shot("search songs"); App.Store.Search = ""; App.Changed();
    App.Store.Filter = Filter.Import; await Task.Delay(300); App.Lists.Pasted = "Nobody - Nothing\n" + string.Join("\n", App.Lists.Songs.Take(4).Select(s => $"{s.Artist} - {s.Title}")); await App.Lists.Match(); await Task.Delay(300); await Shot("import"); Ok(App.Lists.Draft(Filter.Import).Entries.Count == 4 && App.Lists.Draft(Filter.Import).Missing.Length == 1, "import finds 4 and misses 1");
    // a program that doesn't answer
    File.WriteAllText(Path.Combine(Engine.Folder, "slow.py"), "import time\ntime.sleep(3)\nprint('{\"type\":\"ok\"}')"); Engine.Patience = TimeSpan.FromSeconds(1); var slow = Engine.Run("slow.py", "", [], null, _ => { });
    await Task.Delay(2000); bool Told() => All().OfType<TextBlock>().Any(t => t.Text == "Waiting for a drive"); Ok(Told(), "a slow drive is mentioned"); await Shot("slow drive"); await slow; await Task.Delay(300); Ok(!Told(), $"and not any more once it answers ({Engine.Slow}, {App.Cards.Busy}, {App.Lists.Busy}, {App.Store.Phase})"); Engine.Patience = TimeSpan.FromSeconds(6);
    // renaming a saved playlist, and switching libraries while a job runs
    var old = App.Lists.Saved.First(s => s.Name == "Road Mix"); App.Store.Filter = new(Page.Playlist, old.File); await Task.Delay(300); App.Lists.Rename(App.Store.Filter, "Long Drive"); await App.Lists.Save(App.Store.Filter, true); await Task.Delay(300);
    Ok(App.Lists.Saved.Length == 1 && App.Lists.Saved[0].Name == "Long Drive" && App.Store.Filter.Name == App.Lists.Saved[0].File && App.Lists.Draft(App.Store.Filter).Entries.Count == old.Paths.Length, "renaming a playlist moves it"); var lists = Directory.GetFiles(dir, "*.m3u", SearchOption.AllDirectories).Length; Ok(App.Lists.Notice?.Undo != null, "the undo message is still up"); App.Lists.Notice?.Undo?.Invoke(); await Task.Delay(1500); Ok(Directory.GetFiles(dir, "*.m3u", SearchOption.AllDirectories).Length == lists && lists == 1 && App.Lists.Saved[0].Paths.Length == old.Paths.Length, "an old undo can't bring back the old name");
    var home = App.Store.Folder!; var total = App.Lists.Songs.Length; var second = Path.Combine(dir, "Second"); Directory.CreateDirectory(second); File.Copy(Directory.GetFiles(home, "*.flac", SearchOption.AllDirectories)[0], Path.Combine(second, "One.flac"));
    var busy = App.Lists.Load(); await Task.Delay(60); App.Store.ChooseFolder(second); await busy; await Wait(() => App.Lists.Loaded && App.Lists.Busy == null && App.Store.HasLoaded && App.Store.Phase == Phase.Idle, "the second library"); Ok(App.Lists.Songs.Length == 1 && App.Lists.Saved.Length == 0, $"another library shows only its own songs ({App.Lists.Songs.Length})");
    App.Store.ChooseFolder(home); await Wait(() => App.Lists.Loaded && App.Lists.Busy == null && App.Store.HasLoaded && App.Store.Phase == Phase.Idle && App.Store.Albums.Length > 1, "going back"); Ok(App.Lists.Songs.Length == total && App.Lists.Saved.Length == 1, "and going back works");
    // artist change
    await Wait(() => App.Cards.Busy == null, "the card search after switching");
    App.ShowMove(Move.Of(App.Store.Albums.First(a => a.Artist == "Juno Park"))); await Task.Delay(400); await Shot("change artist"); w.KeyTextInput("Mara Venn"); await Task.Delay(300); _ = App.Cards.FindCards(); Ok(App.Cards.Busy != null, "a drive is being looked for during the click"); await Press("Change Artist"); await Wait(() => Find("Done") != null, "changing the artist", 60); await Press("Done"); Ok(App.Store.Albums.Count(a => a.Artist == "Mara Venn") == 3, "the album moved");
    await SyncPart();
}
async Task BugsPart()  // nothing is sent: the link is only looked at
{
    var opened = ""; Bugs.Open = u => opened = Uri.UnescapeDataString(u); string[] secrets = ["Secret Song", "Secret Folder", "Secret Name"];
    bool Clean() => opened.StartsWith(Bugs.Form + "&title=") && !secrets.Any(opened.Contains) && !opened.Contains(dir) && opened.Contains("DAPtimizer " + Bugs.Version) && opened.Contains(Daps.Now.Player.Name);
    // an error from the engine, one where it breaks before it can say so, and one of the app's own
    File.WriteAllText(Path.Combine(Engine.Folder, "fails.py"), "import sys; sys.path.insert(0, sys.path[0] or '.'); sys.path.insert(0, __file__.rsplit('/', 1)[0])\nimport daptimizer as q\ndef look():\n    raise OSError(2, 'No file', '/Secret Folder/Secret Song.flac')\ntry:\n    look()\nexcept Exception as x:\n    q.emit(type='error', text=f'Something unexpected happened: {x}', detail=q.fault(x))\n");
    File.WriteAllText(Path.Combine(Engine.Folder, "breaks.py"), "def look():\n    raise KeyError('Secret Song')\nlook()\n");
    async Task Fail(string script, string shot) { opened = ""; var why = await Engine.Run(script, "/Secret Folder", ["plan", "--list", "/Secret Folder/x"], null, _ => { }); _ = App.Tell(why!); await Wait(() => Find("Report a Problem") != null, "the message"); await Shot(shot); await Press("Report a Problem"); Console.WriteLine(opened + "\n"); }
    await Fail("fails.py", "error"); Ok(Clean() && opened.Contains("fails.py plan: FileNotFoundError ENOENT") && opened.Contains("fails.py:4 look"), "an error's report says what and where, and nothing private");
    await Fail("breaks.py", "broken"); Ok(Clean() && opened.Contains("breaks.py plan: KeyError") && opened.Contains("breaks.py:2 look"), "so does one of a program that broke");
    opened = ""; _ = App.Tell("Secret Song can't be moved."); await Press("Report a Problem"); Ok(Clean() && !opened.Contains("breaks.py"), "another message isn't mixed up with the last error");
    opened = ""; _ = App.Tell("Fine"); await Press("OK"); Ok(opened == "", "OK opens nothing");
    Bugs.Report(); Ok(opened.Contains("breaks.py plan"), "from Settings, it's about the last error"); await Press("Settings"); await Task.Delay(400); Ok(Find("Report a Problem") != null, "Settings has the button"); await Shot("settings"); await Press("Done");
    Ok(Bugs.Link(new('x', 500), string.Join("\n", Enumerable.Repeat(new string('\u00e9', 300), 50))).Length <= Bugs.Longest, "a link is never too long");
    // a crash, and the next time the app opens
    try { try { secrets[9].ToString(); } catch (Exception x) { throw new InvalidOperationException("Secret Name", x); } } catch (Exception x) { Bugs.Crashing(x); }
    opened = ""; var asked = Bugs.AskAboutCrash(); await Wait(() => Find("Report") != null, "the question about the crash"); await Shot("crash"); await Press("Report"); await asked; Console.WriteLine(opened);
    Ok(Clean() && opened.Contains("Crash: InvalidOperationException from IndexOutOfRangeException"), "a crash can be reported the next time, with nothing private");
    await Bugs.AskAboutCrash(); Ok(Find("Report") == null, "and is asked about once");
    Bugs.Crashing(new Exception("Secret Name")); opened = ""; asked = Bugs.AskAboutCrash(); await Wait(() => Find("Not Now") != null, "the question again"); w.KeyPress(Key.Escape, 0, PhysicalKey.Escape, null); await asked; Ok(opened == "", "Escape means no");
}
async Task FixesPart()
{
    bool Says(string t) => All().OfType<TextBlock>().Any(x => x.Text?.Contains(t) == true); Album? Of(string t) => App.Store.Albums.FirstOrDefault(a => a.Title == t); var S = App.Store;
    async Task Finished(string what) { await Wait(() => Find("Done") != null, what, 60); await Press("Done"); }
    // every setting changes what the engine is asked
    S.Filter = Filter.Options; await Task.Delay(500);
    foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("settings " + look); }
    async Task Quiet() { await Task.Delay(700); await Wait(() => S.Phase == Phase.Idle, "a new check"); }
    int Kind(string k) => S.Albums.Count(a => a.Changes.Any(c => c.Kind == k)); int covers = Kind("cover"), names = Kind("artist"), volume = Kind("volume"); Ok(covers > 0 && names > 0 && volume > 0, $"there is work of each kind ({covers}, {names}, {volume})");
    async Task Flip(string name) { await Click(All().OfType<Avalonia.Controls.Primitives.ToggleButton>().LastOrDefault(t => Avalonia.Automation.AutomationProperties.GetName(t) == name), name); await Quiet(); }
    await Flip("Fit covers to this DAP"); Ok(Kind("cover") == 0, "covers can be left alone"); await Flip("Fit covers to this DAP"); Ok(Kind("cover") == covers, "and fixed again");
    await Flip("Level the volume"); Ok(Kind("volume") == 0, "volume can be left alone"); await Flip("Level the volume");
    await Flip("Leave names as they are"); Ok(Kind("artist") == 0, "names can be left alone"); await Flip("Main artist only"); Ok(Kind("artist") == names, "and cleaned again");
    Daps.Now = Daps.Now with { CoverChoice = 1000 }; await Quiet(); Ok(Daps.Now.CoverSize == 1000 && Says("Larger than"), "a large cover size is warned about"); Daps.Now = Daps.Now with { CoverChoice = 0 }; await Quiet();
    Ok(Json.Read<Settings>("{\"Featured\":true}")!.Names == "guests" && Json.Read<Settings>("{}")!.Names == "main", "the old featured artists switch carries over");
    // two discs that show as two albums
    S.Filter = Filter.All; await Task.Delay(300); var one = Of("Skull & Bones (1)"); Ok(one?.Apart.Length == 2, "discs that belong together are found"); if (one == null) return;
    S.Select(one.Id, false); await Task.Delay(1500); Ok(Says("disc 1 of 2"), "the album says so"); await Shot("disc");
    await Press("Combine Discs\u2026"); await Task.Delay(500); foreach (var look in new[] { "light", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("combine " + look); }
    await Press("Move Skull & Bones (2) up"); await Press("Move Skull & Bones (2) down"); await Press("Combine"); await Finished("combining"); await Task.Delay(600);
    var both = Of("Skull & Bones"); Ok(both is { Tracks: 6, Discs: 1 } && S.Selection.Contains(both.Id), "the discs are one album"); await Shot("combined");
    await Press("Undo last run"); await Press("Undo"); await Finished("undo"); Ok(Of("Skull & Bones (1)") != null && Of("Skull & Bones") == null, "undo takes them apart");
    S.Selection = [Of("Skull & Bones (1)")!.Id, Of("Skull & Bones (2)")!.Id]; App.Changed(); await Task.Delay(400); await Press("Combine into One Album\u2026"); await Task.Delay(300); Ok(Find("Move Skull & Bones (1) down") != null, "picked albums can be combined"); await Press("Cancel");
    // an album nobody can find a cover for
    var bare = Of("Vblorp Nnt")!; Ok(bare.NoCover, "an album without a cover says so"); S.Select(bare.Id, false); await Task.Delay(800); await Shot("no cover"); await Press("Choose Cover\u2026"); await Wait(() => Says("No covers found") || Says("didn't answer"), "the cover search"); await Shot("no covers found");
    Ok(Find("Use This Cover")?.IsEffectivelyEnabled == false, "nothing to use yet"); var box = All().OfType<TextBox>().Last(); box.Text = "Cypress Hill Skull & Bones"; await Press("Search"); await Wait(() => All().OfType<Button>().Any(b => (Avalonia.Automation.AutomationProperties.GetName(b) ?? "").Contains(", from ")), "covers", 30);
    await Click(All().OfType<Button>().First(b => (Avalonia.Automation.AutomationProperties.GetName(b) ?? "").Contains(", from ")), "a cover"); foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("covers " + look); }
    await Press("Use This Cover"); await Finished("the cover"); bare = Of("Vblorp Nnt")!; Ok(!bare.NoCover && bare.Thumb != null, "the chosen cover is in the album"); await Shot("covered");
}
/// Changing song details, a cover size of one's own, switches, and songs a player can't play.
/// Downloads Q2 Pod for real and copies it to an empty test card, so it needs the internet.
async Task FirmwarePart(string card)
{
    bool Says(string t) => All().OfType<TextBlock>().Any(x => (x.Text ?? "").Contains(t)); ComboBox? Box(string n) => All().OfType<ComboBox>().LastOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == n);
    async Task Choose(string box, string what) { var b = Box(box)!; b.SelectedItem = b.Items.Cast<object>().First(x => x.ToString() == what); await Task.Delay(400); }
    if (Find("Not Now") != null) await Press("Not Now");
    var gone = card + " away"; Environment.SetEnvironmentVariable("DAPTIMIZER_TEST_CARD", gone);
    Daps.Now = Daps.Now with { Firmware = "q2-stock" }; App.Changed(); await Task.Delay(300);
    await Press("Your DAP"); await Shot("firmware in the menu"); await Press("Firmware"); await Task.Delay(400);
    Ok(Box("On it now") == null && Box("Install")?.SelectedItem?.ToString() == "Q2 Pod", "it suggests Q2 Pod"); await Wait(() => Says("Plug in your Q2"), "the drives"); Ok(Find("Flash")?.IsEffectivelyEnabled == false, "without a card it asks for one"); await Shot("firmware without a card");
    await Choose("Install", "Shanling's own"); Ok(Find("Choose the File\u2026") != null && Find("Flash")?.IsEffectivelyEnabled == false, "Shanling's own comes from its page"); await Shot("firmware from a page"); await Choose("Install", "Q2 Pod");
    Environment.SetEnvironmentVariable("DAPTIMIZER_TEST_CARD", card); await Wait(() => Find("Look Again") != null, "the drives"); await Press("Look Again"); await Wait(() => Find("Flash")?.IsEffectivelyEnabled == true, "the card"); File.WriteAllText(Path.Combine(card, "update.bin"), "old");
    Ok(Says("is connected") && Says("music isn't touched") && !File.Exists(Path.Combine(card, "update.tar")), "it says what Flash does, and nothing is copied before"); Ok(!Says("Not yet tested"), "installing on a Q2 has been tried"); await Shot("firmware");
    await Press("Flash"); await Task.Delay(500); await Shot("firmware downloading"); await Wait(() => Find("It's Installed") != null, "one click to do it all", 120); await Wait(() => Find("Eject") is null or { IsEffectivelyEnabled: true }, "ejecting");
    Ok(new FileInfo(Path.Combine(card, "update.tar")).Length > 10_000_000 && !File.Exists(Path.Combine(card, "update.bin")) && Directory.Exists(Path.Combine(card, "recovery-update")), "it's on the card, and the old one is gone"); Ok(Says("Restart it holding these two buttons") && !Says("Wi-Fi"), "the picture shows the two buttons");
    foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("firmware buttons " + look); }
    await Press("It's Installed"); await Task.Delay(400); Ok(Daps.Now.Format?.Id == "q2-pod", "the DAP has the new firmware: " + Daps.Now.Format?.Id);
    Daps.Now = Daps.Now with { Model = "fosi-dap-neo", Firmware = "neo-stock" }; App.Changed(); await Task.Delay(300); await Press("Your DAP"); await Press("Firmware"); await Wait(() => Says("DAP Sys"), "the drives"); Ok(Says("Not yet tested"), "installing on a DAP Neo hasn't, and the window says so"); Ok(Box("On it now")?.SelectedItem?.ToString() == "Fosi's own" && Box("Install")?.SelectedItem?.ToString() == "Hydos", "a DAP Neo has the same button"); await Shot("firmware dap neo"); await Press("Close"); await Task.Delay(300);
    Daps.Now = Daps.Now with { Model = "shanling-q2", Firmware = "q2-pod" }; App.Changed(); await Task.Delay(300);
    await Press("Your DAP"); await Press("Edit this DAP"); await Task.Delay(400); await Shot("firmware in the settings"); await Press("Install Firmware\u2026"); await Task.Delay(400); Ok(Box("Install")?.SelectedItem?.ToString() == "Q2 Pod", "it opens from the settings too"); await Press("Close"); await Task.Delay(500); Ok(Find("Save") != null, "and goes back to them"); await Press("Cancel");
    Daps.Now = Daps.Now with { Model = "echo-mini", Firmware = "" }; App.Changed(); await Task.Delay(300); await Press("Your DAP"); await Task.Delay(200); Ok(Find("Firmware") == null, "players without a firmware to install don't offer it");
}
async Task DetailsPart()
{
    var S = App.Store; bool Says(string t) => All().OfType<TextBlock>().Any(x => x.Text?.Contains(t) == true); TextBox? Box(string n) => All().OfType<TextBox>().LastOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == n);
    async Task Finished(string what) { await Wait(() => Find("Done") != null, what, 60); await Press("Done"); }
    ComboBox? Combo(string n) => All().OfType<ComboBox>().LastOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == n);
    async Task Quiet() { await Task.Delay(700); await Wait(() => S.Phase == Phase.Idle, "a new check"); }
    // many songs
    var album = S.Albums.First(a => a.Tracks > 1); string[] paths = album.Songs; var song = App.Lists.Songs.First(x => paths.Contains(Computer.Full(S.Folder, x.Path))); string title = song.Title;
    App.Cards.Set(() => { App.Cards.Everything = false; App.Cards.Picks = [song.AlbumKey]; });
    S.Select(album.Id, false); await Task.Delay(1500); await Press("Edit Details\u2026"); await Wait(() => Box("Genre") != null, "the fields"); await Shot("details form");
    Ok(Box("Title") == null, "several songs keep their own titles"); Ok(Box("Track")?.Text == "" && Box("Track")?.PlaceholderText == "Different in these songs", "different track numbers aren't shown as one"); Ok(Find("Preview Changes")?.IsEffectivelyEnabled == false, "nothing to preview yet");
    Box("Year")!.Text = "19"; await Press("Preview Changes"); await Wait(() => Says("four digits"), "the reason"); Ok(Box("Year")?.Text == "19", "a wrong year is explained and kept to fix"); await Shot("details wrong");
    Box("Year")!.Text = "1987"; Box("Album")!.Text = " Renamed   Album "; await Press("Preview Changes"); await Wait(() => Find($"Save to {Say.Plural(paths.Length, "Song")}") != null, "the preview"); await Shot("details preview"); Ok(Says("Renamed Album") && Says(album.Title), "the preview shows old and new");
    await Press("Back"); await Task.Delay(200); Ok(Box("Year")?.Text == "1987", "going back keeps what was typed"); await Press("Preview Changes"); await Wait(() => Find($"Save to {Say.Plural(paths.Length, "Song")}") != null, "the preview again");
    foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("details " + look); }
    await Press($"Save to {Say.Plural(paths.Length, "Song")}"); await Finished("saving"); await Task.Delay(500);
    var now = S.Albums.FirstOrDefault(a => a.Title == "Renamed Album"); Ok(now?.Tracks == paths.Length && S.Selection.Contains(now.Id), "the album has its new name and is open"); Ok(App.Lists.Songs.Where(x => x.Album == "Renamed Album").All(x => x.Year == 1987), "and the songs their year"); Ok(App.Cards.Picks.Contains(song.By + "\u0001Renamed Album"), "it stays ticked for the player");
    // one song
    App.ShowDetails([paths[0]]); await Wait(() => Box("Title") != null, "one song"); var was = Box("Title")!.Text; Box("Title")!.Text = "A Better Title"; await Press("Preview Changes"); await Press("Save to 1 Song"); await Finished("saving one"); Ok(App.Lists.Songs.Count(x => x.Title == "A Better Title") == 1, "one song gets a new title");
    await Press("Undo last run"); await Press("Undo"); await Finished("undo"); Ok(App.Lists.Songs.Any(x => x.Title == was) && App.Lists.Songs.All(x => x.Title != "A Better Title"), "undo brings the title back");
    // a cover size of one's own
    S.Filter = Filter.Options; await Task.Delay(500); var c = Combo("Cover size")!; c.SelectedIndex = c.ItemCount - 1; await Task.Delay(400); Ok(Box("Cover size in pixels") != null, "a size can be typed"); await Shot("cover size");
    foreach (var bad_ in new[] { "99", "3001", "abc", "" }) { Box("Cover size in pixels")!.Text = bad_; await Press("Use This Size"); Ok(Says(CoverSize.Wrong) && Daps.Now.CoverSize != 99, $"\"{bad_}\" is refused"); }
    Box("Cover size in pixels")!.Text = "450"; await Press("Use This Size"); await Quiet(); Ok(Daps.Now.CoverSize == 450 && string.Join(' ', Daps.Options(Daps.List)).Contains("--size 450"), "450 px is used"); Ok(Json.Read<Settings>(File.ReadAllText(Settings.Path))!.Daps[0].CoverChoice == 450, "and remembered"); await Shot("cover size set");
    await Press("Edit DAP\u2026"); await Wait(() => Box("Cover size in pixels") != null, "the size in the DAP's settings"); Ok(Box("Cover size in pixels")!.Text == "450", "the DAP's settings show it"); Box("Cover size in pixels")!.Text = "5"; await Task.Delay(200); Ok(Find("Save")?.IsEffectivelyEnabled == false, "a wrong size can't be saved"); await Shot("dap cover size"); Box("Cover size in pixels")!.Text = "600"; await Task.Delay(200); await Press("Save"); await Quiet(); Ok(Daps.Now.CoverSize == 600, "a new one can");
    c = Combo("Cover size")!; c.SelectedIndex = 0; await Quiet(); Ok(Daps.Now.CoverChoice == 0 && Box("Cover size in pixels") == null, "a preset takes the box away");
    // the options are switches now
    S.Filter = Filter.Sync; await Wait(() => App.Cards.Busy == null, "the sync page"); await Task.Delay(300); var check = App.Cards.Verify; await Click(All().OfType<ToggleSwitch>().FirstOrDefault(t => Avalonia.Automation.AutomationProperties.GetName(t) == "Check each copy"), "the switch"); Ok(App.Cards.Verify != check, "the options are switches that work");
    // what a player can't play
    App.Cards.Plan = new() { New = 2, Cant = [["Band/Album/02.aiff", "Snowsky's own firmware doesn't play AIFF files"]], Doubt = [["Band/Album/03.wav", "It's 32-bit, 384 kHz, and Snowsky's own firmware is listed as playing up to 24-bit, 192 kHz"]] }; App.Changed(); await Task.Delay(400);
    Ok(Says("1 song Shanling Q2 can't play") && Says("1 song may not play"), "songs the player can't play stand out"); await Click(All().OfType<Button>().FirstOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == "Show"), "Show"); await Task.Delay(300); Ok(Says("doesn't play AIFF"), "with the reason"); await Shot("format check");
}
/// Named DAPs, with two pretend cards that take turns being connected.
async Task FormatPart(string top)
{
    var C = App.Cards; bool Says(string t) => All().OfType<TextBlock>().Any(x => x.Text?.Contains(t) == true); var note = Path.Combine(top, "notes.txt"); var file = Path.Combine(top, "DAPtimizer.txt");
    App.Store.Filter = Filter.Sync; await Task.Delay(400); Ok(Find("Format Card…") == null, "without a card there's nothing to format");
    Environment.SetEnvironmentVariable("DAPTIMIZER_TEST_CARD", top); await Wait(() => C.Busy == null, "the last look"); _ = C.Watch(); await Wait(() => Says("Which DAP is"), "whose card it is"); await Press("Shanling Q2"); await Wait(() => C.Busy == null && File.Exists(file), "the card file");
    File.WriteAllText(note, "hello"); await Shot("format row"); await Press("Format Card…"); await Wait(() => Find("Erase Card") != null, "the question"); await Shot("format question"); Ok(Says("1 file") && Says("can't be undone"), "it says what's on the card");
    await Press("Cancel"); await Task.Delay(500); Ok(File.Exists(note) && C.Busy == null, "Cancel leaves the card alone");
    await Press("Format Card…"); await Wait(() => Find("Erase Card") != null, "the question"); await Press("Erase Card"); await Wait(() => Says("is formatted"), "formatting"); await Shot("formatted"); Ok(!File.Exists(note), "Erase Card empties it");
    await Press("OK"); Ok(C.Card is { Connected: true } c && Daps.Now.Cards.SequenceEqual([c.Id]) && File.Exists(file) && !Says("Which DAP is"), "and it's still the same DAP's, without asking again");
    foreach (var look in new[] { "light", "material", "retro", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("format row " + look); }
}

async Task DapsPart(string one, string two)
{
    var C = App.Cards; bool Says(string t) => All().OfType<TextBlock>().Any(x => x.Text?.Contains(t) == true); string Needs() => string.Join(' ', Daps.Options(Daps.List));
    void Plug(string? p) => Environment.SetEnvironmentVariable("DAPTIMIZER_TEST_CARD", p ?? "/nowhere");
    async Task Look_(string? p) { Plug(p); await Wait(() => C.Busy == null, "the last look"); var w = C.Watch(); await Wait(() => w.IsCompleted || Says("Which DAP is") || Find("Later") != null, "the cards"); await Wait(() => C.Busy == null, "the cards"); }
    ComboBox? Box(string n) => All().OfType<ComboBox>().LastOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == n);
    async Task Choose(string n, string item) { var b = Box(n); var i = b?.Items.Cast<object>().ToList().FindIndex(x => x.ToString() == item) ?? -1; Ok(i >= 0, $"{n} offers {item}"); if (i >= 0) b!.SelectedIndex = i; await Task.Delay(350); }
    var q2 = Daps.Now;
    Ok(Daps.List.Length == 1 && q2 is { Name: "Shanling Q2", Names: "guests", CoverSize: 500 } && q2.Format?.Id == q2.Player.Playlists[^1].Id, "the player and settings from before become the first DAP"); Ok(Needs() == "--size 500 --feat on", "and the library needs the same as before: " + Needs());
    Daps.Now = Daps.Now with { Names = "main", CoverChoice = 0 }; C.Follow(); q2 = Daps.Now; await Wait(() => App.Store.Phase == Phase.Idle, "a new check");
    string Tag(string p) { try { return File.ReadAllText(Path.Combine(p, "DAPtimizer.txt")); } catch (IOException) { return ""; } }
    async Task Written() { await Task.Delay(300); await Wait(() => C.Busy == null && !C.Cards.Any(c => c.Connected && Daps.Outdated(c)), "the card file"); }
    await Look_(one); await Wait(() => Says("Which DAP is"), "the first question", 15); Ok(C.Card == null && Tag(one) == "", "even the first card asks whose it is, and nothing is written before the answer"); await Press("Shanling Q2"); await Written();
    Ok(C.Card?.Path == one && Daps.Now.Cards.Length == 1 && Tag(one).Contains("belongs to: Shanling Q2") && Tag(one).Contains(q2.Id), "after the answer the card says whose it is: " + Tag(one));
    App.Store.Filter = Filter.Sync; await Task.Delay(400); await Press("Check the Card"); await Wait(() => C.Plan != null && C.Busy == null, "the check"); await Task.Delay(300); await Shot("first check"); Ok(C.Plan is { Fits: true, Work: true }, $"the first plan has work: {C.Plan?.New} new, fits {C.Plan?.Fits}, busy {C.Busy}, {App.Store.Phase}"); await Press("Sync"); await Wait(() => Find("Eject Card") != null, "the sync", 60); await Press("OK"); await Wait(() => C.Log is { Waiting: false }, "the log"); Ok(Directory.GetFiles(one, "*.flac", SearchOption.AllDirectories).Length > 0, "its songs are copied");
    C.Set(() => { C.Everything = false; C.Picks = []; }); await Task.Delay(1000);
    await Press("Your DAP"); await Press("Add a DAP"); await Task.Delay(400); await Choose("Company", "Android"); Ok(Says("this DAP needs larger ones"), "larger covers are warned about"); Ok(Says("Not yet tested"), "a player nobody has tried says so"); await Shot("add dap");
    foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("add dap " + look); }
    string[] Offers(string n) => [.. Box(n)!.Items.Cast<object>().Select(x => x.ToString()!)]; string Named_() => All().OfType<TextBox>().Last().Text ?? "";
    Ok(Offers("Company").SequenceEqual(Player.All.Select(p => p.Maker).Distinct()), "every company is listed once: " + string.Join(", ", Offers("Company"))); Ok(Offers("Model").SequenceEqual(["Android with Poweramp"]), "Android only offers its own");
    await Choose("Company", "Shanling"); Ok(Offers("Model").Length == Player.All.Count(p => p.Maker == "Shanling") && Offers("Model").All(m => !m.StartsWith("Shanling")), "a company only offers its own models, without its name in front: " + string.Join(", ", Offers("Model")));
    Ok(!Says("Not yet tested"), "the Q2 has been tried"); await Choose("Model", "M5 Ultra"); Ok(Says("Not yet tested"), "other Shanling players haven't"); Ok(Named_() == "Shanling M5 Ultra", "a new DAP is named after its model: " + Named_()); await Shot("company and model"); Box("Model")!.IsDropDownOpen = true; await Task.Delay(400); await Shot("models"); Box("Model")!.IsDropDownOpen = false; await Task.Delay(200);
    await Choose("Company", "Snowsky"); Ok(Named_() == "Snowsky Echo Mini", "choosing a company picks its first model: " + Named_());
    All().OfType<TextBox>().Last().Text = "shanling q2"; await Task.Delay(200); Ok(Find("Save")?.IsEffectivelyEnabled == false && Says("already have a DAP"), "a name can't be used twice"); All().OfType<TextBox>().Last().Text = "  Gym   Echo "; await Task.Delay(200); await Choose("Artist names", "Leave as they are"); await Press("Save"); await Task.Delay(400);
    var gym = Daps.Now; Ok(gym is { Name: "Gym Echo", Model: "echo-mini", Names: "leave" } && Daps.List.Length == 2, "it's saved and loaded: " + gym.Name); Ok(C.Card == null && C.Everything && C.Firmware == gym.Format?.Id, "without a card"); await Shot("two daps");
    Ok(Needs() == "--size 320 --feat on --no-artist" && Daps.Sizes.SequenceEqual([170, 320]), "the library suits both: " + Needs()); Ok(Daps.List[0].Names == "main" && !(bool)Daps.List[0].Fit["tidy"] && (bool)gym.Fit["tidy"], "the first DAP's settings are its own");
    await Wait(() => App.Store.Phase == Phase.Idle, "a new check"); App.Store.Filter = Filter.Options; await Task.Delay(400); await Shot("settings for one"); App.Store.Filter = Filter.Sync;
    await Look_(null); await Look_(two); await Wait(() => Says("Which DAP is"), "the question whose card it is", 15); Ok(Says("Which DAP is"), "an unknown card asks whose it is"); Ok(C.Card == null, $"and isn't used before the answer: {C.Card?.Name}"); await Shot("whose card"); await Press("Gym Echo"); await Task.Delay(400); Ok(C.Card?.Path == two && Daps.Now.Cards.Length == 1, "after the answer it's that DAP's card");
    await Look_(null); await Look_(one); Ok(Daps.Now.Id == q2.Id && C.Card?.Path == one, "connecting the other card loads its DAP"); Ok(!C.Everything && C.Picks.Count == 0 && C.Firmware == Daps.Now.Format?.Id, "with its own music and firmware"); if (Find("Later") != null) await Press("Later");
    await Press("Your DAP"); await Shot("dap menu"); await Press("Gym Echo"); await C.FindCards(); Ok(Daps.Now.Id == gym.Id && C.Card?.Path != one && C.Everything, "loading a DAP shows its own card, not the connected one");
    await Look_(null); await Look_(two); Ok(!Says("Which DAP is") && C.Card?.Path == two, "the same card isn't asked about twice"); if (Find("Later") != null) await Press("Later");
    // the file, the app and the player's own folder can disagree
    Daps.Now = Daps.Now with { Name = "Pool Echo" }; await C.Note(); Ok(Tag(two).Contains("belongs to: Pool Echo"), "a new name is written on the card"); Daps.Now = Daps.Now with { Name = "Gym Echo" }; await C.Note();
    var mine = Tag(two); await Look_(null); File.WriteAllText(Path.Combine(two, "DAPtimizer.txt"), mine.Replace(gym.Id, q2.Id).Replace("Gym Echo", "Shanling Q2")); Daps.Load(q2.Id);
    await Look_(two); await Wait(() => Says("Which DAP is"), "the question about the wrong file", 15); Ok(Says("the app has it down as Gym Echo") && C.Card?.Path != two, "a card that disagrees with the app asks, and says why"); foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" }) { Look.Set(look, false); await Task.Delay(300); await Shot("card disagrees " + look); }
    await Press("Gym Echo"); await Written(); Ok(Tag(two) == mine && Daps.Now.Id == gym.Id, "the answer puts the file right");
    await Look_(null); await Look_(two); if (Find("Later") != null) await Press("Later"); Daps.Now = Daps.Now with { Cards = [] }; C.Follow(); await C.Note(); await Look_(null); File.WriteAllText(Path.Combine(two, "DAPtimizer.txt"), mine.Replace(gym.Id, "from-another-computer")); Daps.Load(q2.Id); await Look_(two); await Written(); if (Find("Later") != null) await Press("Later");
    Ok(!Says("Which DAP is") && Daps.Now.Id == gym.Id && C.Card?.Path == two && Tag(two).Contains("from-another-computer"), "a DAP with the same name and model gets its card without asking, and the other computer's file stays");
    Daps.Now = Daps.Now with { Cards = [] }; C.Follow(); await C.Note(); Ok(Tag(two) == "", "unlinking takes the file off");
    Directory.CreateDirectory(Path.Combine(two, ".q2")); await Look_(null); await Look_(two); await Wait(() => Says("Which DAP is"), "the question after unlinking", 15); Ok(Says("a folder that a Shanling Q2 makes") && Says("Most likely"), "a Q2's folder is noticed"); await Press("Gym Echo"); await Written();
    await Look_(null); await Look_(two); Ok(!Says("Which DAP is") && C.Card?.Path == two && Daps.Now.Id == gym.Id, "the answer beats the folder"); if (Find("Later") != null) await Press("Later");
    var car = new Card("new", "X", "/nowhere", "exfat", 1, 1, false, true, 0, null, null, new("abcdefgh-1", "Car", "echo-mini", "", false)); var made = Daps.Fresh(car); Ok(Daps.Unsure(car) && Daps.Guess(car).Dap == null && made is { Id: "abcdefgh-1", Name: "Car", Model: "echo-mini" }, "a DAP that's only on the card can be added from it");
    var kept = Json.Read<Settings>(File.ReadAllText(Settings.Path))!; Ok(kept.Daps.Length == 2 && kept.Loaded == gym.Id && kept.Daps[1].Name == "Gym Echo" && kept.Daps[1].Cards.Length == 1, "everything is remembered");
    await Press("Your DAP"); await Press("Edit this DAP"); await Task.Delay(300); await Shot("edit dap"); await Press("Remove\u2026"); await Task.Delay(400); await Press("Remove"); await Task.Delay(400); Ok(Daps.List.Length == 1 && Daps.Now.Id == q2.Id && Needs() == "--size 320 --feat off", "removing a DAP loads the other");
    Plug(null); await Look_(null); Plug(two); _ = C.FindCards(); _ = C.Watch(); await Wait(() => Says("Which DAP is"), "a card connected while the app is busy still asks", 20); await Press("Not Now");
    await Look_(null); await Look_(two); await Wait(() => Says("Which DAP is"), "the question again", 15); Ok(Says("Which DAP is"), "its card asks again"); await Press("Add Gym Echo\u2026"); await Task.Delay(500); await Press("Save"); await Task.Delay(500); Ok(Daps.List.Length == 2 && Daps.Now is { Name: "Gym Echo", Model: "echo-mini" } && C.Card?.Path == two, "a new DAP can be made for it: " + Daps.Now.Name); Daps.Remove(Daps.Now.Id); C.Follow();
    await Look_(null); await Look_(two); await Wait(() => Says("Which DAP is"), "the last question", 15); await Press("It's Not a DAP"); await Task.Delay(300); await Written(); Ok(Tag(two) == "", "a drive that isn't a DAP loses the file"); await Look_(null); await Look_(two); Ok(!Says("Which DAP is") && C.Card?.Path != two, "a drive that isn't a DAP is left alone"); Plug(null);
}
async Task Looks()
{
    // bringing music together: two places that share an album, one new folder
    var G = App.Places; var src = Directory.GetFiles(Path.Combine(dir, "Music"), "*.flac", SearchOption.AllDirectories); string a = Path.Combine(dir, "Old laptop"), b = Path.Combine(dir, "Downloads here"), to = Path.Combine(dir, "Together");
    Directory.CreateDirectory(a); Directory.CreateDirectory(b);
    for (var i = 0; i < src.Length; i++) { if (i % 3 != 0) File.Copy(src[i], Path.Combine(a, i + ".flac")); if (i % 2 == 0) File.Copy(src[i], Path.Combine(b, "song " + i + ".flac")); }
    int Files(string p) => Directory.Exists(p) ? Directory.GetFiles(p, "*.flac", SearchOption.AllDirectories).Length : 0; int inA = Files(a), inB = Files(b), distinct = Enumerable.Range(0, src.Length).Count(i => i % 3 != 0 || i % 2 == 0);
    App.Store.Filter = Filter.Gather; await Task.Delay(1500); await Wait(() => G.Busy == null, "the usual places"); G.Target = to; await Wait(() => G.Busy == null, "the folder check"); await G.Open(); foreach (var p in G.Places) G.Tick(p.Path, false); G.Add([a, b]); if (G.Places.Count(p => p.On) != 2) throw new InvalidOperationException("only the made-up places may be looked in"); await Task.Delay(400); await Shot("gather setup");
    await Press("Look for Music"); await Wait(() => G.Busy == null && G.Found != null, "looking"); await Shot("gather found"); var count = G.Found?.Albums.Sum(x => x.Songs.Length); Ok(count == distinct, $"finds each song once ({count} of {distinct})"); Ok(Files(to) == 0, "and copies nothing yet");
    await Press("Copy Into One Folder"); await Wait(() => Find("Use as My Library") != null, "copying"); await Shot("gather done"); await Press("OK"); await Wait(() => G.UndoFiles > 0 && G.Busy == null, "the undo button");
    Ok(Files(to) == distinct && Files(a) == inA && Files(b) == inB, $"every song is copied and the originals stay ({Files(to)})");
    await Press("Undo Last Copy"); await Task.Delay(300); await Shot("gather undo"); await Click(All().OfType<Button>().Last(x => (Avalonia.Automation.AutomationProperties.GetName(x) ?? "").StartsWith("Remove")), "Remove"); await Wait(() => Find("OK") != null, "undoing"); await Press("OK");
    Ok(Files(to) == 0 && Files(a) == inA && Files(b) == inB, "undo removes only the copies");
    App.Store.Filter = Filter.New; await Wait(() => Find("Make Playlist") != null, "the playlist page"); await Press("Make Playlist");
    foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" })
    {
        App.Store.Filter = Filter.All; await Task.Delay(300); await Press("Settings"); await Task.Delay(300);
        async Task Pick(string x) => await Click(All().OfType<Button>().FirstOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) is { } t && (t == x || t == x + ", chosen")), x);
        await Pick(look == "retro" ? "Original" : look.StartsWith("material") ? "Material You" : "Modern"); await Task.Delay(300); if (look != "retro") await Pick(look is "light" or "material" ? "Light" : "Dark"); await Task.Delay(300); await Shot(look + " settings");
        Ok(Look.Now.Id == look && Json.Read<Settings>(File.ReadAllText(Settings.Path))?.Theme == look, look + " is chosen and remembered"); await Press("Done");
        await Click(All().OfType<Tile>().FirstOrDefault(), "an album"); await Task.Delay(1200); await Shot(look + " albums");
        App.Store.Filter = Filter.New; await Task.Delay(500); await Shot(look + " playlist");
        App.Store.Filter = Filter.Sync; await Wait(() => App.Cards.Busy == null, "the sync page"); await Shot(look + " sync");
        App.Store.Filter = Filter.Gather; await Task.Delay(500); await Shot(look + " gather");
        App.Store.Filter = Filter.All; await Task.Delay(300); await Press(Fixes.ReviewLabel(App.Store.Needs.Length)); await Press($"Apply to {Say.Plural(App.Store.Needs.Length, "Album")}"); await Task.Delay(600); await Shot(look + " working"); if (Find("Stop") != null) await Press("Stop"); await Wait(() => Find("Done") != null, "stopping", 60); await Press("Done");
        if (App.Store.UndoDate != null) { await Press("Undo last run"); await Press("Undo"); await Wait(() => Find("Done") != null, "undo", 60); await Press("Done"); }
    }
}
/// The sidebar, an artist's page, and the colors.
async Task BrowsePart()
{
    var S = App.Store; bool Says(string t) => All().OfType<TextBlock>().Any(x => x.Text == t);
    // the details never show an album that isn't on the page
    S.Filter = Filter.All; await Task.Delay(300); var a = S.Albums[0]; var other = S.Albums.First(x => x.Artist != a.Artist);
    S.Select(a.Id, false); await Task.Delay(500); S.Filter = new(Page.Artist, other.Artist); await Task.Delay(500);
    Ok(S.Selection.Count == 0, "opening an artist lets go of another artist's album"); await Shot("artist");
    Ok(All().OfType<TextBlock>().Any(t => t.Text == other.Artist && t.FontSize > 30 && t.FontWeight == Avalonia.Media.FontWeight.Bold), "the artist's name is large and bold");
    var songs = ArtistPage.Shelves(other.Artist).SelectMany(x => x.Songs).ToArray(); Ok(songs.Length == S.Albums.Where(x => x.Artist == other.Artist).Sum(x => x.Songs.Length) && songs.All(x => x.Secs > 0), $"all {songs.Length} songs are listed"); Ok(songs.Where(x => Says(x.Title)).Any(), "with their names");
    await Click(All().OfType<Tile>().First(), "a cover"); await Task.Delay(900); Ok(S.Selection.Count == 1 && S.Selected[0].Artist == other.Artist, "a cover opens its details"); await Shot("artist album");
    await Click(All().OfType<Tile>().First(), "the cover again"); Ok(S.Selection.Count == 0, "a second click closes them");
    var bold = All().OfType<TextBlock>().Where(t => t.FontWeight == Avalonia.Media.FontWeight.Bold).Select(t => t.Text).ToArray(); Ok(bold.Length == 2 && bold.All(t => t == other.Artist), "only the open row and the name are bold: " + string.Join(", ", bold));
    S.Search = songs[0].Title; App.Changed(); await Task.Delay(500); Ok(Says(songs[0].Title), "a search finds an artist's song"); await Shot("artist search"); S.Search = ""; App.Changed();
    // parts of the sidebar fold away
    await Press("Hide artists"); await Task.Delay(300); Ok(Settings.Now.HideArtists && Find("Show artists") != null && S.Filter.Name == other.Artist, "Artists folds away, and the page stays"); await Press("Hide playlists"); await Task.Delay(300); Ok(!Says("New playlist"), "so does Playlists"); await Shot("folded");
    await Press("Show artists"); await Press("Show playlists"); await Task.Delay(300); Ok(Says("New playlist") && !Settings.Now.HideArtists, "and they come back");
    await Press("Hide library maintenance"); await Task.Delay(300); Ok(!Says("Gather music") && Settings.Now.HideMaintenance, "Library maintenance folds away too"); await Press("Show library maintenance"); await Task.Delay(300);
    // Music health: a row, tiles and sorting
    await Click(All().OfType<TextBlock>().First(t => t.Text == "Music health"), "Music health"); await Task.Delay(400); Ok(S.Filter == Filter.All, "Music health opens on all music"); await Shot("health");
    await Press($"Needs work, {S.Needs.Length:N0}"); await Task.Delay(400); Ok(S.Filter == Filter.Needs && S.Visible.Length == S.Needs.Length && All().OfType<TextBlock>().Any(t => t.Text == "Music health" && t.FontWeight == Avalonia.Media.FontWeight.Bold), "a tile shows only its albums, and the row stays open"); await Shot("health needs work");
    await Click(All().OfType<TextBlock>().First(t => t.Text == "Music health" && t.FontWeight == Avalonia.Media.FontWeight.Bold), "the open row"); await Task.Delay(300); Ok(S.Filter == Filter.All, "a click on the row goes back to all music");
    await Press($"Ready, {S.Ready.Length:N0}"); await Task.Delay(300); Ok(S.Filter.Page == Page.Ready && S.Visible.All(x => x.IsReady), "Ready too");
    await Press($"Not included, {S.Skipped.Length:N0}"); await Task.Delay(300); Ok(S.Filter.Page == Page.Skipped, "and Not included"); await Shot("health not included"); S.Filter = Filter.All; await Task.Delay(300);
    string[] Shown() => [.. All().OfType<Tile>().OrderBy(t => t.TranslatePoint(default, w)!.Value.Y).ThenBy(t => t.TranslatePoint(default, w)!.Value.X).Select(t => t.Id)];
    var first = Shown(); Ok(first.SequenceEqual(S.Albums.OrderBy(x => x.Title, Say.Order).ThenBy(x => x.Artist, Say.Order).Take(first.Length).Select(x => x.Id)), "albums are sorted by title");
    await Press("Artist name"); await Task.Delay(400); var second = Shown(); Ok(second.SequenceEqual(S.Albums.Take(second.Length).Select(x => x.Id)) && Settings.Now.SortByArtist, "or by artist"); await Shot("health by artist"); await Press("Album title"); w.Width = 960; await Task.Delay(500); Ok(Says(Say.Plural(S.Albums.Length, "album")), "a small window has room for the count"); S.Select(S.Albums[^1].Id, false); await Task.Delay(500); Ok(All().OfType<Tile>().Any(t => t.Id == S.Albums[^1].Id), "the picked album stays in sight"); Ok(!Says(Say.Plural(S.Albums.Length, "album")) && Find("Album title, chosen") != null, "with an album picked it keeps the sorting"); await Shot("health small"); w.Width = 1240; await Task.Delay(500);
    S.Search = S.Albums[0].Title; App.Changed(); await Task.Delay(300); Ok(Says($"{Say.Plural(S.Visible.Length, "album")} found"), "a search says how many it found"); S.Search = ""; App.Changed();
    await Press("Sync DAP"); await Wait(() => App.Cards.Busy == null, "the sync page"); Ok(S.Filter == Filter.Sync && All().OfType<TextBlock>().Any(t => t.Text == "Sync DAP" && t.FontWeight == Avalonia.Media.FontWeight.Bold), "Sync DAP opens the sync page"); await Shot("sync dap");
    foreach (var (name, f) in new[] { ("DAP music", Filter.DapMusic), ("DAP playlists", Filter.DapLists) }) { w.MouseMove(new(700, 640)); await Task.Delay(400); await Press(name);  /* away from the tip of the row above */ await Task.Delay(300); Ok(S.Filter == f && All().OfType<TextBlock>().Any(t => t.Text == name && t.FontWeight == Avalonia.Media.FontWeight.Bold), name + " opens its page"); await Shot(name.ToLower()); }
    // the menu of DAPs
    await Press("Your DAP"); Ok(Find("Add a DAP") != null && Find("Edit this DAP") != null, "the DAP menu can add one"); await Shot("dap menu"); await Press("Add a DAP"); await Task.Delay(300); Ok(Says("Add a DAP"), "and opens the page for it"); await Press("Cancel");
    // colors: every palette, and ones nobody should choose, must leave words that can be read
    var poor = new List<string>();
    foreach (var id in Look.All) foreach (var set in Look.Styles.SelectMany(x => x.Sets).Concat(new[] { 0xFFFF00, 0, 0xFFFFFF, 0x0000FF, 0x7F7F7F, 0xFF0000 }.Select(c => new ColorSet(c.ToString("X6"), c, c))))
    {
        var p = Palette.Mixed(id, set);
        foreach (var (what, x, y) in new[] { ("text", p.Text, p.Page), ("sidebar", p.Text, p.Side), ("quiet", p.Soft, p.Side), ("faint", p.Faint, p.Page), ("accent", p.Amber, p.Page), ("accent on the sidebar", p.Amber, p.Side), ("the open row", p.OnChosen, p.Chosen), ("trouble", p.Coral, p.Page), ("done", p.Mint, p.Page), ("the bar", id == "retro" ? 0xFFFFFF : p.Text, p.Bar), ("the main button", id == "retro" ? 0 : p.OnWarm, id == "retro" ? 0xFFFFFF : p.Amber), ("buttons", id == "retro" ? 0 : p.Text, p.Plate) })
            if (Palette.Contrast(x, y) < 4.5) poor.Add($"{id} {set.Name} {what} {Palette.Contrast(x, y):0.0}");
    }
    Ok(poor.Count == 0, "words can be read in every palette " + string.Join("; ", poor));
    S.Filter = new(Page.Artist, other.Artist); await Task.Delay(300); await Press("Your DAP");
    foreach (var id in Look.All) { Look.Set(id, false); for (var i = 0; i < 4; i++) { Look.SetPalette(i, false); await Task.Delay(250); await Shot($"{id} {i}"); } Look.SetPalette(0, false); await Task.Delay(400); }
    await Press("Your DAP"); Look.Set("light"); await Task.Delay(400); await Press("Settings"); await Press("Your color"); await Task.Delay(300); var code = All().OfType<TextBox>().First(t => Avalonia.Automation.AutomationProperties.GetName(t) == "Color code"); code.Text = "#00A000"; await Task.Delay(400); await Shot("own color");
    Ok(Json.Read<Settings>(File.ReadAllText(Settings.Path))!.OwnColors["modern"] == 0x00A000, "a color of one's own is remembered"); All().OfType<Slider>().First().Value = 300; await Task.Delay(500); Ok(code.Text != "#00A000", "the slider picks one too"); await Press("Done");
}
async Task SyncPart()
{
    _ = Task.Run(async () => { string? was = null; var drives = Computer.Drives(); var since = clock.Elapsed; while (true) { await Task.Delay(20); var d = Computer.Drives(); if (d != drives) { Console.WriteLine($"     {clock.Elapsed.TotalSeconds:0.00} drives: {d}"); drives = d; } var b = App.Cards.Busy; if (b == was) { if (b != null && clock.Elapsed - since > TimeSpan.FromSeconds(8)) { Console.WriteLine($"     stuck on {b}"); try { using var p = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ps", ["-axo", "pid,ppid,stat,etime,command"]) { RedirectStandardOutput = true })!; foreach (var l in p.StandardOutput.ReadToEnd().Split('\n').Where(l => l.Contains("sync.py") || l.Contains("diskutil") || l.Contains("hdiutil"))) Console.WriteLine("       " + l[..Math.Min(190, l.Length)]); } catch { } since = clock.Elapsed; } continue; } was = b; since = clock.Elapsed; Console.WriteLine($"     {since.TotalSeconds:0.00} {b ?? "free"}"); } });
    App.Store.Filter = Filter.Sync; await Wait(() => App.Cards.Busy == null && App.Lists.Busy == null, "sync page"); await Task.Delay(500);
    if (Find("It's Not a DAP") != null) { await Shot("whose card"); await Press(Daps.Now.Name); await Task.Delay(500); await Wait(() => App.Cards.Busy == null, "the card file"); }
    await Shot("sync");
    if (App.Cards.Card == null)  // no card to try, so a made-up player that has some of the library
    {
        var songs = App.Lists.Songs; var fake = new SyncLog { Seen = DateTime.Now };
        for (var i = 0; i < songs.Length; i++) fake.States[songs[i].Path] = i % 3 == 0 ? "new" : i == 1 ? "changed" : i == 2 ? "leaving" : "on";
        fake.New = fake.States.Values.Count(v => v == "new"); fake.Changed = 1; fake.Leaving = 2; fake.Songs = songs.Length - fake.New;  // one file to remove has left the library
        fake.Synced = new() { [App.Lists.Saved[0].Name] = "on" }; fake.Lists = [.. App.Lists.Saved.Skip(1).Select(l => l.Name)];
        App.Store.Filter = Filter.DapMusic; await Task.Delay(1000); App.Cards.Log = fake; App.Changed(); await Task.Delay(400); await Shot("tiles");
        Ok(All().OfType<TextBlock>().Any(t => t.Text == $"{songs.Length - fake.New:N0} of your {songs.Length:N0} songs are on {Daps.Now.Name}. As of {Say.When(fake.Seen)}."), "DAP music says how much is on the player");
        foreach (var (tile, count) in new[] { ("On your DAP", songs.Length - fake.New), ("Not on your DAP", fake.New), ("Waiting to sync", fake.New + 3), ("All music", songs.Length) })
        {
            await Press($"{tile}, {count:N0}"); Ok(Find($"{tile}, {count:N0}, chosen") != null, $"{tile} shows {count}"); await Shot("tile " + tile);
            if (tile == "Waiting to sync") Ok(All().OfType<TextBlock>().Any(t => t.Text?.StartsWith("1 file to remove") == true), "a file that left the library is mentioned");
        }
        // what's on the player is ticked by itself, without becoming a choice
        var c = App.Cards; var had = (c.Everything, c.Picks, c.Remove); var one = songs.First(s => songs.Count(x => x.By == s.By && x.AlbumKey != s.AlbumKey) == 0); string[] album = [.. songs.Where(s => s.AlbumKey == one.AlbumKey).Select(s => s.Path)];
        async Task Stand(string how, bool remove, HashSet<string> picks) { c.Everything = false; c.Remove = remove; c.Picks = picks; foreach (var p in album) fake.States[p] = how; c.Log = null; App.Changed(); await Task.Delay(100); c.Log = fake; App.Changed(); await Task.Delay(400); }
        CheckBox? Box() => All().OfType<CheckBox>().FirstOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == one.By);
        App.Store.Search = one.By; await Stand("new", false, []); Ok(Box()?.IsChecked == false, "an artist that isn't on the player isn't ticked");
        await Stand("on", false, []); Ok(Box()?.IsChecked == true && c.Picks.Count == 0, "an artist that's on the player is ticked by itself"); await Shot("music ticked");
        await Click(Box(), one.By); await Task.Delay(300); Ok(Box()?.IsChecked == true && c.Picks.Count == 0, "and stays ticked"); Ok(Find("Uncheck All")?.IsEffectivelyEnabled == false && Find("Check All")?.IsEffectivelyEnabled == false, "and Check All and Uncheck All leave it out");
        await Stand("on", true, [one.AlbumKey]); await Click(Box(), one.By); await Task.Delay(300); Ok(Box()?.IsChecked == false && c.Picks.Count == 0, "with removing on, a chosen one can be unticked");
        await Stand("leaving", true, []); Ok(Box()?.IsChecked == false, "and one that will be removed isn't ticked"); await Click(Box(), one.By); await Task.Delay(300); Ok(Box()?.IsChecked == true && c.Picks.Contains(one.AlbumKey), "until it's ticked again");
        App.Store.Search = ""; (c.Everything, c.Picks, c.Remove) = had;
        await Press("DAP playlists"); await Task.Delay(1000); App.Cards.Log = fake; App.Changed(); await Task.Delay(400);
        foreach (var (tile, count) in new[] { ("On your DAP", 1), ("Changed since sync", 0), ("Not synced yet", App.Lists.Saved.Length - 1), ("All playlists", App.Lists.Saved.Length) })
        {
            await Press($"{tile}, {count:N0}"); Ok(Find($"{tile}, {count:N0}, chosen") != null, $"{tile} shows {count}"); await Shot("lists " + tile);
        }
        CheckBox? Tick(string name) => All().OfType<CheckBox>().LastOrDefault(b => Avalonia.Automation.AutomationProperties.GetName(b) == "Tick " + name);
        var synced = App.Lists.Saved.First(l => fake.Synced.GetValueOrDefault(l.Name) == "on"); Ok(Tick(synced.Name)?.IsChecked == true, "a playlist that's on the player is ticked by itself"); await Click(Tick(synced.Name), synced.Name); Ok(Tick(synced.Name)?.IsChecked == true && App.Cards.Ticked.Count == 0, "and stays ticked");
        var two = App.Lists.Saved.Where(l => l != synced).Take(2).ToArray(); foreach (var l in two) { await Click(Tick(l.Name), l.Name); await Task.Delay(200); }
        var both = two.SelectMany(l => l.Paths).Distinct().Count(); Ok(App.Cards.Ticked.SetEquals(two.Select(l => l.File)) && Find("Review and Sync 2 Playlists") != null && All().OfType<TextBlock>().Any(t => t.Text?.StartsWith($"2 playlists ticked, {Say.Plural(both, "song")}, ") == true), "ticked playlists sync together"); await Shot("lists ticked");
        await Press("Uncheck All"); await Task.Delay(200); Ok(App.Cards.Ticked.Count == 0, "Uncheck All clears them");
        // one that can't be synced says why, and has no Sync button
        var stuck = App.Lists.Saved[0].Name; fake.Synced = []; fake.Lists = []; fake.Stuck = [stuck]; fake.Why = new() { [stuck] = "The card has its own playlist with this name" };
        App.Cards.Log = null; App.Changed(); await Task.Delay(100); App.Cards.Log = fake; App.Changed(); await Task.Delay(400);
        Ok(All().OfType<TextBlock>().Any(t => t.Text?.EndsWith(". " + fake.Why[stuck] + ".") == true) && All().OfType<TextBlock>().Any(t => t.Text == "Can't sync") && Find("Sync " + stuck) == null, "a playlist that can't be synced says why"); await Shot("list stuck");
        Ok(Find("Sync " + App.Lists.Saved[0].Name) == null && App.Lists.Saved.Skip(1).All(l => Find("Sync " + l.Name) != null), "only playlists that aren't up to date have a Sync button");
        foreach (var look in new[] { "light", "material", "material-dark", "retro", "dark" })
        {
            Look.Set(look, false);
            foreach (var f in new[] { Filter.Sync, Filter.DapMusic, Filter.DapLists }) { App.Store.Filter = f; await Task.Delay(700); App.Cards.Log = fake; App.Changed(); await Task.Delay(300); await Shot($"{look} {f.Page}"); }
        }
    }
    if (App.Cards.Card is { Connected: true })
    {
        // bigger songs, so there's time to pull the card out
        using (var p = System.Diagnostics.Process.Start(Engine.Python, ["-c", "import sys,pathlib,mutagen\nfor f in pathlib.Path(sys.argv[1]).rglob('*.flac'):\n t=mutagen.File(f); t.save(padding=lambda i: 5_000_000)", Path.Combine(dir, "Music")])) await p!.WaitForExitAsync();
        await App.Lists.Load(); await Press("Check the Card"); await Wait(() => App.Cards.Plan != null && App.Cards.Busy == null, "the check"); await Shot("plan"); Ok(App.Cards.Plan?.New > 0, "songs to copy: " + App.Cards.Plan?.New);
        // the card is pulled out while songs are copied, then connected again
        static void Disk(params string[] a) { using var p = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("hdiutil", a) { RedirectStandardOutput = true, RedirectStandardError = true })!; p.WaitForExit(); }
        await Press("Sync"); for (var i = 0; i < 2000 && App.Cards.Busy?.StartsWith("Copying") != true; i++) await Task.Delay(5); await Task.Run(() => Disk("detach", "-quiet", "-force", "/Volumes/Q2 CARD"));
        await Wait(() => App.Cards.Busy == null && Find("OK") != null, "the interrupted sync"); await Shot("interrupted"); await Press("OK");
        await Task.Run(() => Disk("attach", "-quiet", "-nobrowse", Path.Combine(dir, "c.dmg"))); await Wait(() => Find("Resume") != null && Find("Later") != null, "the offer to resume", 20); await Shot("offer to resume");
        Ok(App.Cards.Card?.Unfinished?.Left > 0, $"files left to copy: {App.Cards.Card?.Unfinished?.Left}"); await Press("Later"); await Task.Delay(400); await Shot("resume bar"); await Press("Resume"); await Wait(() => Find("Eject Card") != null, "the sync", 90); await Shot("synced"); await Press("OK"); await Wait(() => App.Cards.Log != null, "the log"); await Shot("log"); Ok(App.Cards.Log is { Waiting: false } && App.Cards.Card?.Unfinished == null, "nothing waits after resuming");
        App.Cards.Set(() => { App.Cards.Everything = false; App.Cards.Remove = true; /* so what is on the card can be unticked */ App.Cards.Picks = [.. App.Lists.Songs.Select(s => s.AlbumKey).Distinct().Skip(2)]; }); await Task.Delay(1200); App.Store.Filter = Filter.DapMusic; await Task.Delay(500); await Shot("choose");
        var every = App.Lists.Songs.Select(s => s.AlbumKey).ToHashSet(); var hers = App.Lists.Songs.Where(s => s.By == "Mara Venn").Select(s => s.AlbumKey).ToHashSet();
        await Press("Check All"); await Task.Delay(1200); Ok(App.Cards.Picks.SetEquals(every), "Check All ticks every album"); Ok(Find("Check All")?.IsEffectivelyEnabled == false, "and is then greyed out");
        App.Store.Search = "Mara Venn"; App.Changed(); await Task.Delay(500); await Press("Uncheck All"); await Task.Delay(1200); await Shot("uncheck all"); Ok(hers.Count > 0 && hers.Count < every.Count && App.Cards.Picks.SetEquals(every.Except(hers)), "with a search, Uncheck All only changes what's listed");
        App.Store.Search = ""; App.Changed(); await Task.Delay(500); await Press("Uncheck All"); await Task.Delay(1200); Ok(App.Cards.Picks.Count == 0, "Uncheck All clears the rest"); await Press("Check All"); await Task.Delay(1200);
        _ = App.Cards.FindCards(); await App.Cards.Send(App.Lists.Saved[0]); await Wait(() => App.Cards.Busy == null, "one playlist"); Ok(App.Cards.Only.Length == 1 && App.Cards.Plan != null, "one playlist can be synced alone"); await Shot("one playlist"); await App.Cards.Send(App.Lists.Saved); await Wait(() => App.Cards.Busy == null, "all playlists"); Ok(App.Cards.Only.Length == App.Lists.Saved.Length && App.Cards.Plan != null, "or all of them"); App.Cards.Plan = null; App.Cards.Refresh(); await Task.Delay(1200); Ok(App.Cards.Log?.Changed == 0, $"songs outside that playlist aren't called changed ({App.Cards.Log?.Changed})");
        App.Cards.Set(() => App.Cards.Bring = true); await App.Cards.Look(); await Task.Delay(300); await Shot("bring in");
    }
    w.Width = 960; w.Height = 600; App.Cards.Plan = null; App.Cards.Found = null; App.Store.Filter = Filter.All; App.Changed(); await Task.Delay(500); await Shot("small window"); App.Store.Filter = new(Page.Playlist, App.Lists.Saved[0].File); await Task.Delay(400); await Shot("small playlist"); App.Store.Filter = Filter.Sync; await Task.Delay(400); await Shot("small sync"); App.Store.Filter = Filter.DapMusic; await Task.Delay(400); await Shot("small dap music"); App.Store.Filter = Filter.DapLists; await Task.Delay(400); await Shot("small dap playlists");
}
var run = Main_(); var stop = new CancellationTokenSource();
_ = run.ContinueWith(t => { if (t.Exception != null) { Console.WriteLine("BAD  " + t.Exception.InnerException); bad++; } stop.Cancel(); });
Dispatcher.UIThread.MainLoop(stop.Token);
Console.WriteLine($"{(bad == 0 ? "All good" : bad + " bad")}, {clock.Elapsed.TotalSeconds:0} s"); return bad;
