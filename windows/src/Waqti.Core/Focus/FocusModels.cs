using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Serialization;
using Waqti.Core.Blocking;
using Waqti.Core.Tracking;

namespace Waqti.Core.Focus;

public enum Distraction { None, Little, Lot }

/// <summary>A focus session: a stretch of time for one piece of work. The person decides, for THIS session,
/// what is work and what is a distraction, plus optional project keywords. Saved in sessions.json (Mac layout).</summary>
public sealed class FocusSession
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Title { get; set; } = "";
    [JsonPropertyName("taskID")] public Guid? TaskId { get; set; }
    public DateTime Start { get; set; }
    public DateTime PlannedEnd { get; set; }
    public DateTime? EndedAt { get; set; }
    public List<BlockedApp> WorkApps { get; set; } = new();
    public List<string> WorkSites { get; set; } = new();
    public List<string> Keywords { get; set; } = new();
    public List<string>? ExcludedSites { get; set; }
    public bool BlockDistractions { get; set; } = true;
    public int? Rating { get; set; }
    public Distraction? Distraction { get; set; }
    public string Note { get; set; } = "";

    [JsonIgnore] public DateTime End => EndedAt ?? PlannedEnd;
    [JsonIgnore] public bool IsRunning => EndedAt == null && DateTime.Now < PlannedEnd;

    public static string DistractionTitle(Distraction d) => d switch
    {
        Focus.Distraction.None => L.T("لا"), Focus.Distraction.Little => L.T("قليلًا"), _ => L.T("كثيرًا"),
    };
}

public sealed class ReportItem
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public string? BundleId { get; set; }
    public string? Domain { get; set; }
    public double Seconds { get; set; }
    public bool OnTask { get; set; }
}

/// <summary>What the session looked like, computed from the tracked activity.</summary>
public sealed class SessionReport
{
    public double OnTask { get; set; }
    public double OffTask { get; set; }
    public double Away { get; set; }
    public List<ReportItem> Items { get; set; } = new();
    public double LongestStreak { get; set; }
    public int FocusPercent => OnTask + OffTask > 0 ? (int)Math.Round(OnTask / (OnTask + OffTask) * 100, MidpointRounding.AwayFromZero) : 0;
}

public static class SiteFeatures
{
    /// <summary>Is this page one of the excluded parts ("site/path"; "site/$" = the home page only)?</summary>
    public static bool IsExcluded(IEnumerable<string> excluded, string domain, string? url)
    {
        if (url == null || !Uri.TryCreate(url, UriKind.Absolute, out var u)) return false;
        var path = u.AbsolutePath.ToLowerInvariant();
        foreach (var e in excluded)
        {
            var parts = e.Split('/', 2);
            if (parts.Length != 2 || !(domain == parts[0] || domain.EndsWith("." + parts[0]))) continue;
            if (parts[1] == "$") { if (path.Length == 0 || path == "/") return true; }
            else if (path.StartsWith("/" + parts[1])) return true;
        }
        return false;
    }
}

public static class FocusRules
{
    /// <summary>Is this piece of activity the work of the session?</summary>
    public static bool IsOnTask(ActivityEvent e, FocusSession s)
    {
        bool appOk = s.WorkApps.Any(a => string.Equals(a.BundleId, e.BundleId, StringComparison.OrdinalIgnoreCase));
        var d = e.Domain;
        bool siteOk = d != null && s.WorkSites.Any(w => Sites.Matches(w, d, e.Url));
        if (!appOk && !siteOk) return false;
        if (siteOk && d != null && SiteFeatures.IsExcluded(s.ExcludedSites ?? new(), d, e.Url)) return false;
        // Work sites count as they are; work apps must show a project keyword when keywords are set.
        if (siteOk || s.Keywords.Count == 0) return true;
        var hay = (e.Title + " " + (e.Url ?? "")).ToLowerInvariant();
        return s.Keywords.Any(k => k.Length > 0 && hay.Contains(k.ToLowerInvariant()));
    }

