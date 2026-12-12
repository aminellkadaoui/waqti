using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;

namespace Waqti.Core.Tracking;

/// <summary>One bar of the Reports screen (the Mac's PeriodReportView.Bucket).</summary>
public sealed class ReportBucket
{
    public DateTime Start { get; init; }
    public string Label { get; init; } = "";
    public double Device { get; set; }
    public double Focus { get; set; }
    public double? FocusPct { get; set; }
    public double Distraction { get; set; }
    public double Away { get; set; }
    public int PrayersOnTime { get; set; }
    public int PrayersTotal { get; set; }
}

/// <summary>Pure numbers behind the Reports screen: the progress score, the trend arrows.</summary>
public static class ReportMath
{
    /// <summary>One simple score out of 100: 50% focus share in sessions, 30% prayers on time, 20% time present (not
    /// away) during sessions. Parts with no data are left out and the weights renormalised. null = no data at all.</summary>
    public static int? Score(IReadOnlyList<ReportBucket> buckets)
    {
        double focusTotal = buckets.Sum(b => b.Focus + b.Distraction);
        double? focusPart = focusTotal > 0 ? buckets.Sum(b => b.Focus) / focusTotal : null;
        int prayersTotal = buckets.Sum(b => b.PrayersTotal);
        double? prayerPart = prayersTotal > 0 ? (double)buckets.Sum(b => b.PrayersOnTime) / prayersTotal : null;
        double sessTotal = focusTotal + buckets.Sum(b => b.Away);
        double? presentPart = sessTotal > 0 ? focusTotal / sessTotal : null;
        var used = new[] { (focusPart, 0.5), (prayerPart, 0.3), (presentPart, 0.2) }.Where(p => p.Item1 != null).Select(p => (p.Item1!.Value, p.Item2)).ToList();
        if (used.Count == 0) return null;
        double w = used.Sum(p => p.Item2);
        return (int)Math.Round(used.Sum(p => p.Item1 * p.Item2) / w * 100, MidpointRounding.AwayFromZero);
    }

    /// <summary>Change in percent vs the previous period (null when the previous total is 0).</summary>
    public static int? TrendPercent(double now, double previous) =>
        previous > 0 ? (int)Math.Round((now - previous) / previous * 100, MidpointRounding.AwayFromZero) : null;

    /// <summary>"▲12%" / "▼5%" and whether it is good (for distraction and away, going down is good).</summary>
    public static (string text, bool good)? Trend(double now, double previous, bool lowerIsBetter)
    {
        if (TrendPercent(now, previous) is not int pct) return null;
        bool good = lowerIsBetter ? pct <= 0 : pct >= 0;
        return ($"{(pct >= 0 ? "▲" : "▼")}{Math.Abs(pct)}%", good);
    }

    /// <summary>Labels kept under a chart: all of them up to `max`, else every n-th (the Mac's thinnedLabels).</summary>
    public static HashSet<int> Thinned(int count, int max)
    {
        var set = new HashSet<int>();
        if (count <= 0) return set;
        int step = count <= max || max <= 1 ? 1 : (int)Math.Ceiling((count - 1) / (double)(max - 1));
        for (int i = 0; i < count; i += step) set.Add(i);
        return set;
    }

    /// <summary>One-letter weekday in Arabic (ح ن ث ر خ ج س), the short name in other languages (the Mac's shortWeekday).</summary>
    public static string ShortWeekday(DayOfWeek d)
    {
        if (L.IsRightToLeft) return new[] { "ح", "ن", "ث", "ر", "خ", "ج", "س" }[(int)d];
        return L.Culture.DateTimeFormat.GetAbbreviatedDayName(d);
    }

    /// <summary>Occurrence ids marked «prayed late» (prayer-late.json, a JSON array of strings; missing = none).</summary>
    public static HashSet<string> LatePrayers(string? folder = null)
    {
        try
        {
            var p = Path.Combine(folder ?? Paths.Folder, "prayer-late.json");
            if (!File.Exists(p)) return new();
            return JsonSerializer.Deserialize<List<string>>(File.ReadAllText(p))?.ToHashSet() ?? new();
        }
        catch { return new(); }
    }

    /// <summary>The end-of-day / weekly report line (the Mac's DailyReport.summary), from plain numbers.</summary>
    public static string SummaryLine(double device, double focusOn, double focusOff, int tasksDone, int prayed, int prayerCount, int slips,
        string? wellbeingLine, string? topApp)
    {
        var parts = new List<string> { L.T("على الجهاز %@", Format.Duration(device)) };
        if (focusOn + focusOff > 0) parts.Add(L.T("تركيز %lld%%", (int)(focusOn / (focusOn + focusOff) * 100)));
        parts.Add(L.T("مهام منجزة %lld", tasksDone));
        if (prayerCount > 0) parts.Add(L.T("صلوات %lld/%lld", prayed, prayerCount));
        if (slips > 0) parts.Add(L.T("تأجيلات %lld", slips));
        if (wellbeingLine != null) parts.Add(wellbeingLine);
        if (topApp != null) parts.Add(L.T("الأكثر: %@", topApp));
        return string.Join(" · ", parts);
    }

