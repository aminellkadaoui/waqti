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

public enum RangePreset { Today, Yesterday, ThisWeek, LastWeek, ThisMonth, Last7, Last30 }

/// <summary>Shared date range (used by Stats): presets, previous/next, and the title of a range.</summary>
public static class DateRange
{
    public static readonly RangePreset[] All = Enum.GetValues<RangePreset>();

    public static string Title(RangePreset p) => p switch
    {
        RangePreset.Today => L.T("اليوم"), RangePreset.Yesterday => L.T("أمس"), RangePreset.ThisWeek => L.T("هذا الأسبوع"),
        RangePreset.LastWeek => L.T("الأسبوع الماضي"), RangePreset.ThisMonth => L.T("هذا الشهر"), RangePreset.Last7 => L.T("آخر 7 أيام"),
        _ => L.T("آخر 30 يومًا"),
    };

    public static (DateTime start, DateTime end) Range(RangePreset p)
    {
        var today = DateTime.Today;
        var week = today.AddDays(-(int)today.DayOfWeek);
        return p switch
        {
            RangePreset.Today => (today, today.AddDays(1)),
            RangePreset.Yesterday => (today.AddDays(-1), today),
            RangePreset.ThisWeek => (week, week.AddDays(7)),
            RangePreset.LastWeek => (week.AddDays(-7), week),
            RangePreset.ThisMonth => (new DateTime(today.Year, today.Month, 1), new DateTime(today.Year, today.Month, 1).AddMonths(1)),
            RangePreset.Last7 => (today.AddDays(-6), today.AddDays(1)),
            _ => (today.AddDays(-29), today.AddDays(1)),
        };
    }

    /// <summary>Preset name when the range matches one, otherwise "d MMMM – d MMMM yyyy".</summary>
    public static string Title((DateTime start, DateTime end) r)
    {
        foreach (var p in All) if (Range(p) == r) return Title(p);
        var last = r.end.AddSeconds(-1);
        if (r.start.Date == last.Date) return Format.WeekdayDayMonth(r.start);
        var a = Format.DayMonth(r.start) + (r.start.Year != last.Year ? $" {r.start.Year}" : "");
        return $"{a} – {Format.DayMonth(last)} {last.Year}";
    }

    /// <summary>Moves the range one step back (-1) or forward (+1): whole months move by a month, anything else by its own length.</summary>
    public static (DateTime start, DateTime end) Shift((DateTime start, DateTime end) r, int dir)
    {
        if (r.start.Day == 1 && r.end == r.start.AddMonths(1)) { var s = r.start.AddMonths(dir); return (s, s.AddMonths(1)); }
        int n = Stats.DayCount(r.start, r.end);
        return (r.start.AddDays(dir * n), r.end.AddDays(dir * n));
    }

