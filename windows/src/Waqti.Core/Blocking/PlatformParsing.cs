using System;

namespace Waqti.Core.Blocking;

/// <summary>Small pure parsers used by the Windows layer (tested here).</summary>
public static class PlatformParsing
{
    /// <summary>"USB\VID_05AC&amp;PID_12A8\00008030ABC" → "00008030ABC"; null for ids Windows makes up ("5&amp;1A2B&amp;0&amp;3").</summary>
    public static string? UsbSerial(string instanceId)
    {
        var parts = instanceId.Split('\\');
        if (parts.Length < 3) return null;
        var s = parts[^1].Trim();
        return s.Length == 0 || s.Contains('&') ? null : s;
    }

    /// <summary>"C:\Program Files\App\app.exe",0 → C:\Program Files\App\app.exe (null when it isn't an .exe).</summary>
    public static string? ExeFromIcon(string? displayIcon)
    {
        if (string.IsNullOrWhiteSpace(displayIcon)) return null;
        var s = displayIcon.Trim();
        var comma = s.LastIndexOf(',');
        if (comma > 0 && int.TryParse(s[(comma + 1)..].Trim(), out _)) s = s[..comma];
        s = s.Trim().Trim('"');
        return s.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? s : null;
    }
}
