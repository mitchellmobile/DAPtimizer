using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

namespace DAPtimizer;

/// Bug reports. A filled-in form opens on GitHub in the browser, where the person reads it and posts it themselves.
/// Reports are public, so they say only what kind of error it was and where in the code. Never its message, which can hold a song, a folder or a name.
public static class Bugs
{
    public const string Form = "https://github.com/mitchellmobile/DAPtimizer/issues/new?template=problem.yml";
    public const int Longest = 1900;  // Windows cuts off longer links
    public static Action<string> Open = _ => { };
    static (string Text, string What, string Detail)? last;

    /// Keeps what an engine program said about its error, in case the person wants to report it.
    public static void Note(string script, string[] args, string text, string? detail, string said, int code)
    {
        if (text == "Stopped.") return;
        var word = args.FirstOrDefault() == "--app" ? args.ElementAtOrDefault(1) : args.FirstOrDefault();
        last = (text, script + (word?.All(char.IsAsciiLetterLower) == true ? " " + word : ""), detail ?? Trace(said) ?? $"Ended with code {code}");
    }

    /// The same for a program that broke before it could say so itself: the kind of error and the places from what Python printed.
    public static string? Trace(string said)
    {
        var places = Regex.Matches(said, """File "(?:[^"\n]*[/\\])?([^"/\\\n]+)", line (\d+), in (\S+)""").Select(m => $"{m.Groups[1]}:{m.Groups[2]} {m.Groups[3]}").ToArray();
        if (places.Length == 0) return null;
        var end = Regex.Match(said.TrimEnd().Split('\n')[^1], @"^[A-Za-z_][\w.]*");
        return string.Join("\n", [end.Success ? end.Value : "Error", .. places.TakeLast(10)]);
    }

    /// Opens the form for the message on screen, or for the last error when it's chosen in Settings.
    public static void Report(string? text = null)
    {
        if (last is { } l && (text == null || text == l.Text)) Open(Link($"{l.What}: {l.Detail.Split('\n')[0]}", l.What + "\n" + l.Detail));
        else Open(Link($"Problem in DAPtimizer {Version}", ""));
    }

    public static string Version => (typeof(Bugs).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "unknown").Split('+')[0];

    public static string Link(string title, string detail)
    {
        List<string> lines = [$"DAPtimizer {Version}", $"{RuntimeInformation.OSDescription}, {RuntimeInformation.OSArchitecture}", Daps.Now.Player.Name + (Daps.Now.Format is { } f ? ", " + f.Name : "")];
        var must = lines.Count;
        if (detail != "") lines.AddRange(["", .. detail.Split('\n').Select(x => Short(x, 160))]);
        string Made() => $"{Form}&title={Uri.EscapeDataString(Short(title, 100))}&details={Uri.EscapeDataString(string.Join("\n", lines))}";
        while (Made().Length > Longest && lines.Count > must) lines.RemoveAt(lines.Count - 1);
        return Made();
    }
    static string Short(string s, int most) => s.Length > most ? s[..most] : s;

    // ---------- crashes ----------
    static string Note_ => Path.Combine(Path.GetDirectoryName(Settings.Path)!, "crash.txt");

    /// Writes down why the app is about to close, for the next time it opens.
    public static void Crashing(object? error)
    {
        try { Directory.CreateDirectory(Path.GetDirectoryName(Note_)!); File.WriteAllText(Note_, error is Exception x ? Crash(x) : "Unknown error"); }
        catch (Exception) { }  // it's closing anyway
    }

    /// The kinds of error and the functions it was in.
    public static string Crash(Exception x)
    {
        List<string> kinds = []; var deepest = x;
        for (Exception? e = x; e != null; e = e.InnerException) { kinds.Add(e.GetType().Name); deepest = e; }
        return string.Join("\n", [string.Join(" from ", kinds), "Version " + Version, .. Regex.Matches(deepest.StackTrace ?? "", @"^\s*at ([^(\r\n]+)\(", RegexOptions.Multiline).Take(12).Select(m => m.Groups[1].Value)]);
    }

    /// Offers to report a crash the next time the app opens.
    public static async Task AskAboutCrash()
    {
        string crash;
        try { if (!File.Exists(Note_)) return; crash = File.ReadAllText(Note_).Replace("\r", ""); File.Delete(Note_); }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { return; }
        if (await App.Ask("DAPtimizer closed unexpectedly", "A report helps get this fixed. It opens on GitHub in your browser, and you can read it before you post it. Reports are public, and you need a free GitHub account.", ["Report", "Not Now"]) == "Report")
            Open(Link("Crash: " + crash.Split('\n')[0], crash));
    }
}
