using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Presenters;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Documents;
using Avalonia.Controls.Shapes;
using Avalonia.Controls.Templates;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.Threading;
using Path = Avalonia.Controls.Shapes.Path;

namespace DAPtimizer;

/// A piece of the window that is made again only when its key changes.
public class Part : Decorator
{
    static readonly Stack<Part> making = new();
    readonly Func<object?> key;
    readonly Func<Control?> make;
    readonly List<Part> inside = [];
    object? last;
    bool made;

    public Part(Func<object?> key, Func<Control?> make)
    {
        this.key = key; this.make = make;
        if (making.TryPeek(out var outer)) outer.inside.Add(this);
        Update();
    }

    public virtual void Update()
    {
        var k = key();
        if (made && Equals(k, last)) { foreach (var p in inside.ToArray()) p.Update(); return; }
        last = k; made = true;
        inside.Clear();
        making.Push(this);
        try { Child = make(); } finally { making.Pop(); }
    }

    /// Makes a control that lives as long as the window, collecting the parts inside it.
    public static (Control Control, Action Update) Root(Func<object?> key, Func<Control> make) { var p = new Part(key, make); return (p, p.Update); }
}

/// A long list that only makes the rows on screen. Keeps its place when the rows change.
public class RowList : ListBox
{
    protected override Type StyleKeyOverride => typeof(ListBox);
    public RowList()
    {
        Background = Brushes.Transparent; BorderThickness = new(0); Padding = new(12, 8);
        Classes.Add("rows");
        ItemTemplate = new FuncDataTemplate<Func<Control>>((f, _) => f?.Invoke(), false);
    }
    public void Show(IEnumerable<Func<Control>> rows)
    {
        var at = Scroll?.Offset ?? default;
        ItemsSource = rows.ToArray();
        if (at.Y > 0) Dispatcher.UIThread.Post(() => { if (Scroll is ScrollViewer s) s.Offset = at; }, DispatcherPriority.Loaded);
    }
}

public static class Ui
{
    // The colors come from the theme, see Look.cs
    static SolidColorBrush B() => new();
    public static readonly IBrush Amber = B(), Coral = B(), Mint = B(), Bright = B(), Soft = B(), Faint = B(), Line = B(), Fill = B(), OnWarm = B(), Chosen = B(), Badge = B(), Picked = B(), OnPicked = B(), PlateText = B(), Tint = B(), Drop = B(), Clear = Brushes.Transparent;
    public static readonly IBrush Back = Look.Gradient(), Side = Look.Gradient(), BarBack = Look.Gradient(), Raised = Look.Gradient(), Plate = Look.Gradient(), Warm = Look.Gradient();
    public static CornerRadius R(double r) => Look.R(r);

