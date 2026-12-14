using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Serialization;
using Waqti.Core.Blocking;
using Waqti.Core.Prayer;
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
    /// <summary>«قائمة الحظر» of this session: one block list; null = all lists together (Mac key presetID).</summary>
    [JsonPropertyName("presetID")] public Guid? PresetId { get; set; }
    public int? Rating { get; set; }
    public Distraction? Distraction { get; set; }
    public string Note { get; set; } = "";
    /// <summary>When this session last changed (iPhone sync; optional).</summary>
    public DateTime? UpdatedAt { get; set; }
    /// <summary>Stretches when the session stood still for a prayer (optional). Paused time counts neither as focus
    /// nor as distraction.</summary>
    public List<Pause>? Pauses { get; set; }
    /// <summary>Keys from a newer app, kept when saving.</summary>
    [JsonExtensionData] public Dictionary<string, System.Text.Json.JsonElement>? Extra { get; set; }

    /// <summary>A stop for a prayer: from its get-ready time until «استئناف» (End is null while paused).</summary>
    public sealed class Pause
    {
        public DateTime Start { get; set; }
        public DateTime? End { get; set; }
        /// <summary>The prayer occurrence id ("maghrib@…"), so one prayer pauses a session only once.</summary>
        [JsonPropertyName("prayerID")] public string? PrayerId { get; set; }
    }

    [JsonIgnore] public DateTime End => EndedAt ?? PlannedEnd;
    /// <summary>Running includes «متوقفة للصلاة»: the session is not over, it waits for «استئناف».</summary>
    [JsonIgnore] public bool IsRunning => EndedAt == null && (IsPaused || DateTime.Now < PlannedEnd);
    [JsonIgnore] public Pause? OpenPause => EndedAt == null && Pauses is { Count: > 0 } ps && ps[^1].End == null ? ps[^1] : null;
    [JsonIgnore] public bool IsPaused => OpenPause != null;

    /// <summary>Time left on the countdown (frozen while paused).</summary>
    public TimeSpan Remaining(DateTime? now = null)
    {
        var t = PlannedEnd - (OpenPause?.Start ?? now ?? DateTime.Now);
        return t > TimeSpan.Zero ? t : TimeSpan.Zero;
    }

    /// <summary>Paused stretches as closed intervals (an open pause runs until `now`).</summary>
    public List<(DateTime start, DateTime end)> PauseIntervals(DateTime? now = null)
    {
        var n = now ?? DateTime.Now;
        var list = new List<(DateTime, DateTime)>();
        foreach (var p in Pauses ?? new())
        {
            var e = p.End ?? (n > p.Start ? n : p.Start);
            if (e > p.Start) list.Add((p.Start, e));
        }
        return list;
    }

    /// <summary>Session time between `from` and `to` (at most until now), without the prayer pauses.</summary>
    public TimeSpan ActiveTime(DateTime? from = null, DateTime? to = null, DateTime? now = null)
    {
        var n = now ?? DateTime.Now;
        var a = from is DateTime f && f > Start ? f : Start;
        var b = new[] { End, to ?? DateTime.MaxValue, n }.Min();
        if (b <= a) return TimeSpan.Zero;
        double paused = PauseIntervals(n).Sum(p => Math.Max(0, ((p.end < b ? p.end : b) - (p.start > a ? p.start : a)).TotalSeconds));
        return TimeSpan.FromSeconds(Math.Max(0, (b - a).TotalSeconds - paused));
    }

    /// <summary>The events cut to the session's working time (prayer pauses removed).</summary>
    public List<ActivityEvent> ActiveEvents(IEnumerable<ActivityEvent> events, DateTime? now = null)
    {
        var gaps = PauseIntervals(now);
        if (gaps.Count == 0) return events.ToList();
        var out_ = new List<ActivityEvent>();
        foreach (var e in events)
        {
            var pieces = new List<ActivityEvent> { e };
            foreach (var g in gaps)
                pieces = pieces.SelectMany(x =>
                {
                    if (!(x.End > g.start && x.Start < g.end)) return new[] { x };
                    var o = new List<ActivityEvent>();
                    if (x.Start < g.start) o.Add(x with { End = g.start });
                    if (x.End > g.end) o.Add(x with { Start = g.end });
                    return o.ToArray();
                }).ToList();
            out_.AddRange(pieces);
        }
        return out_;
    }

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
    /// <summary>Distraction: neither the session's work nor one of its work apps/sites.</summary>
    public double OffTask { get; set; }
    /// <summary>In a work app or site, but on another project (its keywords don't show): not a distraction.</summary>
    public double OtherWork { get; set; }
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
        // A label set by hand for that time (activity-labels.json) comes first.
        if (ActivityLabels.Shared.Label(e) is LabelKind l) return l == LabelKind.Work;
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

    /// <summary>In one of the session's work apps or work sites (whatever project the window shows).</summary>
    public static bool IsWorkTool(ActivityEvent e, FocusSession s)
    {
        if (s.WorkApps.Any(a => string.Equals(a.BundleId, e.BundleId, StringComparison.OrdinalIgnoreCase))) return true;
        var d = e.Domain;
        return d != null && s.WorkSites.Any(w => Sites.Matches(w, d, e.Url)) && !SiteFeatures.IsExcluded(s.ExcludedSites ?? new(), d, e.Url);
    }

    /// <summary>Distraction inside a plan: neither on task nor in a work app/site, unless labelled by hand.</summary>
    public static bool IsDistraction(ActivityEvent e, FocusSession s)
    {
        if (ActivityLabels.Shared.Label(e) is LabelKind l) return l == LabelKind.Distraction;
        return !IsOnTask(e, s) && !IsWorkTool(e, s);
    }

    public static SessionReport Report(FocusSession s, IEnumerable<ActivityEvent> events)
    {
        events = s.ActiveEvents(events);
        var r = new SessionReport();
        var grouped = new Dictionary<string, ReportItem>();
        double streak = 0;
        DateTime? lastEnd = null;
        foreach (var e in events.OrderBy(e => e.Start))
        {
            bool on = IsOnTask(e, s);
            bool bad = !on && IsDistraction(e, s);
            if (on) r.OnTask += e.Seconds; else if (bad) r.OffTask += e.Seconds; else r.OtherWork += e.Seconds;
            var key = (e.Domain ?? e.BundleId) + (bad ? "|off" : "|on");
            if (!grouped.TryGetValue(key, out var it))
            {
                it = new ReportItem { Id = key, Title = e.Domain ?? e.AppName, BundleId = e.Domain == null ? e.BundleId : null, Domain = e.Domain, OnTask = !bad };
                grouped[key] = it;
            }
            it.Seconds += e.Seconds;
            if (on && lastEnd is DateTime l && (e.Start - l).TotalSeconds < 90) streak += e.Seconds;
            else if (on) streak = e.Seconds;
            else streak = 0;
            r.LongestStreak = Math.Max(r.LongestStreak, streak);
            lastEnd = on ? e.End : null;
        }
        r.Away = Math.Max(0, s.ActiveTime(now: s.EndedAt == null ? DateTime.Now : s.End.AddSeconds(1)).TotalSeconds - r.OnTask - r.OffTask - r.OtherWork);
        r.Items = grouped.Values.OrderByDescending(i => i.Seconds).ToList();
        return r;
    }
}

