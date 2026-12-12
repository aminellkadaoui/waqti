using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Security;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Waqti.Core;
using Waqti.Core.Blocking;

namespace Waqti.App.Platform;

/// <summary>The system part of blocking, like Cold Turkey's service. A scheduled task «Waqti\Blocker» runs a copy of
/// this program (C:\Program Files\Waqti\waqti-blocker.exe --blocker-daemon) as SYSTEM, at start-up and every 5 minutes
/// if it stopped. Every 2 seconds it reads blocker-state.json and enforces it: sites in the hosts file, browsers'
/// encrypted DNS off, the whole internet through a firewall rule, blocked programs closed, the PC freeze kept on screen.
/// What is locked stays enforced even when Waqti is closed, killed, or its files are deleted.
/// Installing it shows one UAC prompt.</summary>
public sealed class BlockerService
{
    public const string TaskName = @"Waqti\Blocker";
    public static string InstallDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Waqti");
    public static string Binary => Path.Combine(InstallDir, "waqti-blocker.exe");
    /// <summary>C:\ProgramData\Waqti: written by the service (SYSTEM), readable by every user.</summary>
    public static string DataDir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Waqti");
    public static string HeartbeatPath => Path.Combine(DataDir, "heartbeat.json");
    public static string LogPath => Path.Combine(DataDir, "blocker.log");

    public string? Message { get; private set; }
    public ServiceHealth Health { get; private set; } = ServiceHealth.NotInstalled;
    public BlockerHeartbeat? Heartbeat { get; private set; }

    /// <summary>Installed and running (the heartbeat is fresh). False when it must be (re)installed.</summary>
    public bool Installed => Health == ServiceHealth.Working;

    /// <summary>One line for the screens: «تعمل» / «متوقفة» / «تحتاج إلى تحديث» / «غير مثبتة».</summary>
    public string HealthLabel => Health switch
    {
        ServiceHealth.Working => L.T("خدمة الحظر تعمل"),
        ServiceHealth.Stale => L.T("خدمة الحظر متوقفة"),
        ServiceHealth.Outdated => L.T("خدمة الحظر تحتاج إلى تحديث"),
        _ => L.T("خدمة الحظر غير مثبتة"),
    };

    /// <summary>Reads the heartbeat and decides the health. A normal user can't query the SYSTEM task, so the
    /// heartbeat and the running process are what count. Call off the UI thread.</summary>
    public ServiceHealth Refresh()
    {
        if (!OperatingSystem.IsWindows()) { Health = ServiceHealth.NotInstalled; return Health; }
        BlockerHeartbeat? hb = null;
        try { if (File.Exists(HeartbeatPath)) hb = BlockerHeartbeat.Parse(File.ReadAllText(HeartbeatPath)); } catch { }
        Heartbeat = hb;
        Health = ServiceStatus.Evaluate(File.Exists(Binary), DaemonRunning(), hb, DateTime.UtcNow);
        return Health;
    }

    private static bool DaemonRunning()
    {
        try
        {
            var ps = Process.GetProcessesByName(Path.GetFileNameWithoutExtension(Binary));
            // The freeze cover runs from the same file in the user's session; the service runs in session 0.
            bool any = ps.Any(p => { try { return p.SessionId == 0; } catch { return true; } });
            foreach (var p in ps) p.Dispose();
            return any;
        }
        catch { return false; }
    }

    /// <summary>Task Scheduler XML (UTF-16): at start-up and again every 5 minutes (ignored while it runs, so a killed
    /// service comes back), SYSTEM, no execution time limit, restart on failure.</summary>
    public static string TaskXml(string exe, string arguments) => $@"<?xml version=""1.0"" encoding=""UTF-16""?>
<Task version=""1.2"" xmlns=""http://schemas.microsoft.com/windows/2004/02/mit/task"">
  <RegistrationInfo><Description>Waqti blocker: keeps blocked sites, programs, locks and the PC freeze in force.</Description></RegistrationInfo>
  <Triggers>
    <BootTrigger><Enabled>true</Enabled></BootTrigger>
    <TimeTrigger><Repetition><Interval>PT5M</Interval><StopAtDurationEnd>false</StopAtDurationEnd></Repetition><StartBoundary>2024-01-01T00:00:00</StartBoundary><Enabled>true</Enabled></TimeTrigger>
  </Triggers>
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