    // ---------- icons, drawn for this app on a 24 by 24 grid ----------
    static readonly Dictionary<string, string> icons = new()
    {
        ["note"] = "M9,18 V5 L20,3 V16 M9,18 A2.7,2.7 0 1 1 8.99,17.9 M20,16 A2.7,2.7 0 1 1 19.99,15.9",
        ["health"] = "M3,12 H7 L10,5 L14,19 L17,12 H21",
        ["wand"] = "M4,20 L14,10 M12.5,8.5 L15.5,11.5 M18,3 L18,7 M16,5 L20,5 M20,12 L20,15 M18.5,13.5 L21.5,13.5 M9,3 L9,6 M7.5,4.5 L10.5,4.5",
        ["check"] = "M5,12.5 L10,17.5 L19,7", ["checked"] = "M12,3 A9,9 0 1 1 11.99,3 Z M8,12.3 L11,15.3 L16,9.3",
        ["warning"] = "M12,4 L21.5,20 L2.5,20 Z M12,10 L12,14.5 M12,17 L12,17.3", ["minus"] = "M12,3 A9,9 0 1 1 11.99,3 Z M8,12 L16,12",
        ["grid"] = "M4,4 H10 V10 H4 Z M14,4 H20 V10 H14 Z M4,14 H10 V20 H4 Z M14,14 H20 V20 H14 Z", ["sync"] = "M4,11 A8,8 0 0 1 18.5,7 M19,3 V7.5 H14.5 M20,13 A8,8 0 0 1 5.5,17 M5,21 V16.5 H9.5",
        ["plus"] = "M12,5 V19 M5,12 H19", ["add"] = "M12,3 A9,9 0 1 1 11.99,3 Z M12,8 V16 M8,12 H16", ["import"] = "M12,3 V14 M7.5,9.5 L12,14 L16.5,9.5 M4,16 V20 H20 V16",
        ["list"] = "M4,6 H15 M4,11 H15 M4,16 H10 M18,18 V8 L21,9.5 M18,18 A2.3,2.3 0 1 1 17.99,17.9", ["picture"] = "M3,5 H21 V19 H3 Z M3,16 L9,11 L14,15.5 L17,13 L21,16.5 M15.5,9 A1.2,1.2 0 1 1 15.49,9",
        ["person"] = "M12,4 A3.8,3.8 0 1 1 11.99,4 Z M4.5,20.5 C5,15.5 8,14 12,14 C16,14 19,15.5 19.5,20.5", ["tag"] = "M3,4 H11.5 L21,13.5 L13.5,21 L3,11.5 Z M7.5,8 L7.6,8.1",
        ["volume"] = "M3,9.5 H7 L12,5 V19 L7,14.5 H3 Z M15.5,9 A4.5,4.5 0 0 1 15.5,15 M18,6 A8.5,8.5 0 0 1 18,18", ["info"] = "M12,3 A9,9 0 1 1 11.99,3 Z M12,11 V16.5 M12,7.5 V7.8",
        ["undo"] = "M8,4 L4,8 L8,12 M4,8 H14 A5.5,5.5 0 0 1 14,19 H9", ["refresh"] = "M20,12 A8,8 0 1 1 17,5.8 M17.5,2.5 V6.5 H13.5", ["search"] = "M10.5,4 A6.5,6.5 0 1 1 10.49,4 Z M15.5,15.5 L20.5,20.5",
        ["disc"] = "M12,3 A9,9 0 1 1 11.99,3 Z M12,9.8 A2.2,2.2 0 1 1 11.99,9.8 Z", ["down"] = "M6,9 L12,15 L18,9", ["right"] = "M9,6 L15,12 L9,18", ["close"] = "M6,6 L18,18 M18,6 L6,18",
        ["trash"] = "M4,7 H20 M9,7 V4 H15 V7 M6,7 L7,20 H17 L18,7 M10,11 V16.5 M14,11 V16.5", ["lock"] = "M6,11 H18 V20 H6 Z M8.5,11 V8 A3.5,3.5 0 0 1 15.5,8 V11", ["folder"] = "M3,6 H9.5 L11.5,8.5 H21 V19 H3 Z",
        ["drive"] = "M4,14 L6.5,5 H17.5 L20,14 M4,14 H20 V19 H4 Z M16,16.5 L16.3,16.5", ["headphones"] = "M4,17 V12 A8,8 0 0 1 20,12 V17 M4,14 H7.5 V20 H4 Z M16.5,14 H20 V20 H16.5 Z",
        ["people"] = "M9,5 A3.3,3.3 0 1 1 8.99,5 Z M2.5,19.5 C3,15.5 5.5,14 9,14 C12.5,14 15,15.5 15.5,19.5 M15.5,5.3 A3.2,3.2 0 0 1 15.5,11.3 M17.5,14.3 C20,15 21.2,16.8 21.5,19.5",
        ["hand"] = "M8,13 V6 A1.5,1.5 0 0 1 11,6 V11 M11,10 V4.5 A1.5,1.5 0 0 1 14,4.5 V11 M14,10.5 V6 A1.5,1.5 0 0 1 17,6 V14 C17,18.5 15,20.5 11.5,20.5 C8.5,20.5 7,19 4.5,14.5 A1.5,1.5 0 0 1 7,13 L8,14.2",
        ["gear"] = "M12,8.6 A3.4,3.4 0 1 1 11.99,8.6 Z M12,2.8 V5.4 M12,18.6 V21.2 M2.8,12 H5.4 M18.6,12 H21.2 M5.5,5.5 L7.3,7.3 M16.7,16.7 L18.5,18.5 M18.5,5.5 L16.7,7.3 M7.3,16.7 L5.5,18.5 M12,5.4 A6.6,6.6 0 1 1 11.99,5.4 Z",
        ["gather"] = "M3,12 V20 H21 V12 M12,3 V15 M8.5,11.5 L12,15 L15.5,11.5 M4,4 L8,8 M20,4 L16,8", ["ring"] = "M12,3 A9,9 0 1 1 11.99,3 Z", ["chosen"] = "M12,3 A9,9 0 1 1 11.99,3 Z M12,9 A3,3 0 1 1 11.99,9 Z M12,11 A1,1 0 1 1 11.99,11 Z",
        // a small player with a check, a minus or an arrow going in, the same as DapMark on the Mac
        ["dap on"] = "M12,21.5 H5 A2,2 0 0 1 3,19.5 V4.5 A2,2 0 0 1 5,2.5 H13 A2,2 0 0 1 15,4.5 V12.5 M6,5.5 H12 V10.5 H6 Z M9,13.5 A2,2 0 1 1 8.99,13.5 Z M14.5,18.5 L17,21 L22,15.5", ["dap off"] = "M12,21.5 H5 A2,2 0 0 1 3,19.5 V4.5 A2,2 0 0 1 5,2.5 H13 A2,2 0 0 1 15,4.5 V12.5 M6,5.5 H12 V10.5 H6 Z M9,13.5 A2,2 0 1 1 8.99,13.5 Z M15.5,18.5 H21.5", ["dap waiting"] = "M12,21.5 H5 A2,2 0 0 1 3,19.5 V4.5 A2,2 0 0 1 5,2.5 H13 A2,2 0 0 1 15,4.5 V12.5 M6,5.5 H12 V10.5 H6 Z M9,13.5 A2,2 0 1 1 8.99,13.5 Z M18.5,14 V21.5 M15.5,18.5 L18.5,21.5 L21.5,18.5",
        ["sliders"] = "M4,7 H12 M18,7 H20 M15,4.5 A2.5,2.5 0 1 1 14.99,4.5 Z M4,17 H6 M12,17 H20 M9,14.5 A2.5,2.5 0 1 1 8.99,14.5 Z", ["up"] = "M6,15 L12,9 L18,15",
        ["switches"] = "M7,4 H17 A3,3 0 0 1 17,10 H7 A3,3 0 0 1 7,4 Z M7,7 L7.1,7 M7,14 H17 A3,3 0 0 1 17,20 H7 A3,3 0 0 1 7,14 Z M17,17 L17.1,17",
    };
    public static Control Icon(string name, double size = 16, IBrush? brush = null, double weight = 1.8)
    {
        var p = new Path { Data = Geometry.Parse(icons[name]), StrokeThickness = weight, StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round, Width = 24, Height = 24 };
        if (brush != null) p.Stroke = brush; else p[!Shape.StrokeProperty] = p[!TextElement.ForegroundProperty];
        return new Viewbox { Width = size, Height = size, Child = p, VerticalAlignment = VerticalAlignment.Center };
    }
    public static string KindIcon(string kind) => kind switch { "cover" => "picture", "artist" => "person", "tags" => "tag", _ => "volume" };

