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
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Calendar;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Reports by period: day, week, month, quarter, year. KPIs with the change from the previous period, a
/// progress score, the hours chart, trends you can switch on and off, focus % over the period, «العافية», and top apps,
/// sites and projects. «تقرير مخصص…» opens the Timing-style report. Port of PeriodReportView.swift.</summary>
public sealed class PeriodReportView : Screen
{
    private enum Period { Day, Week, Month, Quarter, Year }
    private enum Series { Device, Focus, Distraction, Away, Prayers }

    /// <summary>Hidden `--report-period day|week|month|quarter|year` for snapshots.</summary>
    public static string? InitialPeriod;
    private Period _period = Enum.TryParse<Period>(InitialPeriod ?? "", true, out var p) ? p : Period.Week;
    private DateTime _anchor = DateTime.Today;
    private readonly HashSet<Series> _series = new() { Series.Focus, Series.Distraction, Series.Device };
    private string? _message;

    public PeriodReportView()
    {
        AttachedToVisualTree += (_, _) => ActivityLabels.Shared.Changed += OnLabels;
        DetachedFromVisualTree += (_, _) => ActivityLabels.Shared.Changed -= OnLabels;
    }

    private void OnLabels() => Avalonia.Threading.Dispatcher.UIThread.Post(Render);

    private sealed class Summary
    {
        public double Device, FocusOn, FocusOff;
        public int Sessions, TasksDone;
        public List<ReportBucket> Buckets = new();
        public List<ActivityRow> Apps = new(), Sites = new();
        public List<(string name, double seconds)> Projects = new();
        public int? FocusPct => FocusOn + FocusOff > 0 ? (int)(FocusOn / (FocusOn + FocusOff) * 100) : null;
    }

    private static string PeriodTitle(Period p) => p switch
    {
        Period.Day => L.T("يومي"), Period.Week => L.T("أسبوعي"), Period.Month => L.T("شهري"), Period.Quarter => L.T("ربع سنوي"), _ => L.T("سنوي"),
    };

    private static string SeriesTitle(Series s) => s switch
    {
        Series.Device => L.T("على الجهاز"), Series.Focus => L.T("تركيز"), Series.Distraction => L.T("تشتت"),
        Series.Away => L.T("بعيد عن الجهاز"), _ => L.T("صلوات في وقتها"),
    };

    private static IBrush SeriesColor(Series s) => s switch
    {
        Series.Device => Ui.Accent, Series.Focus => Ui.Green, Series.Distraction => Ui.Red, Series.Away => Ui.Gray, _ => Ui.Orange,
    };

    private static double Value(Series s, ReportBucket b) => s switch
    {
        Series.Device => b.Device / 3600, Series.Focus => b.Focus / 3600, Series.Distraction => b.Distraction / 3600,
        Series.Away => b.Away / 3600, _ => b.PrayersOnTime,
    };

