using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// The guide shown the first time the app opens. It walks through the real window, one part at a time.
public class Guide : Panel
{
    record Step(string? Spot, string Icon, string Title, string Text, Filter? Page = null);
    static readonly Step[] steps =
    [
        new(null, "hand", "Welcome to DAPtimizer", "It gets your music ready for your player: covers that fit its screen, cleaner artist names and even volume. This guide takes about a minute, and nothing changes while you're in it."),
        new("player", "headphones", "Set up your DAP", "Give your player a name and pick its company, then its model. If you have more than one, open this menu to add another or switch between them. The app remembers their settings and music, and fits songs to each one as it copies them. For the Q2, M1 Plus and DAP Neo, it can also install another firmware: click Flash, then follow the picture or the steps to start it on the player.", Filter.All),
        new("folder", "folder", "Choose your music folder", "This is your library, on this computer or another drive. Don't pick the player itself. To change it later, open Music location in the sidebar.", Filter.Gather),
        new("gather", "gather", "Music in several places?", "If your songs are spread over different folders and drives, the rest of this page finds them and copies them into one tidy folder. The originals stay where they are. Skip it if your music is already together.", Filter.Gather),
        new("optimize", "sliders", "Choose what gets optimized", "Covers, artist names and tags are set for each DAP. Looking for missing covers and volume are for your whole library. The usual choices are already on, so you can leave it as it is and come back later.", Filter.Options),
        new("albums", "health", "Check your music", "Music health shows every album. The tiles count what needs work, what's ready and what isn't included; click one to see only those, and sort by album title or artist name. Click an album to see what it needs, with every song and its current tags, and press Esc to close that. Choose Cover lets you pick another cover or use your own picture, Edit Details changes titles, artists and other tags, and Combine Discs joins the discs of one album.", Filter.All),
        new("bar", "wand", "Optimize", "When albums need work, a Review Changes button appears here. It lists what will change in each album, and nothing happens until you click Apply. Optimizing resizes covers, finds missing ones and levels the volume. The sound itself isn't changed, and Undo Last Run puts everything back.", Filter.All),
        new("sidebar", "person", "Your artists", "Click an artist to see their covers and every song. Click Library maintenance, Playlists or Artists to fold that part away. Drag an artist or an album onto another artist here to change who it's listed under. You can also right-click and choose Change Artist.", Filter.All),
        new("page", "list", "Make playlists", "Let the app pick songs by artist or broad genre, from hits to deep cuts, or build your own: drag songs, albums or artists onto New playlist in the sidebar. You can also right-click them, or import a list. Sync to Player puts one on your player.", Filter.New),
        new("options", "sync", "Sync to your player", "Sync DAP is at the top left, under your DAP. Connect the player or its card and say which DAP it's for. After that, the app loads that DAP by itself. Choose what to copy and click Check the Card. You see every change before anything is copied. Format Card erases a card so you can start fresh, and tells you first what's on it. DAP music and DAP playlists, under it, show what's on your player and what isn't. Tick several playlists there to sync them together.", Filter.Sync),
        new("switches", "switches", "Three switches for each player", "Track what's synced remembers what's on your DAP, for DAP music and DAP playlists. Sync automatically starts when you connect it. Bring music in copies songs from the player to your library. Set each one the way you like.", Filter.Sync),
        new("settings", "gear", "Make it yours", "Click the gear to choose how the app looks: Modern, Material You or Original, on a light or dark page, in colors you like.", Filter.All),
        new(null, "checked", "You're ready", "Start by setting up your DAP and choosing your music folder. To see this again, click the i button at the top right."),
    ];

    public static bool Showing { get; private set; }
    readonly Window window;
    readonly Shade shade;
    readonly Dictionary<string, Control> spots = [];
    int at = -1; Filter before = Filter.Needs; Rect? hole; Border? card;

    public Guide(Window w) { window = w; shade = new(this); IsVisible = false; Focusable = true; Background = Brushes.Transparent; w.SizeChanged += (_, _) => Update(); }