    // ---------- building blocks ----------
    /// Text sizes as the pages ask for them, a little larger on screen so they read well on a 14 inch laptop. Headings are large enough.
    public static double Read(double size) => size < 12 ? size + 2 : size < 16 ? size + 1.8 : size;
    /// Words are regular. Bold points something out: the open page, an artist's name, or trouble.
    public static TextBlock Text(string t, double size = 13, IBrush? color = null, bool bold = false, bool wrap = false)
    {
        var b = new TextBlock { Text = t, FontSize = Read(size), FontWeight = bold ? FontWeight.Bold : FontWeight.Normal, VerticalAlignment = VerticalAlignment.Center };
        if (color != null) b.Foreground = color;
        if (wrap) { b.TextWrapping = TextWrapping.Wrap; b.LineHeight = Math.Round(size * 1.38); } else { b.TextTrimming = TextTrimming.CharacterEllipsis; b.TextWrapping = TextWrapping.NoWrap; }  // a check box would wrap it
        return b;
    }
    public static TextBlock Note(string t) => Text(t, 11.5, Soft, wrap: true);
    static T Fill_<T>(T p, Control?[] c) where T : Panel { foreach (var x in c) if (x != null) p.Children.Add(x); return p; }
    public static StackPanel Col(double gap, params Control?[] c) => Fill_(new StackPanel { Spacing = gap }, c);
    public static StackPanel Row(double gap, params Control?[] c) => Fill_(new StackPanel { Spacing = gap, Orientation = Orientation.Horizontal }, c);
    /// The first control takes the room that's left.
    public static Grid Wide(Control main, params Control?[] right)
    {
        var g = new Grid { ColumnSpacing = 10 };
        g.ColumnDefinitions.Add(new(1, GridUnitType.Star));
        g.Children.Add(main);
        foreach (var c in right.OfType<Control>()) { g.ColumnDefinitions.Add(new(GridLength.Auto)); Grid.SetColumn(c, g.ColumnDefinitions.Count - 1); g.Children.Add(c); }
        return g;
    }
    public static Control Divider(double gap = 0) => new Border { Height = 1, Background = Line, Margin = new(0, gap) };
    public static Control Upright() => new Border { Width = 1, Background = Line };
    public static T At<T>(this T c, Thickness margin) where T : Layoutable { c.Margin = margin; return c; }
    public static T Named<T>(this T c, string name, string? tip = null) where T : Control { AutomationProperties.SetName(c, name); if (tip != null) ToolTip.SetTip(c, tip); return c; }
    /// Shows how something is, and can't be changed, without looking switched off.
    public static T Fixed<T>(this T c, bool on) where T : InputElement { if (on) { c.Focusable = false; c.AddHandler(InputElement.PointerPressedEvent, (_, e) => e.Handled = true, Avalonia.Interactivity.RoutingStrategies.Tunnel); } return c; }
    public static T If<T>(this T c, bool on) where T : Control { c.IsEnabled = on; return c; }
    public static T Tip<T>(this T c, string tip) where T : Control { ToolTip.SetTip(c, tip); return c; }

