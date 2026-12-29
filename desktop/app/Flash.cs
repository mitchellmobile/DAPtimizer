using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// What can be installed on a player. `Ways` differ by what it runs now: where the file goes and what to do on the player.
public record FirmwareWay(string To, string Name, string Steps, string[]? From = null, string? Itself = null);
public record FirmwareChoice(string Id, string Name, string By, string Note, string Page, FirmwareWay[] Ways, string? Get = null)
{
    public FirmwareWay? Way(string now) => Ways.FirstOrDefault(w => w.From == null || w.From.Contains(now));
    public override string ToString() => Name;
}
public record FirmwarePage(string Picture, string Title, string Text);  // of the picture guide for updating a player with its buttons
public record Firmwares(string Kind, string Help, FirmwareChoice[] Choices, string? Stuck = null, FirmwarePage[]? Buttons = null, FirmwarePage[]? Alone = null);
public record FirmwareFile(string Path, string Name, string Version, long Bytes, string Sha, bool Sure);
public record FirmwareDrive(string Id, string Name, string Path, long Free, bool Locked) { public override string ToString() => Name; }

/// Gets a firmware ready and puts it on the card. A Q2 with Q2 Pod installs it by itself; on others the person starts it.
public static class Flash
{
    public static bool Copying { get; private set; }
    static Action? stop;
    public static void Stop() => stop?.Invoke();

