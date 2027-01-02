using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Presenters;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// Two colors that the rest are mixed from: one for a dark page and one for a bright page. In the original style they're the display and the title bar.
public record ColorSet(string Name, int Dark, int Light);

/// One of the three styles the app comes in, with its color palettes.
public record Style_(string Id, string Name, string Note, ColorSet[] Sets);

/// The colors of one theme. A background is one color, two from top to bottom, or four: two for the upper half and two for the lower half.
public record Palette(string Id, string Style, bool Bright, int Amber, int Coral, int Mint, int Text, int Soft, int Faint, int Page, int Side, int Bar, int Raised, int Plate, int OnWarm, int Chosen, int OnChosen)
{
    /// Every color of a theme, mixed from the two of its palette. Theme.swift mixes them the same way for the Mac.
    public static Palette Mixed(string id, ColorSet set)
    {
        int page, side, bar, raised, amber, chosen;
        var seed = id is "light" or "material" ? set.Light : set.Dark;
        switch (id)
        {
            case "light":
                side = Mix(0xDCDFE4, seed, .05); amber = Readable(seed, side, 4.5);
                return new(id, "modern", true, amber, 0xC0301C, 0x1A7F45, 0x16181C, 0x474D57, 0x5F6671, 0xFFFFFF, side, Mix(0xE6E8EB, seed, .03), 0xFFFFFF, 0xFFFFFF, Over(amber), amber, 0xFFFFFF);
            case "material":
                side = Mix(0xFFFFFF, seed, .1); amber = Readable(seed, side, 4.5);
                return new(id, "material", true, amber, 0xB3261E, 0x146C43, 0x1D1B20, 0x49454F, 0x625D69, Mix(0xFFFFFF, seed, .03), side, side, Mix(0xFFFFFF, seed, .06), Mix(0xFFFFFF, seed, .17), Over(amber), Mix(0xFFFFFF, seed, .27), 0x1D1B20);
            case "material-dark":
                page = Mix(0x121114, seed, .05); side = Mix(0x121114, seed, .13); raised = Mix(0x18171B, seed, .16);
                amber = Readable(Mix(seed, 0xFFFFFF, .5), raised, 6); chosen = Mix(0x18171B, seed, .55);
                var plate = Mix(0x18171B, seed, .34);
                while (Contrast(chosen, 0xFFFFFF) < 5) chosen = Mix(chosen, 0, .08);
                while (Contrast(plate, 0xE8E2EB) < 5) plate = Mix(plate, 0, .08);
                return new(id, "material", false, amber, 0xFFB4AB, 0x8AD8B0, 0xE8E2EB, 0xCAC4D0, 0xA39DAA, page, side, side, raised, plate, Over(amber), chosen, 0xFFFFFF);
            case "retro":
                bar = Readable(set.Light, 0xFFFFFF, 4.5); side = Mix(0x31323F, bar, .12);
                return new(id, "original", false, Readable(set.Dark, side, 5), 0xFFA07A, 0x19E84F, 0xF2F5F3, 0xC9D3CC, 0x9AA59E, 0x06070B, side, bar, side, 0xC6CAD6, 0xFFFFFF, Mix(bar, 0, .1), 0xFFFFFF);
            default:
                side = Mix(0x1B1A20, seed, .03); raised = 0x29272E; amber = Readable(seed, raised, 5);
                return new("dark", "modern", false, amber, 0xFF6B61, 0x6BD9A6, 0xF4F3F6, 0xB4B2BD, 0x918F9B, 0x131217, side, side, raised, 0x3A3841, Over(amber), Mix(side, amber, .26), 0xFFFFFF);
        }
    }
    static int Over(int c) => Contrast(c, 0xFFFFFF) >= 4.5 ? 0xFFFFFF : 0x131217;