    /// <summary>[‹] [period ▾] [›] — the period opens presets and from/to pickers.</summary>
    public static Control Picker((DateTime start, DateTime end) range, Action<(DateTime start, DateTime end)> set)
    {
        var presets = Ui.V(2);
        foreach (var p in All)
        {
            var pp = p;
            var b = Ui.Plain(Ui.T(Title(p)), () => set(Range(pp)));
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            if (Range(p) == range) b.Background = Ui.Tint(Ui.Accent, 0.18);
            presets.Children.Add(b);
        }
        var from = new CalendarDatePicker { SelectedDate = range.start, SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
        var to = new CalendarDatePicker { SelectedDate = range.end.AddDays(-1), SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
        // The pickers also report their first value when they appear: only real changes count.
        void Set((DateTime start, DateTime end) r) { if (r != range) set(r); }
        from.SelectedDateChanged += (_, _) => { if (from.SelectedDate is DateTime d) Set((d.Date, range.end > d.Date ? range.end : d.Date.AddDays(1))); };
        to.SelectedDateChanged += (_, _) => { if (to.SelectedDate is DateTime d) Set((range.start < d.Date ? range.start : d.Date, d.Date.AddDays(1))); };
        var popover = Ui.H(16, presets, Ui.V(8, Ui.T(L.T("من"), 12, FontWeight.SemiBold), from, Ui.T(L.T("إلى"), 12, FontWeight.SemiBold), to));
        var title = Ui.Btn(Title(range), () => { });
        title.MinWidth = 150;
        title.Flyout = new Flyout { Content = popover };
        var next = Ui.IconBtn("›", () => set(Shift(range, 1)), L.T("الفترة التالية"), 18);
        next.IsEnabled = range.end <= DateTime.Now;
        return Ui.H(4, Ui.IconBtn("‹", () => set(Shift(range, -1)), L.T("الفترة السابقة"), 18), title, next);
    }
}

/// <summary>Stats dashboard: tiles (total, busiest days and hours, longest session, planned vs actual, app count),
/// time per app over time, and app / site donuts.</summary>
public sealed class StatsView : Screen
{
    private (DateTime start, DateTime end) _range = DateRange.Range(RangePreset.Last7);
    private bool _byHour;
    private static readonly string[] Palette = { "#0A84FF", "#30D158", "#FF9F0A", "#BF5AF2", "#FF375F", "#64D2FF", "#FFD60A" };

    public override void OnPulse(int tick) { if (tick % 30 == 0 && _range.end > DateTime.Now) Render(); }

    protected override Control Build()
    {
        var end = _range.end < DateTime.Now ? _range.end : DateTime.Now;
        var events = end > _range.start ? S.Events(_range.start, end) : new List<ActivityEvent>();
        var total = Stats.Total(events);
        var top = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("الإحصائيات")) },
            new Control[] { DateRange.Picker(_range, r => { _range = r; _byHour = Stats.DayCount(r.start, r.end) <= 1; Render(); }) });
        top.Margin = new Thickness(16, 14, 16, 8);
        var root = new DockPanel();
        DockPanel.SetDock(top, Dock.Top);
        root.Children.Add(top);
        if (total == 0)
        {
            root.Children.Add(Ui.Empty(L.T("لا يوجد نشاط في هذه الفترة"), L.T("اختر فترة أخرى من الأعلى، أو اعمل قليلًا ثم عُد."), "▥"));
            return root;
        }
        int days = Stats.DayCount(_range.start, _range.end);
        var apps = Stats.TopApps(events, 6);
        var colors = new Dictionary<string, IBrush>();
        for (int i = 0; i < apps.Count; i++) colors[apps[i].Key] = apps[i].Key == Stats.OtherLabel ? Ui.Gray : Ui.Hex(Palette[i % Palette.Length]);
        IBrush ColorOf(string key) => colors.TryGetValue(key, out var c) ? c : Ui.Gray;

        // Tiles
        Control Tile(string title, params Control?[] body) { var c = Ui.Card(Ui.V(4, new[] { (Control?)Ui.Caption(title) }.Concat(body).ToArray()), 12); c.Margin = new Thickness(6); return c; }
        TextBlock Big(string s, IBrush? fg = null) => Ui.T(s, 26, FontWeight.SemiBold, fg);

