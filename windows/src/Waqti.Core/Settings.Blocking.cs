using System;
using System.Collections.Generic;

namespace Waqti.Core;

/// <summary>Blocking and focus preferences the Mac keeps in UserDefaults.</summary>
public sealed partial class Settings
{
    /// <summary>Last time the browser extension asked for the rules (Mac: extensionLastSeen).</summary>
    public DateTime? ExtensionLastSeen { get; set; }
    /// <summary>Session title → block list id used last for it (Mac: presetForTitle).</summary>
    public Dictionary<string, string> PresetForTitle { get; set; } = new();
    /// <summary>Block list of the running quick focus (Mac: quickFocusPreset).</summary>
    public string? QuickFocusPreset { get; set; }
    /// <summary>Quick focus stopped for a prayer: the time it still had (Mac: quickFocusPause).</summary>
    public QuickPause? QuickFocusPause { get; set; }
    /// <summary>Gentle warning when a session drifts to distractions (Mac: distractionWarnings).</summary>
    public bool DistractionWarnings { get; set; } = true;

    public Guid? RememberedPreset(string title) =>
        PresetForTitle.TryGetValue(title.Trim(), out var s) && Guid.TryParse(s, out var g) ? g : null;

    public void RememberPreset(Guid? id, string title)
    {
        var t = title.Trim();
        if (t.Length == 0) return;
        if (id is Guid g) PresetForTitle[t] = g.ToString("D").ToUpperInvariant(); else PresetForTitle.Remove(t);
        Save();
    }
}

public sealed class QuickPause
{
    public double Remaining { get; set; }
    public string? PrayerId { get; set; }
    public DateTime At { get; set; }
}