    public static int Mix(int a, int b, double t) => new[] { 16, 8, 0 }.Aggregate(0, (n, s) => n | (int)Math.Round((a >> s & 255) * (1 - t) + (b >> s & 255) * t, MidpointRounding.AwayFromZero) << s);
    /// How bright a color looks, and how well two of them can be told apart, the way web accessibility measures it. Words need 4.5.
    static double Light(int c) { double P(int s) { var v = (c >> s & 255) / 255.0; return v <= .04045 ? v / 12.92 : Math.Pow((v + .055) / 1.055, 2.4); } return .2126 * P(16) + .7152 * P(8) + .0722 * P(0); }
    public static double Contrast(int a, int b) { double x = Light(a), y = Light(b); return (Math.Max(x, y) + .05) / (Math.Min(x, y) + .05); }
    /// The color, darker on a bright page or lighter on a dark one until it can be read there. That's what lets people choose any color.
    public static int Readable(int c, int back, double least)
    {
        var to = Light(back) > .18 ? 0 : 0xFFFFFF;
        for (var i = 0; i <= 25; i++) if (Mix(c, to, i / 25.0) is var x && Contrast(x, back) >= least) return x;
        return to;
    }

    // the original style: its title and task bars, its panels, its buttons and the green of the Start button
    public int[] BarColors => Style == "original" ? [Mix(Bar, 0xFFFFFF, .22), Mix(Bar, 0, .03), Mix(Bar, 0, .09), Mix(Bar, 0, .36)] : [Bar];
    public int[] SideColors => Style == "original" ? [Mix(Side, 0xFFFFFF, .1), Mix(Side, 0, .18)] : [Side];
    public int[] RaisedColors => Style == "original" ? SideColors : [Raised];
    public int[] PlateColors => Style == "original" ? [0xE4E7EE, 0xA9AFBF] : [Plate];
    public int[] WarmColors => Style == "original" ? [0x6DBB62, 0x2F8234, 0x2A7C2F, 0x1D6324] : [Amber];
}

/// How the app looks: a style, its light or dark page, and its colors. The brushes in Ui stay the same objects and only change color, so everything on screen follows at once.
public static class Look
{
    public static readonly Style_[] Styles =
    [
        new("modern", "Modern", "Clean and quiet, on a dark page or a white one like the iTunes of old", [new("Classic", 0xFFB045, 0x1B62C8), new("Rose", 0xFF8FA3, 0xB3264E), new("Teal", 0x4FD1C5, 0x0B6E69)]),
        new("material", "Material You", "Soft colors and round shapes, like Android", [new("Violet", 0x6750A4, 0x6750A4), new("Sage", 0x386A20, 0x386A20), new("Ocean", 0x00639B, 0x00639B)]),
        new("original", "Original", "Winamp on Windows XP: title bars, a glowing display and square buttons. Always dark.", [new("Blue", 0x19E84F, 0x1F5AD6), new("Olive", 0xFFC23A, 0x66763C), new("Silver", 0x6CC8FF, 0x6A708C)]),
    ];
    public static readonly string[] All = ["dark", "light", "material", "material-dark", "retro"];
    public static Palette Now { get; private set; } = Of("dark");
    public static bool Retro => Now.Id == "retro";
    public static bool Material => Now.Style == "material";
    /// Buttons are drawn as plates everywhere but in the dark theme.
    public static bool Plates => Now.Id != "dark";
    static bool bright;  // the page to go back to after the original style, which is always dark
    static List<Style>? styles;

    static string Id(string style, bool bright) => style switch { "original" => "retro", "material" => bright ? "material" : "material-dark", _ => bright ? "light" : "dark" };
    static Style_ StyleOf(string id) => Styles[id == "retro" ? 2 : id.StartsWith("material") ? 1 : 0];
    /// The place of the palette in its style's list. One past the end is the person's own color.
    static int Pick(Style_ s) => Math.Clamp(Settings.Now.Palettes.GetValueOrDefault(s.Id), 0, s.Sets.Length);
    static int Own(Style_ s) => Settings.Now.OwnColors.GetValueOrDefault(s.Id, 0xC2562D);
    static Palette Of(string id) { var s = StyleOf(id); var i = Pick(s); return Palette.Mixed(id, i < s.Sets.Length ? s.Sets[i] : new("Your color", Own(s), Own(s))); }
    public static void SetPalette(int i, bool save = true) { Settings.Now.Palettes[StyleOf(Now.Id).Id] = i; Set(Now.Id, save); }
    public static void SetOwn(int color, bool save = true) { var s = StyleOf(Now.Id); Settings.Now.OwnColors[s.Id] = color; SetPalette(s.Sets.Length, save); }

