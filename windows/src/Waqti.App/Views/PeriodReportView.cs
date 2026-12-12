using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.Core;
using Waqti.Core.Calendar;
using Waqti.Core.Focus;
using Waqti.Core.Tasks;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Reports by period: day, week, month, quarter, year. Device time, focus time and focus %, sessions, tasks
/// done, the change from the previous period, a chart split into smaller units, and top apps, sites and projects.</summary>
public sealed class PeriodReportView : Screen
{
    private enum Period { Day, Week, Month, Quarter, Year }
    private Period _period = Period.Week;
    private DateTime _anchor = DateTime.Today;
    private string? _message;

    private sealed class Summary
    {
        public double Device, FocusOn, FocusOff;
        public int Sessions, TasksDone;
        public List<(string label, string hover, double device, double focus, double distraction)> Buckets = new();
        public List<ActivityRow> Apps = new(), Sites = new();
        public List<(string name, double seconds)> Projects = new();
        public int? FocusPct => FocusOn + FocusOff > 0 ? (int)(FocusOn / (FocusOn + FocusOff) * 100) : null;
    }

    private static string PeriodTitle(Period p) => p switch
    {
        Period.Day => L.T("يومي"), Period.Week => L.T("أسبوعي"), Period.Month => L.T("شهري"), Period.Quarter => L.T("ربع سنوي"), _ => L.T("سنوي"),
    };

    private static (DateTime start, DateTime end) Interval(Period p, DateTime a)
    {
        switch (p)
        {
            case Period.Day: return (a.Date, a.Date.AddDays(1));
            case Period.Week: { var s = a.Date.AddDays(-(int)a.DayOfWeek); return (s, s.AddDays(7)); }
            case Period.Month: { var s = new DateTime(a.Year, a.Month, 1); return (s, s.AddMonths(1)); }
            case Period.Quarter: { var s = new DateTime(a.Year, (a.Month - 1) / 3 * 3 + 1, 1); return (s, s.AddMonths(3)); }
            default: { var s = new DateTime(a.Year, 1, 1); return (s, s.AddYears(1)); }
        }
    }

    private static DateTime Move(Period p, DateTime a, int n) => p switch
    {
        Period.Day => a.AddDays(n), Period.Week => a.AddDays(7 * n), Period.Month => a.AddMonths(n), Period.Quarter => a.AddMonths(3 * n), _ => a.AddYears(n),
    };

    /// <summary>The unit each bar stands for.</summary>
    private static BucketUnit Unit(Period p) => p switch { Period.Day => BucketUnit.Hour, Period.Week or Period.Month => BucketUnit.Day, Period.Quarter => BucketUnit.Week, _ => BucketUnit.Month };

    private string UnitName => Unit(_period) switch { BucketUnit.Hour => L.T("ساعة"), BucketUnit.Day => L.T("يوم"), BucketUnit.Week => L.T("أسبوع"), _ => L.T("شهر") };

    private string IntervalTitle((DateTime start, DateTime end) r) => _period switch
    {
        Period.Day => Format.WeekdayDayMonth(r.start),
        Period.Week => $"{Format.DayMonth(r.start)} – {Format.DayMonth(r.end.AddDays(-1))}",
        Period.Month => $"{Core.Prayer.PrayerMonth.MonthName(r.start.Month)} {r.start.Year}",
        Period.Quarter => $"Q{(r.start.Month - 1) / 3 + 1} {r.start.Year}",
        _ => r.start.Year.ToString(),
    };

