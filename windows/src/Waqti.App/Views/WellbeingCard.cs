using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>«العافية» in Reports: movement, sitting, breaks, meals, rest, prayers as natural breaks and late nights, from
/// PC activity and the away entries added by hand. Gentle wording, no medical claims. Port of WellbeingCard.swift.</summary>
public static class WellbeingCard
{
    private sealed record Bucket(string Label, string Title, double Movement, double Longest, double Breaks, double Late);

    /// <summary>`single`: the period is one day (shows each sitting stretch instead of daily bars); `byMonth`: a year.</summary>
    public static Control Build(AppState s, DateTime start, DateTime end, bool single, bool week, bool byMonth)
    {
        var st = s.Settings;
        var evEnd = end.AddDays(1) < DateTime.Now ? end.AddDays(1) : DateTime.Now;
        var evs = evEnd > start ? s.Events(start, evEnd) : new List<ActivityEvent>();
        var days = Wellbeing.Days(start, end, evs, st.DayStartMin, st.WellbeingBedtime, s.Tracker.IdleThreshold);
        var active = days.Where(d => d.HasData).ToList();
        double goal = st.WellbeingMoveGoal * 60.0;
        var v = Ui.V(14);
        if (active.Count == 0)
            v.Children.Add(Ui.Sec(L.T("لا توجد بيانات في هذه الفترة بعد. سجّل ما تفعله عند عودتك إلى الجهاز (مشي، رياضة، طعام، راحة) ليظهر هنا."), 13, wrap: true));
        else
        {
            v.Children.Add(Tiles(active, single, st.WellbeingMoveGoal, st.WellbeingBedtime));
            v.Children.Add(Insights(Wellbeing.Insights(days, goal, st.WellbeingBedtime)));
            v.Children.Add(single ? StretchesChart(active[0]) : Charts(days, week, byMonth, goal, st.WellbeingBedtime));
        }
        v.Children.Add(Ui.Caption(L.T("يُحسب من نشاطك على الجهاز ومما تسجّله عند عودتك، ويبقى على جهازك. للتوعية فقط، وليس نصيحة طبية."), wrap: true));
        var head = Ui.H(6, AwayIcon.Create(L.T("راحة"), 16), Ui.Headline(L.T("العافية")));
        return Ui.Card(Ui.V(10, head, v), 14);
    }

