using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace Waqti.App.Platform;

/// <summary>The few Win32 calls the tracker needs. They compile everywhere and are only called on Windows.</summary>
internal static class Win32
{
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder text, int max);
    [DllImport("user32.dll")] private static extern int GetWindowTextLengthW(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] private static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
    [DllImport("kernel32.dll")] private static extern uint GetTickCount();
    [DllImport("kernel32.dll")] private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder name, ref uint size);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr h);
    [DllImport("powrprof.dll")] private static extern uint CallNtPowerInformation(int level, IntPtr input, uint inputSize, out uint output, uint outputSize);

    private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

    private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
    private const int SystemExecutionState = 16;
    private const uint ES_DISPLAY_REQUIRED = 0x00000002;

    public readonly record struct Foreground(IntPtr Hwnd, uint Pid, string ExePath, string Title);

    public static Foreground? Current()
    {
        var hwnd = GetForegroundWindow();
        if (hwnd == IntPtr.Zero) return null;
        GetWindowThreadProcessId(hwnd, out var pid);
        var path = ProcessPath(pid) ?? "";
        // Store apps (UWP) live inside ApplicationFrameHost: the real app owns a child window.
        if (Path.GetFileName(path).Equals("ApplicationFrameHost.exe", StringComparison.OrdinalIgnoreCase))
        {
            uint child = 0;
            EnumChildWindows(hwnd, (h, _) =>
            {
                GetWindowThreadProcessId(h, out var p);
                if (p != pid) { child = p; return false; }
                return true;
            }, IntPtr.Zero);
            if (child != 0) { var cp = ProcessPath(child); if (cp != null) { pid = child; path = cp; } }
        }
        return new Foreground(hwnd, pid, path, WindowTitle(hwnd));
    }

    public static string WindowTitle(IntPtr hwnd)
    {
        int len = GetWindowTextLengthW(hwnd);
        if (len <= 0) return "";
        var sb = new StringBuilder(len + 1);
        GetWindowTextW(hwnd, sb, sb.Capacity);
        return sb.ToString();
    }

    public static string? ProcessPath(uint pid)
    {
        var h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
        if (h == IntPtr.Zero)
        {
            try { return Process.GetProcessById((int)pid).MainModule?.FileName; } catch { return null; }
        }
        try
        {
            var sb = new StringBuilder(1024);
            uint size = (uint)sb.Capacity;
            return QueryFullProcessImageNameW(h, 0, sb, ref size) ? sb.ToString() : null;
        }
        finally { CloseHandle(h); }
    }

    [DllImport("user32.dll")] private static extern bool PostMessageW(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] private static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

    /// <summary>Asks a window to close (like its ✕ button).</summary>
    public static void CloseWindow(IntPtr hwnd) => PostMessageW(hwnd, 0x0010 /* WM_CLOSE */, IntPtr.Zero, IntPtr.Zero);

    /// <summary>Closes the current browser tab with Ctrl+W, only if that window is still in front.</summary>
    public static void CloseTab(IntPtr hwnd)
    {
        if (GetForegroundWindow() != hwnd) return;
        const byte VK_CONTROL = 0x11, VK_W = 0x57;
        const uint KEYUP = 0x0002;
        keybd_event(VK_CONTROL, 0, 0, UIntPtr.Zero);
        keybd_event(VK_W, 0, 0, UIntPtr.Zero);
        keybd_event(VK_W, 0, KEYUP, UIntPtr.Zero);
        keybd_event(VK_CONTROL, 0, KEYUP, UIntPtr.Zero);
    }

    /// <summary>Seconds since the last keyboard or mouse input (any app).</summary>
    public static double IdleSeconds()
    {
        var info = new LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf<LASTINPUTINFO>() };
        if (!GetLastInputInfo(ref info)) return 0;
        return unchecked(GetTickCount() - info.dwTime) / 1000.0;
    }

    /// <summary>Is some app keeping the display on (a video playing, a call)? That is not "away".</summary>
    public static bool DisplayKeptAwake()
    {
        try { return CallNtPowerInformation(SystemExecutionState, IntPtr.Zero, 0, out var state, 4) == 0 && (state & ES_DISPLAY_REQUIRED) != 0; }
        catch { return false; }
    }

    private static readonly Dictionary<string, string> NameCache = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>"Google Chrome" from the program's version info, else its file name.</summary>
    public static string AppName(string exePath)
    {
        if (exePath.Length == 0) return "";
        lock (NameCache)
        {
            if (NameCache.TryGetValue(exePath, out var n)) return n;
            string name;
            try
            {
                var v = FileVersionInfo.GetVersionInfo(exePath);
                name = !string.IsNullOrWhiteSpace(v.FileDescription) ? v.FileDescription!.Trim()
                     : !string.IsNullOrWhiteSpace(v.ProductName) ? v.ProductName!.Trim()
                     : Path.GetFileNameWithoutExtension(exePath);
            }
            catch { name = Path.GetFileNameWithoutExtension(exePath); }
            NameCache[exePath] = name;
            return name;
        }
    }
}
