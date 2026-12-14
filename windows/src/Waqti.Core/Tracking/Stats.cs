using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace Waqti.Core.Tracking;

public enum BucketUnit { Hour, Day, Week, Month }

public readonly record struct StatSlice(string Key, string Label, double Seconds);

/// <summary>Pure aggregation helpers for the Stats and Reports screens (port of Stats.swift).</summary>
public static class Stats
{
    public static string OtherLabel => L.T("غير ذلك");

    public static double Total(IEnumerable<ActivityEvent> events) => events.Sum(e => e.Seconds);

    /// <summary>Calendar days touched by [start, end) (at least 1).</summary>
    public static int DayCount(DateTime start, DateTime end)
    {
        var l = WorkDay.Labels(start, end);
        return Math.Max(1, (int)Math.Round((l.to - l.from).TotalDays));
    }

    public static DateTime BucketStart(DateTime d, BucketUnit unit) => unit switch
    {
        BucketUnit.Hour => new DateTime(d.Year, d.Month, d.Day, d.Hour, 0, 0, d.Kind),
        BucketUnit.Day => d.Date,
        BucketUnit.Week => d.Date.AddDays(-(int)d.DayOfWeek),   // weeks start on Sunday, like the Mac grid
        _ => new DateTime(d.Year, d.Month, 1, 0, 0, 0, d.Kind),
    };

    public static DateTime BucketNext(DateTime b, BucketUnit unit) => unit switch
    {
        BucketUnit.Hour => b.AddHours(1),
        BucketUnit.Day => b.AddDays(1),
        BucketUnit.Week => b.AddDays(7),
        _ => b.AddMonths(1),
    };

    /// <summary>Splits an event at every bucket boundary, so each piece lies inside one bucket.</summary>
    public static List<(DateTime bucket, double seconds)> Slices(ActivityEvent e, BucketUnit unit)
    {
        var list = new List<(DateTime, double)>();
        if (e.End <= e.Start) return list;
        // Days follow WorkDay (they begin after Fajr); the bucket of a day is its calendar date.
        if (unit == BucketUnit.Day) return WorkDay.Slices(e.Start, e.End).Select(p => (p.label, (p.end - p.start).TotalSeconds)).ToList();
        var bucket = BucketStart(e.Start, unit);
        var cursor = e.Start;
        while (cursor < e.End)
        {
            var next = BucketNext(bucket, unit);
            var stop = e.End < next ? e.End : next;
            list.Add((bucket, (stop - cursor).TotalSeconds));
            cursor = stop;
            bucket = next;
        }
        return list;
    }

    /// <summary>Total per weekday (0 = Sunday … 6 = Saturday).</summary>
    public static double[] ByWeekday(IEnumerable<ActivityEvent> events)
    {
        var a = new double[7];
        foreach (var e in events) foreach (var s in Slices(e, BucketUnit.Day)) a[(int)s.bucket.DayOfWeek] += s.seconds;
        return a;
    }

    /// <summary>Total per hour of day (index = hour 0–23).</summary>
    public static double[] ByHour(IEnumerable<ActivityEvent> events)
    {
        var a = new double[24];
        foreach (var e in events) foreach (var s in Slices(e, BucketUnit.Hour)) a[s.bucket.Hour] += s.seconds;
        return a;
    }

    public readonly record struct Session(string BundleId, string AppName, DateTime Start, DateTime End)
    {
        public double Seconds => (End - Start).TotalSeconds;
    }

    /// <summary>Longest continuous stretch in the same app (gaps up to a minute bridged).</summary>
    public static Session? LongestSession(IEnumerable<ActivityEvent> events, double maxGap = 60)
    {
        Session? best = null, cur = null;
        foreach (var e in events.OrderBy(e => e.Start))
        {
            if (cur is Session c && c.BundleId == e.BundleId && (e.Start - c.End).TotalSeconds <= maxGap)
                cur = c with { End = c.End > e.End ? c.End : e.End };
            else
                cur = new Session(e.BundleId, e.AppName, e.Start, e.End);
            if (cur.Value.Seconds > (best?.Seconds ?? 0)) best = cur;
        }
        return best;
    }

    /// <summary>Merges overlapping intervals.</summary>
    public static List<(DateTime start, DateTime end)> Union(IEnumerable<(DateTime start, DateTime end)> intervals)
    {
        var outList = new List<(DateTime start, DateTime end)>();
        foreach (var i in intervals.Where(i => i.end > i.start).OrderBy(i => i.start))
        {
            if (outList.Count > 0 && i.start <= outList[^1].end)
                outList[^1] = (outList[^1].start, i.end > outList[^1].end ? i.end : outList[^1].end);
            else outList.Add(i);
        }
        return outList;
    }