    public static void Set(string id, bool save = true)
    {
        Now = Of(All.Contains(id) ? id : "dark");
        if (!Retro) bright = Now.Bright;
        void C(IBrush b, int c, byte alpha = 255) => ((SolidColorBrush)b).Color = Hue(c, alpha);
        var veil = Now.Bright ? 0 : 0xFFFFFF;
        C(Amber, Now.Amber); C(Coral, Now.Coral); C(Mint, Now.Mint); C(Bright, Now.Text); C(Soft, Now.Soft); C(Faint, Now.Faint); C(Line, veil, (byte)(Retro ? 77 : Now.Id == "light" ? 51 : 31)); C(Fill, veil, (byte)(Retro ? 26 : 16));
        C(OnWarm, Now.OnWarm); C(Chosen, Now.Id == "light" ? 0xFFFFFF : Now.Chosen); C(Badge, Now.Bright ? Now.Page : 0, (byte)(Now.Bright ? 0xF2 : 0xC0)); C(Picked, Now.Chosen); C(OnPicked, Now.OnChosen); C(PlateText, Retro ? 0x16181C : Now.Text); C(Tint, Now.Amber, 0x24); C(Drop, Now.Amber, 0x59);
        Paint(Back, [Now.Page]); Paint(Side, Now.SideColors); Paint(BarBack, Now.BarColors); Paint(Raised, Now.RaisedColors); Paint(Plate, Now.PlateColors); Paint(Warm, Now.WarmColors);
        if (Application.Current is { } app)
        {
            app.RequestedThemeVariant = Now.Bright ? ThemeVariant.Light : ThemeVariant.Dark;
            if (app.Styles.OfType<FluentTheme>().FirstOrDefault() is { } fluent) fluent.Palettes[Now.Bright ? ThemeVariant.Light : ThemeVariant.Dark] = new ColorPaletteResources { Accent = Hue(Now.Amber), RegionColor = Hue(Now.Page) };
            if (styles != null) app.Styles.RemoveAll(styles);
            app.Styles.AddRange(styles = [.. Ui.Styles()]);
        }
        if (save) { Settings.Now.Theme = Now.Id; Settings.Now.Save(); }
        App.Changed();
    }

    public static Color Hue(int c, byte alpha = 255) => new(alpha, (byte)(c >> 16), (byte)(c >> 8), (byte)c);
    static readonly double[] halves = [0, .49, .5, 1];
    static void Paint(IBrush b, int[] c)
    {
        var stops = ((LinearGradientBrush)b).GradientStops;
        for (var i = 0; i < 4; i++) { stops[i].Color = Hue(c.Length == 4 ? c[i] : c.Length == 2 ? c[i < 2 ? 0 : 1] : c[0]); stops[i].Offset = c.Length == 2 ? i < 2 ? 0 : 1 : halves[i]; }
    }
    public static LinearGradientBrush Gradient() => new() { StartPoint = RelativePoint.TopLeft, EndPoint = new(0, 1, RelativeUnit.Relative), GradientStops = { new(default, 0), new(default, .49), new(default, .5), new(default, 1) } };
    static IBrush Painted(int[] c) { var b = Gradient(); Paint(b, c); return b; }

    // ---------- shapes ----------
    public static CornerRadius R(double r) => new(Retro ? Math.Min(r, 2) : Material && r < 20 ? r * 1.6 : r);
    /// The light and dark edges that make the original style's buttons stand out.
    public static readonly IBrush Bevel = new LinearGradientBrush { StartPoint = RelativePoint.TopLeft, EndPoint = new(0, 1, RelativeUnit.Relative), GradientStops = { new(Color.Parse("#FFFFFF"), 0), new(Color.Parse("#70FFFFFF"), .45), new(Color.Parse("#90000000"), .55), new(Color.Parse("#000000"), 1) } };
    public static IBrush Edge => Retro ? Bevel : Material ? Brushes.Transparent : Line;