    public static Button Button(object content, Action click, string look = "")
    {
        var b = new Button { Content = content is string s ? Text(s, look == "small" ? 12 : 13) : content, VerticalAlignment = VerticalAlignment.Center };
        if (look != "") b.Classes.Add(look);
        if (look == "warm" && b.Content is TextBlock main) main.FontWeight = FontWeight.Medium;
        if (content is string n) AutomationProperties.SetName(b, n);
        b.Click += (_, _) => click();
        return b;
    }
    public static Button Button(object content, Func<Task> click, string look = "") => Button(content, () => { _ = click(); }, look);
    public static Button Stretch(this Button b) { b.HorizontalAlignment = HorizontalAlignment.Stretch; b.HorizontalContentAlignment = HorizontalAlignment.Center; return b; }

    public static CheckBox Check(object label, bool? on, Action<bool> set, bool enabled = true)
    {
        var c = new CheckBox { Content = label is string s ? Text(s, 12.5, wrap: true) : label, IsChecked = on, IsEnabled = enabled, MinHeight = 26, Padding = new(8, 0, 0, 0), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        if (label is string n) AutomationProperties.SetName(c, n);
        c.Click += (_, _) => set(c.IsChecked == true);
        return c;
    }
    public static Control Switch(string label, string note, bool on, Action<bool> set)
    {
        if (Look.Retro) return Col(2, Wide(Text(label, 12.5, wrap: true), Rocker(label, on, set)), note == "" ? null : Note(note));
        var t = new ToggleSwitch { IsChecked = on, OnContent = null, OffContent = null, MinWidth = 0, VerticalAlignment = VerticalAlignment.Center }.Named(label);
        t.Click += (_, _) => set(t.IsChecked == true);
        return Col(2, Wide(Text(label, 12.5, wrap: true), t), note == "" ? null : Note(note));
    }
    /// The original style's switch: a key with a lamp that says ON or OFF.
    static Control Rocker(string label, bool on, Action<bool> set)
    {
        var t = new ToggleButton { IsChecked = on, Padding = new(9, 5), VerticalAlignment = VerticalAlignment.Center }.Named(label);
        t.Classes.Add("rocker");
        void Face() => t.Content = Row(7, new Border { Width = 7, Height = 7, Background = t.IsChecked == true ? Mint : Line, VerticalAlignment = VerticalAlignment.Center }, Text(t.IsChecked == true ? "ON" : "OFF", 11, t.IsChecked == true ? Bright : Soft, bold: t.IsChecked == true).Wid(34));
        Face();
        t.Click += (_, _) => { Face(); set(t.IsChecked == true); };
        return t;
    }
    public static ComboBox Choose<T>(string name, IEnumerable<T> items, Func<T, bool> chosen, Action<T> set) where T : notnull
    {
        var l = items.ToList();
        var c = new ComboBox { ItemsSource = l, SelectedIndex = l.FindIndex(x => chosen(x)), FontSize = 14.5, MinHeight = 34 }.Named(name);
        c.SelectionChanged += (_, _) => { if (c.SelectedItem is T x && !chosen(x)) set(x); };
        return c;
    }
    /// Two or more choices side by side.
    public static Control Segments((string Label, bool On, Action Click)[] parts)
    {
        var g = new UniformGrid { Rows = 1 };
        foreach (var p in parts)
        {
            var b = new Button { Content = Text(p.Label, 12), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Center, Padding = new(10, 5) }.Named(p.Label + (p.On ? ", chosen" : ""));
            b.Classes.Add("segment"); if (p.On) b.Classes.Add("on");
            b.Click += (_, _) => p.Click();
            g.Children.Add(b);
        }
        return new Border { Child = g, Background = Fill, CornerRadius = R(8), Padding = new(3) };
    }
    /// Large tiles with a picture and a count, to choose what a list shows.
    public static Control Tiles((string Icon, IBrush Color, string Label, int Count, string Tip, bool On, Action Click)[] parts)
    {
        var n = parts.Length; var g = new UniformGrid { Columns = n, Margin = new(-4) };
        g.SizeChanged += (_, e) => g.Columns = e.NewSize.Width >= n * 140 ? n : n > 4 && e.NewSize.Width >= 420 ? 3 : 2;  // two rows in a small window
        foreach (var p in parts)
        {
            var b = new Button { Content = Col(5, Row(8, Icon(p.Icon, 24, p.Color, 1.7), Text(p.Count.ToString("N0"), 18)), Text(p.Label, 12.5, wrap: true)), HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left, VerticalContentAlignment = VerticalAlignment.Top, Padding = new(11, 9) }.Named($"{p.Label}, {p.Count:N0}" + (p.On ? ", chosen" : ""), p.Tip);
            b.Classes.Add("segment"); if (p.On) b.Classes.Add("on");
            b.Click += (_, _) => p.Click();
            g.Children.Add(new Border { Child = b, Background = Fill, BorderBrush = p.On ? Amber : Line, BorderThickness = new(p.On ? 2 : 1), CornerRadius = R(9), Margin = new(4) });
        }
        return g;
    }
    /// How much of something is done, as a plain two-part bar.
    public static Control Share(int part, int all)
    {
        var g = new Grid { Height = 8 }; g.ColumnDefinitions.Add(new(part, GridUnitType.Star)); g.ColumnDefinitions.Add(new(Math.Max(all - part, part == 0 ? 1 : 0), GridUnitType.Star));
        if (part > 0) g.Children.Add(new Border { Background = Mint, CornerRadius = R(4), MinWidth = 8 });
        return new Border { Child = g, Background = Fill, CornerRadius = R(4), ClipToBounds = true };
    }
    public static Control Message(string icon, string title, string text, Control? more = null) =>
        new StackPanel { Spacing = 12, MaxWidth = 420, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new(30) }
            .With(Icon(icon, 44, Faint, 1.2), new TextBlock { Text = title, FontSize = 20, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap },
                text == "" ? null : new TextBlock { Text = text, Foreground = Soft, LineHeight = 21, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap }, more);
    public static T With<T>(this T p, params Control?[] c) where T : Panel => Fill_(p, c);

    /// The bar at the bottom of each page.
    public static Border Bar(Control c) => new() { Child = c, Height = 68, Padding = new(24, 0), Background = BarBack, BorderBrush = Line, BorderThickness = new(0, 1, 0, 0) };
    public static Control BarText(string big, string small, IBrush? color = null) => new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center }.With(Text(big, 14), Text(small, 12, color ?? Soft));
    /// The progress is drawn apart from the Stop button, so that a click on the button is never lost to an update.
    public static Border Busy(Func<string> text, Func<double?> n, Control? stop) => Bar(Wide(new Part(() => (text(), n()), () => Working(text(), n())), stop));
    static Control Working(string text, double? n) => new StackPanel { Spacing = 8, VerticalAlignment = VerticalAlignment.Center }.With(Text(text, 13), Look.Retro ? new Lamps { Value = n ?? 0.02 }.Named("Progress") : new ProgressBar { Minimum = 0, Maximum = 1, Value = n ?? 0.02, Height = 6, MinHeight = 6, CornerRadius = new(3), Foreground = Warm, Background = Line }.Named("Progress"));

