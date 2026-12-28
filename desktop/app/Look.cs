using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Presenters;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// The colors of one theme. A background is four colors from top to bottom: two for the upper half and two for the lower half, which is what makes glass.
public record Palette(string Id, string Name, string Note, bool Bright, string Amber, string Coral, string Mint, string Text, string Soft, string Faint, string Line, string Fill,
    string[] Back, string[] Side, string[] Bar, string[] Raised, string[] Plate, string[] Warm, string OnWarm, string Chosen, string Badge);

/// Which theme the app wears. The brushes in Ui stay the same objects and only change color, so everything on screen follows at once.
public static class Look
{
    public static readonly Palette[] All =
    [
        new("dark", "Dark", "Warm colors on near black", false, "#FFB045", "#FF6B61", "#6BD9A6", "#F4F3F6", "#A9A7B2", "#85838F", "#1FFFFFFF", "#0FFFFFFF",
            ["#131217"], ["#1B1A20"], ["#1B1A20"], ["#212128"], ["#33FFFFFF"], ["#FFB045"], "#131217", "#33FFFFFF", "#B8000000"),
        new("light", "Light", "White, silver and blue, like the iTunes of old", true, "#1B62C8", "#C0301C", "#1A7F45", "#16181C", "#474D57", "#646B77", "#33000000", "#10000000",
            ["#FFFFFF"], ["#D6DDE6"], ["#E3E6EA"], ["#FFFFFF"], ["#FFFFFF"], ["#2467D0"], "#FFFFFF", "#FFFFFF", "#F2FFFFFF"),
        new("material", "Material You", "Soft violet, bold words and round shapes, like Android", true, "#6750A4", "#B3261E", "#146C43", "#1D1B20", "#49454F", "#67626F", "#FFCAC4D0", "#146750A4",
            ["#FEF7FF"], ["#F0E9F7"], ["#F0E9F7"], ["#F7F2FA"], ["#E8DEF8"], ["#6750A4"], "#FFFFFF", "#D9C9F5", "#F2FEF7FF"),
        new("retro", "Retro", "Winamp on Windows XP: blue title bars, a green and black display, and square buttons", false, "#19E84F", "#FFA07A", "#19E84F", "#F2F5F3", "#C9D3CC", "#9AA59E", "#4DFFFFFF", "#1AFFFFFF",
            ["#06070B"], ["#41425C", "#29293D"], ["#3F7FEC", "#1D56D2", "#1A4FC8", "#103A96"], ["#3B3C54", "#29293D"], ["#E4E7EE", "#A9AFBF"],
            ["#6DBB62", "#2F8234", "#2A7C2F", "#1D6324"], "#FFFFFF", "#2B55CC", "#E0000000"),
    ];
    public static Palette Now { get; private set; } = All[0];
    public static bool Retro => Now.Id == "retro";
    public static bool Material => Now.Id == "material";
    static List<Style>? styles;

    public static void Set(string id, bool save = true)
    {
        Now = All.FirstOrDefault(p => p.Id == id) ?? All[0];
        void C(IBrush b, string c, byte? alpha = null) { var x = Color.Parse(c); ((SolidColorBrush)b).Color = alpha is { } a ? new(a, x.R, x.G, x.B) : x; }
        C(Amber, Now.Amber); C(Coral, Now.Coral); C(Mint, Now.Mint); C(Bright, Now.Text); C(Soft, Now.Soft); C(Faint, Now.Faint); C(Line, Now.Line); C(Fill, Now.Fill);
        C(OnWarm, Now.OnWarm); C(Chosen, Now.Chosen); C(Badge, Now.Badge); C(Picked, Retro ? "#2B55CC" : Now.Amber, Retro ? (byte)0xFF : (byte)0x40); C(PlateText, Retro ? "#16181C" : Now.Text); C(Tint, Now.Amber, 0x24); C(Drop, Now.Amber, 0x59);
        Paint(Back, Now.Back); Paint(Side, Now.Side); Paint(BarBack, Now.Bar); Paint(Raised, Now.Raised); Paint(Plate, Now.Plate);
        Paint(Warm, Now.Warm);
        ((LinearGradientBrush)Warm).EndPoint = new(Now.Warm.Length == 4 ? 0 : 1, 1, RelativeUnit.Relative);
        if (Application.Current is { } app)
        {
            app.RequestedThemeVariant = Now.Bright ? ThemeVariant.Light : ThemeVariant.Dark;
            if (app.Styles.OfType<FluentTheme>().FirstOrDefault() is { } fluent) fluent.Palettes[Now.Bright ? ThemeVariant.Light : ThemeVariant.Dark] = new ColorPaletteResources { Accent = Color.Parse(Now.Amber), RegionColor = Color.Parse(Now.Back[0]) };
            if (styles != null) app.Styles.RemoveAll(styles);
            app.Styles.AddRange(styles = [.. Ui.Styles()]);
        }
        if (save) { Settings.Now.Theme = Now.Id; Settings.Now.Save(); }
        App.Changed();
    }