/// <summary>«الصلاة أولًا»: a focus session never runs over a prayer. Pure rules (the Mac's PrayerPause), tested.</summary>
public static class PrayerPause
{
    public static DateTime PrepTime(PrayerOccurrence o, int prepMinutes) => o.Date.AddMinutes(-prepMinutes);

    /// <summary>First prayer (sunrise excluded) whose get-ready time falls inside (start, end): the start warning.</summary>
    public static PrayerOccurrence? Crossing(DateTime start, DateTime end, IEnumerable<PrayerOccurrence> occurrences, int prepMinutes)
    {
        foreach (var o in occurrences)
            if (o.Prayer.IsPrayer() && PrepTime(o, prepMinutes) > start && PrepTime(o, prepMinutes) < end) return o;
        return null;
    }

    /// <summary>Whole minutes from `start` to the get-ready time (for «اجعلها تنتهي قبل الصلاة»).</summary>
    public static int MinutesBefore(PrayerOccurrence o, DateTime start, int prepMinutes) =>
        Math.Max(1, (int)((PrepTime(o, prepMinutes) - start).TotalMinutes));

    /// <summary>The prayer whose time it is now (from its get-ready time to the end of its on-time window).</summary>
    public static PrayerOccurrence? Current(DateTime now, IEnumerable<PrayerOccurrence> occurrences, int graceMinutes, int prepMinutes)
    {
        PrayerOccurrence? hit = null;
        foreach (var o in occurrences)
            if (o.Prayer.IsPrayer() && PrepTime(o, prepMinutes) <= now && now < o.Date.AddMinutes(graceMinutes)) hit = o;
        return hit;
    }

