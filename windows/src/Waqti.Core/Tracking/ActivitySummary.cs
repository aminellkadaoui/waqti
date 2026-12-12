using System;
using System.Collections.Generic;
using System.Linq;

namespace Waqti.Core.Tracking;

public enum RowKind { App, Site, Window, Small }

/// <summary>Rows for the Activities list (outline: app ▸ site/window).</summary>
public sealed class ActivityRow
{
    public string Id { get; init; } = "";
    public string Title { get; init; } = "";
    public double Seconds { get; init; }
    public string? BundleId { get; init; }
    public RowKind Kind { get; init; }
    public List<ActivityRow>? Children { get; init; }
}

public readonly record struct ChronoRow(DateTime Start, DateTime End, string App, string Bundle, string Detail);

public static class ActivitySummary
{
    /// <summary>Items shorter than this are folded into one "(أقل من 5 د)" row, like Timing.</summary>
    public const double SmallThreshold = 5 * 60;

    public static double Total(IEnumerable<ActivityEvent> events) => events.Sum(e => e.Seconds);

    /// <summary>Unified outline: one row per app, children per website (browsers) or window title.</summary>
    public static List<ActivityRow> Unified(IReadOnlyList<ActivityEvent> events)
    {
        var apps = events.GroupBy(e => e.BundleId).Select(g =>
        {
            var appName = g.First().AppName;
            var kids = g.GroupBy(e => e.Domain ?? (e.Title.Length == 0 ? "—" : Format.CleanWindowTitle(e.Title, appName)))
                .Select(k => new ActivityRow
                {
                    Id = g.Key + "|" + k.Key, Title = k.Key, Seconds = Total(k), BundleId = g.Key,
                    Kind = k.First().Domain != null ? RowKind.Site : RowKind.Window,
                }).ToList();
            return new ActivityRow
            {
                Id = g.Key, Title = string.IsNullOrEmpty(appName) ? g.Key : appName, Seconds = Total(g), BundleId = g.Key,
                Kind = RowKind.App, Children = FoldSmall(kids, g.Key),
            };
        }).OrderByDescending(r => r.Seconds).ToList();
        return FoldSmall(apps, "root");
    }

    public static List<ActivityRow> Websites(IEnumerable<ActivityEvent> events) =>
        events.Where(e => e.Domain != null).GroupBy(e => e.Domain!)
            .Select(g => new ActivityRow { Id = "w|" + g.Key, Title = g.Key, Seconds = Total(g), Kind = RowKind.Site })
            .OrderByDescending(r => r.Seconds).ToList();

    public static List<ActivityRow> Applications(IEnumerable<ActivityEvent> events) =>
        events.GroupBy(e => e.BundleId)
            .Select(g => new ActivityRow { Id = "a|" + g.Key, Title = g.First().AppName, Seconds = Total(g), BundleId = g.Key, Kind = RowKind.App })
            .OrderByDescending(r => r.Seconds).ToList();

    public static List<ActivityRow> Titles(IEnumerable<ActivityEvent> events) =>
        events.Where(e => e.Title.Length > 0).GroupBy(e => e.Title)
            .Select(g => new ActivityRow { Id = "t|" + g.Key, Title = g.Key, Seconds = Total(g), BundleId = g.First().BundleId, Kind = RowKind.Window })
            .OrderByDescending(r => r.Seconds).ToList();

    /// <summary>Chronological: consecutive events of the same app merged into one row.</summary>
    public static List<ChronoRow> Chronological(IEnumerable<ActivityEvent> events)
    {
        var outList = new List<ChronoRow>();
        foreach (var e in events)
        {
            if (outList.Count > 0)
            {
                var last = outList[^1];
                if (last.Bundle == e.BundleId && (e.Start - last.End).TotalSeconds < 60)
                {
                    outList[^1] = last with { End = e.End };
                    continue;
                }
            }
            outList.Add(new ChronoRow(e.Start, e.End, e.AppName, e.BundleId, e.Domain ?? e.Title));
        }
        return outList.Where(r => (r.End - r.Start).TotalSeconds >= 60).ToList();
    }

    private static List<ActivityRow> FoldSmall(List<ActivityRow> rows, string idPrefix)
    {
        var sorted = rows.OrderByDescending(r => r.Seconds).ToList();
        var big = sorted.Where(r => r.Seconds >= SmallThreshold).ToList();
        var small = sorted.Where(r => r.Seconds < SmallThreshold).ToList();
        if (small.Count == 0 || big.Count == 0) return sorted;
        big.Add(new ActivityRow
        {
            Id = idPrefix + "|small", Title = L.T("(أقل من 5 د لكل عنصر)"), Seconds = small.Sum(r => r.Seconds),
            Kind = RowKind.Small, Children = small,
        });
        return big;
    }
}

