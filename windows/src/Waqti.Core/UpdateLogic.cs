using System;
using System.Collections.Generic;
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

    /// <summary>A release body that contains `&lt;!-- critical --&gt;` (any case, spaces inside allowed) is a required update:
    /// the popup hides «لاحقًا» and «تخطَّ هذه النسخة», and a skipped version is offered again.</summary>
    public static bool IsCritical(string? body) =>
        body != null && System.Text.RegularExpressions.Regex.IsMatch(body, @"<!--\s*critical\s*-->", System.Text.RegularExpressions.RegexOptions.IgnoreCase);

    /// <summary>The release body without HTML comments (markers for the app, never shown as notes).</summary>
    public static string StripComments(string body) => System.Text.RegularExpressions.Regex.Replace(body, @"<!--[\s\S]*?-->", "");

    /// <summary>The whole decision for one check (the Mac's UpdateLogic.offer): the newest release that has a Windows zip,
    /// if it is newer than `current` and not skipped, and whether it is required (any newer release is critical).
    /// `skipped` is ignored for a critical update and for «تحقّق الآن» (`manual`).</summary>
    public static (T release, bool critical)? Offer<T>(IEnumerable<T> releases, Func<T, string> version, Func<T, string?> body,
        Func<T, bool> installable, string current, string? skipped, bool manual) where T : class
    {
        var newer = releases.Where(r => IsNewer(version(r), current)).ToList();
        bool critical = newer.Any(r => IsCritical(body(r)));
        T? top = null;
        foreach (var r in newer.Where(installable)) if (top == null || IsNewer(version(r), version(top))) top = r;
        if (top == null) return null;
        if (!manual && !critical && skipped != null && !IsNewer(version(top), skipped)) return null;
        return (top, critical);
    }
}
