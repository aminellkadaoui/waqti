using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Avalonia.Threading;
using Waqti.Core;
using Waqti.Core.Blocking;

namespace Waqti.App.Platform;

/// <summary>The link to the browser extension (browser-extension/): a tiny read-only HTTP service on 127.0.0.1:47615
/// only (never the network), like the Mac's ExtensionBridge. The extension asks GET /v1/rules every few seconds and gets
/// the page rules of what is blocked right now; GET /v1/blocked only counts a blocked page (no address is sent).</summary>
public static class ExtensionBridge
{
    private static TcpListener? _listener;
    /// <summary>Rules as JSON, refreshed on the UI thread every tick (the listener thread only reads this string).</summary>
    private static volatile string _payload = ExtensionBridgeProtocol.Serialize(new ExtensionBridgeProtocol.Payload());
    private static int _blockedHits;

    /// <summary>The extension talked to the app in the last 14 days.</summary>
    public static bool Installed(Settings s) => s.ExtensionLastSeen is DateTime d && (DateTime.Now - d).TotalDays < 14;

    /// <summary>Where the user loads the extension from («تحميل غير مُعبّأ»): a copy in the data folder, refreshed from
    /// the exe at every launch so an update also updates the extension.</summary>
    public static string Folder => Paths.File("browser-extension");

    public static void Start()
    {
        if (_listener != null || Snapshot.Running) return;
        Task.Run(CopyFolder);
        try
        {
            var l = new TcpListener(IPAddress.Loopback, ExtensionBridgeProtocol.Port);
            l.Server.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ExclusiveAddressUse, true);
            l.Start();
            _listener = l;
            new Thread(Loop) { IsBackground = true, Name = "waqti-extension-bridge" }.Start();
        }
        catch { _listener = null; /* port taken: the extension shows «Waqti is not running» */ }
    }

    /// <summary>Called every tick on the UI thread.</summary>
    public static void Update(AppState s)
    {
        var p = ExtensionBridgeProtocol.Build(s.Engine.Active, s.Engine.SessionEndsAt ?? OffAt(s));
        _payload = ExtensionBridgeProtocol.Serialize(p);
        var hits = Interlocked.Exchange(ref _blockedHits, 0);
        for (int i = 0; i < hits; i++) s.Engine.CountAttempt();
    }

    private static DateTime? OffAt(AppState s)
    {
        var last = s.Engine.Active.LastOrDefault();
        if (last == null) return null;
        return s.Settings.OffAt.TryGetValue(last.Id.ToString("D").ToUpperInvariant(), out var d) ? d : null;
    }

    private static void Loop()
    {
        while (_listener is { } l)
        {
            TcpClient c;
            try { c = l.AcceptTcpClient(); } catch { return; }
            ThreadPool.QueueUserWorkItem(_ => Serve(c));
        }
    }

    private static void Serve(TcpClient c)
    {
        try
        {
            using (c)
            {
                c.ReceiveTimeout = 3000; c.SendTimeout = 3000;
                var stream = c.GetStream();
                var buf = new byte[16 * 1024];
                int n = 0;
                while (n < buf.Length)
                {
                    int r = stream.Read(buf, n, buf.Length - n);
                    if (r <= 0) break;
                    n += r;
                    if (Encoding.ASCII.GetString(buf, 0, n).Contains("\r\n\r\n")) break;
                }
                var head = Encoding.UTF8.GetString(buf, 0, n);
                var lines = head.Split("\r\n");
                var start = lines[0].Split(' ');
                if (start.Length < 2) return;
                var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                foreach (var line in lines.Skip(1))
                {
                    var i = line.IndexOf(':');
                    if (i > 0) headers[line[..i].Trim().ToLowerInvariant()] = line[(i + 1)..].Trim();
                }
                var (status, body) = ExtensionBridgeProtocol.Handle(start[0].ToUpperInvariant(), start[1], headers, () => null!);
                if (status == 200) body = _payload;
                if (status == 200 && headers.ContainsKey("x-waqti-extension"))
                {
                    if (start[1].StartsWith("/v1/blocked", StringComparison.Ordinal)) Interlocked.Increment(ref _blockedHits);
                    Dispatcher.UIThread.Post(() =>
                    {
                        var st = AppState.Shared?.Settings;
                        if (st == null) return;
                        if (st.ExtensionLastSeen is not DateTime d || (DateTime.Now - d).TotalSeconds > 60) { st.ExtensionLastSeen = DateTime.Now; st.Save(); }
                    });
                }
                var bytes = Encoding.UTF8.GetBytes(body);
                var reason = status switch { 200 => "OK", 403 => "Forbidden", _ => "Not Found" };
                var resp = $"HTTP/1.1 {status} {reason}\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: {bytes.Length}\r\nConnection: close\r\n\r\n";
                stream.Write(Encoding.ASCII.GetBytes(resp));
                stream.Write(bytes);
            }
        }
        catch { }
    }

    /// <summary>Writes the extension's files (embedded in the exe) to the data folder.</summary>
    public static void CopyFolder()
    {
        try
        {
            var asm = typeof(ExtensionBridge).Assembly;
            const string prefix = "Waqti.Ext/";
            var names = asm.GetManifestResourceNames().Where(n => n.StartsWith(prefix, StringComparison.Ordinal)).ToList();
            if (names.Count == 0) return;
            foreach (var name in names)
            {
                var rel = name[prefix.Length..].Replace('\\', '/');
                if (rel.Contains("..")) continue;
                var dest = Path.Combine(Folder, rel.Replace('/', Path.DirectorySeparatorChar));
                Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                using var src = asm.GetManifestResourceStream(name);
                if (src == null) continue;
                using var f = File.Create(dest);
                src.CopyTo(f);
            }
        }
        catch { }
    }
}