    /// <summary>Share (0…1) of planned calendar time during which some activity was tracked. null when nothing is planned.</summary>
    public static double? PlannedCoverage(IEnumerable<(DateTime start, DateTime end)> planned, IEnumerable<ActivityEvent> tracked)
    {
        var p = Union(planned);
        double total = p.Sum(x => (x.end - x.start).TotalSeconds);
        if (total <= 0) return null;
        var t = Union(tracked.Select(e => (e.Start, e.End > e.Start ? e.End : e.Start)));
        double overlap = 0;
        foreach (var a in p)
            foreach (var b in t)
            {
                var s = a.start > b.start ? a.start : b.start;
                var en = a.end < b.end ? a.end : b.end;
                if (en > s) overlap += (en - s).TotalSeconds;
            }
        return Math.Min(1, overlap / total);
    }

    public static List<StatSlice> TopApps(IEnumerable<ActivityEvent> events, int top) =>
        Fold(events.GroupBy(e => e.BundleId).Select(g => new StatSlice(g.Key, g.First().AppName, Total(g))).ToList(), top);

    public static List<StatSlice> TopSites(IEnumerable<ActivityEvent> events, int top) =>
        Fold(events.Where(e => e.Domain != null).GroupBy(e => e.Domain!).Select(g => new StatSlice(g.Key, g.Key, Total(g))).ToList(), top);

    public static List<StatSlice> Fold(List<StatSlice> slices, int top)
    {
        var sorted = slices.OrderByDescending(s => s.Seconds).ThenBy(s => s.Label, StringComparer.Ordinal).ToList();
        if (sorted.Count <= top) return sorted;
        var rest = sorted.Skip(top).Sum(s => s.Seconds);
        var list = sorted.Take(top).ToList();
        list.Add(new StatSlice(OtherLabel, OtherLabel, rest));
        return list;
    }
}

// MARK: - Reports

public sealed class ReportNode
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public string? Detail { get; set; }
    public double Seconds { get; set; }
    public DateTime Start { get; set; }
    public DateTime End { get; set; }
    public List<ReportNode>? Children { get; set; }
}

public enum ReportGroup { Day, App, Item }

public static class Report
{
    public const double ShortThreshold = 5 * 60;

    public static string GroupTitle(ReportGroup g) => g switch
    {
        ReportGroup.Day => L.T("اليوم"), ReportGroup.App => L.T("التطبيق"), _ => L.T("الموقع/العنوان"),
    };

    private static (string id, string title) Key(ActivityEvent e, ReportGroup k) => k switch
    {
        ReportGroup.Day => (WorkDay.Label(e.Start).Ticks.ToString(), $"{Format.WeekdayDayMonth(WorkDay.Label(e.Start))} {WorkDay.Label(e.Start).Year}"),
        ReportGroup.App => (e.BundleId, e.AppName),
        _ => (e.Domain ?? (e.Title.Length == 0 ? "—" : e.Title), e.Domain ?? (e.Title.Length == 0 ? "—" : e.Title)),
    };

    public static List<ReportNode> Build(IReadOnlyList<ActivityEvent> events, ReportGroup group, ReportGroup? then, bool includeShort)
    {
        bool split = group == ReportGroup.Day || then == ReportGroup.Day;
        var source = split ? events.SelectMany(SplitByDay).ToList() : events.ToList();
        var keys = new List<ReportGroup> { group };
        if (then != null) keys.Add(then.Value);
        return Level(source, keys, "r", includeShort);
    }

    private static List<ReportNode> Level(List<ActivityEvent> events, List<ReportGroup> keys, string prefix, bool includeShort)
    {
        if (keys.Count == 0) return new();
        var k = keys[0];
        var titles = new Dictionary<string, string>();
        var groups = events.GroupBy(e => { var kk = Key(e, k); titles[kk.id] = kk.title; return kk.id; }).ToList();
        var nodes = groups.Select(g =>
        {
            var nid = prefix + "|" + g.Key;
            var list = g.ToList();
            return new ReportNode
            {
                Id = nid, Title = titles.TryGetValue(g.Key, out var t) ? t : g.Key, Seconds = Stats.Total(list),
                Start = list.Min(e => e.Start), End = list.Max(e => e.End),
                Children = keys.Count > 1 ? Level(list, keys.Skip(1).ToList(), nid, includeShort) : null,
            };
        }).ToList();
        if (k == ReportGroup.Day) return nodes.OrderBy(n => n.Start).ToList();
        nodes = nodes.OrderByDescending(n => n.Seconds).ThenBy(n => n.Title, StringComparer.Ordinal).ToList();
        if (includeShort) return nodes;
        var big = nodes.Where(n => n.Seconds >= ShortThreshold).ToList();
        var small = nodes.Where(n => n.Seconds < ShortThreshold).ToList();
        if (small.Count == 0) return big;
        big.Add(new ReportNode
        {
            Id = prefix + "|short", Title = L.T("(أقل من 5 د لكل عنصر)"), Seconds = small.Sum(n => n.Seconds),
            Start = small.Min(n => n.Start), End = small.Max(n => n.End),
        });
        return big;
    }