    /// <summary>Uninstall also clears Waqti's lines from the hosts file. Refused while a lock or a freeze holds
    /// (here, and again by the elevated uninstaller, which reads what the service holds).</summary>
    public Task<bool> UninstallAsync()
    {
        if (AppState.Shared?.Engine.AnyLockActive == true)
        {
            Message = L.T("لا يمكن إزالة خدمة الحظر ما دام هناك قفل فعّال أو تجميد.");
            return Task.FromResult(false);
        }
        return RunElevated("--blocker-uninstall", L.T("تم حذف خدمة الحظر."));
    }

    private async Task<bool> RunElevated(string arguments, string done)
    {
        try
        {
            var exe = Environment.ProcessPath ?? "";
            var p = Process.Start(new ProcessStartInfo(exe, arguments) { UseShellExecute = true, Verb = "runas" });
            if (p == null) { Message = L.T("لم تكتمل العملية: %@", L.T("أُلغيت")); return false; }
            await p.WaitForExitAsync();
            bool ok = p.ExitCode == 0;
            Message = ok ? done
                : p.ExitCode == ExitLocked ? L.T("لا يمكن إزالة خدمة الحظر ما دام هناك قفل فعّال أو تجميد.")
                : L.T("لم تكتمل العملية: %@", $"exit {p.ExitCode}");
            await Task.Run(Refresh);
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

    public const int ExitLocked = 3;

    internal static int Schtasks(string arguments)
    {
        try
        {
            var p = Process.Start(new ProcessStartInfo("schtasks.exe", arguments) { CreateNoWindow = true, UseShellExecute = false });
            if (p == null) return -1;
            p.WaitForExit(30000);
            return p.ExitCode;
        }
        catch { return -1; }
    }

    private static void StopDaemons()
    {
        Schtasks($"/End /TN \"{TaskName}\"");
        try
        {
            foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(Binary)))
            {
                try { if (p.Id != Environment.ProcessId) { p.Kill(); p.WaitForExit(3000); } } catch { } finally { p.Dispose(); }
            }
        }
        catch { }
    }

    /// <summary>Runs elevated: copies this program to Program Files, registers and starts the task.</summary>
    public static int InstallElevated(string[] args)
    {
        var log = new BlockerLog();
        try
        {
            var state = Args.Value(args, "--state");
            if (string.IsNullOrWhiteSpace(state)) state = BlockerDaemon.FindStateFile(null) ?? BlockEngine.StatePath;
            log.Write($"install: state={state} exists={File.Exists(state)}");
            // The old service is stopped only to replace its file; what it held (sticky.json) is kept.
            StopDaemons();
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
            if (r != 0) { log.Write($"install: schtasks /Create failed ({r})"); return 2; }
            Schtasks($"/Run /TN \"{TaskName}\"");
            log.Write("install: done");
            return 0;
        }
        catch (Exception e) { log.Write("install failed: " + e.Message); return 1; }
    }

    /// <summary>Runs elevated: refuses while the service holds a lock or a freeze; otherwise stops and deletes the task,
    /// cleans the hosts file, policies and firewall rule, and removes the copy.</summary>
    public static int UninstallElevated(string[] args)
    {
        var log = new BlockerLog();
        try
        {
            if (BlockerDaemon.HoldsLock())
            {
                log.Write("uninstall refused: a lock or a freeze is active");
                return ExitLocked;
            }
            StopDaemons();
            Schtasks($"/Delete /F /TN \"{TaskName}\"");
            Thread.Sleep(500);
            BlockerDaemon.Clean(args);
            try { if (File.Exists(Binary)) File.Delete(Binary); } catch { }
            try { if (File.Exists(HeartbeatPath)) File.Delete(HeartbeatPath); } catch { }
            log.Write("uninstall: done");
            return 0;
        }
        catch (Exception e) { log.Write("uninstall failed: " + e.Message); return 1; }
    }
}

/// <summary>C:\ProgramData\Waqti\blocker.log, kept small (256 KB, one older file). `Once` writes a repeated message
/// only when it changes, so a failure repeated every 2 seconds doesn't fill it.</summary>
public sealed class BlockerLog
{
    private const long MaxBytes = 256 * 1024;
    private string? _last;

