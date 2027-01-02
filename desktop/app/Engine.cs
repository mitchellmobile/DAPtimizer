using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace DAPtimizer;

/// Runs the built-in Python programs, the same ones the Mac app uses, and passes on each event they print.
public static class Engine
{
    public static string Folder = Path.Combine(AppContext.BaseDirectory, "engine");
    public static string Python = Path.Combine(Folder, "python", OperatingSystem.IsWindows() ? "python.exe" : "bin/python3");

    /// Programs that have said nothing for a while, which is what a sleeping drive or a card that doesn't answer looks like.
    public static int Slow;
    public static TimeSpan Patience = TimeSpan.FromSeconds(6);

    static async Task Watch(Task spoke)
    {
        if (await Task.WhenAny(spoke, Task.Delay(Patience)) == spoke) return;
        Slow++; App.Changed();
        await spoke;
        Slow--; App.Changed();
    }

    /// Returns what went wrong, or null. Always reads to the end: a program nobody reads from would wait forever.
    public static async Task<string?> Run(string script, string library, IEnumerable<string> args, Action<Action>? started, Action<JsonElement> handle)
    {
        if (!File.Exists(Python)) return "The app is incomplete. Download it again.";
        var info = new ProcessStartInfo(Python)
        {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, StandardInputEncoding = new UTF8Encoding(false), WorkingDirectory = Folder,
        };
        args = [.. args];
        foreach (var a in (string[])["-I", "-B", "-u", Path.Combine(Folder, script), library, .. args]) info.ArgumentList.Add(a);
        using var p = new Process { StartInfo = info };
        try { p.Start(); } catch (Exception x) { return x.Message; }
        started?.Invoke(() => { try { p.StandardInput.WriteLine("stop"); p.StandardInput.Flush(); } catch (Exception x) when (x is IOException or ObjectDisposedException or InvalidOperationException) { } });
        var errors = p.StandardError.ReadToEndAsync();
        bool finished = false; string? failure = null, detail = null;
        var spoke = new TaskCompletionSource(); _ = Watch(spoke.Task);
        while (await p.StandardOutput.ReadLineAsync() is { } line)
        {
            spoke.TrySetResult();
            JsonElement e;
            try { e = line.Length > 50_000 ? await Task.Run(() => Parse(line)) : Parse(line); } catch (JsonException) { continue; }
            var type = e.Str("type");
            if (type == "error") { failure = e.Str("text"); detail = e.TryGetProperty("detail", out var d) ? d.GetString() : null; finished = true; continue; }
            if (type is not ("album" or "progress")) finished = true;
            handle(e);
        }
        spoke.TrySetResult();
        var message = await errors;
        await p.WaitForExitAsync();
        failure ??= finished ? null : message == "" ? "It stopped unexpectedly." : message[^Math.Min(500, message.Length)..];
        if (failure != null) Bugs.Note(script, [.. args], failure, detail, message, p.ExitCode);
        return failure;
    }

    static JsonElement Parse(string line) { using var d = JsonDocument.Parse(line); return d.RootElement.Clone(); }

    /// Writes a request for the engine, runs `use` with its path and removes it again.
    public static async Task<T> WithFile<T>(string text, string ext, Func<string, Task<T>> use)
    {
        var file = Path.Combine(Path.GetTempPath(), $"daptimizer-{Guid.NewGuid()}.{ext}");
        await File.WriteAllTextAsync(file, text, new UTF8Encoding(false));
        try { return await use(file); }
        finally { try { File.Delete(file); } catch (IOException) { } }
    }
}

/// What the app remembers between runs.
public class Settings
{
    public static string Path = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DAPtimizer", "app.json");
    public string? Library { get; set; }
    public Dap[] Daps { get; set; } = [];
    public string Loaded { get; set; } = "";  // the DAP in use
    public string[] Ignored { get; set; } = [];  // cards and drives that aren't players
    public string[] Said { get; set; } = [];  // cards the person has said the owner of
    public Dictionary<string, string> Loose { get; set; } = [];  // unlinked cards that may still have the file, and the DAP it names
    // Player, Names, Covers, Simple, CoverChoice and Firmware are from before there were several DAPs. They become the first one.
    public string Player { get; set; } = "shanling-q2";
    public bool Featured { get; set; }  // from older versions, now part of Names
    string? names;
    public string Names { get => names ?? (Featured ? "guests" : "main"); set => names = value; }  // main, guests or leave
    public bool Covers { get; set; } = true;
    public bool Online { get; set; } = true;
    public bool Level { get; set; } = true;
    public bool Simple { get; set; }
    public int CoverChoice { get; set; }  // 0 fits the player
    public string[] Firmware { get; set; } = [];
    public bool GuideSeen { get; set; }
    public string Theme { get; set; } = "dark";
    public Dictionary<string, int> Palettes { get; set; } = [];  // the palette of each style, by its place in the list
    public Dictionary<string, int> OwnColors { get; set; } = [];
    public bool HideMaintenance { get; set; }
    public bool HidePlaylists { get; set; }
    public bool SortByArtist { get; set; }  // Music health, instead of by album title
    public bool HideArtists { get; set; }
    public string? Gather { get; set; }  // the folder music from different places goes into
    public bool ShowTags { get; set; } = true;
    public double Width { get; set; } = 1240;
    public double Height { get; set; } = 800;

    static Settings? now;
    public static Settings Now => now ??= Load();
    static Settings Load() { try { return Json.Read<Settings>(File.ReadAllText(Path)) ?? new(); } catch (Exception x) when (x is IOException or JsonException or UnauthorizedAccessException) { return new(); } }
    public void Save()
    {
        try { Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Path)!); File.WriteAllText(Path + ".new", Json.Write(this)); File.Move(Path + ".new", Path, true); }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
    }
}