    private Summary Compute((DateTime start, DateTime end) r)
    {
        var s = new Summary();
        var end = r.end < DateTime.Now ? r.end : DateTime.Now;
        if (end <= r.start) return s;
        var events = S.Events(r.start, end);
        s.Device = Stats.Total(events);
        var sessions = S.Focus.Sessions.Where(x => x.Start < end && x.End > r.start).ToList();
        s.Sessions = sessions.Count;
        var unit = Unit(_period);
        var focusBy = new Dictionary<DateTime, double>();
        var offBy = new Dictionary<DateTime, double>();
        foreach (var x in sessions)
        {
            var rep = FocusRules.Report(x, events.Where(e => e.End > x.Start && e.Start < x.End)
                .Select(e => e with { Start = e.Start > x.Start ? e.Start : x.Start, End = e.End < x.End ? e.End : x.End }).ToList());
            s.FocusOn += rep.OnTask; s.FocusOff += rep.OffTask;
            var b = Stats.BucketStart(x.Start, unit);
            focusBy[b] = (focusBy.TryGetValue(b, out var v) ? v : 0) + rep.OnTask;
            offBy[b] = (offBy.TryGetValue(b, out var o) ? o : 0) + rep.OffTask;
        }
        s.TasksDone = S.Tasks.Tasks.Count(t => t.CompletedAt is DateTime c && c >= r.start && c < r.end);
        var deviceBy = new Dictionary<DateTime, double>();
        foreach (var e in events) foreach (var (bucket, sec) in Stats.Slices(e, unit)) deviceBy[bucket] = (deviceBy.TryGetValue(bucket, out var v) ? v : 0) + sec;
        for (var b = Stats.BucketStart(r.start, unit); b < r.end; b = Stats.BucketNext(b, unit))
        {
            string label = unit switch
            {
                BucketUnit.Hour => b.ToString("HH"),
                BucketUnit.Day => _period == Period.Week ? L.Culture.DateTimeFormat.GetAbbreviatedDayName(b.DayOfWeek) : b.Day.ToString(),
                BucketUnit.Week => Format.DayMonth(b),
                _ => Core.Prayer.PrayerMonth.MonthName(b.Month),
            };
            string hover = unit == BucketUnit.Hour ? Format.Clock(b) : unit == BucketUnit.Day ? Format.WeekdayDayMonth(b) : label;
            s.Buckets.Add((label, hover, deviceBy.TryGetValue(b, out var d) ? d : 0, focusBy.TryGetValue(b, out var f) ? f : 0, offBy.TryGetValue(b, out var off) ? off : 0));
        }
        s.Apps = ActivitySummary.Applications(events).Take(8).ToList();
        s.Sites = ActivitySummary.Websites(events).Take(8).ToList();
        var spans = S.Calendar.Spans(r.start, end);
        foreach (var feed in S.Calendar.Feeds)
        {
            var t = Stats.Total(CalendarStore.Pieces(events, spans, feed.Id));
            if (t >= 60) s.Projects.Add((feed.Name, t));
        }
        s.Projects = s.Projects.OrderByDescending(p => p.seconds).ToList();
        return s;
    }

