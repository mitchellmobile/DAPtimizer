using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// What can be installed on a player. `Ways` differ by what it runs now: where the file goes and what to do on the player.
public record FirmwareWay(string To, string Name, string Steps, string[]? From = null);
public record FirmwareChoice(string Id, string Name, string By, string Note, string Page, FirmwareWay[] Ways, string? Get = null)
{
    public FirmwareWay? Way(string now) => Ways.FirstOrDefault(w => w.From == null || w.From.Contains(now));
    public override string ToString() => Name;
}
public record FirmwareButtons(string Title, string Text);  // what the picture of the buttons to press says
public record Firmwares(string Kind, string Help, FirmwareChoice[] Choices, string? Stuck = null, FirmwareButtons? Buttons = null, bool? Tested = null);
public record FirmwareFile(string Path, string Name, string Version, long Bytes, string Sha, bool Sure);
public record FirmwareDrive(string Id, string Name, string Path, long Free, bool Locked) { public override string ToString() => Name; }

/// Flash downloads a firmware, checks it, copies it to the card and ejects that. The person then starts it on the player.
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
        var choice = all.Choices[0]; var asksNow = all.Choices.Any(c => c.Ways.Length > 1);  // what's on it now only matters on some players
        FirmwareFile? file = null; FirmwareDrive[] drives = []; string? drive = null, busy = null, wrong = null, steps = null, installed = null;
        double? part = null; bool mine = false, open = true, looking = false, again = false, looked = false, ejected = false, pressed = false; string[] replace = [];  // files there that may be something else, so the person is asked
        var body = new StackPanel { Spacing = 14 }; var foot = new Border(); Action done = () => { };

        FirmwareWay? Way() => choice.Way(now);
        bool CanFlash() => Way() != null && drives.Any(d => d.Id == drive) && (file == null ? choice.Get != null : file.Sure || mine);
        async Task<string?> Run(string what, object ask, Action<System.Text.Json.JsonElement> got) => await Engine.WithFile(Json.Write(ask), "json", f => Engine.Run("firmware.py", App.Store.Folder ?? "", [what, "--list", f], s => stop = s, e =>
        {
            if (e.Str("type") != "progress") { got(e); return; }
            if (busy == null) return;
            busy = e.Str("text"); part = e.Num("total") > 0 ? e.Num("n") / e.Num("total") : null; Fresh();
        }));
        void Reset() { file = null; mine = false; wrong = null; steps = null; ejected = false; pressed = false; replace = []; }
        async Task Ready(string what, object ask)
        {
            Reset(); busy = "Getting started"; part = null; Fresh();
            wrong = await Run(what, ask, e => { if (e.Str("type") == "ready") file = e.As<FirmwareFile>(); });
            busy = null; stop = null; Fresh();
        }
        // everything in one go. It only stops halfway for a file that doesn't say its player, or files on the drive that may be something else
        async Task Go()
        {
            if (!CanFlash() || busy != null) return;
            if (file == null) { await Ready("get", new { model = player.Id, choice = choice.Id, now }); if (file is not { Sure: true }) return; }
            await Put();
        }
        async Task Look()
        {
            if (busy != null || steps != null || Way() == null) return;
            if (looking) { again = true; return; }
            looking = true;
            do
            {
                again = false;
                FirmwareDrive[] l = []; await Run("drives", new { model = player.Id, choice = choice.Id, now }, e => { if (e.Str("type") == "drives") l = e.GetProperty("drives").As<FirmwareDrive[]>() ?? []; });
                if (busy != null || steps != null) break;
                if (again) continue;
                drives = [.. l.Where(d => !Daps.Ignored(d.Id) && (Daps.Owner(d.Id) is not { } o || o.Id == dap.Id))]; looked = true;
                if (drives.All(d => d.Id != drive)) { drive = drives.Length == 1 ? drives[0].Id : null; replace = []; }
                Fresh();
            } while (again);
            looking = false;
        }
        async Task Put()
        {
            if (file == null || drives.FirstOrDefault(d => d.Id == drive) is not { } to) return;
            busy = "Getting started"; part = null; wrong = null; Copying = true; Fresh(); Computer.StayAwake(true);
            string[] there = [];
            try
            {
                wrong = await Run("put", new { model = player.Id, choice = choice.Id, now, file = file.Path, sha = file.Sha, card = to.Path, id = to.Id, replace }, e =>
                {
                    if (e.Str("type") == "there") there = e.Strs("files");
                    if (e.Str("type") == "copied") { steps = e.Str("steps"); pressed = e.TryGetProperty("buttons", out var b) && b.ValueKind == System.Text.Json.JsonValueKind.True; }
                });
            }
            finally { Copying = false; Computer.StayAwake(false); busy = null; stop = null; }
            replace = there;
            if (steps != null) await Eject(); else Fresh();
        }
        async Task Own()
        {
            var got = await window.StorageProvider.OpenFilePickerAsync(new() { Title = $"Choose the {choice.Name} firmware for {player.Name}", FileTypeFilter = [new("Firmware") { Patterns = all.Kind == "shanling" ? ["*.tar", "*.bin", "*.zip"] : ["*.img", "*.IMG", "*.zip", "*.rar"] }, FilePickerFileTypes.All] });
            if (got.Count > 0 && got[0].TryGetLocalPath() is { } p) await Ready("check", new { model = player.Id, choice = choice.Id, now, file = p });
        }
        // the message is copied, since it can be gone by the time the button is clicked
        Control Wrong(string text) => Col(8, Text(text, 12.5, Coral, wrap: true), Button("Report a Problem", () => Bugs.Report(text), "small").LeftSide());
        void Web(string url) => _ = window.Launcher.LaunchUriAsync(new(url));
        Control Box(Kind_ kind, params Control?[] c) => new Border { Background = kind == Kind_.Warn ? Tint : Fill, CornerRadius = R(10), Padding = new(14), Child = Col(8, c) };

        void Fresh()
        {
            body.Children.Clear();
            var free = busy == null; var way = Way();
            if (steps != null)
            {
                var on = $"{choice.Name} is on {drives.FirstOrDefault(d => d.Id == drive)?.Name ?? "the card"}{(busy != null ? ", and it's being ejected" : ejected ? ", and it's ejected" : ". Eject it first")}.";
                if (pressed && all.Buttons is { } b)
                {
                    body.Children.Add(Text(on, 13.5, wrap: true));
                    body.Children.Add(new Border { Background = Fill, CornerRadius = R(12), Padding = new(18), Child = new Grid { ColumnDefinitions = new("180,*"), ColumnSpacing = 24 }.With(Picture(), Col(10, Text(b.Title, 18, wrap: true), Text(b.Text, 13.5, wrap: true)).Middle_().In(1)) });
                }
                else
                {
                    body.Children.Add(Text(on + " Now install it on the player:", 13.5, wrap: true));
                    body.Children.Add(Box(Kind_.Plain, [.. steps.Split('\n').Select((s, i) => (Control)new Grid { ColumnDefinitions = new("26,*") }.With(Text($"{i + 1}.", 13, Amber).Top_(), Text(s, 13, wrap: true).In(1)))]));
                    body.Children.Add(Note("When the player has started with its new firmware, click It's Installed. The app then saves playlists the way that firmware reads them."));
                }
                body.Children.Add(Row(10, Button("If something goes wrong", () => Web(all.Help), "small")));
                if (wrong != null) body.Children.Add(Wrong(wrong));
                foot.Child = Wide(new Panel(), ejected ? null : Button("Eject", Eject).If(free), Button("Not Yet", () => done()), Button("It's Installed", () => { installed = choice.Id; done(); }, "warm"));
                return;
            }
            if (asksNow) body.Children.Add(Line("On it now", Choose("On it now", player.Playlists, f => f.Id == now, f => { now = f.Id; Later(); }).If(free).Wide_()));
            body.Children.Add(Line("Install", Choose("Install", all.Choices, c => c.Id == choice.Id, c => { choice = c; Later(); }).If(free).Wide_()));
            body.Children.Add(Note($"{choice.Note} By {choice.By}."));
            if (way == null)
            {
                body.Children.Add(Box(Kind_.Warn, Text(all.Stuck ?? "This can't be installed over what's on the player now.", 13, wrap: true)));
            }
            else if (!free)
            {
                body.Children.Add(Box(Kind_.Plain, Text(busy!, 13), new ProgressBar { Value = part ?? 0, Maximum = 1, IsIndeterminate = part == null, MinWidth = 0 }.Named("Progress")));
            }
            else
            {
                if (file != null)
                    body.Children.Add(Box(file.Sure ? Kind_.Plain : Kind_.Warn, Row(8, Icon(file.Sure ? "checked" : "warning", 17, file.Sure ? Mint : Amber), Text(file.Sure ? $"{choice.Name}{(file.Version == "" ? "" : " " + file.Version)} is ready and checked" : "This file doesn't say which player it's for", 13.5)),
                        file.Sure ? null : Check($"I got it from {choice.By}'s page for the {player.Name}", mine, on => { mine = on; Later(false); })));
                else if (choice.Get == null)
                    body.Children.Add(Box(Kind_.Plain, Text($"Download it from {choice.By}'s page, then choose the file here. You don't have to unzip it.", 13, wrap: true), Row(10, Button("Open Its Page", () => Web(choice.Page)), Button("Choose the File\u2026", Own))));
                if (drives.Length > 1)
                    body.Children.Add(Line("Put it on", Choose("Put it on", drives, d => d.Id == drive, d => { drive = d.Id; replace = []; Later(false); }).Wide_()));
                else if (drives.Length == 1)
                    body.Children.Add(Box(Kind_.Plain, Row(8, Icon("checked", 17, Mint), Text($"{drives[0].Name} is connected", 13.5))));
                else if (looked)
                    body.Children.Add(Box(Kind_.Plain, Text(way.To == "card" ? $"Plug in your {player.Short} with its memory card in it." : $"Plug in your {player.Short} with its USB cable. It shows up as a drive named {way.To}.", 13, wrap: true), Button("Look Again", Look, "small")));
                if (replace.Length > 0) body.Children.Add(Box(Kind_.Warn, Text($"These files on {drives.FirstOrDefault(d => d.Id == drive)?.Name ?? "the drive"} look like firmware too, and the player could take the wrong one: {string.Join(", ", replace)}. Flash replaces them.", 13, wrap: true)));
                if (all.Tested != true) body.Children.Add(new Grid { ColumnDefinitions = new("26,*") }.With(Icon("warning", 17, Amber).Top_(), Text($"Not yet tested. This app hasn't installed firmware on a real {player.Short} yet.", 13, wrap: true).In(1)));
                body.Children.Add(Note("Your music isn't touched. An older firmware file on the card is replaced. Charge the player first: if an update is interrupted, it may not start any more." + (choice.By is "Shanling" or "Fosi Audio" ? "" : $" {player.Maker} doesn't support this firmware.")));
            }
            if (wrong != null) body.Children.Add(Wrong(wrong));
            var close = Button("Close", () => done()); close.IsCancel = true;
            foot.Child = !free ? Wide(new Panel(), Button("Stop", () => Stop())) : Wide(new Panel(), close, way == null ? null : Button(replace.Length > 0 ? "Replace and Flash" : "Flash", Go, "warm").If(CanFlash()));
        }
        // the box that was clicked is still busy, so the page is made again a moment later
        void Later(bool reset = true) { if (reset) { Reset(); drives = []; drive = null; looked = false; _ = Look(); } Dispatcher.UIThread.Post(Fresh); }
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
        timer.Tick += async (_, _) => { if (!open || busy != null || steps != null) return; var d = await Task.Run(Computer.Drives); if (d == seen) return; seen = d; await Look(); };
        timer.Start();
        try
        {
            await show(close =>
            {
                done = () => { open = false; close(); };
                Fresh(); _ = Look();
                return Col(16, Col(3, Text($"Firmware for {(dap.Name == "" ? player.Name : dap.Name)}", 17, wrap: true), Note("Flash downloads the firmware, checks it, and puts it on your player.")),
                    new ScrollViewer { Content = body, MaxHeight = 460 }, foot);
            }, 560);
        }
        finally { open = false; timer.Stop(); }
        return installed;
    }
    enum Kind_ { Plain, Warn }

    /// The silver Q2 seen from the front, drawn to its proportions (50 by 80 mm), with the two buttons to hold lit up. The same drawing is in Flash.swift.
    static Control Picture()
    {
        static Color C(uint c) => Color.FromUInt32(c);
        static IBrush B(uint c) => new SolidColorBrush(C(c));
        static IBrush G(uint a, uint b) => new LinearGradientBrush { StartPoint = new(0, 0, RelativeUnit.Relative), EndPoint = new(1, 1, RelativeUnit.Relative), GradientStops = { new(C(a), 0), new(C(b), 1) } };
        IBrush light = B(0xFFFFB340), glow = B(0x99FFB340), white = B(0xD9FFFFFF), none = Brushes.Transparent;
        var g = new Canvas { Width = 180, Height = 288, VerticalAlignment = VerticalAlignment.Center };
        void Put(double x, double y, double w, double h, double r, IBrush fill, IBrush? edge = null, double line = 0, Control? inside = null)
        {
            var b = new Border { Width = w, Height = h, CornerRadius = new(r), Background = fill, BorderBrush = edge, BorderThickness = new(line), Child = inside };
            Canvas.SetLeft(b, x); Canvas.SetTop(b, y); g.Children.Add(b);
        }
        void Mark(string path, double x, double y, double size, IBrush color, double line = 2) =>
            Put(x - size / 2, y - size / 2, size, size, 0, none, inside: new Viewbox { Child = new Avalonia.Controls.Shapes.Path { Data = Geometry.Parse(path), Width = 24, Height = 24, Stroke = color, StrokeThickness = line, StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round } });
        Put(0, 0, 180, 288, 45, G(0xFFFBFBFB, 0xFFD6D6D8), B(0xFF9A9A9E), 1.5);
        Put(6, 6, 168, 144, 39, B(0xFF050505));                       // the glass
        Put(11, 11, 158, 134, 34, G(0xFF3A3A3C, 0xFF060606));  // the display
        Put(31, 159, 118, 118, 59, B(0xFF1C1C1E));
        Put(26, 201, 34, 34, 17, light); Put(21, 196, 44, 44, 22, none, glow, 3);
        Put(68, 196, 44, 44, 22, light);
        Put(63, 191, 54, 54, 27, none, glow, 3);
        Mark("M9,5 L4,10 L9,15 M4,10 H15 A4.5,4.5 0 0 1 15,19 H8", 90, 171, 14, white);
        Mark("M11,5 L4,12 L11,19 M20,5 L13,12 L20,19", 43, 218, 16, Brushes.Black, 3);
        Mark("M4,5 L11,12 L4,19 M13,5 L20,12 L13,19", 137, 218, 16, white);
        Mark("M4,5 L11,12 L4,19 M15,5 V19 M20,5 V19", 90, 265, 13, white);
        Avalonia.Automation.AutomationProperties.SetName(g, "The Q2 with the left side of the wheel and the centre button lit up");
        return g;
    }
    static T Middle_<T>(this T c) where T : Layoutable { c.VerticalAlignment = VerticalAlignment.Center; return c; }
    static Control Line(string name, Control c) => new Grid { ColumnDefinitions = new("120,*") }.With(Text(name), c.In(1));
    static T Top_<T>(this T c) where T : Layoutable { c.VerticalAlignment = VerticalAlignment.Top; return c; }
}