/// <summary>USB devices connected now, with their serial numbers (SetupAPI, no permission needed), for the «الجوال
/// مفتاحًا (USB)» lock. The serial is the last part of the device instance id (USB\VID_xxxx&amp;PID_xxxx\SERIAL); ids
/// that Windows makes up for devices without a serial contain '&amp;' and are skipped.</summary>
public static class UsbKeys
{
    public sealed record Device(string Serial, string Name);

    public static List<Device> Connected()
    {
        var out_ = new List<Device>();
        if (!OperatingSystem.IsWindows()) return out_;
        IntPtr set = IntPtr.Zero;
        try
        {
            set = SetupDiGetClassDevs(IntPtr.Zero, "USB", IntPtr.Zero, DIGCF_PRESENT | DIGCF_ALLCLASSES);
            if (set == IntPtr.Zero || set == new IntPtr(-1)) return out_;
            var info = new SP_DEVINFO_DATA { cbSize = (uint)Marshal.SizeOf<SP_DEVINFO_DATA>() };
            for (uint i = 0; SetupDiEnumDeviceInfo(set, i, ref info); i++)
            {
                var id = new StringBuilder(512);
                if (!SetupDiGetDeviceInstanceId(set, ref info, id, id.Capacity, out _)) continue;
                var serial = SerialOf(id.ToString());
                if (serial == null || out_.Any(d => string.Equals(d.Serial, serial, StringComparison.OrdinalIgnoreCase))) continue;
                var name = Property(set, ref info, SPDRP_FRIENDLYNAME) ?? Property(set, ref info, SPDRP_DEVICEDESC) ?? "USB";
                out_.Add(new Device(serial, name));
            }
        }
        catch { }
        finally { if (set != IntPtr.Zero && set != new IntPtr(-1)) SetupDiDestroyDeviceInfoList(set); }
        return out_.OrderBy(d => d.Name, StringComparer.CurrentCulture).ToList();
    }

    public static string? SerialOf(string instanceId) => PlatformParsing.UsbSerial(instanceId);

    public static bool IsConnected(string? serial) =>
        !string.IsNullOrEmpty(serial) && Connected().Any(d => string.Equals(d.Serial, serial, StringComparison.OrdinalIgnoreCase));

    private static string? Property(IntPtr set, ref SP_DEVINFO_DATA info, uint prop)
    {
        var buf = new byte[1024];
        if (!SetupDiGetDeviceRegistryProperty(set, ref info, prop, out _, buf, (uint)buf.Length, out var size) || size < 2) return null;
        var s = Encoding.Unicode.GetString(buf, 0, (int)size).TrimEnd('\0').Trim();
        return s.Length == 0 ? null : s;
    }

    private const uint DIGCF_PRESENT = 0x2, DIGCF_ALLCLASSES = 0x4, SPDRP_DEVICEDESC = 0x0, SPDRP_FRIENDLYNAME = 0xC;

