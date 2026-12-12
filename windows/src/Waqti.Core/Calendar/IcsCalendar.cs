using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Threading.Tasks;
using Ical.Net.CalendarComponents;
using Ical.Net.DataTypes;

namespace Waqti.Core.Calendar;

/// <summary>One event of an iCal feed, in local time.</summary>
public sealed record CalEvent(string FeedId, string Title, DateTime Start, DateTime End, bool AllDay, string? Location, string Uid);

/// <summary>Reads calendars from their iCal links (Google: Settings › your calendar › "Secret address in iCal format").
/// Read-only for now; two-way sync comes later. Each feed is cached in calendars/&lt;id&gt;.ics.</summary>
public static class IcsCalendar
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(40) };

    /// <summary>Accepts webcal:// links too (Apple and Outlook give those).</summary>
    public static string NormalizeUrl(string url)
    {
        var u = url.Trim();
        if (u.StartsWith("webcal://", StringComparison.OrdinalIgnoreCase)) u = "https://" + u[9..];
        return u;
    }

    public static string CachePath(string feedId) => Path.Combine(Paths.Folder, "calendars", feedId + ".ics");

    public static async Task<string> DownloadAsync(CalendarFeed feed)
    {
        var text = await Http.GetStringAsync(NormalizeUrl(feed.Url)).ConfigureAwait(false);
        if (!text.Contains("BEGIN:VCALENDAR")) throw new InvalidDataException(L.T("هذا الرابط لا يعيد تقويمًا بصيغة iCal."));
        Paths.WriteAtomic(CachePath(feed.Id), text);
        return text;
    }

    public static string? Cached(string feedId)
    {
        var p = CachePath(feedId);
        return File.Exists(p) ? File.ReadAllText(p) : null;
    }

    /// <summary>Calendar name from X-WR-CALNAME, if the feed has one.</summary>
    public static string? CalendarName(string ics)
    {
        foreach (var raw in ics.Split('\n'))
        {
            var line = raw.TrimEnd('\r');
            if (line.StartsWith("X-WR-CALNAME:", StringComparison.OrdinalIgnoreCase)) return line[13..].Trim();
        }
        return null;
    }

    /// <summary>Events (recurrences expanded) that overlap [from, to).</summary>
    public static List<CalEvent> Parse(string ics, string feedId, DateTime from, DateTime to)
    {
        var list = new List<CalEvent>();
        var cal = Ical.Net.Calendar.Load(ics);
        if (cal == null) return list;
        // Ask a little wider than needed: all-day and long events that started before `from` still overlap.
        var occurrences = cal.GetOccurrences(new CalDateTime(from.AddDays(-2).ToUniversalTime()), new CalDateTime(to.ToUniversalTime()));
        foreach (var o in occurrences)
        {
            if (o.Source is not CalendarEvent ev) continue;
            var startDt = o.Period.StartTime;
            bool allDay = ev.IsAllDay || !startDt.HasTime;
            // Length from the event itself (DTEND − DTSTART, else DURATION): occurrence end times are not reliable
            // in every Ical.Net version.
            TimeSpan length;
            if (ev.DtEnd != null && ev.DtStart != null)
                length = allDay ? ev.DtEnd.Value.Date - ev.DtStart.Value.Date : ev.DtEnd.AsUtc - ev.DtStart.AsUtc;
            else if (ev.Duration > TimeSpan.Zero) length = ev.Duration;
            else length = allDay ? TimeSpan.FromDays(1) : TimeSpan.Zero;
            if (allDay && length < TimeSpan.FromDays(1)) length = TimeSpan.FromDays(1);
            if (length < TimeSpan.Zero) length = TimeSpan.Zero;
            DateTime start = allDay ? startDt.Value.Date : ToLocal(startDt);
            DateTime end = start + length;
            if (end <= from || start >= to) continue;
            list.Add(new CalEvent(feedId, ev.Summary ?? "", start, end, allDay, ev.Location, ev.Uid ?? ""));
        }
        return list.OrderBy(e => e.Start).ToList();
    }

    private static DateTime ToLocal(IDateTime d)
    {
        // AsUtc honours TZID (and floating times are taken as local).
        var utc = d.AsUtc;
        return DateTime.SpecifyKind(utc, DateTimeKind.Utc).ToLocalTime();
    }
}
