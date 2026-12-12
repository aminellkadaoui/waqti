using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Security;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Waqti.Core;
using Waqti.Core.Blocking;

namespace Waqti.App.Platform;

/// <summary>The system part of website blocking. A scheduled task «Waqti\Blocker» runs a copy of this program
/// (C:\Program Files\Waqti\waqti-blocker.exe --blocker-daemon) as SYSTEM, at start-up, with no time limit.
/// Every 2 seconds it reads blocker-state.json and writes the blocked sites into the hosts file between
/// Waqti's markers, so every browser and program is blocked. Installing it shows one UAC prompt.</summary>
public sealed class BlockerService
{
    public const string TaskName = @"Waqti\Blocker";
    public static string InstallDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Waqti");
    public static string Binary => Path.Combine(InstallDir, "waqti-blocker.exe");

    public string? Message { get; private set; }
    /// <summary>The task is created by an administrator and runs as SYSTEM, so a normal user's `schtasks /Query`
    /// can fail with "access denied" even when it is installed. The running daemon (visible to everyone) or a
    /// readable task both count.</summary>
    public bool Installed => OperatingSystem.IsWindows() && File.Exists(Binary) && (DaemonRunning() || TaskExists());

    private static bool DaemonRunning()
    {
        try
        {
            var name = Path.GetFileNameWithoutExtension(Binary);
            var ps = Process.GetProcessesByName(name);
            bool any = ps.Length > 0;
            foreach (var p in ps) p.Dispose();
            return any;
        }
        catch { return false; }
    }

    private static bool TaskExists()
    {
        try
        {
            var p = Process.Start(new ProcessStartInfo("schtasks.exe", $"/Query /TN \"{TaskName}\"")
            { CreateNoWindow = true, UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true });
            if (p == null) return false;
            p.WaitForExit(5000);
            return p.ExitCode == 0;
        }
        catch { return false; }
    }

    /// <summary>Task Scheduler XML (UTF-16): boot trigger, SYSTEM, no execution time limit, restart on failure.</summary>
    public static string TaskXml(string exe, string arguments) => $@"<?xml version=""1.0"" encoding=""UTF-16""?>
<Task version=""1.2"" xmlns=""http://schemas.microsoft.com/windows/2004/02/mit/task"">
  <RegistrationInfo><Description>Waqti website blocker: keeps the blocked sites in the hosts file.</Description></RegistrationInfo>
  <Triggers><BootTrigger><Enabled>true</Enabled></BootTrigger></Triggers>
  <Principals><Principal id=""Author""><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>true</Hidden>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>7</Priority>
    <RestartOnFailure><Interval>PT1M</Interval><Count>999</Count></RestartOnFailure>
  </Settings>
  <Actions Context=""Author""><Exec><Command>{SecurityElement.Escape(exe)}</Command><Arguments>{SecurityElement.Escape(arguments)}</Arguments></Exec></Actions>
</Task>";

    /// <summary>Shows one UAC prompt, then the elevated copy of this program (`--blocker-install`) does the work in C#,
    /// so paths with spaces or Arabic letters are safe.</summary>
    public Task<bool> InstallAsync() =>
        RunElevated($"--blocker-install --state \"{BlockEngine.StatePath}\"", L.T("تم تثبيت خدمة الحظر. تُحظر المواقع الآن في كل المتصفحات."));

    /// <summary>Uninstall also clears Waqti's lines from the hosts file.</summary>
    public Task<bool> UninstallAsync() => RunElevated("--blocker-uninstall", L.T("تم حذف خدمة الحظر."));

    private async Task<bool> RunElevated(string arguments, string done)
    {
        try
        {
            var exe = Environment.ProcessPath ?? "";
            var p = Process.Start(new ProcessStartInfo(exe, arguments) { UseShellExecute = true, Verb = "runas" });
            if (p == null) { Message = L.T("لم تكتمل العملية: %@", L.T("أُلغيت")); return false; }
            await p.WaitForExitAsync();
            bool ok = p.ExitCode == 0;
            Message = ok ? done : L.T("لم تكتمل العملية: %@", $"exit {p.ExitCode}");
            return ok;
        }
        catch (System.ComponentModel.Win32Exception)
        {
            // The person pressed "No" on the UAC prompt.
            Message = L.T("لم تكتمل العملية: %@", L.T("أُلغيت"));
            return false;
        }
        catch (Exception e)
        {
            Message = L.T("لم تكتمل العملية: %@", e.Message);
            return false;
        }
    }

