using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Prayer;
using Waqti.Core.Calendar;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>«التقويم»: your calendars (added by their iCal link) as a week, read-only for now, with prayer times and
/// block hours layered on top. Two-way sync (Google Calendar API) is a later step.</summary>
public sealed class CalendarView : Screen
{
    private DateTime _weekStart = Sunday(DateTime.Today);
    private bool _showPrayers = true, _showBlocks = true;
    private string _url = "", _name = "";
    private string? _message;
    private bool _busy;
    private CalEvent? _open;

    /// <summary>Weeks always start on Sunday here, to match the grid (Sunday is the rightmost column in Arabic).</summary>
    public static DateTime Sunday(DateTime d) => d.Date.AddDays(-(int)d.DayOfWeek);

    public override void OnPulse(int tick) { if (tick % 30 == 0) Render(); }

    protected override Control Build()
    {
        var root = new Grid { ColumnDefinitions = new ColumnDefinitions("260,1,*") };
        var side = SidePanel();
        root.Children.Add(side);
        var sep = Ui.Separator(vertical: true); Grid.SetColumn(sep, 1); root.Children.Add(sep);
        var main = new DockPanel();
        var top = Toolbar();
        DockPanel.SetDock(top, Dock.Top);
        main.Children.Add(top);
        if (_open != null)
        {
            var card = EventCard(_open);
            DockPanel.SetDock(card, Dock.Top);
            main.Children.Add(card);
        }
        main.Children.Add(S.Calendar.HasFeeds || S.Prayers.Months.Count > 0 ? Ui.Scroll(Week()) : Connect());
        Grid.SetColumn(main, 2);
        root.Children.Add(main);
        return root;
    }

    // MARK: Toolbar

