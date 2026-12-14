using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace Waqti.Core;

/// <summary>What the Mac app keeps in UserDefaults, kept here in settings.json.</summary>
public sealed partial class Settings
{
    public string Language { get; set; } = "system";
    public bool Onboarded { get; set; }

    // Tracking
    public bool TrackingPaused { get; set; }
    public bool AskWhenBack { get; set; } = true;
    /// <summary>"fajr" (default) or "midnight": where a day begins for stats and the timeline (Mac: dayBeginsAt).</summary>
    public string DayBeginsAt { get; set; } = "fajr";
    public int IdleMinutes { get; set; } = 5;
    public bool TrackBrowserUrls { get; set; } = true;

    // Prayer
    public string? YabiladiLink { get; set; }
    public DateTime? YabiladiLastFetch { get; set; }
    public int PrayerGrace { get; set; } = 60;
    public int PrayerPrepMinutes { get; set; } = 5;
    /// <summary>The prayer reminder comes back every this many minutes until «صلّيت» (Mac: prayerNagRepeat).</summary>
    public int PrayerNagRepeat { get; set; } = 5;

    // Sounds (Mac: UserDefaults "sound.adhan" / "sound.prep" / "sound.other"): slot → sound name, "none" or "adhanFile".
    public Dictionary<string, string> Sounds { get; set; } = new();

    // Start with Windows: turned on once by itself (like the Mac login item), then only by the switch in Settings.
    public bool StartWithWindowsAsked { get; set; }

    // Updates (Platform/Updater.cs)
    public bool UpdatesAutoCheck { get; set; } = true;
    public string? UpdatesSkippedVersion { get; set; }
    /// <summary>«لا تسألني مرة أخرى» on the «فعّل الحظر في كل المتصفحات» card (Mac: UserDefaults serviceCard.never).</summary>
    public bool ServiceCardNever { get; set; }

    // Blocking
    public int PrayerFreezeMinutes { get; set; }
    public DateTime? FreezeUntil { get; set; }
    public Dictionary<string, int> Attempts { get; set; } = new();
    public Dictionary<string, DateTime> OffAt { get; set; } = new();

    // Calendar (Windows: Google "secret address in iCal format" links)
    public List<CalendarFeed> CalendarFeeds { get; set; } = new();
    public List<string> HiddenCalendars { get; set; } = new();

    // Assistant (Mac: assistant.provider, assistant.model.<provider>, assistant.reportsViewedAt). null = not chosen yet.
    public string? AssistantProvider { get; set; }
    public Dictionary<string, string> AssistantModels { get; set; } = new();
    public DateTime? ReportsViewedAt { get; set; }

    private string _path = "";

    public static Settings Load(string? folder = null)
    {
        var path = Path.Combine(folder ?? Paths.Folder, "settings.json");
        var s = AppleJson.Load<Settings>(path) ?? new Settings();
        s._path = path;
        return s;
    }

    public void Save()
    {
        if (_path.Length == 0) return;
        // Keep only the last two weeks of attempt counters.
        var cutoff = DateTime.Today.AddDays(-14).ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
        foreach (var k in Attempts.Keys.Where(k => string.CompareOrdinal(k, cutoff) < 0).ToList()) Attempts.Remove(k);
        AppleJson.Save(_path, this, pretty: true);
    }

    public int AttemptsFor(DateTime day) => Attempts.TryGetValue(day.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture), out var n) ? n : 0;
    public void SetAttempts(DateTime day, int n) { Attempts[day.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture)] = n; Save(); }
}

/// <summary>A calendar added by its iCal link (read-only for now).</summary>
public sealed class CalendarFeed
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Name { get; set; } = "";
    public string Url { get; set; } = "";
    /// <summary>#RRGGBB</summary>
    public string Color { get; set; } = "#0A84FF";
    public DateTime? LastFetch { get; set; }
    public string? LastError { get; set; }
}