public static class Format
{
    /// <summary>"5س 12د", "12د", "&lt;1د"</summary>
    public static string Duration(double seconds)
    {
        int m = (int)(seconds / 60);
        if (m < 1) return L.T("<1د");
        if (m < 60) return L.T("%lldد", m);
        return m % 60 == 0 ? L.T("%lldس", m / 60) : L.T("%lldس %lldد", m / 60, m % 60);
    }

    public static string Duration(TimeSpan t) => Duration(t.TotalSeconds);

    /// <summary>Countdown text like "0:42" or "3:05".</summary>
    public static string Countdown(DateTime now, DateTime target)
    {
        int mins = Math.Max(0, (int)((target - now).TotalSeconds / 60));
        return $"{mins / 60}:{mins % 60:00}";
    }

    public static string Clock(DateTime d) => d.ToString("HH:mm", System.Globalization.CultureInfo.InvariantCulture);

    /// <summary>"YouTube - Google Chrome" → "YouTube": drop the browser's name from tab titles.</summary>
    public static string CleanWindowTitle(string t, string app)
    {
        foreach (var sep in new[] { " - ", " — ", " – " })
            foreach (var suffix in new[] { app, "Brave", "Google Chrome", "Microsoft​ Edge", "Microsoft Edge", "Mozilla Firefox", "Opera", "Vivaldi" })
            {
                if (string.IsNullOrEmpty(suffix)) continue;
                if (t.EndsWith(sep + suffix, StringComparison.Ordinal)) return t[..^(sep + suffix).Length];
            }
        // Edge adds " - Personal - Microsoft Edge" / profile names: cut at the browser name.
        foreach (var b in new[] { " - Microsoft​ Edge", " - Microsoft Edge" })
        {
            int i = t.IndexOf(b, StringComparison.Ordinal);
            if (i > 0) { var head = t[..i]; int p = head.LastIndexOf(" - ", StringComparison.Ordinal); return p > 0 ? head[..p] : head; }
        }
        return t;
    }

    /// <summary>"اليوم", "غدًا", "أمس", or "12 دجنبر", like Notion's relative dates.</summary>
    public static string RelativeDay(DateTime d, bool time)
    {
        var today = DateTime.Today;
        string s;
        if (d.Date == today) s = L.T("اليوم");
        else if (d.Date == today.AddDays(1)) s = L.T("غدًا");
        else if (d.Date == today.AddDays(-1)) s = L.T("أمس");
        else s = DayMonth(d);
        if (time) s += " " + Clock(d);
        return s;
    }

    /// <summary>"12 دجنبر" / "12 December".</summary>
    public static string DayMonth(DateTime d) => $"{d.Day} {Prayer.PrayerMonth.MonthName(d.Month)}";

    public static string Weekday(DateTime d) => L.Culture.DateTimeFormat.GetDayName(d.DayOfWeek);

    /// <summary>"الجمعة 12 دجنبر" / "Friday 12 December" (EEEE d MMMM).</summary>
    public static string WeekdayDayMonth(DateTime d) => $"{Weekday(d)} {DayMonth(d)}";

    /// <summary>Stable colour per app (same djb2 hash and hue as the Mac app), as #RRGGBB.</summary>
    public static (byte r, byte g, byte b) AppColor(string bundleId)
    {
        ulong h = 5381;
        foreach (var b in System.Text.Encoding.UTF8.GetBytes(bundleId)) h = unchecked(h * 33 + b);
        double hue = (h % 360) / 360.0, sat = 0.55, val = 0.9;
        return Hsv(hue, sat, val);
    }

    public static (byte r, byte g, byte b) Hsv(double h, double s, double v)
    {
        double r = 0, g = 0, b = 0;
        int i = (int)Math.Floor(h * 6);
        double f = h * 6 - i, p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s);
        switch (((i % 6) + 6) % 6)
        {
            case 0: r = v; g = t; b = p; break;
            case 1: r = q; g = v; b = p; break;
            case 2: r = p; g = v; b = t; break;
            case 3: r = p; g = q; b = v; break;
            case 4: r = t; g = p; b = v; break;
            default: r = v; g = p; b = q; break;
        }
        return ((byte)Math.Round(r * 255), (byte)Math.Round(g * 255), (byte)Math.Round(b * 255));
    }
}
