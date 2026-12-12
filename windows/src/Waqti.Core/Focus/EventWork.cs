using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Serialization;
using Waqti.Core.Blocking;
using Waqti.Core.Calendar;

namespace Waqti.Core.Focus;

public enum EventWorkScope { ThisEvent, SameTitle }

/// <summary>What is "work" in a calendar event: the apps, sites and project words used in it. Saved for one event,
/// or for every event with the same title. While such an event is happening, Waqti treats it as a focus session.
/// event-work.json, the Mac's layout (Focus/EventWork.swift).</summary>
public sealed class EventWork
{
    /// <summary>"event:&lt;id&gt;" or "title:&lt;title&gt;".</summary>
    public string Key { get; set; } = "";
    public EventWorkScope Scope { get; set; } = EventWorkScope.SameTitle;
    public List<BlockedApp> WorkApps { get; set; } = new();
    public List<string> WorkSites { get; set; } = new();
    public List<string> Keywords { get; set; } = new();
    public List<string>? ExcludedSites { get; set; }
    public bool BlockDistractions { get; set; }
    [JsonExtensionData] public Dictionary<string, System.Text.Json.JsonElement>? Extra { get; set; }

    [JsonIgnore] public bool IsEmpty => WorkApps.Count == 0 && WorkSites.Count == 0 && Keywords.Count == 0;

    /// <summary>On Windows an event's identity is its iCal UID (the Mac uses the calendar item's external id).</summary>
    public static string KeyFor(CalEvent e, EventWorkScope scope) =>
        scope == EventWorkScope.ThisEvent ? "event:" + e.Uid : "title:" + e.Title;

    /// <summary>The same definition as a focus session over the event's time.</summary>
    public FocusSession SessionFor(CalEvent e) => new()
    {
        Title = e.Title, Start = e.Start, PlannedEnd = e.End,
        WorkApps = WorkApps.Select(a => new BlockedApp { BundleId = a.BundleId, Name = a.Name }).ToList(),
        WorkSites = WorkSites.ToList(), Keywords = Keywords.ToList(), ExcludedSites = ExcludedSites?.ToList(),
        BlockDistractions = BlockDistractions,
    };
}

public sealed class EventWorkStore
{
    public List<EventWork> Rules { get; private set; } = new();
    private readonly string _path;
    /// <summary>Events already turned into a session (so finishing one doesn't restart it).</summary>
    private readonly HashSet<string> _started = new();

    public EventWorkStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "event-work.json");
        var loaded = AppleJson.Load<List<EventWork>>(_path);
        if (loaded == null && File.Exists(_path)) Backup.KeepDamaged(_path);
        Rules = loaded ?? new();
    }

    private void Save() => AppleJson.Save(_path, Rules);

    /// <summary>The rule for this event: its own first, then the one for its title.</summary>
    public EventWork? RuleFor(CalEvent e) =>
        Rules.FirstOrDefault(r => r.Key == EventWork.KeyFor(e, EventWorkScope.ThisEvent))
        ?? Rules.FirstOrDefault(r => r.Key == EventWork.KeyFor(e, EventWorkScope.SameTitle));

    public void Set(EventWork r)
    {
        Rules.RemoveAll(x => x.Key == r.Key);
        if (!r.IsEmpty) Rules.Add(r);
        Save();
    }

    public void RemoveFor(CalEvent e)
    {
        Rules.RemoveAll(x => x.Key == EventWork.KeyFor(e, EventWorkScope.ThisEvent) || x.Key == EventWork.KeyFor(e, EventWorkScope.SameTitle));
        Save();
    }

    /// <summary>A calendar event with a work definition becomes a focus session while it happens. Returns the
    /// session to start (or null): only when no session runs, once per event occurrence.</summary>
    public FocusSession? SessionToStart(IEnumerable<CalEvent> events, bool sessionRunning, DateTime now)
    {
        if (sessionRunning || Rules.Count == 0) return null;
        foreach (var e in events.Where(e => !e.AllDay && e.Start <= now && e.End > now))
        {
            var key = e.Uid + "@" + AppleJson.ToUnix(e.Start).ToString(System.Globalization.CultureInfo.InvariantCulture);
            if (_started.Contains(key) || RuleFor(e) is not { } rule) continue;
            _started.Add(key);
            var s = rule.SessionFor(e);
            s.Start = e.Start > now.AddSeconds(-60) ? e.Start : now.AddSeconds(-60);
            s.UpdatedAt = now;
            return s;
        }
        return null;
    }
}

/// <summary>A saved set of what is work («الكتابة»، «البحث»…), reused in events and sessions (work-presets.json).</summary>
public sealed class WorkPreset
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public List<BlockedApp> Apps { get; set; } = new();
    public List<string> Sites { get; set; } = new();
    public List<string> Excluded { get; set; } = new();
    public string Keywords { get; set; } = "";
}

public sealed class WorkPresetStore
{
    public List<WorkPreset> Presets { get; private set; } = new();
    private readonly string _path;

    public WorkPresetStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "work-presets.json");
        var loaded = AppleJson.Load<List<WorkPreset>>(_path);
        if (loaded == null && File.Exists(_path)) Backup.KeepDamaged(_path);
        Presets = loaded ?? new();
    }

    public void Save() => AppleJson.Save(_path, Presets);

    /// <summary>Saves under a name, replacing a preset with the same name.</summary>
    public void Put(WorkPreset p)
    {
        Presets.RemoveAll(x => x.Name == p.Name);
        Presets.Add(p);
        Save();
    }

    public void Remove(Guid id) { Presets.RemoveAll(x => x.Id == id); Save(); }
}

/// <summary>Parts of big sites that can be work or distraction separately (the Mac's SiteFeatures.catalog).
/// A part is stored as "site/path"; "site/$" means the home page only.</summary>
public static class SiteFeatureCatalog
{
    public sealed record Feature(string Name, string Path);

    public static IReadOnlyList<Feature> For(string site)
    {
        var host = site.Split('/')[0];
        return host switch
        {
            "instagram.com" => new[] { new Feature(L.T("الصفحة الرئيسية (الفيد)"), "$"), new Feature("Reels", "reels"), new Feature(L.T("الرسائل"), "direct"), new Feature(L.T("الاستكشاف"), "explore"), new Feature(L.T("القصص"), "stories") },
            "youtube.com" => new[] { new Feature(L.T("الصفحة الرئيسية"), "$"), new Feature("Shorts", "shorts"), new Feature(L.T("الفيديوهات"), "watch"), new Feature(L.T("البحث"), "results"), new Feature(L.T("الاشتراكات"), "feed") },
            "facebook.com" => new[] { new Feature(L.T("الصفحة الرئيسية (الفيد)"), "$"), new Feature("Reels", "reel"), new Feature("Watch", "watch"), new Feature(L.T("الرسائل"), "messages"), new Feature("Marketplace", "marketplace") },
            "x.com" => new[] { new Feature(L.T("الصفحة الرئيسية"), "home"), new Feature(L.T("الاستكشاف"), "explore"), new Feature(L.T("الرسائل"), "messages"), new Feature(L.T("الإشعارات"), "notifications") },
            "tiktok.com" => new[] { new Feature(L.T("لك (For You)"), "$"), new Feature(L.T("المتابَعون"), "following"), new Feature(L.T("البحث"), "search"), new Feature(L.T("الرسائل"), "messages") },
            _ => Array.Empty<Feature>(),
        };
    }
}