    /// <summary>Is it time to send today's report? Inside [dayEnd, dayEnd + 30 min) and not sent yet.</summary>
    public static bool ReportDue(DateTime now, int dayEndMin, ICollection<string> sent)
    {
        int m = now.Hour * 60 + now.Minute;
        return m >= dayEndMin && m < dayEndMin + 30 && !sent.Contains(now.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture));
    }
}

/// <summary>When a planned calendar event is moved later after its time already started, Waqti keeps what happened in
/// the original slot: it was postponed, and what was done instead. plan-slips.json / plan-snapshots.json, Mac layout.</summary>
public sealed class PlanSlip
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Title { get; set; } = "";
    public DateTime OriginalStart { get; set; }
    public DateTime OriginalEnd { get; set; }
    public DateTime NewStart { get; set; }
    public DateTime DetectedAt { get; set; }
    public double DeviceTime { get; set; }
    public double? OffTask { get; set; }
    public List<string> Instead { get; set; } = new();
}

public sealed class PlanSlipStore
{
    public List<PlanSlip> Slips { get; private set; } = new();
    /// <summary>Occurrence key → [start, end] in seconds since 1970.</summary>
    private Dictionary<string, double[]> _snapshots = new();
    private readonly string? _folder;

    /// <summary>`folder` null = in memory only (tests).</summary>
    public PlanSlipStore(string? folder)
    {
        _folder = folder;
        if (folder == null) return;
        var seen = new HashSet<string>();
        Slips = (AppleJson.Load<List<PlanSlip>>(Path.Combine(folder, "plan-slips.json")) ?? new())
            .Where(s => seen.Add($"{s.Title}|{AppleJson.ToUnix(s.OriginalStart)}|{AppleJson.ToUnix(s.NewStart)}")).ToList();
        try
        {
            var p = Path.Combine(folder, "plan-snapshots.json");
            if (File.Exists(p)) _snapshots = JsonSerializer.Deserialize<Dictionary<string, double[]>>(File.ReadAllText(p)) ?? new();
        }
        catch { _snapshots = new(); }
    }

    private void Save()
    {
        if (_folder == null) return;
        AppleJson.Save(Path.Combine(_folder, "plan-slips.json"), Slips);
        try { Paths.WriteAtomic(Path.Combine(_folder, "plan-snapshots.json"), JsonSerializer.Serialize(_snapshots)); } catch { }
    }

    public sealed record PlannedEvent(string Key, string Title, DateTime Start, DateTime End);

    /// <summary>Compares the calendar with what was planned before; records every event moved later after its start.
    /// `activity` gives what happened in a time range. Returns the new slips (for a notice).</summary>
    public List<PlanSlip> Scan(IEnumerable<PlannedEvent> events, Func<DateTime, DateTime, IReadOnlyList<ActivityEvent>> activity, DateTime now)
    {
        bool changed = false;
        var added = new List<PlanSlip>();
        foreach (var e in events)
        {
            double start = AppleJson.ToUnix(e.Start), end = AppleJson.ToUnix(e.End);
            if (_snapshots.TryGetValue(e.Key, out var snap) && snap.Length == 2)
            {
                var oldStart = AppleJson.FromUnix(snap[0]);
                var oldEnd = AppleJson.FromUnix(snap[1]);
                if (start > snap[0] + 300 && oldStart < now)
                {
                    var to = oldEnd < now ? oldEnd : now;
                    var evs = activity(oldStart, to);
                    var instead = ActivitySummary.Applications(evs).Take(3).Select(r => r.Title)
                        .Concat(ActivitySummary.Websites(evs).Take(2).Select(r => r.Title)).ToList();
                    var slip = new PlanSlip
                    {
                        Title = e.Title, OriginalStart = oldStart, OriginalEnd = oldEnd, NewStart = e.Start, DetectedAt = now,
                        DeviceTime = ActivitySummary.Total(evs), Instead = instead,
                    };
                    Slips.Add(slip);
                    added.Add(slip);
                    changed = true;
                }
                if (Math.Abs(snap[0] - start) > 0.5 || Math.Abs(snap[1] - end) > 0.5) { _snapshots[e.Key] = new[] { start, end }; changed = true; }
            }
            else { _snapshots[e.Key] = new[] { start, end }; changed = true; }
        }
        if (changed) Save();
        return added;
    }

    public List<PlanSlip> Between(DateTime from, DateTime to) => Slips.Where(s => s.OriginalStart >= from && s.OriginalStart < to).ToList();
}