    // ---------- settings ----------
    public static Control Page(Action close)
    {
        var cards = new Part(() => Now, () =>
        {
            var g = new Grid { ColumnDefinitions = new("*,*,*"), ColumnSpacing = 18 };
            foreach (var (s, i) in Styles.Select((s, i) => (s, i)))
            {
                var on = s.Id == Now.Style; var id = Id(s.Id, bright);
                var b = Button(Col(9, new Border { BorderThickness = new(3), BorderBrush = on ? Amber : Line, CornerRadius = new(11), Child = Sample(Of(id)) },
                    Row(8, Icon(on ? "chosen" : "ring", 16, on ? Amber : Soft), Text(s.Name, 14, bold: on)), Text(s.Note, 12, Soft, wrap: true)), () => Set(id), "plain").Named(s.Name + (on ? ", chosen" : ""));
                b.HorizontalAlignment = HorizontalAlignment.Stretch; b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.VerticalAlignment = VerticalAlignment.Top;
                g.Children.Add(b.In(i));
            }
            return g;
        });
        var colors = new Part(() => Now, () =>
        {
            var s = StyleOf(Now.Id); var pick = Pick(s);
            Control Line_(string name, params Control[] c) => new Grid { ColumnDefinitions = new("76,*") }.With(Text(name), Row(10, c).In(1));
            return Col(12, s.Id == "original" ? null : Line_("Page", Choice("Light", null, Now.Bright, () => Set(Id(s.Id, true))), Choice("Dark", null, !Now.Bright, () => Set(Id(s.Id, false)))),
                Line_("Colors", [.. s.Sets.Select((x, i) => Choice(x.Name, s.Id == "original" || Now.Bright ? x.Light : x.Dark, pick == i, () => SetPalette(i))), Choice("Your color", Own(s), pick == s.Sets.Length, () => SetPalette(s.Sets.Length))]));
        });
        // apart from the rest, which is drawn again with every color while the slider moves
        var own = new Part(() => (Now.Style, Pick(StyleOf(Now.Id)) == StyleOf(Now.Id).Sets.Length), () => Pick(StyleOf(Now.Id)) == StyleOf(Now.Id).Sets.Length ? Mixer(Own(StyleOf(Now.Id))) : null);
        var done = Button("Done", close, "warm"); done.IsCancel = true; done.HorizontalAlignment = HorizontalAlignment.Right;
        var share = Usage.Available ? new Part(() => Now, () => Col(18, Divider(), Switch("Share which features you use", Usage.What, Settings.Now.ShareUsage == true, Usage.Answer))) : null;
        App.Themed = () => { cards.Update(); colors.Update(); own.Update(); share?.Update(); };
        return Col(18, Text("Appearance", 18), cards, Divider(), colors, own, share, done);
    }

    static Control Choice(string name, int? dot, bool on, Action pick)
    {
        var words = Text(name, 13, on ? OnPicked : null, bold: on);
        var b = Button(new Border { Background = on ? Picked : Fill, CornerRadius = R(20), Padding = new(13, 7), Child = Row(8, dot is { } d ? new Border { Width = 16, Height = 16, CornerRadius = new(8), Background = new SolidColorBrush(Hue(d)), BorderBrush = on ? OnPicked : Line, BorderThickness = new(on ? 2 : 1) } : null, words) }, pick, "plain").Named(name + (on ? ", chosen" : ""));
        b.Padding = new(0);
        return b;
    }

