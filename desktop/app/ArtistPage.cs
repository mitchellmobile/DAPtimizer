using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using static DAPtimizer.Ui;

namespace DAPtimizer;

/// What an artist's row opens: the name, the covers, and every song by album.
public static class ArtistPage
{
    public record Line(string Path, string Title, string By, int Disc, int Track, int Secs);

    /// The songs of each album in order. A search keeps the songs that match, or a whole album when its title does.
    public static (Album Album, Line[] Songs)[] Shelves(string name)
    {
        var store = App.Store; var root = store.Folder ?? ""; var q = store.Search.Trim();
        var known = App.Lists.Songs.GroupBy(s => s.Path).ToDictionary(g => g.Key, g => g.First());
        return [.. store.Albums.Where(a => a.Artist == name).Select(a =>
        {
            var l = a.Songs.Select(p => known.GetValueOrDefault(Computer.Rel(root, p)) is { } s ? new Line(p, s.Title, s.Artist, s.Disc, s.Track, s.Secs) : new Line(p, Path.GetFileNameWithoutExtension(p), name, 0, 0, 0));
            if (q != "" && !Say.Has(a.Title, q) && !Say.Has(name, q)) l = l.Where(x => Say.Has(x.Title, q));
            return (a, l.OrderBy(x => x.Disc).ThenBy(x => x.Track).ThenBy(x => x.Path, StringComparer.Ordinal).ToArray());
        }).Where(x => x.Item2.Length > 0)];
    }

    public static Control Make(string name)
    {
        var albums = App.Store.Albums.Where(a => a.Artist == name).ToArray(); var shelves = Shelves(name);
        if (shelves.Length == 0) return Message("search", $"No results for \"{App.Store.Search.Trim()}\"", "Check the spelling or try another search.");
        var covers = Row(6); foreach (var a in albums) covers.Children.Add(new Tile(a, true) { Width = 146 });
        List<Func<Control>> rows =
        [
            () => Col(3, Text(name, 34, bold: true, wrap: true), Text($"{Say.Plural(albums.Length, "album")}, {Say.Plural(albums.Sum(a => a.Tracks), "song")}", 14, Soft)).At(new(0, 10, 0, 10)),
            () => new ScrollViewer { Content = covers.Loose(), HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Auto, VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled, Padding = new(0, 0, 0, 12) },
        ];
        foreach (var (album, songs) in shelves)
        {
            rows.Add(() => Col(7, Wide(Text(album.Title == "" ? "Unknown Album" : album.Title, 18), album.NeedsWork ? Row(6, Icon("wand", 14, Amber), Text("Needs work", 12, Amber)) : null), Divider()).At(new(0, 18, 0, 2)));
            foreach (var s in songs) rows.Add(() => SongLine(album, s, name));
        }
        var list = new RowList { Padding = new(16, 12) };
        list.Show(rows);
        return list;
    }

    static Control SongLine(Album a, Line s, string name)
    {
        var number = s.Track == 0 ? "\u2013" : a.Discs > 1 ? $"{Math.Max(1, s.Disc)}-{s.Track}" : s.Track.ToString();
        var b = Button(new Grid { ColumnDefinitions = new("40,*") }.With(Text(number, 13, Soft), Wide(Col(1, Text(s.Title, 13.5), s.By == name ? null : Text(s.By, 11.5, Soft)), s.Secs > 0 ? Text(Say.Clock(s.Secs), 13, Soft) : null).In(1)), () => App.Store.Select(a.Id, false, true), "plain").Stretch();
        b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        return b.Named($"{s.Title}, {a.Title}").Menu(() => [AddToPlaylist(() => [s.Path]), Item("Edit Details\u2026", () => App.ShowDetails([s.Path]), App.Store.Phase == Phase.Idle), Show(s.Path)]).Drags(() => new Move([s.Path], s.Title, s.By, Song: true));
    }
}