    /// <summary>The prayer that should pause this running session now: its get-ready time came after the session
    /// started and before its planned end, it is still inside its window, and it hasn't paused this session yet.</summary>
    public static PrayerOccurrence? Due(FocusSession s, IEnumerable<PrayerOccurrence> occurrences, DateTime now, int graceMinutes, int prepMinutes)
    {
        if (s.EndedAt != null || s.IsPaused) return null;
        var done = (s.Pauses ?? new()).Select(p => p.PrayerId).Where(x => x != null).ToHashSet();
        foreach (var o in occurrences)
        {
            var prep = PrepTime(o, prepMinutes);
            if (o.Prayer.IsPrayer() && !done.Contains(o.Id) && prep > s.Start && prep < s.PlannedEnd && prep <= now && now < o.Date.AddMinutes(graceMinutes))
                return o;
        }
        return null;
    }

    /// <summary>Stops the countdown at `at` (the remaining time is kept).</summary>
    public static void Pause(FocusSession s, DateTime at, string? prayerId)
    {
        if (s.IsPaused) return;
        (s.Pauses ??= new()).Add(new FocusSession.Pause { Start = at > s.Start ? at : s.Start, PrayerId = prayerId });
    }

    /// <summary>Continues the countdown: the planned end moves by the time spent paused.</summary>
    public static void Resume(FocusSession s, DateTime at)
    {
        if (s.Pauses is not { Count: > 0 } ps || ps[^1].End != null) return;
        var p = ps[^1];
        var end = at > p.Start ? at : p.Start;
        p.End = end;
        s.PlannedEnd = s.PlannedEnd + (end - p.Start);
    }

    /// <summary>Ending a paused session: it ended when it stopped for the prayer.</summary>
    public static void EndWhilePaused(FocusSession s)
    {
        if (s.OpenPause is not { } p || s.Pauses == null) return;
        s.Pauses.RemoveAt(s.Pauses.Count - 1);
        if (s.Pauses.Count == 0) s.Pauses = null;
        s.EndedAt = p.Start < s.PlannedEnd ? p.Start : s.PlannedEnd;
    }
}

public sealed class FocusStore
{
    public List<FocusSession> Sessions { get; private set; } = new();
    public event Action? Changed;
    /// <summary>Raised when a session ends and waits for its review.</summary>
    public event Action<FocusSession>? ReviewRequested;
    /// <summary>A session stopped for a prayer (title, prayer occurrence, time left).</summary>
    public event Action<FocusSession, PrayerOccurrence>? PausedForPrayer;
    private readonly string _path;
    private readonly bool _loadFailed;