    /// Marks a part of the window that a step points at.
    public T Spot<T>(string id, T c) where T : Control
    {
        spots[id] = c;
        if (Showing) Dispatcher.UIThread.Post(Update, DispatcherPriority.ContextIdle);  // a part made again while the guide is open has no place yet
        return c;
    }

    public void Start() { if (at >= 0) return; before = App.Store.Filter; Go(0); }

    public void Go(int n)
    {
        if (n < 0 || n >= steps.Length) { End(); return; }
        at = n; Showing = IsVisible = true;
        if (steps[n].Page is { } p) App.Store.Filter = p;
        var s = steps[n]; var last = n == steps.Length - 1;
        var next = Button(last ? "Done" : n == 0 ? "Start" : "Next", () => Go(at + 1), "warm"); next.IsDefault = true;
        var skip = last ? null : Button("Skip", End, "plain"); if (skip != null) skip.IsCancel = true;
        card = new Border
        {
            Width = 350, Padding = new(20), CornerRadius = R(14), Background = Raised, BorderBrush = Line, BorderThickness = new(1), BoxShadow = BoxShadows.Parse("0 8 24 0 #90000000"), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
            Child = Col(12, Row(12, Icon(s.Icon, 21, Amber), Text(s.Title, 16)), Text(s.Text, color: Soft, wrap: true), Wide(Text($"{n + 1} of {steps.Length}", 11.5, Soft), skip, n == 0 ? null : Button("Back", () => Go(at - 1)), next)),
        }.Named("Guide: " + s.Title);
        KeyboardNavigation.SetTabNavigation(this, KeyboardNavigationMode.Cycle);
        Children.Clear(); Children.Add(shade); Children.Add(card);
        App.Changed();
        Dispatcher.UIThread.Post(() => { if (s.Spot != null && spots.TryGetValue(s.Spot, out var c)) c.BringIntoView(); Update(); next.Focus(); }, DispatcherPriority.ContextIdle);
    }

    void End()
    {
        at = -1; Showing = IsVisible = false; Children.Clear(); card = null;
        Settings.Now.GuideSeen = true; Settings.Now.Save();
        App.Store.Filter = before;
        App.Changed();
        _ = App.Cards.Watch();  // a player connected during the guide
    }

    /// Finds the part the step is about, then puts the card beside it, wherever there's room.
    public void Update()
    {
        if (at < 0 || card == null) return;
        var size = window.ClientSize;
        hole = steps[at].Spot is { } id && spots.TryGetValue(id, out var c) && c.IsEffectivelyVisible && c.TranslatePoint(default, window) is { } p ? new Rect(p, c.Bounds.Size).Inflate(6).Intersect(new Rect(size).Deflate(3)) : null;
        if (hole is { Width: < 8 } or { Height: < 8 }) hole = null;
        card.Measure(new(card.Width, size.Height));
        double w = card.Width, h = card.DesiredSize.Height, gap = 16, x = (size.Width - w) / 2, y = (size.Height - h) / 2;
        if (hole is { } r)
        {
            y = Math.Clamp(r.Center.Y - h / 2, 16, Math.Max(16, size.Height - h - 16));
            if (r.Right + gap + w + 12 < size.Width) x = r.Right + gap;
            else if (r.Left - gap - w - 12 > 0) x = r.Left - gap - w;
            else if (r.Top - gap - h > 0) { x = r.Center.X - w / 2; y = r.Top - gap - h; }
            else { x = r.Center.X - w / 2; y = r.Center.Y - h / 2; }
        }
        card.Margin = new(Math.Clamp(x, 12, Math.Max(12, size.Width - w - 12)), y, 0, 0);
        shade.InvalidateVisual();
    }

    /// Darkens everything except the part the step is about.
    class Shade(Guide guide) : Control
    {
        public override void Render(DrawingContext d)
        {
            Geometry all = new RectangleGeometry(new(Bounds.Size));
            if (guide.hole is { } r) { all = new CombinedGeometry(GeometryCombineMode.Exclude, all, new RectangleGeometry(r, 12, 12)); d.DrawRectangle(null, new Pen(Amber, 2), new RoundedRect(r, 12)); }
            d.DrawGeometry(new SolidColorBrush(Color.Parse("#A8000000")), null, all);
        }
    }
}