    /// <summary>One row per event, in time order (consecutive pieces of the same program+window merged when &lt; 60 s apart).</summary>
    public static List<ReportNode> Raw(IEnumerable<ActivityEvent> events, bool includeShort)
    {
        var outList = new List<ReportNode>();
        foreach (var e in events.OrderBy(e => e.Start))
        {
            var detail = e.Domain ?? e.Title;
            if (outList.Count > 0 && outList[^1] is var last && last.Title == e.AppName && last.Detail == detail && (e.Start - last.End).TotalSeconds < 60)
            {
                last.End = e.End;
                last.Seconds += e.Seconds;
            }
            else outList.Add(new ReportNode { Id = $"raw|{e.Id}|{e.Start.Ticks}", Title = e.AppName, Detail = detail, Seconds = e.Seconds, Start = e.Start, End = e.End });
        }
        return includeShort ? outList : outList.Where(n => n.Seconds >= 60).ToList();
    }

    /// <summary>"09:10–10:40", or "3/12 23:10–4/12 00:40" across midnight.</summary>
    public static string Timespan(ReportNode n)
    {
        if (n.Start.Date == n.End.AddMilliseconds(-1).Date) return $"{Format.Clock(n.Start)}–{Format.Clock(n.End)}";
        string F(DateTime d) => $"{d.Day}/{d.Month} {Format.Clock(d)}";
        return $"{F(n.Start)}–{F(n.End)}";
    }

    public static IEnumerable<ActivityEvent> SplitByDay(ActivityEvent e)
    {
        foreach (var p in WorkDay.Slices(e.Start, e.End))
            yield return e with { Start = p.start, End = p.end };
    }

    public static double Total(IEnumerable<ReportNode> nodes) => nodes.Sum(n => n.Seconds);

    public static string CsvField(string s) =>
        s.IndexOfAny(new[] { ',', '"', '\n', '\r' }) < 0 ? s : "\"" + s.Replace("\"", "\"\"") + "\"";

    public static string Csv(IEnumerable<ReportNode> nodes, bool timespans)
    {
        var header = new List<string> { L.T("المجموعة"), L.T("الفرعي") };
        if (timespans) { header.Add(L.T("من")); header.Add(L.T("إلى")); }
        header.Add(L.T("المدة (دقائق)")); header.Add(L.T("المدة"));
        var lines = new List<string> { string.Join(",", header.Select(CsvField)) };
        void Row(string g, string sub, ReportNode n)
        {
            var f = new List<string> { g, sub };
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            if (timespans) { f.Add(n.Start.ToString("yyyy-MM-dd HH:mm", inv)); f.Add(n.End.ToString("yyyy-MM-dd HH:mm", inv)); }
            f.Add((n.Seconds / 60).ToString("0.0", inv));
            f.Add(Format.Duration(n.Seconds));
            lines.Add(string.Join(",", f.Select(CsvField)));
        }
        foreach (var n in nodes)
        {
            if (n.Children is { Count: > 0 } kids) foreach (var c in kids) Row(n.Title, c.Title, c);
            else Row(n.Title, n.Detail ?? "", n);
        }
        // BOM so Excel reads the Arabic text as UTF-8.
        return "﻿" + string.Join("\r\n", lines) + "\r\n";
    }

    public static string Html(IEnumerable<ReportNode> nodes, string title, bool timespans = false)
    {
        static string Esc(string s) => s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");
        var rows = new StringBuilder();
        void Add(ReportNode n, int depth)
        {
            var name = Esc(n.Title) + (n.Detail != null ? $" <span class=\"d\">{Esc(n.Detail)}</span>" : "");
            var span = timespans ? $"<td class=\"t\">{Esc(Timespan(n))}</td>" : "";
            rows.Append($"<tr class=\"l{depth}\"><td>{name}</td>{span}<td class=\"n\">{Esc(Format.Duration(n.Seconds))}</td></tr>\n");
            if (n.Children != null) foreach (var c in n.Children) Add(c, depth + 1);
        }
        foreach (var n in nodes) Add(n, 0);
        return $@"<!DOCTYPE html>
<html lang=""{L.Code}"" dir=""{(L.IsRightToLeft ? "rtl" : "ltr")}""><head><meta charset=""utf-8""><title>{Esc(title)}</title>
<style>
body{{font-family:'Segoe UI',system-ui,sans-serif;margin:32px;color:#1d1d1f}}
h1{{font-size:22px;margin:0 0 16px}}
table{{border-collapse:collapse;width:100%;font-size:14px}}
td{{padding:6px 8px;border-bottom:1px solid #e5e5e5}}
.n{{white-space:nowrap;color:#555;text-align:end}}
.t{{white-space:nowrap;color:#888;direction:ltr}}
.l0 td:first-child{{font-weight:600}}
.l1 td:first-child{{padding-inline-start:28px}}
.d{{color:#888}}
</style></head><body>
<h1>{Esc(title)}</h1>
<table>
{rows}</table>
</body></html>";
    }
}
