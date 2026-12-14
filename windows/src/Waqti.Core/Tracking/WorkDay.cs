using System;
using System.Collections.Generic;
using System.Linq;

namespace Waqti.Core.Tracking;

public enum DayBegins { Fajr, Midnight }

/// <summary>When a "day" begins for stats, reports and the activity timeline (port of WorkDay.swift).
/// Default: at Fajr — staying up past midnight still counts as the same day; the new day starts after Fajr.
/// Days are named by their calendar date ("label" = midnight of that date); the real interval runs Fajr → next Fajr.</summary>
public static class WorkDay
{
    public static DayBegins Mode { get; set; } = DayBegins.Fajr;

    public static string Title(DayBegins m) => m == DayBegins.Fajr ? L.T("بعد الفجر") : L.T("منتصف الليل");

    /// <summary>Fajr minute-of-day per calendar date, sorted. Fed by the app's PrayerStore.</summary>
    private static List<(DateTime day, int minutes)> _fajr = new();

    public static void SetFajr(IEnumerable<DateTime> times)
    {
        var seen = new HashSet<DateTime>();
        _fajr = times.OrderBy(t => t)
            .Where(t => seen.Add(t.Date) && (t - t.Date).TotalMinutes < 12 * 60)
            .Select(t => (t.Date, (int)(t - t.Date).TotalMinutes)).ToList();
    }

    /// <summary>Minutes after midnight at which the day of calendar date `day` begins.</summary>
    public static int StartMinutes(DateTime day, DayBegins? mode = null)
    {
        if ((mode ?? Mode) != DayBegins.Fajr || _fajr.Count == 0) return 0;
        day = day.Date;
        int lo = 0, hi = _fajr.Count - 1;
        while (lo < hi) { int mid = (lo + hi) / 2; if (_fajr[mid].day < day) lo = mid + 1; else hi = mid; }
        if (_fajr[lo].day == day) return _fajr[lo].minutes;
        // The nearest known day (history before the first import, or after the last one).
        var best = new[] { lo - 1, lo }.Where(i => i >= 0 && i < _fajr.Count).OrderBy(i => Math.Abs((_fajr[i].day - day).TotalDays)).First();
        return _fajr[best].minutes;
    }

    /// <summary>Real instant at which the day of calendar date `day` begins.</summary>
    public static DateTime Boundary(DateTime day, DayBegins? mode = null) => day.Date.AddMinutes(StartMinutes(day, mode));

    /// <summary>The calendar date whose day contains `t`: 02:00 before Fajr still belongs to yesterday.</summary>
    public static DateTime Label(DateTime t, DayBegins? mode = null) => t >= Boundary(t.Date, mode) ? t.Date : t.Date.AddDays(-1);

    /// <summary>Fajr → next Fajr for calendar date `day`.</summary>
    public static (DateTime start, DateTime end) Interval(DateTime day, DayBegins? mode = null) =>
        (Boundary(day, mode), Boundary(day.Date.AddDays(1), mode));

    /// <summary>Real interval covering the calendar dates [from, to).</summary>
    public static (DateTime start, DateTime end) Span(DateTime from, DateTime to, DayBegins? mode = null)
    {
        var s = Boundary(from, mode);
        var e = Boundary(to, mode);
        return (s, e > s ? e : s);
    }

    /// <summary>The calendar dates a real range covers: first label and the exclusive end label.</summary>
    public static (DateTime from, DateTime to) Labels(DateTime start, DateTime end, DayBegins? mode = null)
    {
        var last = end > start ? end.AddMilliseconds(-1) : start;
        return (Label(start, mode), Label(last, mode).AddDays(1));
    }

    public static DateTime Today => Label(DateTime.Now);

    /// <summary>[start, end) cut at every day boundary: each piece with the calendar date of its day.</summary>
    public static List<(DateTime label, DateTime start, DateTime end)> Slices(DateTime start, DateTime end)
    {
        var list = new List<(DateTime, DateTime, DateTime)>();
        if (end <= start) return list;
        var label = Label(start);
        var cursor = start;
        while (cursor < end)
        {
            var dayEnd = Interval(label).end;
            var stop = end < dayEnd ? end : (dayEnd > cursor ? dayEnd : cursor.AddSeconds(1));
            list.Add((label, cursor, stop));
            cursor = stop;
            label = label.AddDays(1);
        }
        return list;
    }
}
