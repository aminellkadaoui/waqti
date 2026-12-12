using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Waqti.Core.Tracking;

namespace Waqti.Core.Calendar;

/// <summary>The calendars added by iCal link, their cached events, and the projects made from them
/// (on the Mac, projects are your calendars; here they are your iCal feeds).</summary>
public sealed class CalendarStore
{
    private readonly Settings _settings;
    private readonly Dictionary<string, string> _ics = new();
    private readonly Dictionary<string, (DateTime from, DateTime to, List<CalEvent> events)> _cache = new();
    public event Action? Changed;

    public CalendarStore(Settings settings)
    {
        _settings = settings;
        foreach (var f in Feeds) { var t = IcsCalendar.Cached(f.Id); if (t != null) _ics[f.Id] = t; }
    }

    public List<CalendarFeed> Feeds => _settings.CalendarFeeds;
    public bool HasFeeds => Feeds.Count > 0;

    public static readonly string[] Palette = { "#0A84FF", "#30D158", "#FF9F0A", "#BF5AF2", "#FF375F", "#64D2FF", "#FFD60A", "#AC8E68" };

    public async Task<CalendarFeed> AddAsync(string url, string? name)
    {
        var feed = new CalendarFeed { Url = IcsCalendar.NormalizeUrl(url), Color = Palette[Feeds.Count % Palette.Length] };
        var text = await IcsCalendar.DownloadAsync(feed);
        feed.Name = !string.IsNullOrWhiteSpace(name) ? name!.Trim() : IcsCalendar.CalendarName(text) ?? L.T("تقويم");
        feed.LastFetch = DateTime.Now;
        _ics[feed.Id] = text;
        Feeds.Add(feed);
        _settings.Save();
        _cache.Clear();
        Changed?.Invoke();
        return feed;
    }

    public void Remove(CalendarFeed f)
    {
        Feeds.RemoveAll(x => x.Id == f.Id);
        _ics.Remove(f.Id);
        try { System.IO.File.Delete(IcsCalendar.CachePath(f.Id)); } catch { }
        _settings.Save();
        _cache.Clear();
        Changed?.Invoke();
    }

    /// <summary>Downloads every feed again (the app does it every 15 minutes).</summary>
    public async Task RefreshAsync()
    {
        foreach (var f in Feeds.ToList())
        {
            try
            {
                _ics[f.Id] = await IcsCalendar.DownloadAsync(f);
                f.LastFetch = DateTime.Now; f.LastError = null;
            }
            catch (Exception e) { f.LastError = e.Message; }
        }
        _settings.Save();
        _cache.Clear();
        Changed?.Invoke();
    }

    public CalendarFeed? Feed(string id) => Feeds.FirstOrDefault(f => f.Id == id);

    /// <summary>Events of all feeds that overlap [from, to).</summary>
    public List<CalEvent> Events(DateTime from, DateTime to, bool includeHidden = false)
    {
        var all = new List<CalEvent>();
        foreach (var f in Feeds)
        {
            if (!includeHidden && _settings.HiddenCalendars.Contains(f.Id)) continue;
            if (!_ics.TryGetValue(f.Id, out var text)) continue;
            var key = f.Id;
            if (_cache.TryGetValue(key, out var c) && c.from <= from && c.to >= to)
            {
                all.AddRange(c.events.Where(e => e.End > from && e.Start < to));
                continue;
            }
            try
            {
                // Parse a wider window once, then serve smaller ranges from the cache.
                var wf = from.Date.AddDays(-35); var wt = to.Date.AddDays(35);
                var evs = IcsCalendar.Parse(text, f.Id, wf, wt);
                _cache[key] = (wf, wt, evs);
                all.AddRange(evs.Where(e => e.End > from && e.Start < to));
            }
            catch (Exception e) { f.LastError = e.Message; }
        }
        return all.OrderBy(e => e.Start).ToList();
    }

    // MARK: Projects (port of Projects.swift)

    public const string Unassigned = "__unassigned__";

    public readonly record struct Span(string ProjectId, DateTime Start, DateTime End, string Title);

    public List<Span> Spans(DateTime from, DateTime to) =>
        Events(from, to).Where(e => !e.AllDay).Select(e => new Span(e.FeedId, e.Start, e.End, e.Title)).ToList();

    /// <summary>Splits events at project boundaries and returns the pieces of one project.</summary>
    public static List<ActivityEvent> Pieces(IEnumerable<ActivityEvent> events, IReadOnlyList<Span> spans, string project)
    {
        var list = new List<ActivityEvent>();
        foreach (var e in events)
        {
            if (project == Unassigned)
            {
                var parts = new List<(DateTime s, DateTime t)> { (e.Start, e.End) };
                foreach (var sp in spans.Where(sp => sp.Start < e.End && sp.End > e.Start))
                {
                    parts = parts.SelectMany(p =>
                    {
                        var r = new List<(DateTime s, DateTime t)>();
                        if (sp.Start > p.s) r.Add((p.s, sp.Start < p.t ? sp.Start : p.t));
                        if (sp.End < p.t) r.Add((sp.End > p.s ? sp.End : p.s, p.t));
                        return r.Where(x => x.t > x.s);
                    }).ToList();
                }
                list.AddRange(parts.Select(p => e with { Start = p.s, End = p.t }));
            }
            else
            {
                var mine = Statistics(spans.Where(sp => sp.ProjectId == project && sp.Start < e.End && sp.End > e.Start));
                foreach (var (s, t) in mine)
                {
                    var a = e.Start > s ? e.Start : s;
                    var b = e.End < t ? e.End : t;
                    if (b > a) list.Add(e with { Start = a, End = b });
                }
            }
        }
        return list;
    }

    private static List<(DateTime start, DateTime end)> Statistics(IEnumerable<Span> spans) =>
        Stats.Union(spans.Select(s => (s.Start, s.End)));
}