    public static SessionReport Report(FocusSession s, IEnumerable<ActivityEvent> events)
    {
        var r = new SessionReport();
        var grouped = new Dictionary<string, ReportItem>();
        double streak = 0;
        DateTime? lastEnd = null;
        foreach (var e in events.OrderBy(e => e.Start))
        {
            bool on = IsOnTask(e, s);
            if (on) r.OnTask += e.Seconds; else r.OffTask += e.Seconds;
            var key = (e.Domain ?? e.BundleId) + (on ? "|on" : "|off");
            if (!grouped.TryGetValue(key, out var it))
            {
                it = new ReportItem { Id = key, Title = e.Domain ?? e.AppName, BundleId = e.Domain == null ? e.BundleId : null, Domain = e.Domain, OnTask = on };
                grouped[key] = it;
            }
            it.Seconds += e.Seconds;
            if (on && lastEnd is DateTime l && (e.Start - l).TotalSeconds < 90) streak += e.Seconds;
            else if (on) streak = e.Seconds;
            else streak = 0;
            r.LongestStreak = Math.Max(r.LongestStreak, streak);
            lastEnd = on ? e.End : null;
        }
        r.Away = Math.Max(0, (s.End - s.Start).TotalSeconds - r.OnTask - r.OffTask);
        r.Items = grouped.Values.OrderByDescending(i => i.Seconds).ToList();
        return r;
    }
}

public sealed class FocusStore
{
    public List<FocusSession> Sessions { get; private set; } = new();
    public event Action? Changed;
    /// <summary>Raised when a session ends and waits for its review.</summary>
    public event Action<FocusSession>? ReviewRequested;
    private readonly string _path;

    public FocusStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "sessions.json");
        Sessions = AppleJson.Load<List<FocusSession>>(_path) ?? new();
    }

    public void Save()
    {
        AppleJson.Save(_path, Sessions);
        Changed?.Invoke();
    }

    public FocusSession? Running => Sessions.LastOrDefault(s => s.IsRunning);

    public void Start(FocusSession s)
    {
        if (Running is FocusSession r) Finish(r.Id, review: false);
        Sessions.Add(s);
        Save();
    }

    public void Finish(Guid id, bool review = true)
    {
        var s = Sessions.FirstOrDefault(x => x.Id == id);
        if (s == null) return;
        if (s.EndedAt == null) s.EndedAt = DateTime.Now < s.PlannedEnd ? DateTime.Now : s.PlannedEnd;
        Save();
        if (review) ReviewRequested?.Invoke(s);
    }

    public void SaveReview(FocusSession s)
    {
        int i = Sessions.FindIndex(x => x.Id == s.Id);
        if (i >= 0) Sessions[i] = s;
        Save();
    }

    /// <summary>Mark something counted as distraction as work, for this session.</summary>
    public void MarkAsWork(Guid id, ReportItem item)
    {
        var s = Sessions.FirstOrDefault(x => x.Id == id);
        if (s == null) return;
        if (item.Domain is string d && !s.WorkSites.Contains(d)) s.WorkSites.Add(d);
        if (item.BundleId is string b && !s.WorkApps.Any(a => a.BundleId == b)) s.WorkApps.Add(new BlockedApp { BundleId = b, Name = item.Title });
        Save();
    }

    /// <summary>Called every few seconds: a session that reached its end goes to review; a running session that
    /// blocks distractions gets a block made of every block list minus this session's work.</summary>
    public BlockList? Tick(BlockEngine engine)
    {
        var ended = Sessions.LastOrDefault(x => x.EndedAt == null && DateTime.Now >= x.PlannedEnd);
        if (ended != null) { Finish(ended.Id); return null; }
        var s = Running;
        if (s == null || !s.BlockDistractions) return null;
        var others = engine.Blocks.Where(b => !BlockList.IsQuickFocus(b)).ToList();
        var sites = others.SelectMany(b => b.Sites).ToHashSet();
        if (sites.Count == 0) foreach (var x in SiteCategories.All[0].sites.Concat(SiteCategories.All[1].sites)) sites.Add(x);
        sites = sites.Where(site => !s.WorkSites.Any(w => site == w || site.StartsWith(w + "/") || w.StartsWith(site))).ToHashSet();
        return new BlockList
        {
            Id = s.Id,
            Name = L.T("جلسة: %@", s.Title),
            Enabled = true,
            Sites = sites.OrderBy(x => x, StringComparer.Ordinal).ToList(),
            Apps = others.SelectMany(b => b.Apps).GroupBy(a => a.BundleId).Select(g => g.First())
                .Where(a => !s.WorkApps.Any(w => w.BundleId == a.BundleId)).ToList(),
        };
    }
}