        var byDay = Stats.ByWeekday(events);
        var dayNames = L.Culture.DateTimeFormat.AbbreviatedDayNames;
        var weekdayTile = days < 7
            ? Tile(L.T("أكثر الأيام"), Ui.Caption(L.T("اختر 7 أيام على الأقل ليظهر هذا الرسم"), wrap: true))
            : Tile(L.T("أكثر الأيام"), new Bars(Enumerable.Range(0, 7).Select(i => new Bars.Bar(dayNames[i], new() { (byDay[i], Ui.Accent, L.T("على الجهاز")) }, WeekGrid.DayNames[i])).ToList(), Format.Duration, 90));
        var hours = Stats.ByHour(events);
        var hoursTile = Tile(L.T("أكثر الساعات"), new Bars(Enumerable.Range(0, 24).Select(h => new Bars.Bar(h.ToString("00"), new() { (hours[h], Ui.Accent, L.T("على الجهاز")) }, $"{h:00}:00–{(h + 1) % 24:00}:00")).ToList(), Format.Duration, 90, 6));
        var longest = Stats.LongestSession(events);
        var focusTile = longest is { } ls && ls.Seconds >= 60
            ? Tile(L.T("أطول جلسة تركيز"), Big(Format.Duration(ls.Seconds)), Ui.T(ls.AppName), Ui.Caption($"{Format.RelativeDay(ls.Start, false)} {Format.Clock(ls.Start)}–{Format.Clock(ls.End)}"))
            : Tile(L.T("أطول جلسة تركيز"), Big("—"));
        Control plannedTile;
        if (!S.Calendar.HasFeeds) plannedTile = Tile(L.T("المخطط مقابل الفعلي"), Big("—"), Ui.Caption(L.T("التقويم غير مربوط. أضف رابط iCal من شاشة «التقويم»."), wrap: true));
        else
        {
            var planned = S.Calendar.Events(_range.start, end).Where(e => !e.AllDay)
                .Select(e => (e.Start > _range.start ? e.Start : _range.start, e.End < end ? e.End : end)).Where(x => x.Item2 > x.Item1).ToList();
            var cov = Stats.PlannedCoverage(planned, events);
            plannedTile = cov is double c
                ? Tile(L.T("المخطط مقابل الفعلي"), Big($"{Math.Round(c * 100)}%", c >= 0.5 ? Ui.Green : Ui.Orange), Ui.Caption(L.T("من وقت مواعيدك كنت تعمل فيه على الجهاز"), wrap: true))
                : Tile(L.T("المخطط مقابل الفعلي"), Big("—"), Ui.Caption(L.T("لا توجد مواعيد في التقويم خلال هذه الفترة"), wrap: true));
        }
        int appCount = events.Select(e => e.BundleId).Distinct().Count();
        var tiles = new UniformGrid { Columns = 3, Rows = 2 };
        tiles.Children.Add(Tile(L.T("الوقت على الجهاز"), Big(Format.Duration(total)), Ui.Sec(L.T("%@ لكل يوم", Format.Duration(total / days)))));
        tiles.Children.Add(weekdayTile);
        tiles.Children.Add(hoursTile);
        tiles.Children.Add(focusTile);
        tiles.Children.Add(plannedTile);
        tiles.Children.Add(Tile(L.T("عدد التطبيقات"), Big(appCount.ToString()), Ui.Sec(appCount == 1 ? L.T("تطبيق واحد") : L.T("تطبيقات استخدمتها"))));

        // Time per app (stacked by bucket)
        var unit = _byHour ? BucketUnit.Hour : BucketUnit.Day;
        var keep = apps.Select(a => a.Key).Where(k => k != Stats.OtherLabel).ToHashSet();
        var sums = new SortedDictionary<DateTime, Dictionary<string, double>>();
        for (var bk = Stats.BucketStart(_range.start, unit); bk < end; bk = Stats.BucketNext(bk, unit)) sums[bk] = new();
        foreach (var e in events)
        {
            var key = keep.Contains(e.BundleId) ? e.BundleId : Stats.OtherLabel;
            foreach (var (bucket, sec) in Stats.Slices(e, unit))
            {
                if (!sums.TryGetValue(bucket, out var d)) sums[bucket] = d = new();
                d[key] = d.TryGetValue(key, out var acc) ? acc + sec : sec;
            }
        }
        var names = apps.ToDictionary(a => a.Key, a => a.Label);
        var bars = sums.Select(kv => new Bars.Bar(
            _byHour ? kv.Key.ToString("HH") : kv.Key.Day.ToString(),
            kv.Value.OrderBy(x => x.Key == Stats.OtherLabel ? 1 : 0).Select(x => (x.Value, ColorOf(x.Key), names.TryGetValue(x.Key, out var n) ? n : x.Key)).ToList(),
            _byHour ? Format.Clock(kv.Key) : Format.RelativeDay(kv.Key, false))).ToList();
        var legend = new WrapPanel();
        foreach (var a in apps) legend.Children.Add(Ui.H(4, Ui.Dot(ColorOf(a.Key)), Ui.Caption(a.Label)).Also(x => x.Margin = new Thickness(0, 0, 10, 2)));
        var perApp = Ui.Card(Ui.V(8,
            Ui.Bar(new Control[] { Ui.Headline(L.T("الوقت لكل تطبيق")) },
                   new Control[] { Ui.Sec(L.T("لكل")), Ui.Segmented(new[] { L.T("ساعة"), L.T("يوم") }, _byHour ? 0 : 1, i => { _byHour = i == 0; Render(); }, 120) }),
            new Bars(bars, Format.Duration, 200, Math.Max(1, bars.Count / 12)),
            legend), 12);
        perApp.Margin = new Thickness(6);