    public void Write(string message)
    {
        try
        {
            Directory.CreateDirectory(BlockerService.DataDir);
            var path = BlockerService.LogPath;
            if (File.Exists(path) && new FileInfo(path).Length > MaxBytes) File.Move(path, path + ".1", true);
            File.AppendAllText(path, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {message}\r\n", new UTF8Encoding(false));
        }
        catch { }
    }

    public void Once(string message)
    {
        if (message == _last) return;
        _last = message;
        Write(message);
    }
}

/// <summary>The loop that runs as SYSTEM from the scheduled task.</summary>
public static class BlockerDaemon
{
    public static string StickyPath => Path.Combine(BlockerService.DataDir, "sticky.json");
    private static readonly BlockerLog Log = new();

    /// <summary>The state file named on the command line, or (when that path is missing: wrong quoting, a different
    /// admin account, a moved profile) the most recently written Waqti state file of any user on this PC.</summary>
    public static string? FindStateFile(string? given)
    {
        if (!string.IsNullOrWhiteSpace(given) && File.Exists(given)) return given;
        try
        {
            // C:\Users\Public\Documents → C:\Users
            var pub = Path.GetDirectoryName(Environment.GetFolderPath(Environment.SpecialFolder.CommonDocuments));
            var users = pub == null ? null : Path.GetDirectoryName(pub);
            if (users == null || !Directory.Exists(users)) return given;
            return Directory.EnumerateDirectories(users)
                .Select(u => Path.Combine(u, "AppData", "Roaming", "Waqt", "blocker-state.json"))
                .Where(File.Exists)
                .OrderByDescending(File.GetLastWriteTimeUtc)
                .FirstOrDefault() ?? given;
        }
        catch { return given; }
    }

    /// <summary>Windows' start-up counter (changes at every boot; a clock change doesn't touch it).</summary>
    public static string BootId()
    {
        if (OperatingSystem.IsWindows())
        {
            try
            {
                using var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters");
                if (k?.GetValue("BootId") is int id) return "b" + id;
            }
            catch { }
        }
        return "";   // unknown: locks fall back to the start-up time
    }

    /// <summary>For the service's own bookkeeping, which needs some id: the start-up counter, or the start-up time.</summary>
    private static string DaemonBootId()
    {
        var id = BootId();
        if (id.Length > 0) return id;
        var boot = DateTime.UtcNow - TimeSpan.FromMilliseconds(Environment.TickCount64);
        return "t" + (boot.Ticks / TimeSpan.TicksPerHour);
    }

    private static DaemonMemory LoadMemory()
    {
        try { return File.Exists(StickyPath) ? DaemonMemory.Parse(File.ReadAllText(StickyPath)) : new(); } catch { return new(); }
    }

    private static void SaveMemory(DaemonMemory m)
    {
        try
        {
            Directory.CreateDirectory(BlockerService.DataDir);
            Paths.WriteAtomic(StickyPath, m.Serialize());
        }
        catch (Exception e) { Log.Once("sticky.json: " + e.Message); }
    }

    /// <summary>For the uninstaller: does the service hold a lock or a freeze right now?</summary>
    public static bool HoldsLock()
    {
        var m = LoadMemory();
        var boot = DaemonBootId();
        if (m.Boot == boot) TrustedClock.Skew = TimeSpan.FromSeconds(m.SkewSeconds);
        var now = TrustedClock.Now;
        return m.Holds.Any(h => (h.Until is DateTime u && u > now) || (h.UntilReboot && h.Boot == boot) || (h.Locked && h.Until == null));
    }

