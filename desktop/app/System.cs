using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.VisualBasic.FileIO;

#pragma warning disable CA1416  // everything here checks which system it is first
namespace DAPtimizer;

/// Things only the computer can do: showing a file, the trash, ejecting a card.
public static class Computer
{
    public static string ShowWord => OperatingSystem.IsWindows() ? "Show in File Explorer" : OperatingSystem.IsMacOS() ? "Show in Finder" : "Show in Files";
    public static string Bin => OperatingSystem.IsWindows() ? "Recycle Bin" : "Trash";

    /// Runs one of the system's own programs. Returns whether it worked and what it said.
    static (bool Ok, string Text) Tool(string name, params string[] args)
    {
        try
        {
            using var p = Process.Start(new ProcessStartInfo(name, args) { UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true })!;
            var errors = p.StandardError.ReadToEndAsync(); var text = p.StandardOutput.ReadToEnd();
            p.WaitForExit();
            return (p.ExitCode == 0, p.ExitCode == 0 ? text : errors.Result);
        }
        catch (System.ComponentModel.Win32Exception) { return (false, $"{name} isn't installed."); }
    }

    public static void Reveal(string path)
    {
        try
        {
            if (OperatingSystem.IsWindows()) Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path.Replace('/', '\\')}\"") { UseShellExecute = false });
            else if (OperatingSystem.IsMacOS()) Process.Start("open", ["-R", path]);
            else Task.Run(() =>
            {
                // file managers that can point at one file answer to this name, the others just open the folder
                var url = new Uri(path).AbsoluteUri.Replace("'", "%27").Replace(",", "%2C");
                if (!Tool("gdbus", "call", "--session", "--dest", "org.freedesktop.FileManager1", "--object-path", "/org/freedesktop/FileManager1", "--method", "org.freedesktop.FileManager1.ShowItems", $"['{url}']", "").Ok)
                    Tool("xdg-open", Directory.Exists(path) ? path : Path.GetDirectoryName(path) ?? path);
            });
        }
        catch (System.ComponentModel.Win32Exception) { }
    }

    /// Returns what went wrong, or null.
    public static string? Recycle(string path)
    {
        if (OperatingSystem.IsLinux()) return Tool("gio", "trash", "--", path) is { Ok: false } t ? (t.Text.Trim() is { Length: > 0 } why ? why : "The file couldn't be moved to the trash.") : null;
        if (!OperatingSystem.IsWindows()) return "Moving files to the Trash doesn't work here.";
        try { FileSystem.DeleteFile(path, UIOption.OnlyErrorDialogs, RecycleOption.SendToRecycleBin); return null; }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException or OperationCanceledException) { return x.Message; }
    }

    /// Ejects the drive the same way the file manager does. True once the drive is gone.
    public static async Task<bool> Eject(string root)
    {
        if (OperatingSystem.IsLinux()) return await Task.Run(() =>
        {
            var dev = Tool("findmnt", "-n", "-o", "SOURCE", "--mountpoint", root.TrimEnd('/')).Text.Trim();
            if (dev == "" || !Tool("udisksctl", "unmount", "--no-user-interaction", "-b", dev).Ok) return false;
            Tool("udisksctl", "power-off", "--no-user-interaction", "-b", dev);  // built-in card readers can't be switched off, and don't need to be
            return true;
        });
        if (!OperatingSystem.IsWindows()) return false;
        var done = new TaskCompletionSource<bool>();
        var t = new Thread(() =>
        {
            try
            {
                dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
                shell.NameSpace(17).ParseName(root).InvokeVerb("Eject");  // 17 is This PC
                for (var i = 0; i < 40 && Directory.Exists(root); i++) Thread.Sleep(200);  // the request ends with this thread, so wait for it
                done.SetResult(!Directory.Exists(root));
            }
            catch (Exception) { done.TrySetResult(false); }
        }) { IsBackground = true };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        return await done.Task;
    }

    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);
    static Process? awake;
    public static void StayAwake(bool on)
    {
        if (OperatingSystem.IsWindows()) SetThreadExecutionState(on ? 0x80000001 : 0x80000000);
        if (!OperatingSystem.IsLinux()) return;
        try
        {
            // it ends by itself when this app does, because its input closes
            if (on) awake ??= Process.Start(new ProcessStartInfo("systemd-inhibit", ["--what=idle:sleep", "--who=DAPtimizer", "--why=Copying music", "cat"]) { UseShellExecute = false, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true });
            else { awake?.StandardInput.Close(); awake?.Dispose(); awake = null; }
        }
        catch (Exception x) when (x is System.ComponentModel.Win32Exception or IOException or InvalidOperationException) { awake = null; }
    }

    /// The drives connected right now, as one text that changes when a drive comes or goes.
    public static string Drives() => OperatingSystem.IsLinux() ? string.Join(" ", LinuxDrives()) : string.Join(" ", DriveInfo.GetDrives().Where(d => d.DriveType is DriveType.Removable or DriveType.Fixed).Where(d => { try { return d.IsReady; } catch (IOException) { return false; } }).Select(d => d.Name));

    static string[] LinuxDrives()
    {
        try { return [.. File.ReadLines("/proc/self/mounts").Select(l => l.Split(' ')).Where(p => p.Length > 1 && (p[1].StartsWith("/media/") || p[1].StartsWith("/run/media/") || p[1].StartsWith("/mnt"))).Select(p => p[1]).Order()]; }
        catch (IOException) { return []; }
    }

    /// "a/b" from the engine as a full path on this computer, and back.
    public static string Full(string? library, string rel) => Path.Combine(library ?? "", rel.Replace('/', Path.DirectorySeparatorChar));
    public static string Rel(string library, string full)
    {
        if (!Path.IsPathRooted(full)) return full;
        return Path.GetRelativePath(library, full).Replace(Path.DirectorySeparatorChar, '/');
    }
}