        var topRow = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*") };
        topRow.Children.Add(tiles);
        Grid.SetColumn(perApp, 1);
        topRow.Children.Add(perApp);

        var donuts = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*") };
        var appsCard = DonutCard(L.T("التطبيقات"), "▢", apps.Select(a => (a.Label, a.Seconds, ColorOf(a.Key), (string?)(a.Key == Stats.OtherLabel ? null : a.Key), (string?)null)).ToList(),
            Stats.TopApps(events, 50), true, null);
        var sites = Stats.TopSites(events, 6);
        var siteColors = sites.Select((s, i) => (s, s.Key == Stats.OtherLabel ? Ui.Gray : Ui.Hex(Palette[i % Palette.Length]))).ToList();
        var sitesCard = DonutCard(L.T("المواقع"), "🌐", siteColors.Select(x => (x.s.Label, x.s.Seconds, x.Item2, (string?)null, (string?)(x.s.Key == Stats.OtherLabel ? null : x.s.Key))).ToList(),
            Stats.TopSites(events, 50), false, S.Settings.TrackBrowserUrls ? L.T("لا توجد مواقع في هذه الفترة") : L.T("تتبع المواقع متوقف. شغّله من الإعدادات."));
        donuts.Children.Add(appsCard);
        Grid.SetColumn(sitesCard, 1);
        donuts.Children.Add(sitesCard);

        var v = Ui.V(10, Ui.Heading(L.T("الإحصائيات: %@", Format.Duration(total)), 22), topRow, donuts);
        v.Margin = new Thickness(10, 0, 10, 16);
        root.Children.Add(Ui.Scroll(v));
        return root;
    }

    private static Control DonutCard(string title, string glyph, List<(string label, double seconds, IBrush color, string? exe, string? domain)> slices,
        List<StatSlice> list, bool isApp, string? emptyText)
    {
        var head = Ui.H(6, Ui.Glyph(glyph, 13), Ui.Headline(title));
        if (slices.Count == 0)
        {
            var e = Ui.Card(Ui.V(10, head, Ui.Sec(emptyText ?? L.T("لا شيء"), 13, wrap: true)), 14);
            e.Margin = new Thickness(6);
            return e;
        }
        var legend = Ui.V(4);
        double total = slices.Sum(s => s.seconds);
        foreach (var s in slices)
            legend.Children.Add(Ui.H(6, Ui.Dot(s.color), Ui.T(s.label, 12), Ui.Caption($"{Math.Round(s.seconds / total * 100)}%")));
        var top = Ui.H(16, new Donut(slices.Select(s => (s.seconds, s.color)).ToList(), 140), legend);
        var rows = Ui.V(3);
        foreach (var s in list.Where(x => x.Key != Stats.OtherLabel).Take(15))
            rows.Children.Add(Ui.Bar(new Control[] { isApp ? Ui.AppIcon(s.Key, 14) : Ui.SiteIcon(s.Key, 14), Ui.T(s.Label, 12) },
                new Control[] { Ui.Sec(Format.Duration(s.Seconds), 12) }));
        var c = Ui.Card(Ui.V(12, head, top, Ui.Separator(), rows), 14);
        c.Margin = new Thickness(6);
        return c;
    }
}

public static class ControlExtensions
{
    /// <summary>Small helper to tweak a control inline.</summary>
    public static T Also<T>(this T c, Action<T> f) { f(c); return c; }
}