    /// <summary>Entry point for `waqti-blocker.exe --blocker-daemon --state &lt;file&gt; [--hosts &lt;file&gt;] [--once]`.</summary>
    public static int Run(string[] args)
    {
        using var single = new Mutex(false, @"Global\Waqti.Blocker");
        bool owned;
        try { owned = single.WaitOne(0); } catch (AbandonedMutexException) { owned = true; }
        if (!owned) return 0;   // another copy is already enforcing

        var given = Args.Value(args, "--state");
        var hostsPath = Args.Value(args, "--hosts") ?? HostsFile.WindowsPath;
        bool once = args.Contains("--once");
        var boot = DaemonBootId();
        var memory = LoadMemory();
        if (memory.Boot != boot) { memory.Boot = boot; memory.SkewSeconds = 0; }   // a clock change is forgotten at restart
        var clock = new ClockGuard(TimeSpan.FromSeconds(memory.SkewSeconds));
        Log.Write($"start: pid={Environment.ProcessId} state={given} boot={boot} protocol={BlockerState.Protocol}");

        var apps = new AppKiller(Log);
        var freeze = new FreezeKeeper(Log);
        var firewall = new InternetFirewall(Log);
        string? lastKey = null, lastHosts = null;
        int tick = 0, repairs = 0;
        do
        {
            tick++;
            string? statePath = given;
            try
            {
                if (clock.Observe(DateTime.UtcNow, Environment.TickCount64))
                    Log.Write($"clock changed: skew now {clock.Skew.TotalMinutes:0.#} min");
                TrustedClock.Skew = clock.Skew;
                memory.SkewSeconds = clock.Skew.TotalSeconds;
                var now = TrustedClock.Now;

                statePath = FindStateFile(given);
                BlockerState? state = null;
                if (statePath != null && File.Exists(statePath))
                {
                    try { state = BlockerState.Parse(File.ReadAllText(statePath)); } catch (IOException) { }
                }
                Log.Once(state == null ? $"state file missing or unreadable: {statePath} (keeping what is locked)" : $"state file: {statePath}");
                var before = memory.Serialize();
                var e = DaemonMerge.Merge(memory, state, now, boot);
                if (memory.Serialize() != before || tick % 30 == 1) SaveMemory(memory);

                // Sites: rewrite when they change, and whenever the file lost Waqti's section (antivirus, another tool).
                var sites = e.Sites.ToList();
                var key = string.Join("|", sites);
                if (File.Exists(hostsPath))
                {
                    var current = File.ReadAllText(hostsPath);
                    if (!HostsFile.IsApplied(current, sites))
                    {
                        if (key == lastHosts) { repairs++; Log.Write("hosts file was changed by another program: re-applied"); }
                        WriteHosts(hostsPath, HostsFile.RenderCrlf(current, sites));
                        FlushDns();
                        Log.Write($"hosts: {sites.Count} sites");
                    }
                    lastHosts = key;
                }
                else Log.Once("hosts file not found: " + hostsPath);

                bool policiesOn = BrowserPolicies.ShouldApply(sites.Count, e.Internet);
                if (e.Key != lastKey || tick % 15 == 0)
                {
                    if (Policies.Apply(policiesOn, memory)) { SaveMemory(memory); FlushDns(); Log.Write($"browser policies: {(policiesOn ? "on" : "off")}"); }
                    firewall.Apply(e.Internet, e.InternetAllow, refresh: e.Key != lastKey || tick % 30 == 0);
                    if (e.Key != lastKey)
                        Log.Write($"enforcing: {sites.Count} sites, {e.Apps.Count} programs, internet={(e.Internet ? "blocked" : "open")}, freeze={(e.FreezeUntil is DateTime f ? f.ToString("HH:mm") : "-")}");
                    lastKey = e.Key;
                }

                bool frozen = e.FreezeUntil is DateTime fu && fu > now;
                apps.Enforce(e.Apps, frozen ? AppRules.FreezeEscapeTools : Array.Empty<string>());
                freeze.Keep(frozen ? e.FreezeUntil!.Value - now : null, e.FreezeTitle, e.FreezeAllowed);

                if (tick % 5 == 1) WriteHeartbeat(statePath, state != null, e, repairs, null, apps);
            }
            catch (Exception ex)
            {
                // Keep going: a locked hosts file (antivirus scan) is retried 2 s later.
                var error = ex.GetType().Name + ": " + ex.Message;
                Log.Once("error: " + error);
                if (tick % 5 == 1) WriteHeartbeat(statePath, false, null, repairs, error, apps);
            }
            if (!once) Thread.Sleep(2000);
        } while (!once);
        return 0;
    }

