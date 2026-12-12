using System;
using System.Collections.Generic;
#if WINDOWS
using System.Windows.Automation;
#endif

namespace Waqti.App.Platform;

/// <summary>Address of the page in the frontmost browser window, read from the address bar through
/// UI Automation (Chrome, Edge, Brave, Vivaldi, Opera, Firefox). No extension and no network involved.</summary>
internal static class BrowserUrl
{
    public static readonly HashSet<string> Browsers = new(StringComparer.OrdinalIgnoreCase)
    {
        "chrome.exe", "msedge.exe", "brave.exe", "vivaldi.exe", "opera.exe", "firefox.exe", "arc.exe",
    };

    public static bool IsBrowser(string exe) => Browsers.Contains(exe);

    /// <summary>"youtube.com/watch?v=1" as shown in the bar → "https://youtube.com/watch?v=1".</summary>
    public static string? Normalize(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var v = value.Trim();
        if (v.Contains(' ')) return null;   // the person is typing a search
        if (v.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || v.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return v;
        if (v.StartsWith("chrome://") || v.StartsWith("edge://") || v.StartsWith("brave://") || v.StartsWith("about:")) return null;
        var host = v.Split('/', 2)[0];
        if (!host.Contains('.')) return null;
        return "https://" + v;
    }

#if WINDOWS
    private static readonly Dictionary<IntPtr, AutomationElement> Cache = new();
    private static readonly Condition EditCondition = new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Edit);

    public static string? Current(IntPtr hwnd, string exe)
    {
        if (!IsBrowser(exe)) return null;
        try
        {
            if (!Cache.TryGetValue(hwnd, out var edit))
            {
                var root = AutomationElement.FromHandle(hwnd);
                edit = root.FindFirst(TreeScope.Descendants, EditCondition);
                if (edit == null) return null;
                if (Cache.Count > 50) Cache.Clear();
                Cache[hwnd] = edit;
            }
            if (edit.TryGetCurrentPattern(ValuePattern.Pattern, out var p) && p is ValuePattern vp)
                return Normalize(vp.Current.Value);
            return null;
        }
        catch
        {
            Cache.Remove(hwnd);   // the window or its bar went away
            return null;
        }
    }
#else
    public static string? Current(IntPtr hwnd, string exe) => null;
#endif
}