    private Control Toolbar()
    {
        var end = _weekStart.AddDays(6);
        string title = _weekStart == Sunday(DateTime.Today) ? L.T("هذا الأسبوع") : $"{Format.DayMonth(_weekStart)} – {Format.DayMonth(end)}";
        var nav = Ui.H(4,
            Ui.IconBtn("‹", () => { _weekStart = _weekStart.AddDays(-7); Render(); }, null, 18),
            Ui.Btn(title, () => { _weekStart = Sunday(DateTime.Today); Render(); }),
            Ui.IconBtn("›", () => { _weekStart = _weekStart.AddDays(7); Render(); }, null, 18));
        var refresh = Ui.Btn("⟳ " + L.T("تحديث"), async () =>
        {
            _busy = true; Render();
            await S.Calendar.RefreshAsync();
            _busy = false; Render();
        }, small: true);
        refresh.IsEnabled = !_busy && S.Calendar.HasFeeds;
        var bar = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("التقويم")) }, new Control[] { nav, refresh }, 12);
        bar.Margin = new Thickness(16, 14, 16, 8);
        return bar;
    }

    // MARK: Week

    private Control Week()
    {
        var from = _weekStart; var to = _weekStart.AddDays(7);
        var boxes = new List<WeekGrid.Box>();
        var allDay = new List<CalEvent>();
        foreach (var e in S.Calendar.Events(from, to))
        {
            if (e.AllDay) { allDay.Add(e); continue; }
            var f = S.Calendar.Feed(e.FeedId);
            // Split events that cross midnight into one box per day.
            for (var d = e.Start.Date; d < e.End && d < to; d = d.AddDays(1))
            {
                if (d < from) continue;
                var s = e.Start > d ? e.Start : d;
                var en = e.End < d.AddDays(1) ? e.End : d.AddDays(1);
                if (en <= s) continue;
                int startMin = (int)(s - d).TotalMinutes, endMin = (int)(en - d).TotalMinutes;
                boxes.Add(new WeekGrid.Box((int)(d - from).TotalDays, startMin, Math.Max(endMin, startMin + 15), Ui.Hex(f?.Color ?? "#0A84FF"), e.Title,
                    $"{Format.Clock(e.Start)}–{Format.Clock(e.End)}", e));
            }
        }
        var ghosts = new List<(HashSet<WeekCell>, IBrush)>();
        if (_showBlocks)
            foreach (var b in S.Engine.Blocks.Where(b => b.Enabled && b.Schedule.Mode == ScheduleMode.Weekly))
                ghosts.Add((b.Schedule.Cells, Ui.Red));
        var prayers = new List<(int, int, string)>();
        if (_showPrayers)
            foreach (var o in S.Prayers.Occurrences().Where(o => o.Date >= from && o.Date < to))
                prayers.Add(((int)(o.Date.Date - from).TotalDays, o.Date.Hour * 60 + o.Date.Minute, o.Prayer.LocalizedName()));
        var titles = Enumerable.Range(0, 7).Select(i => $"{Format.Weekday(from.AddDays(i))} {from.AddDays(i).Day}").ToArray();
        int? today = DateTime.Today >= from && DateTime.Today < to ? (int)(DateTime.Today - from).TotalDays : null;
        var grid = new WeekGrid { Boxes = boxes, Ghosts = ghosts, DayPrayers = prayers, DayTitles = titles, TodayColumn = today, HourH = 34 };
        grid.BoxClicked += b => { _open = b.Tag as CalEvent; Render(); };
        var v = Ui.V(8);
        if (allDay.Count > 0)
        {
            var wrap = new WrapPanel();
            foreach (var e in allDay)
            {
                var f = S.Calendar.Feed(e.FeedId);
                var chip = new Border { Background = Ui.Tint(Ui.Hex(f?.Color ?? "#0A84FF"), 0.35), CornerRadius = new CornerRadius(4), Padding = new Thickness(6, 2), Margin = new Thickness(0, 0, 6, 4),
                    Child = Ui.T($"{Format.DayMonth(e.Start)} · {e.Title}", 11) };
                wrap.Children.Add(chip);
            }
            v.Children.Add(wrap);
        }
        v.Children.Add(new Border { Child = grid, Height = 22 + 24 * 34 + 6 });
        v.Margin = new Thickness(12);
        return v;
    }

    private Control EventCard(CalEvent e)
    {
        var f = S.Calendar.Feed(e.FeedId);
        var used = S.Events(e.Start, e.End < DateTime.Now ? e.End : DateTime.Now);
        var lead = Ui.V(2, Ui.Headline(e.Title), Ui.Sec($"{Format.WeekdayDayMonth(e.Start)} · {Format.Clock(e.Start)}–{Format.Clock(e.End)} · {f?.Name}"));
        if (e.Location is string loc && loc.Length > 0) lead.Children.Add(Ui.Caption(loc));
        var chips = Ui.H(6);
        foreach (var r in ActivitySummary.Applications(used).Take(4))
            chips.Children.Add(new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(20), Padding = new Thickness(6, 3), Child = Ui.H(4, Ui.AppIcon(r.BundleId, 16), Ui.Caption(Format.Duration(r.Seconds))) });
        var info = e.Start < DateTime.Now
            ? (used.Count > 0 ? Ui.Caption(L.T("على الجهاز: %@", Format.Duration(ActivitySummary.Total(used)))) : Ui.Caption(L.T("لم يُسجَّل نشاط على الجهاز في هذا الوقت.")))
            : null;
        var close = Ui.IconBtn("✕", () => { _open = null; Render(); });
        var work = Ui.Btn(L.T("ما الذي تستخدمه في هذا الحدث؟…"), () => Main.ShowPopup(new EventWorkSheet(e, Render), 600), small: true);
        var card = Ui.Card(Ui.Bar(new Control[] { Ui.Dot(Ui.Hex(f?.Color ?? "#0A84FF"), 10), lead }, new Control?[] { info, chips, work, close }), 10, 10);
        card.Margin = new Thickness(12, 0, 12, 4);
        return card;
    }

    // MARK: Side panel: calendars, overlays, add by link

    private Control SidePanel()
    {
        var v = Ui.V(14);
        v.Margin = new Thickness(14);
        var cals = Ui.V(6);
        foreach (var f in S.Calendar.Feeds)
        {
            var feed = f;
            bool shown = !S.Settings.HiddenCalendars.Contains(f.Id);
            var cb = new CheckBox { IsChecked = shown, Content = Ui.H(6, Ui.Dot(Ui.Hex(f.Color), 10), Ui.T(f.Name, 13)) };
            cb.Click += (_, _) =>
            {
                if (cb.IsChecked == true) S.Settings.HiddenCalendars.Remove(feed.Id); else if (!S.Settings.HiddenCalendars.Contains(feed.Id)) S.Settings.HiddenCalendars.Add(feed.Id);
                S.Settings.Save(); Render();
            };
            var del = Ui.IconBtn("🗑", () => Main.ShowPopup(BlocksView.Confirm(L.T("حذف «%@»؟", feed.Name), L.T("يُحذف الرابط من وقتي فقط، ولا يتغيّر شيء في تقويم Google."), L.T("حذف"),
                () => { S.Calendar.Remove(feed); Main.RefreshSidebar(); Render(); }), 420), L.T("حذف"), 12);
            cals.Children.Add(Ui.Bar(new Control[] { cb }, new Control[] { del }));
            if (f.LastError != null) cals.Children.Add(Ui.T(f.LastError, 11, FontWeight.Normal, Ui.Orange, wrap: true));
        }
        if (S.Calendar.Feeds.Count == 0) cals.Children.Add(Ui.Caption(L.T("لا توجد تقاويم بعد."), wrap: true));
        v.Children.Add(Ui.Section(L.T("تقاويمي"), cals));
        v.Children.Add(Ui.Section(L.T("فوق الأسبوع"),
            Ui.Check(L.T("مواقيت الصلاة"), _showPrayers, on => { _showPrayers = on; Render(); }),
            Ui.Check(L.T("أوقات الحظر"), _showBlocks, on => { _showBlocks = on; Render(); })));
        var url = Ui.Field(_url, "https://calendar.google.com/calendar/ical/…/basic.ics", s => _url = s);
        url.FlowDirection = FlowDirection.LeftToRight;
        var name = Ui.Field(_name, L.T("الاسم (اختياري)"), s => _name = s);
        var add = Ui.Btn(_busy ? L.T("جارٍ الجلب…") : L.T("إضافة تقويم"), () => _ = Add(), prominent: true);
        add.IsEnabled = !_busy;
        v.Children.Add(Ui.Section(L.T("إضافة تقويم برابط iCal"), url, name, add,
            _message != null ? Ui.T(_message, 12, FontWeight.Normal, Ui.Secondary, wrap: true) : null,
            Ui.Caption(L.T("في Google Calendar: الإعدادات › تقويمك › «العنوان السري بتنسيق iCal». يُقرأ التقويم فقط الآن؛ التعديل في الاتجاهين سيأتي لاحقًا."), wrap: true)));
        return Ui.Scroll(v);
    }

    private Control Connect()
    {
        var v = Ui.V(12,
            Ui.ScreenTitle(L.T("اربط تقويمك")),
            Ui.Sec(L.T("في Google Calendar: الإعدادات › تقويمك › «العنوان السري بتنسيق iCal». انسخه والصقه هنا. يظهر تقويمك في «التقويم» ويصبح كل تقويم مشروعًا في النشاطات."), 13, wrap: true),
            Ui.Sec(L.T("يُقرأ التقويم فقط الآن؛ التعديل في الاتجاهين سيأتي لاحقًا."), 12, wrap: true));
        v.Margin = new Thickness(40);
        v.MaxWidth = 560;
        v.HorizontalAlignment = HorizontalAlignment.Center;
        return v;
    }

    private async Task Add()
    {
        if (_url.Trim().Length == 0) return;
        _busy = true; _message = null; Render();
        try
        {
            var f = await S.Calendar.AddAsync(_url, _name);
            _message = L.T("تمت إضافة «%@».", f.Name);
            _url = ""; _name = "";
            Main.RefreshSidebar();
        }
        catch (Exception e) { _message = L.T("تعذّر جلب التقويم: %@", e.Message); }
        _busy = false;
        Render();
    }
}