    private static void WriteHeartbeat(string? statePath, bool found, Enforced? e, int repairs, string? error, AppKiller apps)
    {
        try
        {
            var hb = new BlockerHeartbeat
            {
                Protocol = BlockerState.Protocol, At = DateTime.Now, SkewSeconds = TrustedClock.Skew.TotalSeconds,
                StatePath = statePath, StateFound = found, Sites = e?.Sites.Count ?? 0, Apps = e?.Apps.Count ?? 0,
                Internet = e?.Internet ?? false, FreezeUntil = e?.FreezeUntil, HostsRepairs = repairs,
                LastError = error, Kills = apps.Recent.ToList(),
            };
            Directory.CreateDirectory(BlockerService.DataDir);
            Paths.WriteAtomic(BlockerService.HeartbeatPath, hb.Serialize());
        }
        catch { }
    }

    public static int Clean(string[] args)
    {
        var hostsPath = Args.Value(args, "--hosts") ?? HostsFile.WindowsPath;
        try
        {
            if (File.Exists(hostsPath)) WriteHosts(hostsPath, HostsFile.RenderCrlf(File.ReadAllText(hostsPath), Array.Empty<string>()));
            var memory = LoadMemory();
            Policies.Apply(false, memory);
            Policies.RemoveLegacy();
            new InternetFirewall(Log).Apply(false, Array.Empty<string>(), true);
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
        try { File.WriteAllText(path, text, new UTF8Encoding(false)); }
        finally { if ((attrs & FileAttributes.ReadOnly) != 0) File.SetAttributes(path, attrs); }
    }

    internal static void FlushDns() => Run("ipconfig.exe", "/flushdns", 5000);

    internal static int Run(string exe, string arguments, int wait)
    {
        try
        {
            using var p = Process.Start(new ProcessStartInfo(exe, arguments) { CreateNoWindow = true, UseShellExecute = false });
            if (p == null) return -1;
            p.WaitForExit(wait);
            return p.HasExited ? p.ExitCode : -1;
        }
        catch { return -1; }
    }

    /// <summary>Browser policies in HKLM\SOFTWARE\Policies (see BrowserPolicies for the rules).</summary>
    private static class Policies
    {
        /// <summary>Returns true when something changed.</summary>
        public static bool Apply(bool on, DaemonMemory memory)
        {
            if (!OperatingSystem.IsWindows()) return false;
            var current = new Dictionary<string, object?>();
            foreach (var v in BrowserPolicies.WhileBlocking)
            {
                try
                {
                    using var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(v.Key);
                    current[v.Id] = k?.GetValue(v.Name);
                }
                catch { current[v.Id] = null; }
            }
            var steps = BrowserPolicies.Plan(on, current, memory.Policies);
            foreach (var s in steps)
            {
                try
                {
                    using var k = Microsoft.Win32.Registry.LocalMachine.CreateSubKey(s.Value.Key, true);
                    if (k == null) continue;
                    switch (s.Do)
                    {
                        case BrowserPolicies.Action.Set: Write(k, s.Value.Name, s.Value.Data); break;
                        case BrowserPolicies.Action.Restore: Write(k, s.Value.Name, s.Previous!); break;
                        default: k.DeleteValue(s.Value.Name, false); break;
                    }
                }
                catch (Exception e) { Log.Once("policy " + s.Value.Id + ": " + e.Message); }
            }
            return steps.Count > 0;
        }

        private static void Write(Microsoft.Win32.RegistryKey k, string name, object data)
        {
            if (!OperatingSystem.IsWindows()) return;
            if (data is JsonElement j) data = j.ValueKind == JsonValueKind.Number ? j.GetInt32() : (object)(j.GetString() ?? "");
            if (data is int or long) k.SetValue(name, Convert.ToInt32(data), Microsoft.Win32.RegistryValueKind.DWord);
            else k.SetValue(name, data.ToString() ?? "", Microsoft.Win32.RegistryValueKind.String);
        }

        /// <summary>0.2.x set DnsOverHttpsMode without remembering it; remove those on uninstall.</summary>
        public static void RemoveLegacy()
        {
            if (!OperatingSystem.IsWindows()) return;
            foreach (var v in BrowserPolicies.WhileBlocking.Where(v => v.Name == "DnsOverHttpsMode"))
            {
                try
                {
                    using var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(v.Key, true);
                    if (k?.GetValue(v.Name) as string == "off") k.DeleteValue(v.Name, false);
                }
                catch { }
            }
        }
    }
}

/// <summary>Closes blocked programs from the service (works when Waqti is closed or killed). A program found running
/// is closed after 3 seconds, so the app (if running) can first close it gently and show its notice. Tools that could
/// end a freeze (Task Manager…) are closed at once while the PC is frozen.</summary>
internal sealed class AppKiller
{
    private readonly BlockerLog _log;
    private readonly Dictionary<int, (DateTime start, DateTime seen, string? path, string? original)> _procs = new();
    private readonly Dictionary<string, string?> _originals = new(StringComparer.OrdinalIgnoreCase);
    private readonly Queue<BlockerHeartbeat.Kill> _recent = new();
    public IEnumerable<BlockerHeartbeat.Kill> Recent => _recent;