    // ---------- menus ----------
    public static MenuItem Item(string label, Action click, bool on = true) { var m = new MenuItem { Header = label.Replace("_", "__"), IsEnabled = on }; m.Click += (_, _) => click(); return m; }
    /// A right-click menu, made when it's opened so that it's never out of date.
    public static T Menu<T>(this T c, Func<IEnumerable<Control?>> items) where T : Control
    {
        c.ContextRequested += (_, e) =>
        {
            var l = items().OfType<Control>().ToArray();
            if (l.Length == 0) return;
            new ContextMenu { ItemsSource = l }.Open(c);
            e.Handled = true;
        };
        return c;
    }
    public static MenuItem AddToPlaylist(Func<IEnumerable<string>> songs)
    {
        var m = new MenuItem { Header = "Add to Playlist", IsEnabled = App.Lists.Loaded };
        m.Items.Add(Item("New Playlist", () => { App.Lists.Add(songs(), Filter.New); App.Store.Filter = Filter.New; }));
        if (App.Lists.Saved.Length > 0) m.Items.Add(new Separator());
        foreach (var l in App.Lists.Saved) m.Items.Add(Item(l.Name, () => App.Lists.Add(songs(), new(Page.Playlist, l.File))));
        return m;
    }
    public static MenuItem ChangeArtist(Func<Move> move) => Item("Change Artist\u2026", () => App.ShowMove(move()), App.Store.Phase == Phase.Idle);
    public static MenuItem Show(string path) => Item(Computer.ShowWord, () => Computer.Reveal(path));

