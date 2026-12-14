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
        // Days begin after Fajr (WorkDay): «اليوم» at 02:00 is still yesterday's day, until Fajr.
        var today = WorkDay.Today;
        var week = today.AddDays(-(int)today.DayOfWeek);
        var month = new DateTime(today.Year, today.Month, 1);
        var (a, b) = p switch
        {
            RangePreset.Today => (today, today.AddDays(1)),
            RangePreset.Yesterday => (today.AddDays(-1), today),
            RangePreset.ThisWeek => (week, week.AddDays(7)),
            RangePreset.LastWeek => (week.AddDays(-7), week),
            RangePreset.ThisMonth => (month, month.AddMonths(1)),
            RangePreset.Last7 => (today.AddDays(-6), today.AddDays(1)),
            _ => (today.AddDays(-29), today.AddDays(1)),
        };
        return WorkDay.Span(a, b);
    }

    /// <summary>Preset name when the range matches one, otherwise "d MMMM – d MMMM yyyy".</summary>
    public static string Title((DateTime start, DateTime end) r)
    {
        foreach (var p in All) if (Range(p) == r) return Title(p);
        var l = WorkDay.Labels(r.start, r.end);
        var first = l.from; var last = l.to.AddDays(-1);
        if (first == last) return Format.WeekdayDayMonth(first);
        var a = Format.DayMonth(first) + (first.Year != last.Year ? $" {first.Year}" : "");
        return $"{a} – {Format.DayMonth(last)} {last.Year}";
    }

    /// <summary>Moves the range one step back (-1) or forward (+1): whole months move by a month, anything else by its own length.</summary>
    public static (DateTime start, DateTime end) Shift((DateTime start, DateTime end) r, int dir)
    {
        var l = WorkDay.Labels(r.start, r.end);
        if (l.from.Day == 1 && l.to == l.from.AddMonths(1)) { var s = l.from.AddMonths(dir); return WorkDay.Span(s, s.AddMonths(1)); }
        int n = Stats.DayCount(r.start, r.end);
        return WorkDay.Span(l.from.AddDays(dir * n), l.to.AddDays(dir * n));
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
        var labels = WorkDay.Labels(range.start, range.end);
        var from = new CalendarDatePicker { SelectedDate = labels.from, SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
        var to = new CalendarDatePicker { SelectedDate = labels.to.AddDays(-1), SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
        // The pickers also report their first value when they appear: only real changes count.
        void Set((DateTime start, DateTime end) r) { if (r != range) set(r); }
        from.SelectedDateChanged += (_, _) => { if (from.SelectedDate is DateTime d) Set(WorkDay.Span(d.Date, labels.to > d.Date ? labels.to : d.Date.AddDays(1))); };
        to.SelectedDateChanged += (_, _) => { if (to.SelectedDate is DateTime d) Set(WorkDay.Span(labels.from < d.Date ? labels.from : d.Date, d.Date.AddDays(1))); };
        var popover = Ui.H(16, presets, Ui.V(8, Ui.T(L.T("من"), 12, FontWeight.SemiBold), from, Ui.T(L.T("إلى"), 12, FontWeight.SemiBold), to));
        var title = Ui.Btn(Title(range), () => { });
        title.MinWidth = 150;
        title.Flyout = new Flyout { Content = popover };
        var next = Ui.IconBtn("›", () => set(Shift(range, 1)), L.T("الفترة التالية"), 18);
        next.IsEnabled = range.end <= DateTime.Now;
        return Ui.H(4, Ui.IconBtn("‹", () => set(Shift(range, -1)), L.T("الفترة السابقة"), 18), title, next);
    }
}

/// <summary>Stats dashboard like the Mac: tiles (total, busiest days and hours with the peak in full colour, longest
/// session, planned vs actual, app count), time per app (all / per day / per hour of the day), and ranked app and site
/// lists with a bar and a share per row.</summary>
public sealed class StatsView : Screen
{
    private enum Unit { All, Day, Hour }
    private (DateTime start, DateTime end) _range = DateRange.Range(RangePreset.Last7);
    private Unit _unit = Unit.All;
    /// <summary>Inside the assistant's chat: the same dashboard for a fixed period, stacked for the narrow column,
    /// without its own scroll view or toolbar (the Mac's `embeddedRange`).</summary>
    private readonly bool _embedded;

    public StatsView() { }
    public StatsView((DateTime start, DateTime end) embeddedRange) { _range = embeddedRange; _embedded = true; Render(); }

    /// <summary>A dashboard tile: caption, then its body (shared with the assistant's report card).</summary>
    public static Control Tile(string title, params Control?[] body)
    {
        var c = Ui.Card(Ui.V(4, new[] { (Control?)Ui.Caption(title) }.Concat(body).ToArray()), 12);
        c.Margin = new Thickness(6);
        return c;
    }
    public static TextBlock Big(string s, IBrush? fg = null) => Ui.T(s, 26, FontWeight.SemiBold, fg);

    public override void OnPulse(int tick) { if (tick % 30 == 0 && _range.end > DateTime.Now) Render(); }

    private static string HourRange(int h) => $"{h:00}:00–{(h + 1) % 24:00}:00";

    protected override Control Build()
    {
        var end = _range.end < DateTime.Now ? _range.end : DateTime.Now;
        // Time away from the computer (sleep, prayer, food… added in «وش سويت؟») is not time on the device.
        var events = end > _range.start ? S.Events(_range.start, end).Where(e => e.BundleId != ActivityLabels.ManualBundle).ToList() : new List<ActivityEvent>();
        var total = Stats.Total(events);
        if (_embedded) return total == 0 ? new Panel() : Dashboard(events, total, end);
        var top = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("الإحصائيات")) },
            new Control[] { DateRange.Picker(_range, r => { _range = r; Render(); }) });
        top.Margin = new Thickness(16, 14, 16, 8);
        var root = new DockPanel();
        DockPanel.SetDock(top, Dock.Top);
        root.Children.Add(top);
        if (total == 0)
        {
            root.Children.Add(Ui.Empty(L.T("لا يوجد نشاط في هذه الفترة"), L.T("اختر فترة أخرى من الأعلى، أو اعمل قليلًا ثم عُد."), "chart"));
            return root;
        }
        root.Children.Add(Ui.Scroll(Dashboard(events, total, end)));
        return root;
    }

    /// <summary>Tiles, time per app and the ranked lists: side by side on the screen, stacked in the chat.</summary>
    private Control Dashboard(List<ActivityEvent> events, double total, DateTime end)
    {
        int days = Stats.DayCount(_range.start, _range.end);
        var dayTotals = new SortedDictionary<DateTime, double>();
        foreach (var e in events) foreach (var (bucket, sec) in Stats.Slices(e, BucketUnit.Day)) dayTotals[bucket] = (dayTotals.TryGetValue(bucket, out var dv) ? dv : 0) + sec;
        int activeDays = dayTotals.Count(d => d.Value >= 60);
        var apps = Stats.TopApps(events, 5);
        var colors = new Dictionary<string, IBrush>();
        for (int i = 0; i < apps.Count; i++) colors[apps[i].Key] = apps[i].Key == Stats.OtherLabel ? Ui.Gray : Ui.ChartColor(i);
        IBrush ColorOf(string key) => colors.TryGetValue(key, out var c) ? c : Ui.Gray;

        // Busiest weekdays: the peak in full colour and named above.
        var byDay = Stats.ByWeekday(events);
        var dayNames = L.Culture.DateTimeFormat.AbbreviatedDayNames;
        Control weekdayTile;
        if (days < 7) weekdayTile = Tile(L.T("أكثر الأيام"), Ui.Caption(L.T("اختر 7 أيام على الأقل ليظهر هذا الرسم"), wrap: true));
        else
        {
            int peak = Array.IndexOf(byDay, byDay.Max());
            weekdayTile = Tile(L.T("أكثر الأيام"),
                byDay[peak] > 0 ? Ui.T($"{WeekGrid.DayNames[peak]} · {Format.Duration(byDay[peak])}", 11, FontWeight.SemiBold) : null,
                new Bars(Enumerable.Range(0, 7).Select(i => new Bars.Bar(dayNames[i], new() { (byDay[i], Ui.Accent, L.T("على الجهاز")) }, WeekGrid.DayNames[i])).ToList(),
                    Format.Duration, 84) { Highlight = peak, Axis = false },
                activeDays <= 1 ? Ui.Caption(L.T("بيانات يوم واحد فقط حتى الآن")) : null);
        }
        var hours = Stats.ByHour(events);
        int peakHour = Array.IndexOf(hours, hours.Max());
        var hoursTile = Tile(L.T("أكثر الساعات"),
            hours[peakHour] > 0 ? Ui.T($"{HourRange(peakHour)} · {Format.Duration(hours[peakHour])}", 11, FontWeight.SemiBold) : null,
            new Bars(Enumerable.Range(0, 24).Select(h => new Bars.Bar(h.ToString(), new() { (hours[h], Ui.Accent, L.T("على الجهاز")) }, HourRange(h))).ToList(),
                Format.Duration, 84, new HashSet<int> { 0, 6, 12, 18 }) { Highlight = peakHour, Axis = false });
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
        tiles.Children.Add(Tile(L.T("الوقت على الجهاز"), Big(Format.Duration(total)), Ui.Sec(L.T("%@ لكل يوم", Format.Duration(total / days))),
            activeDays < days ? Ui.Caption(L.T("سُجّل نشاط في %lld من %lld أيام", activeDays, days), wrap: true) : null));
        tiles.Children.Add(weekdayTile);
        tiles.Children.Add(hoursTile);
        tiles.Children.Add(focusTile);
        tiles.Children.Add(plannedTile);
        tiles.Children.Add(Tile(L.T("عدد التطبيقات"), Big(appCount.ToString()), Ui.Sec(appCount == 1 ? L.T("تطبيق واحد") : L.T("تطبيقات استخدمتها"))));

        var perApp = PerAppCard(events, apps, ColorOf, total, activeDays);
        perApp.Margin = new Thickness(6);
        var appsList = Stats.TopApps(events, 50);
        var appsCard = RankCard(L.T("التطبيقات"), "app", appsList, total, true, null, ColorOf);
        var sitesList = Stats.TopSites(events, 50);
        if (_embedded)
            return Ui.V(0, tiles, perApp, appsCard,
                sitesList.Count > 0 ? RankCard(L.T("المواقع"), "globe", sitesList, sitesList.Sum(x => x.Seconds), false, null, ColorOf) : null);
        var topRow = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*") };
        topRow.Children.Add(tiles);
        Grid.SetColumn(perApp, 1);
        topRow.Children.Add(perApp);

        var ranks = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*") };
        var sitesCard = RankCard(L.T("المواقع"), "globe", sitesList, sitesList.Sum(x => x.Seconds), false,
            S.Settings.TrackBrowserUrls ? L.T("لا توجد مواقع في هذه الفترة") : L.T("تتبع المواقع متوقف. شغّله من الإعدادات."), ColorOf);
        ranks.Children.Add(appsCard);
        Grid.SetColumn(sitesCard, 1);
        ranks.Children.Add(sitesCard);

        var v = Ui.V(10, Ui.Heading(L.T("الإحصائيات: %@", Format.Duration(total)), 22), topRow, ranks);
        v.Margin = new Thickness(10, 0, 10, 16);
        return v;
    }

    /// <summary>«الوقت لكل تطبيق»: the whole period ranked, per day (stacked, total on top), or per hour of the day.</summary>
    private Border PerAppCard(List<ActivityEvent> events, List<StatSlice> apps, Func<string, IBrush> colorOf, double total, int activeDays)
    {
        var unit = _unit == Unit.Day && activeDays <= 1 ? Unit.All : _unit;
        var keep = apps.Select(a => a.Key).Where(k => k != Stats.OtherLabel).ToHashSet();
        var names = apps.ToDictionary(a => a.Key, a => a.Label);
        string Key(ActivityEvent e) => keep.Contains(e.BundleId) ? e.BundleId : Stats.OtherLabel;
        int Rank(string k) { int i = apps.FindIndex(a => a.Key == k); return i < 0 ? 99 : i; }
        string caption = _unit == Unit.Day && activeDays <= 1 ? L.T("بيانات يوم واحد فقط حتى الآن، فهذا ترتيب التطبيقات في ذلك اليوم.")
            : unit switch
            {
                Unit.All => L.T("مجموع الوقت لكل تطبيق في الفترة"),
                Unit.Day => L.T("الوقت في كل يوم، مقسّمًا حسب التطبيق"),
                _ => Stats.DayCount(_range.start, _range.end) > 1 ? L.T("الوقت في كل ساعة من اليوم (مجموع أيام الفترة)") : L.T("الوقت في كل ساعة، مقسّمًا حسب التطبيق"),
            };
        Control body;
        var legend = new WrapPanel();
        foreach (var a in apps) legend.Children.Add(ChartParts.Legend(colorOf(a.Key), a.Label, Format.Duration(a.Seconds)).Also(x => x.Margin = new Thickness(0, 0, 12, 2)));
        if (unit == Unit.All)
        {
            var rows = Ui.V(4);
            double max = Math.Max(1, apps.Count > 0 ? apps.Max(a => a.Seconds) : 1);
            foreach (var a in apps)
                rows.Children.Add(ChartParts.RankRow(null, a.Label, a.Seconds / max, colorOf(a.Key), Format.Duration(a.Seconds), $"{Math.Round(a.Seconds / Math.Max(1, total) * 100)}%"));
            body = rows;
        }
        else if (unit == Unit.Day)
        {
            var sums = new SortedDictionary<DateTime, Dictionary<string, double>>();
            var end = _range.end < DateTime.Now ? _range.end : DateTime.Now;
            for (var bk = Stats.BucketStart(_range.start, BucketUnit.Day); bk < end; bk = Stats.BucketNext(bk, BucketUnit.Day)) sums[bk] = new();
            foreach (var e in events)
                foreach (var (bucket, sec) in Stats.Slices(e, BucketUnit.Day))
                {
                    if (!sums.TryGetValue(bucket, out var d)) sums[bucket] = d = new();
                    var k = Key(e);
                    d[k] = d.TryGetValue(k, out var acc) ? acc + sec : sec;
                }
            int n = sums.Count;
            var bars = sums.Select(kv => new Bars.Bar(
                n <= 8 ? $"{L.Culture.DateTimeFormat.GetAbbreviatedDayName(kv.Key.DayOfWeek)} {kv.Key.Day}" : $"{kv.Key.Day}/{kv.Key.Month}",
                kv.Value.OrderBy(x => Rank(x.Key)).Select(x => (x.Value, colorOf(x.Key), names.TryGetValue(x.Key, out var nm) ? nm : x.Key)).ToList(),
                Format.RelativeDay(kv.Key, false), L.T("المجموع: %@", Format.Duration(kv.Value.Values.Sum())))).ToList();
            body = Ui.V(6, new Bars(bars, Format.Duration, 196, ReportMath.Thinned(bars.Count, 8))
            {
                TopText = i => Format.Duration(bars[i].Parts.Sum(p => p.value)),
            }, legend);
        }
        else
        {
            var per = new Dictionary<string, double>[24];
            for (int h = 0; h < 24; h++) per[h] = new();
            foreach (var e in events)
                foreach (var (bucket, sec) in Stats.Slices(e, BucketUnit.Hour))
                {
                    var k = Key(e);
                    per[bucket.Hour][k] = per[bucket.Hour].TryGetValue(k, out var acc) ? acc + sec : sec;
                }
            var bars = Enumerable.Range(0, 24).Select(h => new Bars.Bar(h.ToString(),
                per[h].OrderBy(x => Rank(x.Key)).Select(x => (x.Value, colorOf(x.Key), names.TryGetValue(x.Key, out var nm) ? nm : x.Key)).ToList(),
                HourRange(h), L.T("المجموع: %@", Format.Duration(per[h].Values.Sum())))).ToList();
            body = Ui.V(6, new Bars(bars, Format.Duration, 196, new HashSet<int> { 0, 3, 6, 9, 12, 15, 18, 21 }), legend);
        }
        var head = Ui.Bar(new Control[] { Ui.Headline(L.T("الوقت لكل تطبيق")) },
            new Control[] { Ui.Segmented(new[] { L.T("الكل"), L.T("يوم"), L.T("ساعة") }, (int)_unit, i => { _unit = (Unit)i; Render(); }, 170) });
        var card = Ui.Card(Ui.V(6, head, Ui.Caption(caption, wrap: true), body), 12);
        card.MinHeight = 312;
        return card;
    }

    /// <summary>Ranked list with a bar per row: name · bar · time · share (the Mac's StatsRankCard). Apps keep the
    /// colours of the per-app chart (top five), the rest grey; sites are one colour.</summary>
    private static Control RankCard(string title, string glyph, List<StatSlice> list, double total, bool isApp, string? emptyText, Func<string, IBrush> colorOf)
    {
        var head = Ui.Bar(new Control[] { Ui.Glyph(glyph, 14), Ui.Headline(title) },
            new Control?[] { list.Count > 0 ? Ui.Caption($"{list.Count} · {Format.Duration(total)}") : null });
        Control body;
        if (list.Count == 0) body = Ui.Sec(emptyText ?? L.T("لا شيء"), 13, wrap: true);
        else
        {
            var rows = Ui.V(2);
            double max = Math.Max(1, list[0].Seconds);
            foreach (var s in list)
            {
                Control? icon = !isApp ? Ui.SiteIcon(s.Key, 16) : s.Key == ActivityLabels.ManualBundle ? AwayIcon.Create(s.Label, 16) : s.Key == Stats.OtherLabel ? null : Ui.AppIcon(s.Key, 16);
                rows.Children.Add(ChartParts.RankRow(icon, s.Label, s.Seconds / max, isApp ? colorOf(s.Key) : Ui.Accent, Format.Duration(s.Seconds), $"{Math.Round(s.Seconds / Math.Max(1, total) * 100)}%"));
            }
            body = new ScrollViewer { Content = rows, MaxHeight = 210 };
        }
        var c = Ui.Card(Ui.V(10, head, body), 14);
        c.Margin = new Thickness(6);
        c.Height = 260;
        return c;
    }
}

public static class ControlExtensions
{
    /// <summary>Small helper to tweak a control inline.</summary>
    public static T Also<T>(this T c, Action<T> f) { f(c); return c; }
}