    /// Returns the firmware the person said is installed now, or null.
    public static async Task<string?> Open(Dap dap, Window window, Func<Func<Action, Control>, double, Task> show)
    {
        if (dap.Player.Firmware is not { } all) return null;
        var player = dap.Player; var now = dap.Format?.Id ?? "";
        var choice = all.Choices.FirstOrDefault(c => c.Id != now) ?? all.Choices[0];
        FirmwareFile? file = null; FirmwareDrive[] drives = []; string? drive = null, busy = null, wrong = null, steps = null, installed = null;
        double? part = null; bool mine = false, open = true, looking = false; string[] replace = []; bool confirm = false, itself = false, ejected = false; FirmwarePage[] pages = [], others = []; int? page = null;  // the picture guide, the one for the buttons when the player should do it by itself, and the page that's open
        var body = new StackPanel { Spacing = 14 }; var foot = new Border(); Action done = () => { };

        FirmwareWay? Way() => choice.Way(now);
        bool Alone() => Way()?.Itself != null && file?.Name == "update.tar";  // the player installs it without being asked
        async Task<string?> Run(string what, object ask, Action<System.Text.Json.JsonElement> got) => await Engine.WithFile(Json.Write(ask), "json", f => Engine.Run("firmware.py", App.Store.Folder ?? "", [what, "--list", f], s => stop = s, e =>
        {
            if (e.Str("type") != "progress") { got(e); return; }
            if (busy == null) return;
            busy = e.Str("text"); part = e.Num("total") > 0 ? e.Num("n") / e.Num("total") : null; Fresh();
        }));
        void Reset() { file = null; mine = false; wrong = null; steps = null; itself = false; ejected = false; pages = []; others = []; page = null; confirm = false; replace = []; drives = []; drive = null; }
        async Task Ready(string what, object ask)
        {
            Reset(); busy = "Getting started"; part = null; Fresh();
            wrong = await Run(what, ask, e => { if (e.Str("type") == "ready") file = e.As<FirmwareFile>(); });
            busy = null; stop = null; Fresh();
            if (file != null) await Look();
        }
        async Task Look()
        {
            if (looking || Way() == null) return;
            looking = true;
            FirmwareDrive[] l = []; await Run("drives", new { model = player.Id, choice = choice.Id, now }, e => { if (e.Str("type") == "drives") l = e.GetProperty("drives").As<FirmwareDrive[]>() ?? []; });
            looking = false;
            drives = [.. l.Where(d => !Daps.Ignored(d.Id) && (Daps.Owner(d.Id) is not { } o || o.Id == dap.Id))];
            if (drives.All(d => d.Id != drive)) drive = drives.Length == 1 ? drives[0].Id : null;
            if (steps == null && busy == null) Fresh();
        }
        async Task Put()
        {
            if (file == null || drives.FirstOrDefault(d => d.Id == drive) is not { } to) return;
            confirm = false; busy = "Getting started"; part = null; wrong = null; Copying = true; Fresh(); Computer.StayAwake(true);
            string[]? there = null;
            try
            {
                wrong = await Run("put", new { model = player.Id, choice = choice.Id, now, file = file.Path, sha = file.Sha, card = to.Path, id = to.Id, replace }, e =>
                {
                    if (e.Str("type") == "there") there = e.Strs("files");
                    if (e.Str("type") == "copied") { steps = e.Str("steps"); itself = e.TryGetProperty("itself", out var i) && i.ValueKind == System.Text.Json.JsonValueKind.True; others = e.TryGetProperty("buttons", out var b) && b.ValueKind == System.Text.Json.JsonValueKind.True ? all.Buttons ?? [] : []; pages = itself ? all.Alone ?? [] : others; if (!itself) others = []; page = pages.Length == 0 ? null : 0; }
                });
            }
            finally { Copying = false; Computer.StayAwake(false); busy = null; stop = null; }
            if (there != null) { replace = there; confirm = true; }
            if (steps != null) await Eject(); else Fresh();
        }
        async Task Own()
        {
            var got = await window.StorageProvider.OpenFilePickerAsync(new() { Title = $"Choose the {choice.Name} firmware for {player.Name}", FileTypeFilter = [new("Firmware") { Patterns = all.Kind == "shanling" ? ["*.tar", "*.bin", "*.zip"] : ["*.img", "*.IMG", "*.zip", "*.rar"] }, FilePickerFileTypes.All] });
            if (got.Count > 0 && got[0].TryGetLocalPath() is { } p) await Ready("check", new { model = player.Id, choice = choice.Id, now, file = p });
        }
        void Web(string url) => _ = window.Launcher.LaunchUriAsync(new(url));
        Control Box(Kind_ kind, params Control?[] c) => new Border { Background = kind == Kind_.Warn ? Tint : Fill, CornerRadius = R(10), Padding = new(14), Child = Col(8, c) };

        void Fresh()
        {
            body.Children.Clear();
            var free = busy == null; var way = Way();
            if (steps != null && page is { } n)
            {
                var p = pages[n];
                body.Children.Add(Text($"{choice.Name} is on {drives.FirstOrDefault(d => d.Id == drive)?.Name ?? "the card"}{(busy != null ? ", and it's being ejected" : ejected ? ", and it's ejected" : ". Eject it first")}. {(others.Length == 0 ? "Start the update with the player's buttons:" : "The player does the rest:")}", 13.5, wrap: true));
                body.Children.Add(new Border { Background = Fill, CornerRadius = R(12), Padding = new(18), MinHeight = 350, Child = new Grid { ColumnDefinitions = new("170,*"), ColumnSpacing = 24 }.With(Picture(p.Picture),
                    Col(10, Text($"Step {n + 1} of {pages.Length}", 12, Soft), Text(p.Title, 18, wrap: true), Text(p.Text, 13.5, wrap: true),
                        Row(10, n > 0 ? Button("Back", () => { page = n - 1; Fresh(); }) : null, n < pages.Length - 1 ? Button("Next", () => { page = n + 1; Fresh(); }, "warm") : null)).Middle_().In(1)) });
                body.Children.Add(Row(10, others.Length == 0 ? Button("Use the Menu Instead", () => { page = null; Fresh(); }, "small") : Button("Use the Buttons", () => { pages = others; others = []; page = 0; Fresh(); }, "small"), Button("If something goes wrong", () => Web(all.Help), "small")));
                if (wrong != null) body.Children.Add(Text(wrong, 12.5, Coral, wrap: true));
                foot.Child = Wide(new Panel(), ejected ? null : Button("Eject", Eject).If(free), Button("Not Yet", () => done()), Button("It's Installed", () => { installed = choice.Id; done(); }, "warm"));
                return;
            }
            if (steps != null)
            {
                body.Children.Add(Text($"{choice.Name} is on {drives.FirstOrDefault(d => d.Id == drive)?.Name ?? "the drive"}{(ejected ? ", and it's ejected" : ". Eject it first")}. {(itself ? "The player does the rest:" : "Now install it on the player:")}", 13.5, wrap: true));
                body.Children.Add(Box(Kind_.Plain, [.. steps.Split('\n').Select((s, i) => (Control)new Grid { ColumnDefinitions = new("26,*") }.With(Text($"{i + 1}.", 13, Amber).Top_(), Text(s, 13, wrap: true).In(1)))]));
                body.Children.Add(Note("When the player has started with its new firmware, click It's Installed. The app then saves playlists the way that firmware reads them."));
                body.Children.Add(Row(10, pages.Length > 0 ? Button("Show the Pictures", () => { page = 0; Fresh(); }, "small") : null, Button("If something goes wrong", () => Web(all.Help), "small")));
                if (wrong != null) body.Children.Add(Text(wrong, 12.5, Coral, wrap: true));
                foot.Child = Wide(new Panel(), ejected ? null : Button("Eject", Eject).If(free), Button("Not Yet", () => done()), Button("It's Installed", () => { installed = choice.Id; done(); }, "warm"));
                return;
            }
            body.Children.Add(Line("On it now", Choose("On it now", player.Playlists, f => f.Id == now, f => { now = f.Id; Later(); }).If(free).Wide_()));
            body.Children.Add(Line("Install", Choose("Install", all.Choices, c => c.Id == choice.Id, c => { choice = c; Later(); }).If(free).Wide_()));
            body.Children.Add(Wide(Note($"{choice.Note} By {choice.By}."), choice.Get == null ? null : Button("Open Its Page", () => Web(choice.Page), "small")));
            if (way == null)
            {
                body.Children.Add(Box(Kind_.Warn, Text(all.Stuck ?? "This can't be installed over what's on the player now.", 13, wrap: true)));
            }
            else if (!free)
            {
                body.Children.Add(Box(Kind_.Plain, Text(busy!, 13), new ProgressBar { Value = part ?? 0, Maximum = 1, IsIndeterminate = part == null, MinWidth = 0 }.Named("Progress")));
            }
            else if (file == null)
            {
                body.Children.Add(choice.Get == null
                    ? Box(Kind_.Plain, Text($"1. Download it from {choice.By}'s page. Then choose the file here, also if it's still packed.", 13, wrap: true), Row(10, Button("Open Its Page", () => Web(choice.Page)), Button("Choose the File\u2026", Own)))
                    : Box(Kind_.Plain, Text($"1. The app downloads the newest version from {choice.By}, and checks that it's whole and for your player.", 13, wrap: true), Row(10, Button("Download", () => Ready("get", new { model = player.Id, choice = choice.Id, now }), "warm"), Button("Choose a File\u2026", Own))));
            }
            else
            {
                var name = $"{choice.Name}{(file.Version == "" ? "" : " " + file.Version)}";
                body.Children.Add(Box(file.Sure ? Kind_.Plain : Kind_.Warn, Row(8, Icon(file.Sure ? "checked" : "warning", 17, file.Sure ? Mint : Amber), Text(file.Sure ? $"{name} is ready and checked" : "This file doesn't say which player it's for", 13.5)),
                    file.Sure ? null : Check($"I got it from {choice.By}'s page for the {player.Name}", mine, on => { mine = on; Later(false); })));
                body.Children.Add(drives.Length == 0
                    ? Box(Kind_.Plain, Text(way.To == "card" ? $"2. Connect your {player.Short}, or put its memory card in a card reader." : $"2. Connect your {player.Short} with its USB cable. It shows up as a drive named {way.To}.", 13, wrap: true), Button("Look Again", Look))
                    : Line("Copy it to", Choose("Copy it to", drives, d => d.Id == drive, d => { drive = d.Id; confirm = false; replace = []; Later(false); }).Wide_()));
                body.Children.Add(Note("If an update is interrupted, a player may not start any more. Charge it first, and don't turn it off or take the card out while it updates." + (choice.By is "Shanling" or "Fosi Audio" ? "" : " The maker of your player doesn't support this firmware.")));
                if (confirm) body.Children.Add(Box(Kind_.Warn, Text((replace.Length > 0 ? $"There's already a firmware file there: {string.Join(", ", replace)}. It's replaced, so the player can't take the wrong one. " : "") + $"Copy {name} to {drives.FirstOrDefault(d => d.Id == drive)?.Name}{(Alone() ? " and install it" : "")}? Your music isn't touched, and {(Alone() ? $"the {player.Short} installs it by itself once it's unplugged and awake." : "nothing is installed until you start it on the player.")}", 13, wrap: true)));
            }
            if (wrong != null) body.Children.Add(Text(wrong, 12.5, Coral, wrap: true));
            Button go = confirm ? Button(Alone() ? "Install It" : "Copy It", Put, "warm") : Button(Alone() ? "Install\u2026" : "Copy to the Drive\u2026", () => { confirm = true; Fresh(); }, "warm");
            var close = Button("Close", () => done()); close.IsCancel = true;
            foot.Child = !free ? Wide(new Panel(), Button("Stop", () => Stop())) : Wide(new Panel(), close, file == null || way == null ? null : go.If(drive != null && (file.Sure || mine)));
        }
        // the box that was clicked is still busy, so the page is made again a moment later
        void Later(bool reset = true) { if (reset) Reset(); Dispatcher.UIThread.Post(Fresh); }
        async Task Eject()
        {
            if (drives.FirstOrDefault(d => d.Id == drive) is not { } d) return;
            busy = "Ejecting"; Fresh();
            var ok = await Computer.Eject(d.Path);
            for (var n = 1; !ok && n < 4 && OperatingSystem.IsLinux(); n++) { await Task.Delay(1000); ok = await Computer.Eject(d.Path); }  // a computer can keep a card busy for a moment after a copy. Windows waits by itself
            busy = null; ejected = ok; wrong = ok ? null : "It couldn't be ejected. Something may still be using it. Eject it in your file manager."; Fresh();
        }

        // a drive that's plugged in shows up by itself
        var seen = Computer.Drives();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.5) };
        timer.Tick += async (_, _) => { if (!open || file == null || busy != null || steps != null) return; var d = await Task.Run(Computer.Drives); if (d == seen) return; seen = d; await Look(); };
        timer.Start();
        try
        {
            await show(close =>
            {
                done = () => { open = false; close(); };
                Fresh();
                return Col(16, Col(3, Text($"Firmware for {(dap.Name == "" ? player.Name : dap.Name)}", 17, wrap: true), Note("The app checks the firmware and puts it on the player. A Q2 that runs Q2 Pod then installs it by itself. On other players you start the update yourself. You can go back to the maker's own firmware the same way.")),
                    new ScrollViewer { Content = body, MaxHeight = 460 }, foot);
            }, 560);
        }
        finally { open = false; timer.Stop(); }
        return installed;
    }
    enum Kind_ { Plain, Warn }

    /// The Q2 seen from the front, 50 by 80 mm, with the buttons to press lit up. The same drawing is in Flash.swift.
    static Control Picture(string show)
    {
        static IBrush C(uint c) => new SolidColorBrush(Avalonia.Media.Color.FromUInt32(c));
        IBrush light = C(0xFFFFB340), glow = C(0x8CFFB340), white = C(0xBFFFFFFF), none = Brushes.Transparent;
        bool centre = show is "off" or "start", previous = show is "hold" or "start";
        var g = new Canvas { Width = 170, Height = 316, VerticalAlignment = VerticalAlignment.Center };
        void Put(double x, double y, double w, double h, double r, IBrush fill, IBrush? edge = null, double line = 0, Control? inside = null)
        {
            var b = new Border { Width = w, Height = h, CornerRadius = new(r), Background = fill, BorderBrush = edge, BorderThickness = new(line), Child = inside };
            Canvas.SetLeft(b, x); Canvas.SetTop(b, y); g.Children.Add(b);
        }
        void Mark(string path, double x, double y, bool lit = false)
        {
            if (lit) { Put(x - 15, y - 15, 30, 30, 15, light); Put(x - 20, y - 20, 40, 40, 20, none, glow, 3); }
            Put(x - 8, y - 8, 16, 16, 0, none, inside: new Viewbox { Child = new Avalonia.Controls.Shapes.Path { Data = Geometry.Parse(path), Width = 24, Height = 24, Stroke = lit ? Brushes.Black : white, StrokeThickness = 3, StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round } });
        }
        Control? screen = show switch { "unplug" => Icon("eject", 40, white), "off" => Icon("power", 40, white), "wifi" => Icon("wifi", 40, light), "wait" => Icon("sync", 40, light), _ => null };
        Put(0, 0, 170, 272, 26, C(0xFF545456), C(0xFF858587), 1.5);
        Put(10, 10, 150, 128, 15, C(0xFF0A0A0A), inside: screen);
        Put(26, 146, 118, 118, 59, C(0xFF303032));
        Put(64, 184, 42, 42, 21, centre ? light : C(0xFF666668));
        if (centre) Put(58, 178, 54, 54, 27, none, glow, 3);
        Mark("M9,5 L4,10 L9,15 M4,10 H14 A5,5 0 0 1 14,20 H8", 85, 161);
        Mark("M11,5 L4,12 L11,19 M20,5 L13,12 L20,19", 42, 205, previous);
        Mark("M4,5 L11,12 L4,19 M13,5 L20,12 L13,19", 128, 205);
        Mark("M3,5 L12,12 L3,19 Z M16,5 V19 M21,5 V19", 85, 249);
        if (show == "unplug") { Put(76, 284, 18, 14, 3, light); Put(72, 297, 26, 19, 5, C(0xFF808080)); }
        Avalonia.Automation.AutomationProperties.SetName(g, show switch
        {
            "unplug" => "The Q2 with its cable taken out of the bottom", "off" => "The Q2 with the centre button lit up", "hold" => "The Q2 with the left side of the wheel lit up",
            "start" => "The Q2 with the left side of the wheel and the centre button lit up", "wifi" => "The Q2 connected to Wi-Fi", _ => "The Q2 while it updates",
        });
        return g;
    }
    static T Middle_<T>(this T c) where T : Layoutable { c.VerticalAlignment = VerticalAlignment.Center; return c; }
    static Control Line(string name, Control c) => new Grid { ColumnDefinitions = new("120,*") }.With(Text(name), c.In(1));
    static T Top_<T>(this T c) where T : Layoutable { c.VerticalAlignment = VerticalAlignment.Top; return c; }
}