    private static string DurOrZero(double t) => t >= 60 ? Format.Duration(t) : L.T("%lldد", 0);
    private static string Number(double x) => Math.Abs(x - Math.Round(x)) < 1e-9 ? ((int)Math.Round(x)).ToString() : x.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture);

    private static Control Tiles(List<Wellbeing.Day> active, bool single, int moveGoal, int bedtime)
    {
        double Avg(Func<Wellbeing.Day, double> f) => active.Average(f);
        string? perDay = single ? null : L.T("متوسط اليوم");
        string With(string a) => perDay == null ? a : a + " · " + perDay;
        var grid = new UniformGrid { Columns = 4 };
        Control Tile(string title, AwayKind? kind, IBrush color, string value, string? note)
        {
            var icon = kind is AwayKind k ? AwayIcon.Create(AwayKinds.Title(k), 14) : Ui.Glyph("clock", 13, color);
            var c = Ui.Card(Ui.V(3, Ui.H(5, icon, Ui.Caption(title)), Ui.T(value, 17, FontWeight.SemiBold), Ui.Caption(note ?? " ")), 10, 10);
            c.Margin = new Thickness(5);
            return c;
        }
        // "08:10 – 23:40" (for several days: the average first and last times).
        var f = active.Where(d => d.First != null).Select(d => (d.First!.Value - d.Date).TotalMinutes).ToList();
        var l = active.Where(d => d.Last != null).Select(d => (d.Last!.Value - d.Date).TotalMinutes).ToList();
        string firstLast = f.Count > 0 && l.Count > 0 ? $"⁦{Wellbeing.Clock((int)f.Average())} – {Wellbeing.Clock((int)l.Average())}⁩" : "—";
        grid.Children.Add(Tile(L.T("الحركة"), AwayKind.Movement, AwayIcon.Color(AwayKind.Movement), DurOrZero(Avg(d => d.Movement)), With(L.T("الهدف %lld دقيقة", moveGoal))));
        grid.Children.Add(Tile(L.T("أطول جلوس متواصل"), null, Ui.Accent, DurOrZero(active.Max(d => d.Longest)), single ? null : L.T("الأطول في الفترة")));
        grid.Children.Add(Tile(L.T("استراحات (5 د أو أكثر)"), AwayKind.Rest, AwayIcon.Color(AwayKind.Rest), Number(Avg(d => d.Breaks)), perDay));
        grid.Children.Add(Tile(L.T("وجبات مسجّلة"), AwayKind.Food, AwayIcon.Color(AwayKind.Food), Number(Avg(d => d.Meals)), perDay));
        grid.Children.Add(Tile(L.T("راحة ونوم"), AwayKind.Sleep, AwayIcon.Color(AwayKind.Sleep), DurOrZero(Avg(d => d.Rest + d.Sleep)), perDay));
        grid.Children.Add(Tile(L.T("صلوات (استراحات طبيعية)"), AwayKind.Prayer, AwayIcon.Color(AwayKind.Prayer), Number(Avg(d => d.Prayers)), perDay));
        grid.Children.Add(Tile(L.T("السهر"), AwayKind.Sleep, AwayIcon.Color(AwayKind.Sleep), DurOrZero(Avg(d => d.LateNight)), With(L.T("بعد %@", Wellbeing.Clock(bedtime)))));
        grid.Children.Add(Tile(L.T("أول وآخر نشاط"), null, Ui.Secondary, firstLast, perDay));
        return grid;
    }

    private static Control Insights(List<string> lines)
    {
        var v = Ui.V(6);
        foreach (var line in lines) v.Children.Add(Ui.H(8, Ui.Glyph("info", 13, Ui.Secondary), Ui.T(line, 13, wrap: true)));
        return new Border { Background = Ui.Tint(Ui.Accent, 0.08), CornerRadius = new CornerRadius(10), Padding = new Thickness(10), Child = v };
    }

    private static Control Charts(List<Wellbeing.Day> days, bool week, bool byMonth, double goal, int bedtime)
    {
        List<Bucket> buckets;
        if (days.Count <= 31)
            buckets = days.Select(d => new Bucket(week ? ReportMath.ShortWeekday(d.Date.DayOfWeek) : d.Date.Day.ToString(), Format.RelativeDay(d.Date, false),
                d.Movement / 3600, d.Longest / 3600, d.Breaks, d.LateNight / 3600)).ToList();
        else
        {
            // A quarter or a year: the average active day of each week or month.
            buckets = days.GroupBy(d => byMonth ? new DateTime(d.Date.Year, d.Date.Month, 1) : d.Date.AddDays(-(int)d.Date.DayOfWeek)).OrderBy(g => g.Key).Select(g =>
            {
                var ds = g.Where(d => d.HasData).ToList();
                double n = Math.Max(1, ds.Count);
                var label = byMonth ? Core.Prayer.PrayerMonth.MonthName(g.Key.Month) : Format.DayMonth(g.Key);
                return new Bucket(label, L.T("%@ (متوسط اليوم)", label), ds.Sum(d => d.Movement) / n / 3600, ds.Sum(d => d.Longest) / n / 3600,
                    ds.Sum(d => (double)d.Breaks) / n, ds.Sum(d => d.LateNight) / n / 3600);
            }).ToList();
        }
        Control Chart(string title, IBrush color, Func<Bucket, double> value, bool hours, (double, string)? reference)
        {
            var bars = buckets.Select(b => new Bars.Bar(b.Label, new() { (value(b), color, L.T("القيمة")) }, b.Title)).ToList();
            Func<double, string> fmt = hours ? x => DurOrZero(x * 3600) : x => Number(Math.Round(x * 10) / 10);
            var chart = new Bars(bars, fmt, 140, ReportMath.Thinned(bars.Count, 10)) { Reference = reference };
            return Ui.V(4, Ui.T(title, 12, FontWeight.SemiBold), chart);
        }
        var g = new UniformGrid { Columns = 2 };
        void Add(Control c) { c.Margin = new Thickness(6); g.Children.Add(c); }
        Add(Chart(L.T("الحركة كل يوم"), AwayIcon.Color(AwayKind.Movement), b => b.Movement, true, (goal / 3600, L.T("الهدف %@", Format.Duration(goal)))));
        Add(Chart(L.T("أطول جلوس متواصل كل يوم"), Ui.Accent, b => b.Longest, true, (Wellbeing.SittingLimit / 3600, L.T("90 دقيقة"))));
        Add(Chart(L.T("الاستراحات كل يوم"), AwayIcon.Color(AwayKind.Rest), b => b.Breaks, false, null));
        Add(Chart(L.T("السهر بعد %@", Wellbeing.Clock(bedtime)), AwayIcon.Color(AwayKind.Sleep), b => b.Late, true, null));
        return g;
    }

    /// <summary>One day: each stretch at the PC, the ones over 90 minutes in orange.</summary>
    private static Control StretchesChart(Wellbeing.Day d)
    {
        var st = d.Stretches.Where(x => x.Seconds >= 60).ToList();
        var v = Ui.V(4, Ui.T(L.T("فترات الجلوس المتواصل اليوم"), 12, FontWeight.SemiBold));
        if (st.Count == 0) { v.Children.Add(Ui.Sec(L.T("لا شيء"))); return v; }
        var bars = st.Select(x => new Bars.Bar(Format.Clock(x.Start),
            new() { (x.Seconds / 3600, x.Seconds >= Wellbeing.SittingLimit ? Ui.Orange : Ui.Accent, L.T("جلوس متواصل")) },
            $"{Format.Clock(x.Start)} – {Format.Clock(x.End)}")).ToList();
        v.Children.Add(new Bars(bars, h => DurOrZero(h * 3600), 160, ReportMath.Thinned(bars.Count, 12)) { Reference = (Wellbeing.SittingLimit / 3600, L.T("90 دقيقة")) });
        v.Children.Add(Ui.Caption(L.T("كل عمود فترة أمام الجهاز بلا استراحة (5 دقائق أو أكثر). البرتقالي أطول من 90 دقيقة."), wrap: true));
        return v;
    }
}