    private static int Schtasks(string arguments)
    {
        var p = Process.Start(new ProcessStartInfo("schtasks.exe", arguments) { CreateNoWindow = true, UseShellExecute = false });
        if (p == null) return -1;
        p.WaitForExit(30000);
        return p.ExitCode;
    }

    /// <summary>Runs elevated: copies this program to Program Files, registers and starts the task.</summary>
    public static int InstallElevated(string[] args)
    {
        try
        {
            int i = Array.IndexOf(args, "--state");
            var state = i >= 0 && i + 1 < args.Length ? args[i + 1] : BlockEngine.StatePath;
            Schtasks($"/End /TN \"{TaskName}\"");
            Directory.CreateDirectory(InstallDir);
            var self = Environment.ProcessPath ?? throw new InvalidOperationException("no process path");
            if (!string.Equals(Path.GetFullPath(self), Path.GetFullPath(Binary), StringComparison.OrdinalIgnoreCase))
            {
                for (int k = 0; k < 10; k++)
                {
                    try { File.Copy(self, Binary, true); break; }
                    catch (IOException) when (k < 9) { Thread.Sleep(500); }   // the old copy is still exiting
                }
            }
            var xml = Path.Combine(Path.GetTempPath(), "waqti-blocker-task.xml");
            File.WriteAllText(xml, TaskXml(Binary, $"--blocker-daemon --state \"{state}\""), Encoding.Unicode);
            int r = Schtasks($"/Create /F /TN \"{TaskName}\" /XML \"{xml}\"");
            try { File.Delete(xml); } catch { }
            if (r != 0) return 2;
            Schtasks($"/Run /TN \"{TaskName}\"");
            return 0;
        }
        catch { return 1; }
    }

    /// <summary>Runs elevated: stops and deletes the task, cleans the hosts file, removes the copy.</summary>
    public static int UninstallElevated(string[] args)
    {
        try
        {
            Schtasks($"/End /TN \"{TaskName}\"");
            Schtasks($"/Delete /F /TN \"{TaskName}\"");
            Thread.Sleep(500);
            BlockerDaemon.Clean(args);
            try { if (File.Exists(Binary)) File.Delete(Binary); } catch { }
            return 0;
        }
        catch { return 1; }
    }
}

/// <summary>The elevated loop (runs as SYSTEM from the scheduled task). Same logic as the Mac daemon.</summary>
public static class BlockerDaemon
{
    public static string StickyPath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Waqti", "sticky.json");

    private static string? Arg(string[] args, string name)
    {
        int i = Array.IndexOf(args, name);
        return i >= 0 && i + 1 < args.Length ? args[i + 1] : null;
    }

    /// <summary>Entry point for `Waqti.exe --blocker-daemon --state &lt;file&gt; [--hosts &lt;file&gt;] [--once]`.</summary>
    public static int Run(string[] args)
    {
        var statePath = Arg(args, "--state") ?? BlockEngine.StatePath;
        var hostsPath = Arg(args, "--hosts") ?? HostsFile.WindowsPath;
        bool once = args.Contains("--once");
        List<string>? lastSites = null;
        do
        {
            try
            {
                var now = DateTime.Now;
                var sticky = LoadSticky().Where(e => e.Until is DateTime u && u > now).ToList();
                var sites = new HashSet<string>();
                if (File.Exists(statePath) && BlockerState.Parse(File.ReadAllText(statePath)) is BlockerState st)
                    foreach (var e in st.Entries)
                    {
                        sites.Add(e.Site);
                        if (e.Until is DateTime u && u > now && !sticky.Any(s => s.Site == e.Site && s.Until == u)) sticky.Add(e);
                    }
                foreach (var s in sticky) sites.Add(s.Site);
                SaveSticky(sticky);
                var list = sites.OrderBy(s => s, StringComparer.Ordinal).ToList();
                if (lastSites == null || !list.SequenceEqual(lastSites))
                {
                    if (File.Exists(hostsPath))
                    {
                        var current = File.ReadAllText(hostsPath);
                        var next = HostsFile.RenderCrlf(current, list);
                        if (next != current)
                        {
                            WriteHosts(hostsPath, next);
                            FlushDns();
                        }
                    }
                    SetSecureDns(off: list.Count > 0);
                    lastSites = list;
                }
            }
            catch { /* keep going: a locked hosts file (antivirus scan) is retried 2 s later */ }
            if (!once) Thread.Sleep(2000);
        } while (!once);
        return 0;
    }