    public FocusStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "sessions.json");
        var loaded = AppleJson.Load<List<FocusSession>>(_path);
        _loadFailed = loaded == null && File.Exists(_path);
        if (_loadFailed) Backup.KeepDamaged(_path);
        Sessions = loaded ?? new();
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
        s.UpdatedAt = DateTime.Now;
        Sessions.Add(s);
        Save();
    }

    /// <summary>Saves a change made to a session (the running one edited from «تعديل الجلسة»).</summary>
    public void Edit(FocusSession s)
    {
        s.UpdatedAt = DateTime.Now;
        Save();
    }

    public void Finish(Guid id, bool review = true)
    {
        var s = Sessions.FirstOrDefault(x => x.Id == id);
        if (s == null) return;
        if (s.EndedAt == null)
        {
            if (s.IsPaused) PrayerPause.EndWhilePaused(s);
            else s.EndedAt = DateTime.Now < s.PlannedEnd ? DateTime.Now : s.PlannedEnd;
            s.UpdatedAt = DateTime.Now;
        }
        Save();
        if (review) ReviewRequested?.Invoke(s);
    }

    /// <summary>Stops the running session (for a prayer, or by hand): the remaining time is kept, blocking stops.</summary>
    public bool Pause(Guid id, DateTime at, string? prayerId = null)
    {
        var s = Sessions.FirstOrDefault(x => x.Id == id);
        if (s == null || s.EndedAt != null || s.IsPaused) return false;
        PrayerPause.Pause(s, at, prayerId);
        s.UpdatedAt = DateTime.Now;
        Save();
        return true;
    }

    /// <summary>«استئناف»: the countdown continues with the remaining minutes, blocking comes back.</summary>
    public bool Resume(Guid id)
    {
        var s = Sessions.FirstOrDefault(x => x.Id == id);
        if (s == null || !s.IsPaused) return false;
        PrayerPause.Resume(s, DateTime.Now);
        s.UpdatedAt = DateTime.Now;
        Save();
        return true;
    }

    public void SaveReview(FocusSession s)
    {
        s.UpdatedAt = DateTime.Now;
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
        s.UpdatedAt = DateTime.Now;
        Save();
    }

    /// <summary>Prayer times and the settings the prayer pause needs (set by the app).</summary>
    public Func<IReadOnlyList<PrayerOccurrence>>? Prayers { get; set; }
    public int PrepMinutes { get; set; } = 5;
    public int GraceMinutes { get; set; } = 60;

    /// <summary>Called every few seconds: at a prayer's get-ready time the running session stops and waits; a session
    /// that reached its end goes to review; a running session that blocks distractions gets a block made of its block
    /// list (or every list) minus this session's work.</summary>
    public BlockList? Tick(BlockEngine engine, DateTime? nowOpt = null)
    {
        var now = nowOpt ?? DateTime.Now;
        if (Running is FocusSession run && !run.IsPaused && Prayers != null
            && PrayerPause.Due(run, Prayers(), now, GraceMinutes, PrepMinutes) is PrayerOccurrence o)
        {
            var prep = PrayerPause.PrepTime(o, PrepMinutes);
            var at = now < (prep > run.Start ? prep : run.Start) ? now : (prep > run.Start ? prep : run.Start);
            if (Pause(run.Id, at, o.Id)) PausedForPrayer?.Invoke(run, o);
        }
        var ended = Sessions.LastOrDefault(x => x.EndedAt == null && !x.IsPaused && now >= x.PlannedEnd);
        if (ended != null) { Finish(ended.Id); return null; }
        engine.SessionEndsAt = Running?.PlannedEnd;
        var s = Running;
        if (s == null || s.IsPaused || !s.BlockDistractions) return null;
        var b = engine.Contents(s.PresetId);
        b.Id = s.Id;
        b.Name = s.PresetId == null ? L.T("جلسة: %@", s.Title) : b.Name;
        b.Enabled = true;
        b.Sites = b.Sites.Where(site => !s.WorkSites.Any(w => site == w || site.StartsWith(w + "/") || w.StartsWith(site))).ToList();
        b.Apps = b.Apps.Where(a => !s.WorkApps.Any(w => string.Equals(w.BundleId, a.BundleId, StringComparison.OrdinalIgnoreCase))).ToList();
        return b;
    }
}

/// <summary>A data file that can't be read is kept aside (name.damaged-yyyyMMdd-HHmmss) before the app writes a new
/// one, so nothing is lost silently.</summary>
public static class Backup
{
    public static void KeepDamaged(string path)
    {
        try
        {
            if (!File.Exists(path)) return;
            var dest = path + ".damaged-" + DateTime.Now.ToString("yyyyMMdd-HHmmss", System.Globalization.CultureInfo.InvariantCulture);
            File.Copy(path, dest, true);
        }
        catch { }
    }
}
