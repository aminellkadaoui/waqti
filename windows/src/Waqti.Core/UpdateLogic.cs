using System;
using System.Linq;

namespace Waqti.Core;

/// <summary>Pure update rules shared with the Mac (Shared/Updater.swift UpdateLogic).</summary>
public static class UpdateLogic
{
    /// <summary>"v1.2.3" → [1, 2, 3] (missing parts are 0).</summary>
    public static int[] Version(string v)
    {
        var parts = v.Trim().TrimStart('v', 'V').Split('.', '-', '+').Take(3).Select(p => int.TryParse(p, out var n) ? n : 0).ToList();
        while (parts.Count < 3) parts.Add(0);
        return parts.ToArray();
    }

    public static bool IsNewer(string a, string b)
    {
        var x = Version(a); var y = Version(b);
        for (int i = 0; i < 3; i++) if (x[i] != y[i]) return x[i] > y[i];
        return false;
    }

    /// <summary>«ما الجديد» once per new version. `seen` is the last version the user ran; a fresh install (not
    /// onboarded yet) shows nothing, an install from before this setting existed counts as an update.</summary>
    public static bool ShouldShowWhatsNew(string? seen, string current, bool onboarded) =>
        seen == null ? onboarded : IsNewer(current, seen);
}