    /// A color of one's own: a slider through the rainbow, or its code.
    static Control Mixer(int start)
    {
        var rainbow = new LinearGradientBrush { StartPoint = RelativePoint.TopLeft, EndPoint = new(1, 0, RelativeUnit.Relative) };
        for (var i = 0; i <= 6; i++) rainbow.GradientStops.Add(new(new HsvColor(1, i * 60 % 360, .75, .85).ToRgb(), i / 6.0));
        var slider = new Slider { Minimum = 0, Maximum = 359, Width = 300, Value = Hue(start).ToHsv().H, VerticalAlignment = VerticalAlignment.Center }.Named("Color");
        var code = new TextBox { Width = 110, Text = $"#{start:X6}", MaxLength = 7, VerticalAlignment = VerticalAlignment.Center }.Named("Color code");
        var typing = false; var turn = 0;
        slider.ValueChanged += async (_, _) =>
        {
            if (typing) return;
            var c = new HsvColor(1, slider.Value, .75, .76).ToRgb(); var rgb = c.R << 16 | c.G << 8 | c.B; var mine = ++turn;
            typing = true; code.Text = $"#{rgb:X6}"; typing = false;
            await Task.Delay(60);  // the window is drawn again for each color, so wait for the slider to slow down
            if (mine == turn) SetOwn(rgb);
        };
        code.TextChanged += (_, _) =>
        {
            if (typing || (code.Text ?? "").Trim().TrimStart('#') is not { Length: 6 } t || !int.TryParse(t, System.Globalization.NumberStyles.HexNumber, null, out var rgb)) return;
            turn++; typing = true; slider.Value = Hue(rgb).ToHsv().H; typing = false; SetOwn(rgb);
        };
        return new Grid { ColumnDefinitions = new("76,*") }.With(Row(14, new Panel().With(new Border { Height = 8, CornerRadius = new(4), Background = rainbow, Margin = new(0, 14, 0, 0), VerticalAlignment = VerticalAlignment.Bottom }, slider), code).In(1));
    }

    /// A small drawing of the window in a theme.
    static Control Sample(Palette p)
    {
        IBrush B(int c, byte alpha = 255) => new SolidColorBrush(Hue(c, alpha));
        var cut = p.Id == "retro"; var g = new Canvas { Width = 200, Height = 124, Background = B(p.Page) };
        void Put(double x, double y, double w, double h, IBrush b, double r = 0)
        {
            var c = new Border { Width = w, Height = h, Background = b, CornerRadius = new(cut ? 0 : r) };
            Canvas.SetLeft(c, x); Canvas.SetTop(c, y); g.Children.Add(c);
        }
        Put(0, 0, 54, 124, Painted(p.SideColors));
        if (cut) Put(0, 0, 200, 9, Painted(p.BarColors));
        for (var i = 0; i < 5; i++) Put(9, 15 + i * 12, i == 1 ? 36 : 29, 4, B(i == 1 ? p.Amber : p.Faint), 1);
        int[] covers = [0x5B7FA8, 0xA85B6E, 0x5F9E78, 0x8F78B4, 0xB48C4F, 0x4F9AA0];
        for (var i = 0; i < 6; i++) Put(67 + i % 3 * 42, 14 + i / 3 * 41, 34, 34, B(covers[i]), p.Style == "material" ? 11 : 7);
        if (cut) for (var i = 0; i < 11; i++) Put(67 + i * 6.8, 103, 5, 7, B(p.Amber, (byte)(i < 8 ? 255 : 50)));
        else Put(67, 105, 74, 4, B(p.Faint), 2);
        Put(150, 100, 36, 13, Painted(p.WarmColors), 6);
        return new Viewbox { Child = new Border { Child = g, CornerRadius = new(8), ClipToBounds = true }, Stretch = Stretch.Uniform };
    }
}

/// The progress bar of the original style: a row of lamps, green to red.
public class Lamps : Control
{
    public double Value { get; init; }
    public Lamps() { Height = 9; ClipToBounds = true; }
    public override void Render(DrawingContext d)
    {
        var n = Math.Max(1, (int)(Bounds.Width / 8));
        for (var i = 0; i < n; i++)
        {
            var at = i / (double)n; var c = Color.Parse(at < .7 ? "#19E84F" : at < .88 ? "#FFD23F" : "#FF7A4D");
            d.FillRectangle(new SolidColorBrush(c, at < Value ? 1 : .15), new Rect(i * 8, 0, 6, 9));
        }
    }
}