    public AppKiller(BlockerLog log) { _log = log; }

    public void Enforce(IReadOnlyCollection<string> rules, IReadOnlyCollection<string> always)
    {
        if (!OperatingSystem.IsWindows() || (rules.Count == 0 && always.Count == 0)) { _procs.Clear(); return; }
        var now = DateTime.UtcNow;
        var alive = new HashSet<int>();
        foreach (var p in Process.GetProcesses())
        {
            try
            {
                if (p.Id == Environment.ProcessId || p.SessionId == 0) continue;   // services and Windows itself are never closed
                alive.Add(p.Id);
                DateTime start;
                try { start = p.StartTime; } catch { start = DateTime.MinValue; }
                if (!_procs.TryGetValue(p.Id, out var info) || info.start != start)
                {
                    var path = Win32.ProcessPath((uint)p.Id);
                    info = (start, now, path, path == null ? null : Original(path));
                    _procs[p.Id] = info;
                }
                var rule = rules.FirstOrDefault(r => AppRules.Matches(r, p.ProcessName, info.path, info.original));
                bool escapeTool = false;
                if (rule == null)
                {
                    rule = always.FirstOrDefault(r => AppRules.Matches(r, p.ProcessName, info.path, info.original));
                    escapeTool = rule != null;
                }
                if (rule == null) continue;
                if (!escapeTool && (now - info.seen).TotalSeconds < 3) continue;
                p.Kill(true);
                _log.Write($"closed {AppRules.Id(info.path ?? p.ProcessName)} (rule {rule})");
                if (!escapeTool)
                {
                    _recent.Enqueue(new BlockerHeartbeat.Kill { Exe = AppRules.Id(rule), At = DateTime.Now });
                    while (_recent.Count > 30) _recent.Dequeue();
                }
            }
            catch { }
            finally { p.Dispose(); }
        }
        foreach (var id in _procs.Keys.Where(k => !alive.Contains(k)).ToList()) _procs.Remove(id);
    }

    private string? Original(string path)
    {
        if (_originals.TryGetValue(path, out var o)) return o;
        try { o = FileVersionInfo.GetVersionInfo(path).OriginalFilename; } catch { o = null; }
        if (o != null && o.EndsWith(".mui", StringComparison.OrdinalIgnoreCase)) o = o[..^4];
        _originals[path] = o;
        return o;
    }
}

/// <summary>«حظر الإنترنت كله»: Windows Firewall outbound block rules for every public address except the allowed
/// sites (resolved again every minute), the local network and the PC's DNS servers.</summary>
internal sealed class InternetFirewall
{
    private const string RuleName = "Waqti - block internet";
    private readonly BlockerLog _log;
    private string? _applied;

    public InternetFirewall(BlockerLog log) { _log = log; }