    static readonly double[] halves = [0, .49, .5, 1];
    static void Paint(IBrush b, string[] c)
    {
        var stops = ((LinearGradientBrush)b).GradientStops;
        for (var i = 0; i < 4; i++) { stops[i].Color = Color.Parse(c.Length == 4 ? c[i] : c.Length == 2 ? c[i < 2 ? 0 : 1] : c[0]); stops[i].Offset = c.Length == 2 ? i < 2 ? 0 : 1 : halves[i]; }
    }
    public static LinearGradientBrush Gradient() => new() { StartPoint = RelativePoint.TopLeft, EndPoint = new(0, 1, RelativeUnit.Relative), GradientStops = { new(default, 0), new(default, .49), new(default, .5), new(default, 1) } };
    public static IBrush Painted(string[] c) { var b = Gradient(); Paint(b, c); return b; }

    // ---------- shapes ----------
    public static CornerRadius R(double r) => new(Retro ? Math.Min(r, 2) : Material && r < 20 ? r * 1.6 : r);
    /// The light and dark edges that make the retro theme's buttons stand out.
    public static readonly IBrush Bevel = new LinearGradientBrush { StartPoint = RelativePoint.TopLeft, EndPoint = new(0, 1, RelativeUnit.Relative), GradientStops = { new(Color.Parse("#FFFFFF"), 0), new(Color.Parse("#70FFFFFF"), .45), new(Color.Parse("#90000000"), .55), new(Color.Parse("#000000"), 1) } };
    public static IBrush Edge => Retro ? Bevel : Material ? Brushes.Transparent : Line;

    // ---------- settings ----------
    public static Control Page(Action close)
    {
        var cards = new Part(() => Now, () =>
        {
            var g = new Grid { ColumnDefinitions = new("*,*,*,*"), ColumnSpacing = 16 };
            foreach (var (p, i) in All.Select((p, i) => (p, i)))
            {
                var on = p == Now;
                var b = Button(Col(9, new Border { BorderThickness = new(3), BorderBrush = on ? Amber : Line, CornerRadius = new(11), Child = Sample(p) },
                    Row(8, Icon(on ? "chosen" : "ring", 16, on ? Amber : Soft), Text(p.Name, 13.5, medium: true)), Text(p.Note, 11.5, Soft, wrap: true)), () => Set(p.Id), "plain").Named(p.Name + (on ? ", chosen" : ""));
                b.HorizontalAlignment = HorizontalAlignment.Stretch; b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.VerticalAlignment = VerticalAlignment.Top;
                g.Children.Add(b.In(i));
            }
            return g;
        });
        var done = Button("Done", close, "warm"); done.IsCancel = true; done.HorizontalAlignment = HorizontalAlignment.Right;
        App.Themed = cards.Update;
        return Col(18, Text("Appearance", 17, bold: true), cards, done);
    }

    /// A small drawing of the window in a theme.
    static Control Sample(Palette p)
    {
        IBrush B(string c) => new SolidColorBrush(Color.Parse(c));
        var cut = p.Id == "retro"; var g = new Canvas { Width = 200, Height = 124, Background = Painted(p.Back) };
        void Put(double x, double y, double w, double h, IBrush b, double r = 0)
        {
            var c = new Border { Width = w, Height = h, Background = b, CornerRadius = new(cut ? 0 : r) };
            Canvas.SetLeft(c, x); Canvas.SetTop(c, y); g.Children.Add(c);
        }
        Put(0, 0, 54, 124, Painted(p.Side));
        if (cut) Put(0, 0, 200, 7, Painted(p.Bar));
        for (var i = 0; i < 5; i++) Put(9, 11 + i * 12, i == 1 ? 36 : 29, 4, B(i == 1 ? p.Amber : p.Faint), 1);
        string[] covers = ["#5B7FA8", "#A85B6E", "#5F9E78", "#8F78B4", "#B48C4F", "#4F9AA0"];
        for (var i = 0; i < 6; i++) Put(67 + i % 3 * 42, 11 + i / 3 * 42, 34, 34, B(covers[i]), p.Id == "material" ? 11 : 7);
        if (cut) for (var i = 0; i < 11; i++) Put(67 + i * 6.8, 101, 5, 7, B(i < 7 ? "#19E84F" : i < 8 ? "#FFD23F" : "#30FFD23F"));
        else Put(67, 103, 74, 4, B(p.Faint), 2);
        Put(150, 98, 36, 13, Painted(p.Warm), 6);
        return new Viewbox { Child = new Border { Child = g, CornerRadius = new(8), ClipToBounds = true }, Stretch = Stretch.Uniform };
    }
}

/// The progress bar of the retro theme: a row of lamps, green to red.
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