    // ---------- dragging ----------
    static readonly DataFormat<string> format = DataFormat.CreateStringApplicationFormat("daptimizer-move");
    static object? carried;  // a Move, or an Entry being put somewhere else in its playlist

    public static T Drags<T>(this T c, Func<object?> what) where T : Control
    {
        PointerPressedEventArgs? down = null; Point from = default;
        c.AddHandler(InputElement.PointerPressedEvent, (_, e) => { down = e.GetCurrentPoint(c).Properties.IsLeftButtonPressed ? e : null; from = e.GetPosition(c); }, RoutingStrategies.Tunnel | RoutingStrategies.Bubble, true);
        c.AddHandler(InputElement.PointerReleasedEvent, (_, _) => down = null, RoutingStrategies.Tunnel | RoutingStrategies.Bubble, true);
        c.AddHandler(InputElement.PointerMovedEvent, async (_, e) =>
        {
            var d = e.GetPosition(c) - from;
            if (down == null || Math.Abs(d.X) + Math.Abs(d.Y) < 8) return;
            var press = down; down = null;
            carried = what();
            if (carried == null) return;
            var data = new DataTransfer(); data.Add(DataTransferItem.Create(format, "songs"));
            try { await DragDrop.DoDragDropAsync(press, data, DragDropEffects.Copy | DragDropEffects.Move); } finally { carried = null; }
        }, RoutingStrategies.Tunnel | RoutingStrategies.Bubble, true);
        return c;
    }
    public static Border Takes(this Border c, Func<object, bool> can, Action<object, DragEventArgs> drop)
    {
        var was = c.Background;
        void Off() => c.Background = was;
        DragDrop.SetAllowDrop(c, true);
        c.AddHandler(DragDrop.DragOverEvent, (_, e) =>
        {
            var ok = carried != null && can(carried);
            e.DragEffects = ok ? DragDropEffects.Copy : DragDropEffects.None;
            if (ok) c.Background = Drop; else Off();
            e.Handled = ok;
        });
        c.AddHandler(DragDrop.DragLeaveEvent, (_, _) => Off());
        c.AddHandler(DragDrop.DropEvent, (_, e) => { Off(); if (carried is { } x && can(x)) { drop(x, e); e.Handled = true; } });
        return c;
    }
    public static Border TakesArtist(this Border c, string artist) => c.Takes(x => x is Move { Song: false } m && m.From != artist && App.Store.Phase == Phase.Idle, (x, _) => App.ShowMove((Move)x with { To = artist }));