    protected override Control Build()
    {
        // For «هل أستخدم كل قوة التطبيق؟» (Mac: assistant.reportsViewedAt).
        if (!Snapshot.Running && (S.Settings.ReportsViewedAt is not DateTime seen || seen.Date != DateTime.Today))
        {
            S.Settings.ReportsViewedAt = DateTime.Now;
            S.Settings.Save();
        }
        var r = Interval(_period, _anchor);
        var now = Compute(r);
        var prev = Compute(Interval(_period, Move(_period, _anchor, -1)));

        var nav = Ui.H(4,
            Ui.IconBtn("‹", () => { _anchor = Move(_period, _anchor, -1); Render(); }, null, 18),
            new TextBlock { Text = IntervalTitle(r), MinWidth = 150, TextAlignment = TextAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            r.end <= DateTime.Now ? Ui.IconBtn("›", () => { _anchor = Move(_period, _anchor, 1); Render(); }, null, 18) : null);
        var header = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("التقارير")) },
            new Control[]
            {
                Ui.Segmented(Enum.GetValues<Period>().Select(PeriodTitle).ToList(), (int)_period, i => { _period = (Period)i; Render(); }, 360),
                nav,
                Ui.MenuButton(Ui.H(4, Ui.T(L.T("تصدير…")), Ui.Glyph("▾", 11)), m =>
                {
                    m.Items.Add(Ui.Item("CSV", () => _ = Export(r, html: false)));
                    m.Items.Add(Ui.Item("HTML", () => _ = Export(r, html: true)));
                }),
            }, 10);

        string? Change(double a, double b)
        {
            if (b <= 60) return null;
            int p = (int)Math.Round((a - b) / b * 100);
            return L.T("%@%lld%% عن الفترة السابقة", p >= 0 ? "+" : "", p);
        }
        Control Kpi(string title, string value, string? delta)
        {
            var v = Ui.V(3, Ui.Caption(title), Ui.T(value, 22, FontWeight.SemiBold),
                delta != null ? Ui.T(delta, 11, FontWeight.Normal, delta.StartsWith("-") ? Ui.Orange : Ui.Green) : null);
            return Ui.Card(v, 12);
        }
        string? pctDelta = now.FocusPct is int a && prev.FocusPct is int b ? L.T("%@%lld نقطة", a - b >= 0 ? "+" : "", a - b) : null;
        var kpis = Ui.Row(10,
            Kpi(L.T("الوقت على الجهاز"), Format.Duration(now.Device), Change(now.Device, prev.Device)),
            Kpi(L.T("وقت التركيز"), Format.Duration(now.FocusOn), Change(now.FocusOn, prev.FocusOn)),
            Kpi(L.T("متوسط التركيز"), now.FocusPct is int fp ? $"{fp}%" : "—", pctDelta),
            Kpi(L.T("جلسات التركيز"), now.Sessions.ToString(), null),
            Kpi(L.T("مهام أُنجزت"), now.TasksDone.ToString(), null));

        var deviceBrush = Ui.Tint(Ui.Accent, 0.35);
        var bars = now.Buckets.Select(x => new Bars.Bar(x.label,
            new List<(double, IBrush, string)> { (Math.Max(0, x.device - x.focus - x.distraction), deviceBrush, L.T("على الجهاز")), (x.focus, Ui.Green, L.T("تركيز")), (x.distraction, Ui.Red, L.T("تشتت")) }, x.hover)).ToList();
        var chart = Ui.Card(Ui.V(10,
            Ui.Headline(L.T("الساعات في كل %@", UnitName)),
            new Bars(bars, Format.Duration, 220, Math.Max(1, bars.Count / 16)),
            Ui.H(14, Ui.H(4, Ui.Dot(deviceBrush), Ui.Caption(L.T("على الجهاز"))), Ui.H(4, Ui.Dot(Ui.Green), Ui.Caption(L.T("تركيز"))), Ui.H(4, Ui.Dot(Ui.Red), Ui.Caption(L.T("تشتت"))))), 14);

        Control Rank(string title, IEnumerable<(string name, double sec, string? exe, string? domain)> rows)
        {
            var v = Ui.V(6, Ui.Headline(title));
            var list = rows.ToList();
            if (list.Count == 0) v.Children.Add(Ui.Sec(L.T("لا شيء")));
            foreach (var (name, sec, exe, domain) in list)
                v.Children.Add(Ui.Bar(new Control?[] { exe != null ? Ui.AppIcon(exe, 14) : domain != null ? Ui.SiteIcon(domain, 14) : null, Ui.T(name, 12) },
                    new Control[] { Ui.Sec(Format.Duration(sec), 12) }));
            return Ui.Card(v, 14);
        }
        var ranks = Ui.Row(10,
            Rank(L.T("التطبيقات"), now.Apps.Select(x => (x.Title, x.Seconds, x.BundleId, (string?)null))),
            Rank(L.T("المواقع"), now.Sites.Select(x => (x.Title, x.Seconds, (string?)null, (string?)x.Title))),
            Rank(L.T("المشاريع"), now.Projects.Select(x => (x.name, x.seconds, (string?)null, (string?)null))));

        var v = Ui.V(16, header);
        if (_message != null) v.Children.Add(Ui.Sec(_message, 12));
        v.Children.Add(kpis);
        v.Children.Add(chart);
        v.Children.Add(ranks);
        v.Margin = new Thickness(20);
        return Ui.Scroll(v);
    }

    private async Task Export((DateTime start, DateTime end) r, bool html)
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var end = r.end < DateTime.Now ? r.end : DateTime.Now;
        var nodes = Report.Build(S.Events(r.start, end), ReportGroup.Day, ReportGroup.App, includeShort: false);
        var title = $"{L.T("التقارير")} · {IntervalTitle(r)}";
        var file = await top.StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
        {
            SuggestedFileName = $"Waqti {r.start:yyyy-MM-dd}.{(html ? "html" : "csv")}",
            DefaultExtension = html ? "html" : "csv",
        });
        if (file == null) return;
        await using var s = await file.OpenWriteAsync();
        await using var w = new StreamWriter(s, new System.Text.UTF8Encoding(false));
        await w.WriteAsync(html ? Report.Html(nodes, title) : Report.Csv(nodes, timespans: true));
        _message = file.Name;
        Render();
    }
}