    public void Apply(bool on, IEnumerable<string> allowSites, bool refresh)
    {
        if (!OperatingSystem.IsWindows()) return;
        if (!on)
        {
            if (_applied == "") return;
            BlockerDaemon.Run("netsh.exe", $"advfirewall firewall delete rule name=\"{RuleName}\"", 15000);
            if (_applied != null) _log.Write("internet: open");
            _applied = "";
            return;
        }
        if (!refresh && !string.IsNullOrEmpty(_applied)) return;
        var allowed = new List<IPAddress>();
        foreach (var site in allowSites)
            foreach (var host in HostsFile.HostNames(site).Take(2))   // the site and www.
            {
                try { allowed.AddRange(Dns.GetHostAddresses(host)); } catch { }
            }
        try
        {
            foreach (var nic in NetworkInterface.GetAllNetworkInterfaces().Where(n => n.OperationalStatus == OperationalStatus.Up))
                allowed.AddRange(nic.GetIPProperties().DnsAddresses);
        }
        catch { }
        var ranges = InternetRanges.BlockV4(allowed).Concat(InternetRanges.BlockV6(allowed)).ToList();
        var key = string.Join(",", ranges);
        if (key == _applied) return;
        BlockerDaemon.Run("netsh.exe", $"advfirewall firewall delete rule name=\"{RuleName}\"", 15000);
        // Several rules with the same name: netsh's remoteip list has a length limit.
        foreach (var chunk in ranges.Chunk(150))
        {
            int r = BlockerDaemon.Run("netsh.exe",
                $"advfirewall firewall add rule name=\"{RuleName}\" dir=out action=block enable=yes profile=any remoteip={string.Join(",", chunk)}", 15000);
            if (r != 0) _log.Once($"internet: netsh add rule failed ({r})");
        }
        _log.Write($"internet: blocked, {allowed.Count} allowed addresses");
        _applied = key;
    }
}

/// <summary>Keeps the freeze cover on the signed-in user's screen while the PC is frozen: starts
/// `waqti-blocker.exe --freeze-overlay` in the user's session (the service itself has no screen) and starts it again
/// within 2 seconds if it is closed or killed from Task Manager.</summary>
internal sealed class FreezeKeeper
{
    private readonly BlockerLog _log;
    private int _pid;
    private uint _session = uint.MaxValue;

    public FreezeKeeper(BlockerLog log) { _log = log; }

