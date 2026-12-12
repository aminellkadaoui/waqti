using System;
using Waqti.Core;

namespace Waqti.App.Platform;

/// <summary>Start with Windows (the Mac login item): HKCU\Software\Microsoft\Windows\CurrentVersion\Run\Waqti =
/// "…\Waqti.exe" --background. Turned on once by itself on the first run, then only by the switch in Settings.
/// No administrator rights needed. Started this way, Waqti opens in the tray only.</summary>
public static class Startup
{
    public const string BackgroundArg = "--background";
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "Waqti";

    private static string Command => $"\"{Environment.ProcessPath}\" {BackgroundArg}";

    public static bool Supported => OperatingSystem.IsWindows() && !string.IsNullOrEmpty(Environment.ProcessPath)
        && !Environment.ProcessPath!.EndsWith("dotnet.exe", StringComparison.OrdinalIgnoreCase);

    public static bool Enabled
    {
        get
        {
            if (!OperatingSystem.IsWindows()) return false;
            try
            {
                using var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(RunKey);
                return k?.GetValue(ValueName) is string;
            }
            catch { return false; }
        }
    }

    public static bool Set(bool on)
    {
        if (!OperatingSystem.IsWindows() || !Supported) return false;
        try
        {
            using var k = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(RunKey, true);
            if (on) k.SetValue(ValueName, Command);
            else if (k.GetValue(ValueName) != null) k.DeleteValue(ValueName, false);
            return true;
        }
        catch { return false; }
    }

    /// <summary>At every launch: on by default the first time; afterwards keep the saved path up to date
    /// (the exe may have been moved or updated).</summary>
    public static void EnsureAtLaunch(Settings st)
    {
        if (!Supported) return;
        if (!st.StartWithWindowsAsked)
        {
            st.StartWithWindowsAsked = true;
            st.Save();
            Set(true);
        }
        else if (Enabled) Set(true);
    }
}