    public static int Clean(string[] args)
    {
        var hostsPath = Arg(args, "--hosts") ?? HostsFile.WindowsPath;
        try
        {
            if (File.Exists(hostsPath)) WriteHosts(hostsPath, HostsFile.RenderCrlf(File.ReadAllText(hostsPath), Array.Empty<string>()));
            SetSecureDns(off: false);
            if (File.Exists(StickyPath)) File.Delete(StickyPath);
            FlushDns();
        }
        catch { }
        return 0;
    }

    private static void WriteHosts(string path, string text)
    {
        // The hosts file is often marked read-only by "hosts protectors"; keep its attributes as they were.
        var attrs = File.GetAttributes(path);
        if ((attrs & FileAttributes.ReadOnly) != 0) File.SetAttributes(path, attrs & ~FileAttributes.ReadOnly);
        File.WriteAllText(path, text, new UTF8Encoding(false));
        if ((attrs & FileAttributes.ReadOnly) != 0) File.SetAttributes(path, attrs);
    }

    private static List<BlockerState.Entry> LoadSticky()
    {
        try
        {
            if (!File.Exists(StickyPath)) return new();
            return JsonSerializer.Deserialize<List<BlockerState.Entry>>(File.ReadAllText(StickyPath), BlockerState.Json) ?? new();
        }
        catch { return new(); }
    }

    private static void SaveSticky(List<BlockerState.Entry> s)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(StickyPath)!);
            File.WriteAllText(StickyPath, JsonSerializer.Serialize(s, BlockerState.Json));
        }
        catch { }
    }

    private static void FlushDns()
    {
        try
        {
            var p = Process.Start(new ProcessStartInfo("ipconfig.exe", "/flushdns") { CreateNoWindow = true, UseShellExecute = false });
            p?.WaitForExit(5000);
        }
        catch { }
    }

    /// <summary>Chromium browsers read admin policies from HKLM\SOFTWARE\Policies. DnsOverHttpsMode=off makes them
    /// use the system resolver, which honours the hosts file.</summary>
    private static readonly string[] PolicyKeys =
    {
        @"SOFTWARE\Policies\Google\Chrome", @"SOFTWARE\Policies\Microsoft\Edge",
        @"SOFTWARE\Policies\BraveSoftware\Brave", @"SOFTWARE\Policies\Vivaldi",
    };

    private static void SetSecureDns(bool off)
    {
        if (!OperatingSystem.IsWindows()) return;
        foreach (var k in PolicyKeys)
        {
            try
            {
                if (off)
                {
                    using var key = Microsoft.Win32.Registry.LocalMachine.CreateSubKey(k, true);
                    key?.SetValue("DnsOverHttpsMode", "off", Microsoft.Win32.RegistryValueKind.String);
                }
                else
                {
                    using var key = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(k, true);
                    key?.DeleteValue("DnsOverHttpsMode", false);
                }
            }
            catch { }
        }
    }
}

/// <summary>Closes blocked programs (by file name) — the Windows counterpart of terminating apps by bundle id.</summary>
public static class AppEnforcer
{
    private static readonly HashSet<string> Closing = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>Returns the programs that were found running and are being closed now.</summary>
    public static List<string> Enforce(IReadOnlyCollection<string> exeNames)
    {
        var closed = new List<string>();
        if (!OperatingSystem.IsWindows() || exeNames.Count == 0) return closed;
        var self = Environment.ProcessId;
        foreach (var exe in exeNames)
        {
            var name = Path.GetFileNameWithoutExtension(exe);
            Process[] procs;
            try { procs = Process.GetProcessesByName(name); } catch { continue; }
            if (procs.Length == 0) continue;
            lock (Closing) { if (!Closing.Add(exe)) continue; }
            closed.Add(exe);
            var list = procs.Where(p => p.Id != self).ToList();
            Task.Run(async () =>
            {
                foreach (var p in list) { try { p.CloseMainWindow(); } catch { } }
                await Task.Delay(3000);
                foreach (var p in list) { try { if (!p.HasExited) p.Kill(true); } catch { } finally { p.Dispose(); } }
                lock (Closing) Closing.Remove(exe);
            });
        }
        return closed;
    }
}