    public void Keep(TimeSpan? remaining, string title, IEnumerable<string> allowed)
    {
        if (!OperatingSystem.IsWindows()) return;
        if (remaining is not TimeSpan left || left <= TimeSpan.Zero)
        {
            if (_pid != 0) { try { using var p = Process.GetProcessById(_pid); p.Kill(); } catch { } _pid = 0; }
            return;
        }
        uint session = WTSGetActiveConsoleSessionId();
        if (session == uint.MaxValue) return;   // nobody signed in
        if (_pid != 0 && session == _session)
        {
            try { using var p = Process.GetProcessById(_pid); if (!p.HasExited) return; } catch { }
        }
        var args = $"--freeze-overlay --seconds {(int)Math.Ceiling(left.TotalSeconds)} --title \"{title.Replace("\"", "'")}\" --allow \"{string.Join(";", allowed).Replace("\"", "")}\"";
        _pid = StartInSession(session, BlockerService.Binary, args);
        _session = session;
        if (_pid != 0) _log.Write($"freeze: cover started in session {session}");
        else _log.Once($"freeze: could not start the cover (error {Marshal.GetLastWin32Error()})");
    }

    private static int StartInSession(uint session, string exe, string arguments)
    {
        IntPtr token = IntPtr.Zero, primary = IntPtr.Zero, env = IntPtr.Zero;
        try
        {
            if (!WTSQueryUserToken(session, out token)) return 0;
            if (!DuplicateTokenEx(token, 0x02000000, IntPtr.Zero, 2, 1, out primary)) return 0;
            CreateEnvironmentBlock(out env, primary, false);
            var si = new STARTUPINFO { cb = Marshal.SizeOf<STARTUPINFO>(), lpDesktop = @"winsta0\default" };
            var cmd = new StringBuilder($"\"{exe}\" {arguments}");
            const uint CREATE_UNICODE_ENVIRONMENT = 0x400;
            if (!CreateProcessAsUserW(primary, null, cmd, IntPtr.Zero, IntPtr.Zero, false, CREATE_UNICODE_ENVIRONMENT, env,
                    Path.GetDirectoryName(exe), ref si, out var pi)) return 0;
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
            return pi.dwProcessId;
        }
        finally
        {
            if (env != IntPtr.Zero) DestroyEnvironmentBlock(env);
            if (primary != IntPtr.Zero) CloseHandle(primary);
            if (token != IntPtr.Zero) CloseHandle(token);
        }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct STARTUPINFO
    {
        public int cb; public string? lpReserved; public string? lpDesktop; public string? lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

    [DllImport("kernel32.dll")] private static extern uint WTSGetActiveConsoleSessionId();
    [DllImport("wtsapi32.dll", SetLastError = true)] private static extern bool WTSQueryUserToken(uint session, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool DuplicateTokenEx(IntPtr token, uint access, IntPtr attrs, int level, int type, out IntPtr newToken);
    [DllImport("userenv.dll", SetLastError = true)] private static extern bool CreateEnvironmentBlock(out IntPtr env, IntPtr token, bool inherit);
    [DllImport("userenv.dll")] private static extern bool DestroyEnvironmentBlock(IntPtr env);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessAsUserW(IntPtr token, string? app, StringBuilder cmd, IntPtr pAttrs, IntPtr tAttrs, bool inherit,
        uint flags, IntPtr env, string? dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr h);
}

/// <summary>Closes blocked programs from the app: gently first (the window's close), then forcefully after 3 seconds.
/// Matches the file name, a full path, and renamed copies (original file name). Store apps match their real program
/// (not ApplicationFrameHost).</summary>
public static class AppEnforcer
{
    private static readonly HashSet<int> Closing = new();
    private static readonly Dictionary<string, string?> Originals = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>Returns the program ids whose programs were found running and are being closed now.</summary>
    public static List<string> Enforce(IReadOnlyCollection<string> rules)
    {
        var closed = new List<string>();
        if (!OperatingSystem.IsWindows() || rules.Count == 0) return closed;
        var self = Environment.ProcessId;
        int session;
        try { using var me = Process.GetCurrentProcess(); session = me.SessionId; } catch { session = -1; }
        var found = new List<(Process p, string rule)>();
        foreach (var p in Process.GetProcesses())
        {
            bool keep = false;
            try
            {
                if (p.Id == self || (session >= 0 && p.SessionId != session)) continue;
                lock (Closing) if (Closing.Contains(p.Id)) continue;
                var path = Win32.ProcessPath((uint)p.Id);
                string? original = null;
                if (path != null && !Originals.TryGetValue(path, out original))
                {
                    try { original = FileVersionInfo.GetVersionInfo(path).OriginalFilename; } catch { }
                    Originals[path] = original;
                }
                var rule = rules.FirstOrDefault(r => AppRules.Matches(r, p.ProcessName, path, original));
                if (rule == null) continue;
                found.Add((p, rule));
                keep = true;
            }
            catch { }
            finally { if (!keep) p.Dispose(); }
        }
        foreach (var g in found.GroupBy(f => f.rule, StringComparer.OrdinalIgnoreCase))
        {
            closed.Add(g.Key);
            var list = g.Select(f => f.p).ToList();
            lock (Closing) foreach (var p in list) Closing.Add(p.Id);
            Task.Run(async () =>
            {
                foreach (var p in list) { try { p.CloseMainWindow(); } catch { } }
                await Task.Delay(3000);
                foreach (var p in list)
                {
                    try { if (!p.HasExited) p.Kill(true); } catch { }
                    finally { lock (Closing) Closing.Remove(p.Id); p.Dispose(); }
                }
            });
        }
        return closed;
    }
}

/// <summary>Keyword blocking for windows: when the window in front has a blocked word in its title, a browser tab is
/// closed (Ctrl+W, as Cold Turkey's extension does) and any other window is asked to close.</summary>
public static class TitleEnforcer
{
    private static string? _lastKey;
    private static DateTime _lastAt;

    /// <summary>Returns (block name, keyword) when it acted.</summary>
    public static (string block, string keyword)? Check(BlockEngine engine)
    {
        if (!OperatingSystem.IsWindows() || !engine.Active.Any(b => b.Keywords is { Count: > 0 })) return null;
        if (Win32.Current() is not Win32.Foreground f || f.Pid == Environment.ProcessId) return null;
        var exe = AppRules.Id(f.ExePath);
        if (AppRules.IsProtected(exe)) return null;
        if (engine.KeywordIn(f.Title) is not var (block, keyword)) return null;
        var key = f.Hwnd + "|" + f.Title;
        if (key == _lastKey && (DateTime.UtcNow - _lastAt).TotalSeconds < 5) return null;
        _lastKey = key;
        _lastAt = DateTime.UtcNow;
        if (BrowserUrl.IsBrowser(exe)) Win32.CloseTab(f.Hwnd);
        else Win32.CloseWindow(f.Hwnd);
        return (block.Name, keyword);
    }
}