    // ---------- covers ----------
    static readonly Dictionary<string, WeakReference<Bitmap>> covers = [];
    public static async Task<Bitmap?> Picture(string? path)
    {
        if (path == null) return null;
        if (covers.TryGetValue(path, out var w) && w.TryGetTarget(out var b)) return b;
        b = await Task.Run(() => { try { using var f = File.OpenRead(path); return Bitmap.DecodeToWidth(f, 480); } catch (Exception) { return null; } });
        if (b != null) covers[path] = new(b);
        return b;
    }
    public static Border Cover(string? thumb, double radius = 10, double size = double.NaN)
    {
        var empty = Icon("disc", double.IsNaN(size) ? 44 : size * .5, Faint, 1);
        empty.HorizontalAlignment = HorizontalAlignment.Center;
        var b = new Border { Background = Fill, CornerRadius = R(radius), ClipToBounds = true, Child = empty, Width = size, Height = size };
        if (double.IsNaN(size)) b.SizeChanged += (_, e) => { if (Math.Abs(b.Height - e.NewSize.Width) > .5 || double.IsNaN(b.Height)) b.Height = e.NewSize.Width; };
        async void Load() { if (await Picture(thumb) is { } i) { b.Child = null; b.Background = new ImageBrush(i) { Stretch = Avalonia.Media.Stretch.UniformToFill }; } }
        if (thumb != null) Load();
        return b;
    }