    [StructLayout(LayoutKind.Sequential)]
    private struct SP_DEVINFO_DATA { public uint cbSize; public Guid ClassGuid; public uint DevInst; public IntPtr Reserved; }

    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr SetupDiGetClassDevs(IntPtr classGuid, string enumerator, IntPtr hwnd, uint flags);
    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern bool SetupDiEnumDeviceInfo(IntPtr set, uint index, ref SP_DEVINFO_DATA info);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool SetupDiGetDeviceInstanceId(IntPtr set, ref SP_DEVINFO_DATA info, StringBuilder id, int size, out int required);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool SetupDiGetDeviceRegistryProperty(IntPtr set, ref SP_DEVINFO_DATA info, uint prop, out uint type, byte[] buffer, uint size, out uint required);
    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
}

/// <summary>Programs installed on this PC, for the «إضافة تطبيق…» picker: the Uninstall registry keys (machine, 32-bit
/// and user) and the Start-menu shortcuts. Each program is its exe's file name in lower case, like everywhere else.</summary>
public static class InstalledApps
{
    public sealed record App(string Exe, string Name, string? Path);

    private static List<App>? _cache;
    private static DateTime _cachedAt;

    public static List<App> All()
    {
        if (_cache != null && (DateTime.Now - _cachedAt).TotalMinutes < 5) return _cache;
        var found = new Dictionary<string, App>(StringComparer.OrdinalIgnoreCase);
        if (OperatingSystem.IsWindows())
        {
            try { FromShortcuts(found); } catch { }
            try { FromRegistry(found); } catch { }
        }
        _cache = found.Values.OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        _cachedAt = DateTime.Now;
        return _cache;
    }

    public static string? ExeFromIcon(string? displayIcon) => PlatformParsing.ExeFromIcon(displayIcon);

    private static bool Skip(string exe) =>
        exe.StartsWith("unins", StringComparison.OrdinalIgnoreCase) || exe.Contains("setup", StringComparison.OrdinalIgnoreCase)
        || exe.Contains("update", StringComparison.OrdinalIgnoreCase) || AppRules.IsProtected(exe) || exe.Equals("waqti.exe", StringComparison.OrdinalIgnoreCase);

    private static void Add(Dictionary<string, App> found, string path, string? name)
    {
        var exe = System.IO.Path.GetFileName(path).ToLowerInvariant();
        if (Skip(exe) || found.ContainsKey(exe)) return;
        var n = string.IsNullOrWhiteSpace(name) ? System.IO.Path.GetFileNameWithoutExtension(path) : name.Trim();
        found[exe] = new App(exe, n, path);
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static void FromRegistry(Dictionary<string, App> found)
    {
        const string key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall";
        var roots = new (Microsoft.Win32.RegistryKey root, string path)[]
        {
            (Microsoft.Win32.Registry.LocalMachine, key),
            (Microsoft.Win32.Registry.LocalMachine, @"Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"),
            (Microsoft.Win32.Registry.CurrentUser, key),
        };
        foreach (var (root, path) in roots)
        {
            using var k = root.OpenSubKey(path);
            if (k == null) continue;
            foreach (var sub in k.GetSubKeyNames())
            {
                try
                {
                    using var e = k.OpenSubKey(sub);
                    if (e == null || e.GetValue("SystemComponent") is int sc && sc == 1) continue;
                    var name = e.GetValue("DisplayName") as string;
                    if (string.IsNullOrWhiteSpace(name)) continue;
                    var exe = ExeFromIcon(e.GetValue("DisplayIcon") as string);
                    if (exe != null) Add(found, exe, name);
                }
                catch { }
            }
        }
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static void FromShortcuts(Dictionary<string, App> found)
    {
        var dirs = new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu),
            Environment.GetFolderPath(Environment.SpecialFolder.StartMenu),
        }.Where(d => d.Length > 0 && Directory.Exists(d));
        var shellType = Type.GetTypeFromProgID("WScript.Shell");
        if (shellType == null) return;
        dynamic? shell = Activator.CreateInstance(shellType);
        if (shell == null) return;
        try
        {
            foreach (var d in dirs)
                foreach (var lnk in Directory.EnumerateFiles(d, "*.lnk", SearchOption.AllDirectories))
                {
                    try
                    {
                        dynamic sc = shell.CreateShortcut(lnk);
                        string target = sc.TargetPath;
                        if (!string.IsNullOrEmpty(target) && target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                            Add(found, target, System.IO.Path.GetFileNameWithoutExtension(lnk));
                    }
                    catch { }
                }
        }
        finally { try { Marshal.FinalReleaseComObject(shell); } catch { } }
    }
}