    /// <summary>Weeks start on Sunday, like the Mac's grid and the rest of the app.</summary>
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
        Period.Month => $"{PrayerMonth.MonthName(r.start.Month)} {r.start.Year}",
        Period.Quarter => L.T("الربع %@ %@", ((r.start.Month - 1) / 3 + 1).ToString(), r.start.Year.ToString()),
        _ => r.start.Year.ToString(),
    };

    private string HoverTitle(ReportBucket b) => Unit(_period) switch
    {
        BucketUnit.Hour => $"{b.Start.Hour:00}:00–{(b.Start.Hour + 1) % 24:00}:00",
        BucketUnit.Day => Format.RelativeDay(b.Start, false),
        _ => b.Label,
    };

    private Summary Compute((DateTime start, DateTime end) r)
    {
        var s = new Summary();
        var end = r.end < DateTime.Now ? r.end : DateTime.Now;
        if (end <= r.start) return s;
        var events = S.Events(r.start, end);
        s.Device = Stats.Total(events);
        var sessions = S.Focus.Sessions.Where(x => x.Start >= r.start && x.Start < r.end).ToList();
        s.Sessions = sessions.Count;
        foreach (var x in sessions)
        {
            var rep = FocusRules.Report(x, events.Where(e => e.End > x.Start && e.Start < x.End).ToList());
            s.FocusOn += rep.OnTask; s.FocusOff += rep.OffTask;
        }
        s.TasksDone = S.Tasks.Tasks.Count(t => t.CompletedAt is DateTime c && c >= r.start && c < r.end);
        s.Apps = ActivitySummary.Applications(events).Take(8).ToList();
        s.Sites = ActivitySummary.Websites(events).Take(8).ToList();
        var spans = S.Calendar.Spans(r.start, end);
        foreach (var feed in S.Calendar.Feeds)
        {
            var t = Stats.Total(CalendarStore.Pieces(events, spans, feed.Id));
            if (t >= 60) s.Projects.Add((feed.Name, t));
        }
        s.Projects = s.Projects.OrderByDescending(x => x.seconds).ToList();

        var unit = Unit(_period);
        var late = ReportMath.LatePrayers();
        var labels = ActivityLabels.Shared;
        var occurrences = S.Prayers.Occurrences();
        for (var t = Stats.BucketStart(r.start, unit); t < r.end; t = Stats.BucketNext(t, unit))
        {
            var next = Stats.BucketNext(t, unit);
            var part = events.Where(e => e.End > t && e.Start < next)
                .Select(e => e with { Start = e.Start > t ? e.Start : t, End = e.End < next ? e.End : next }).ToList();
            double on = 0, off = 0, away = 0;
            foreach (var x in sessions.Where(x => x.Start < next && x.End > t))
            {
                var rep = FocusRules.Report(x, part.Where(e => e.End > x.Start && e.Start < x.End).ToList());
                on += rep.OnTask; off += rep.OffTask;
                // Prayer pauses count neither as focus nor as away.
                away += Math.Max(0, x.ActiveTime(t, next).TotalSeconds - rep.OnTask - rep.OffTask - rep.OtherWork);
            }
            var checks = occurrences.Where(o => o.Date >= t && o.Date < next && o.Date <= DateTime.Now)
                .Select(o => S.PrayerLog.Check(o, events, S.Settings.PrayerGrace)).ToList();
            int onTime = checks.Count(c => c.Manual == true ? !late.Contains(c.Occurrence.Id) : c.Manual == null && c.Status == CheckStatus.OnTime);
            // Time labelled as distraction by hand outside any session counts too (inside sessions FocusRules already did).
            double labelled = part.Where(e =>
            {
                var mid = e.Start.AddSeconds(e.Seconds / 2);
                return !sessions.Any(x => mid >= x.Start && mid < x.End) && labels.Label(e) == LabelKind.Distraction;
            }).Sum(e => e.Seconds);
            string label = unit switch
            {
                BucketUnit.Hour => t.Hour.ToString(),
                BucketUnit.Day => _period == Period.Week ? ReportMath.ShortWeekday(t.DayOfWeek) : t.Day.ToString(),
                BucketUnit.Week => Format.DayMonth(t),
                _ => PrayerMonth.MonthName(t.Month),
            };
            s.Buckets.Add(new ReportBucket
            {
                Start = t, Label = label, Device = Stats.Total(part), Focus = on, FocusPct = on + off > 0 ? on / (on + off) * 100 : null,
                Distraction = off + labelled, Away = away, PrayersOnTime = onTime, PrayersTotal = checks.Count(c => c.Prayed != null),
            });
        }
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

        var next = Ui.IconBtn("chevron.forward", () => { _anchor = Move(_period, _anchor, 1); Render(); }, null, 16);
        next.IsEnabled = r.end <= DateTime.Now;
        var nav = Ui.H(4,
            Ui.IconBtn("chevron.back", () => { _anchor = Move(_period, _anchor, -1); Render(); }, null, 16),
            new TextBlock { Text = IntervalTitle(r), MinWidth = 150, TextAlignment = TextAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            next);
        // Two rows, so nothing is cut off at the window's minimum width.
        var header = Ui.V(10,
            Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("التقارير")) },
                new Control[]
                {
                    Ui.Btn(L.T("تصدير…"), () => _ = Export(now)),
                    Ui.Btn(L.T("تقرير مخصص…"), () => Main.ShowPopup(new CustomReportView(), 980)),
                }, 10),
            Ui.Bar(new Control[] { Ui.Segmented(Enum.GetValues<Period>().Select(PeriodTitle).ToList(), (int)_period, i => { _period = (Period)i; Render(); }, 360) },
                new Control[] { nav }, 10));

        var v = Ui.V(16, header);
        if (_message != null) v.Children.Add(Ui.Sec(_message, 12));
        v.Children.Add(Kpis(now, prev, r));
        v.Children.Add(ProgressCard(now, prev));
        v.Children.Add(ChartCard(now));
        v.Children.Add(TrendsCard(now, prev));
        v.Children.Add(FocusCard(now));
        v.Children.Add(WellbeingCard.Build(S, r.start, r.end, _period == Period.Day, _period == Period.Week, _period == Period.Year));
        v.Children.Add(Ui.Row(10,
            RankCard(L.T("التطبيقات"), now.Apps.Select(x => (x.Title, x.Seconds, x.BundleId, (string?)null)).ToList()),
            RankCard(L.T("المواقع"), now.Sites.Select(x => (x.Title, x.Seconds, (string?)null, (string?)x.Title)).ToList()),
            RankCard(L.T("المشاريع"), now.Projects.Select(x => (x.name, x.seconds, (string?)null, (string?)null)).ToList())));
        v.Margin = new Thickness(20);
        return Ui.Scroll(v);
    }

    // MARK: KPIs with change vs previous period

    private Control Kpis(Summary now, Summary prev, (DateTime start, DateTime end) r)
    {
        string? Change(double a, double b)
        {
            if (b <= 60) return null;
            int p = (int)Math.Round((a - b) / b * 100, MidpointRounding.AwayFromZero);
            return L.T("%@%lld%% عن الفترة السابقة", p >= 0 ? "+" : "", p);
        }
        Control Kpi(string title, string value, string? delta)
        {
            var k = Ui.V(3, Ui.Caption(title), Ui.T(value, 22, FontWeight.SemiBold),
                delta != null ? Ui.T(delta, 11, FontWeight.Normal, delta.StartsWith("-") ? Ui.Orange : Ui.Green) : null);
            return Ui.Card(k, 12);
        }
        string? pctDelta = now.FocusPct is int a && prev.FocusPct is int b ? L.T("%@%lld نقطة", a - b >= 0 ? "+" : "", a - b) : null;
        return Ui.Row(10,
            Kpi(L.T("الوقت على الجهاز"), Format.Duration(now.Device), Change(now.Device, prev.Device)),
            Kpi(L.T("وقت التركيز"), Format.Duration(now.FocusOn), Change(now.FocusOn, prev.FocusOn)),
            Kpi(L.T("متوسط التركيز"), now.FocusPct is int fp ? $"{fp}%" : "—", pctDelta),
            Kpi(L.T("جلسات التركيز"), now.Sessions.ToString(), null),
            Kpi(L.T("مهام أُنجزت"), now.TasksDone.ToString(), null),
            Kpi(L.T("تأجيلات"), TrackingHost.Slips.Between(r.start, r.end).Count.ToString(), null));
    }

    // MARK: Progress score

    private static Control ProgressCard(Summary now, Summary prev)
    {
        var a = ReportMath.Score(now.Buckets);
        var b = ReportMath.Score(prev.Buckets);
        var left = Ui.V(2, Ui.Caption(L.T("مؤشر التقدم")), Ui.T(a is int x ? $"{x}/100" : "—", 34, FontWeight.Bold));
        Control middle;
        if (a is int na && b is int nb)
        {
            int d = na - nb;
            middle = Ui.V(4,
                Ui.T(d >= 0 ? L.T("تتحسن: +%lld نقطة عن الفترة السابقة", d) : L.T("تراجع: %lld نقطة عن الفترة السابقة", d), 14, FontWeight.SemiBold, d >= 0 ? Ui.Green : Ui.Orange),
                Ui.Sec(L.T("إذا استمررت بنفس الوتيرة: حوالي %lld/100 في الفترة القادمة.", Math.Clamp(na + d, 0, 100)), 13, wrap: true));
        }
        else middle = Ui.Sec(L.T("ابدأ جلسات تركيز وسجّل صلواتك ليظهر مؤشر تقدمك ومقارنته بالفترة السابقة."), 13, wrap: true);
        var note = Ui.Caption(L.T("المؤشر = 50% نسبة التركيز في الجلسات + 30% الصلوات في وقتها + 20% الحضور أمام الجهاز أثناء الجلسات."), wrap: true);
        note.MaxWidth = 260;
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*,Auto") };
        middle.Margin = new Thickness(24, 0); middle.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(middle, 1); Grid.SetColumn(note, 2);
        g.Children.Add(left); g.Children.Add(middle); g.Children.Add(note);
        return Ui.Card(Ui.V(10, Ui.Headline(L.T("هل تتطور؟")), g), 14);
    }

    // MARK: Hours chart

    private Control ChartCard(Summary now)
    {
        string rest = L.T("باقي الوقت على الجهاز"), focus = L.T("تركيز");
        var restBrush = Ui.Tint(Ui.Accent, 0.55);
        var bars = now.Buckets.Select(b => new Bars.Bar(b.Label,
            new List<(double, IBrush, string)> { (Math.Min(b.Focus, b.Device), Ui.Green, focus), (Math.Max(0, b.Device - b.Focus), restBrush, rest) },
            HoverTitle(b), b.FocusPct is double fp ? L.T("نسبة التركيز في الجلسات: %lld%%", (int)fp) : null)).ToList();
        var labels = Unit(_period) == BucketUnit.Hour ? Enumerable.Range(0, bars.Count).Where(i => i % 3 == 0).ToHashSet() : ReportMath.Thinned(bars.Count, 10);
        var chart = new Bars(bars, Format.Duration, 220, labels)
        {
            HoverRows = i =>
            {
                var b = now.Buckets[i];
                return new List<HoverCard.Row>
                {
                    new(Ui.Accent, L.T("على الجهاز"), Format.Duration(b.Device)),
                    new(Ui.Green, L.T("تركيز"), Format.Duration(b.Focus)),
                    new(Ui.Red, L.T("تشتت"), Format.Duration(b.Distraction)),
                };
            },
        };
        double totalFocus = now.Buckets.Sum(b => b.Focus);
        var legend = Ui.H(16, ChartParts.Legend(Ui.Green, focus, Format.Duration(totalFocus)), ChartParts.Legend(restBrush, rest, Format.Duration(Math.Max(0, now.Device - totalFocus))),
            Ui.Caption(L.T("طول العمود = كل الوقت على الجهاز")));
        return Ui.Card(Ui.V(10, Ui.Headline(L.T("الساعات في كل %@", UnitName)), chart, legend), 14);
    }

    // MARK: Trends

    private Control TrendsCard(Summary now, Summary prev)
    {
        var chips = new WrapPanel();
        foreach (var s in Enum.GetValues<Series>())
        {
            var se = s;
            bool on = _series.Contains(s);
            double a = now.Buckets.Sum(b => Value(s, b)), b0 = prev.Buckets.Sum(b => Value(s, b));
            var trend = ReportMath.Trend(a, b0, s is Series.Distraction or Series.Away);
            var content = Ui.H(6, Ui.Dot(SeriesColor(s), 9), Ui.T(SeriesTitle(s), 13),
                trend is { } t ? Ui.T(t.text, 11, FontWeight.SemiBold, t.good ? Ui.Green : Ui.Red) : null);
            var chip = Ui.Plain(content, () => { if (!_series.Remove(se)) _series.Add(se); Render(); });
            chip.Background = on ? Ui.Tint(SeriesColor(s), 0.22) : Ui.Fill;
            chip.Opacity = on ? 1 : 0.6;
            chip.CornerRadius = new CornerRadius(14);
            chip.Padding = new Thickness(10, 4);
            chip.Margin = new Thickness(0, 0, 8, 6);
            chips.Children.Add(chip);
        }
        var v = Ui.V(10, chips);
        var lines = Enum.GetValues<Series>().Where(s => _series.Contains(s) && s != Series.Prayers).ToList();
        var labels = ReportMath.Thinned(now.Buckets.Count, Unit(_period) == BucketUnit.Hour ? 8 : 10);
        var xs = now.Buckets.Select(b => b.Label).ToList();
        var titles = now.Buckets.Select(HoverTitle).ToList();
        if (lines.Count > 0)
        {
            // Small totals (under an hour) read better in minutes.
            double mx = now.Buckets.SelectMany(b => lines.Select(s => Value(s, b))).DefaultIfEmpty(0).Max();
            bool minutes = mx < 1;
            var series = lines.Select(s => new LineChart.Series(SeriesTitle(s), SeriesColor(s),
                now.Buckets.Select(b => (double?)(Value(s, b) * (minutes ? 60 : 1))).ToList())).ToList();
            v.Children.Add(new LineChart(xs, titles, series, y => Format.Duration(y * (minutes ? 60 : 3600)),
                (se, i) => Format.Duration((se.Values[i] ?? 0) * (minutes ? 60 : 3600)), 220, labels));
        }
        if (_series.Contains(Series.Prayers))
        {
            var bars = now.Buckets.Select(b => new Bars.Bar(b.Label, new() { (b.PrayersOnTime, Ui.Orange, L.T("في وقتها")) }, HoverTitle(b))).ToList();
            var pc = new Bars(bars, x => ((int)Math.Round(x)).ToString(), 110, labels)
            {
                HoverRows = i => new List<HoverCard.Row> { new(Ui.Orange, L.T("في وقتها"), $"{now.Buckets[i].PrayersOnTime}/{now.Buckets[i].PrayersTotal}") },
            };
            v.Children.Add(Ui.V(4, Ui.T(L.T("صلوات في وقتها (عدد)"), 12, FontWeight.SemiBold), pc));
        }
        v.Children.Add(Ui.Caption(L.T("السهم يقارن هذه الفترة بالفترة السابقة. مرّر الفأرة على الرسم لترى القيم."), wrap: true));
        return Ui.Card(Ui.V(10, Ui.Headline(L.T("الاتجاهات: هل تتحسن؟")), v), 14);
    }

    // MARK: Focus %

    private Control FocusCard(Summary now)
    {
        var pts = now.Buckets.Where(b => b.FocusPct != null).ToList();
        Control body;
        if (pts.Count == 0) body = Ui.Sec(L.T("لا توجد جلسات تركيز في هذه الفترة. ابدأ جلسة لترى تقدّمك هنا."), 13, wrap: true);
        else
        {
            var series = new List<LineChart.Series> { new(L.T("التركيز"), Ui.Green, pts.Select(b => b.FocusPct).ToList()) };
            body = new LineChart(pts.Select(b => b.Label).ToList(), pts.Select(HoverTitle).ToList(), series, y => $"{(int)y}%",
                (_, i) => $"{(int)(pts[i].FocusPct ?? 0)}% · {Format.Duration(pts[i].Focus)}", 160, ReportMath.Thinned(pts.Count, 10))
            {
                FixedMax = 100, Ticks = new double[] { 0, 25, 50, 75, 100 },
                Note = L.T("النسبة = وقت العمل ÷ (العمل + التشتت) داخل الجلسات."),
            };
        }
        return Ui.Card(Ui.V(10, Ui.Headline(L.T("تقدّمك في التركيز (%)")), body), 14);
    }

    private static Control RankCard(string title, List<(string name, double sec, string? exe, string? domain)> rows)
    {
        var v = Ui.V(6, Ui.Headline(title));
        if (rows.Count == 0) v.Children.Add(Ui.Sec(L.T("لا شيء")));
        double max = Math.Max(1, rows.Count > 0 ? rows.Max(x => x.sec) : 1);
        foreach (var (name, sec, exe, domain) in rows.Take(8))
        {
            Control? icon = exe == ActivityLabels.ManualBundle ? AwayIcon.Create(name, 14) : exe != null ? Ui.AppIcon(exe, 14) : domain != null ? Ui.SiteIcon(domain, 14) : null;
            v.Children.Add(Ui.V(2, Ui.Bar(new Control?[] { icon, Ui.T(name, 12) }, new Control[] { Ui.Sec(Format.Duration(sec), 12) }),
                ChartParts.Meter(sec / max, Ui.Tint(Ui.Accent, 0.35), 3)));
        }
        return Ui.Card(v, 14);
    }

    /// <summary>The period's bars as CSV (like the Mac): period, device hours, focus hours, focus %.</summary>
    private async Task Export(Summary now)
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var inv = System.Globalization.CultureInfo.InvariantCulture;
        var csv = "﻿" + string.Join(",", new[] { L.T("الفترة"), L.T("على الجهاز (ساعات)"), L.T("تركيز (ساعات)"), L.T("التركيز %") }.Select(Report.CsvField)) + "\r\n";
        foreach (var b in now.Buckets)
            csv += $"{Report.CsvField(b.Label)},{(b.Device / 3600).ToString("0.00", inv)},{(b.Focus / 3600).ToString("0.00", inv)},{(b.FocusPct is double p ? ((int)p).ToString(inv) : "")}\r\n";
        try
        {
            var file = await top.StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                SuggestedFileName = $"waqti-report-{_period.ToString().ToLowerInvariant()}.csv", DefaultExtension = "csv",
            });
            if (file == null) return;
            await using var s = await file.OpenWriteAsync();
            await using var w = new StreamWriter(s, new System.Text.UTF8Encoding(false));
            await w.WriteAsync(csv);
            _message = file.Name;
        }
        catch (Exception e) { _message = L.T("تعذّر حفظ الملف") + ": " + e.Message; }
        Render();
    }
}