    // ---------- the look of standard controls ----------
    static Selector Inner(Selector s) => s.Template().OfType<ContentPresenter>();
    public static IEnumerable<Style> Styles()
    {
        Style S(Func<Selector?, Selector> s, params (AvaloniaProperty, object?)[] set) { var x = new Style(s); foreach (var (p, v) in set) x.Setters.Add(new Setter(p, v)); return x; }
        var bg = ContentPresenter.BackgroundProperty; var fg = ContentPresenter.ForegroundProperty; var line = ContentPresenter.BorderBrushProperty;
        yield return S(x => x.OfType<Button>(), (TemplatedControl.CornerRadiusProperty, Look.Material ? R(20) : R(7)), (TemplatedControl.PaddingProperty, new Thickness(14, 7)));
        yield return S(x => x.OfType<Button>().Class("small"), (TemplatedControl.PaddingProperty, new Thickness(10, 4)));
        yield return S(x => x.OfType<Button>().Class("warm"), (TemplatedControl.CornerRadiusProperty, R(20)), (TemplatedControl.PaddingProperty, new Thickness(20, 9)));
        yield return S(x => x.OfType<ToggleButton>(), (TemplatedControl.CornerRadiusProperty, R(7)));
        if (Look.Plates)
            yield return S(x => x.OfType<Button>(), (TemplatedControl.BackgroundProperty, Plate), (TemplatedControl.ForegroundProperty, PlateText), (TemplatedControl.BorderBrushProperty, Look.Edge), (TemplatedControl.BorderThicknessProperty, new Thickness(1)));
        if (Look.Plates)
            foreach (var state in (string[])["", ":pointerover", ":pressed", ":disabled", ":checked"])
            {
                Selector Of(Selector s) => Inner(state == "" ? s : s.Class(state));
                var dim = state switch { ":disabled" => .45, ":pressed" => .75, ":pointerover" => .9, _ => 1.0 };
                if (state != ":checked") yield return S(x => Of(x.OfType<Button>()), (bg, Plate), (fg, PlateText), (line, Look.Edge), (ContentPresenter.BorderThicknessProperty, new Thickness(1)), (Visual.OpacityProperty, dim));
                yield return S(x => Of(x.OfType<ToggleButton>().Class("rocker")), (bg, Raised), (fg, Bright), (line, Look.Edge), (ContentPresenter.BorderThicknessProperty, new Thickness(1)), (Visual.OpacityProperty, dim));
            }
        if (Look.Retro)
        {
            var tahoma = new FontFamily("Tahoma, DejaVu Sans, Verdana");
            yield return S(x => x.OfType<TextBlock>(), (TextBlock.FontFamilyProperty, tahoma));
            yield return S(x => x.OfType<TextBox>(), (TemplatedControl.FontFamilyProperty, tahoma));
        }
        foreach (var state in (string[])["", ":pointerover", ":pressed", ":disabled"])
        {
            Selector Is(Selector? x, string look) { var s = x.OfType<Button>().Class(look); return Inner(state == "" ? s : s.Class(state)); }
            var over = state is ":pointerover" or ":pressed";
            yield return S(x => Is(x, "warm"), (bg, Warm), (fg, OnWarm), (line, Look.Retro ? Look.Bevel : Clear), (Visual.OpacityProperty, state == ":disabled" ? .4 : state == ":pressed" ? .8 : state == ":pointerover" ? .92 : 1.0));
            yield return S(x => Is(x, "plain"), (fg, Bright), (bg, over ? Fill : Clear), (line, Clear), (Visual.OpacityProperty, state == ":disabled" ? .35 : 1.0));
            yield return S(x => Is(x, "link"), (bg, Clear), (line, Clear), (fg, Amber), (Visual.OpacityProperty, over ? .8 : 1.0));
            yield return S(x => Is(x, "segment"), (fg, Bright), (bg, over ? Fill : Clear), (line, Clear));
            yield return S(x => { var s = x.OfType<Button>().Class("segment").Class("on"); return Inner(state == "" ? s : s.Class(state)); }, (bg, Chosen), (line, Clear));
        }
        yield return S(x => x.OfType<Button>().Class("plain"), (TemplatedControl.PaddingProperty, new Thickness(6)));
        yield return S(x => x.OfType<Button>().Class("link"), (TemplatedControl.PaddingProperty, new Thickness(0, 2)));
        yield return S(x => x.OfType<ListBox>().Class("rows").Descendant().OfType<ListBoxItem>(), (TemplatedControl.PaddingProperty, new Thickness(8, 3)), (InputElement.FocusableProperty, false));
        foreach (var state in (string[])[":pointerover", ":pressed", ":selected"])
            yield return S(x => Inner(x.OfType<ListBox>().Class("rows").Descendant().OfType<ListBoxItem>().Class(state)), (bg, Clear));
        yield return S(x => x.OfType<ListBox>().Class("side").Descendant().OfType<ListBoxItem>(), (TemplatedControl.PaddingProperty, new Thickness(0)), (Layoutable.MarginProperty, new Thickness(8, 0)), (TemplatedControl.CornerRadiusProperty, Look.Material ? R(20) : R(7)), (Layoutable.MinHeightProperty, 0.0));
        yield return S(x => Inner(x.OfType<ListBox>().Class("side").Descendant().OfType<ListBoxItem>().Class(":selected")), (bg, Picked));
        // the open row is filled in and bold
        Selector Row_(Selector? x, bool on, string part) { var s = x.OfType<ListBox>().Class("side").Descendant().OfType<ListBoxItem>(); return (on ? s.Class(":selected") : s).Descendant().OfType(part == "icon" ? typeof(Border) : typeof(TextBlock)).Class(part); }
        yield return S(x => Row_(x, false, "icon"), (TextElement.ForegroundProperty, Amber));
        yield return S(x => Row_(x, true, "icon"), (TextElement.ForegroundProperty, OnPicked));
        yield return S(x => Row_(x, false, "count"), (TextBlock.ForegroundProperty, Soft));
        yield return S(x => Row_(x, true, "count"), (TextBlock.ForegroundProperty, OnPicked));
        yield return S(x => Row_(x, true, "name"), (TextBlock.ForegroundProperty, OnPicked), (TextBlock.FontWeightProperty, FontWeight.Bold));
        yield return S(x => x.OfType<TextBox>(), (TemplatedControl.CornerRadiusProperty, Look.Retro ? new CornerRadius(0) : R(7)), (TemplatedControl.FontSizeProperty, 14.5), (Layoutable.MinHeightProperty, 32.0), (TextBox.VerticalContentAlignmentProperty, VerticalAlignment.Center));
        yield return S(x => x.OfType<ComboBox>(), (TemplatedControl.CornerRadiusProperty, Look.Retro ? new CornerRadius(0) : R(7)));
    }
}
