using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Calendar;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Timing-style Activities screen: date navigator, timeline band on top, "All Activities: Xh" header with a
/// 3-way mode switch, and the activity outline below.</summary>
public sealed class ActivitiesView : Screen
{
    private enum Mode { Unified, Category, Chronological }

    /// <summary>The day shown, by its calendar date. Its real bounds follow WorkDay (from Fajr to the next Fajr).</summary>
    private DateTime _dayLabel = WorkDay.Today;
    private DateTime _day => WorkDay.Boundary(_dayLabel);
    private Mode _mode = Mode.Unified;
    private List<ActivityEvent> _events = new();
    private (DateTime from, DateTime to)? _selection;
    private TimelineBand.Picked? _picked;
    private readonly HashSet<string> _expanded = new();
    private double _max = 1;

    private DateTime DayEnd => WorkDay.Interval(_dayLabel).end;
    private bool IsToday => _dayLabel == WorkDay.Today;

    private List<ActivityEvent> Visible
    {
        get
        {
            if (_selection is not { } sel) return _events;
            return _events.Select(e => e with { Start = e.Start > sel.from ? e.Start : sel.from, End = e.End < sel.to ? e.End : sel.to })
                .Where(e => e.End > e.Start).ToList();
        }
    }

    private void Reload()
    {
        var all = S.Events(_day, IsToday ? DateTime.Now : DayEnd);
        _events = S.ProjectFilter is string f ? CalendarStore.Pieces(all, S.Calendar.Spans(_day, DayEnd), f) : all;
    }

    public ActivitiesView()
    {
        AttachedToVisualTree += (_, _) => ActivityLabels.Shared.Changed += OnLabels;
        DetachedFromVisualTree += (_, _) => ActivityLabels.Shared.Changed -= OnLabels;
    }

    private void OnLabels() => Avalonia.Threading.Dispatcher.UIThread.Post(Render);

    public override void OnPulse(int tick)
    {
        if (IsToday && tick % 15 == 0 && _selection == null) Render();
    }

    protected override Control Build()
    {
        Reload();
        var root = new DockPanel();
        var top = Ui.V(0, Toolbar());
        if (!OperatingSystem.IsWindows())
            top.Children.Add(Banner(L.T("معاينة على غير ويندوز: التتبع يعمل على ويندوز فقط.")));
        var calBlocks = CalendarBlocks();
        var band = new TimelineBand(_day, DayEnd, _events, calBlocks, PrayerMarks(), _selection) { Margin = new Thickness(12, 8), IsDistraction = DistractionCheck() };
        band.Changed += (sel, picked) => { _selection = sel; _picked = picked; if (picked is TimelineBand.PickedEvent && S.ProjectFilter != null) S.ProjectFilter = null; Render(); };
        top.Children.Add(band);
        top.Children.Add(TimelineBand.Legend());
        if (_picked != null) top.Children.Add(PickedCard(_picked));
        top.Children.Add(Ui.Separator());
        top.Children.Add(Header());
        if (LabelViews.ManualList(_day, DayEnd, _events, Render) is Control manual) top.Children.Add(manual);
        top.Children.Add(Ui.Separator());
        DockPanel.SetDock(top, Dock.Top);
        root.Children.Add(top);
        root.Children.Add(ContentArea());
        return root;
    }

    /// <summary>During a focus session that defines its work, anything else counts as a distraction.</summary>
    private Func<ActivityEvent, bool> DistractionCheck()
    {
        var plans = S.Focus.Sessions.Where(s => s.End > _day && s.Start < DayEnd && !(s.WorkApps.Count == 0 && s.WorkSites.Count == 0 && s.Keywords.Count == 0)).ToList();
        var entries = ActivityLabels.Shared.EntriesBetween(_day, DayEnd);
        return ev =>
        {
            // A label set by hand comes first.
            if (ActivityLabels.Lookup(ev, entries) is ActivityLabel l) return l.Label == LabelKind.Distraction;
            if (plans.Count == 0) return false;
            var mid = ev.Start.AddSeconds((ev.End - ev.Start).TotalSeconds / 2);
            var inside = plans.Where(p => mid >= p.Start && mid < p.End).ToList();
            return inside.Count > 0 && inside.All(p => FocusRules.IsDistraction(ev, p));
        };
    }

    private static Control Banner(string text) => new Border
    {
        Background = Ui.Tint(Ui.Orange, Ui.IsDark ? 0.10 : 0.07), BorderBrush = Ui.Tint(Ui.Orange, 0.22), BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 8), Margin = new Thickness(16, 8, 16, 0),
        Child = Ui.H(8, Ui.Glyph("info", 14, Ui.Orange), Ui.T(text, 12, wrap: true)),
    };

    // MARK: Toolbar: [‹] [Today] [›] centred, tracking switch on the side

    private Control Toolbar()
    {
        var nav = Ui.H(4,
            Ui.IconBtn("‹", () => Shift(-1), L.T("اليوم السابق"), 18),
            Ui.Btn(DayTitle(), () => { _dayLabel = WorkDay.Today; Reset(); }),
            IsToday ? null : Ui.IconBtn("›", () => Shift(1), L.T("اليوم التالي"), 18));
        nav.HorizontalAlignment = HorizontalAlignment.Center;
        bool on = S.Tracker.IsTracking;
        var track = Ui.ToolBtn(on ? "record" : "pause", on ? L.T("التتبع يعمل") : L.T("التتبع متوقف"), () => { S.Tracker.IsTracking = !S.Tracker.IsTracking; Render(); },
            on ? Ui.Green : Ui.Secondary, L.T("إيقاف أو تشغيل التتبع"));
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,*"), Margin = new Thickness(12, 10, 12, 0) };
        Grid.SetColumn(nav, 1);
        track.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(track, 2);
        g.Children.Add(nav);
        g.Children.Add(track);
        return g;
    }

    private void Shift(int d) { var n = _dayLabel.AddDays(d); if (n <= WorkDay.Today) { _dayLabel = n; Reset(); } }
    private void Reset() { _selection = null; _picked = null; Render(); }

    private string DayTitle()
    {
        if (_dayLabel == WorkDay.Today) return L.T("اليوم");
        if (_dayLabel == WorkDay.Today.AddDays(-1)) return L.T("أمس");
        return Format.WeekdayDayMonth(_dayLabel);
    }

    private string ProjectTitle()
    {
        if (S.ProjectFilter is not string f) return L.T("كل النشاطات");
        if (f == CalendarStore.Unassigned) return L.T("غير مصنّف");
        return S.Calendar.Feed(f)?.Name ?? L.T("مشروع");
    }

    // MARK: Header

    private Control Header()
    {
        var lead = Ui.V(2, Ui.Heading($"{ProjectTitle()}: {Format.Duration(ActivitySummary.Total(_events))}", 22));
        if (_selection is { } sel)
            lead.Children.Add(Ui.H(6,
                Ui.Sec(L.T("المحدد %@–%@: %@", Format.Clock(sel.from), Format.Clock(sel.to), Format.Duration(ActivitySummary.Total(Visible)))),
                Ui.Link(L.T("إلغاء التحديد"), () => { _selection = null; _picked = null; Render(); })));
        var modes = new[] { L.T("موحّد"), L.T("حسب الفئة"), L.T("زمني") };
        var seg = Ui.Segmented(modes, (int)_mode, i => { _mode = (Mode)i; Render(); }, 260);
        var bar = Ui.Bar(new Control[] { lead }, new Control?[] { S.Tracker.IsAway ? Ui.Sec("☾ " + L.T("بعيد عن الجهاز")) : null, seg });
        bar.Margin = new Thickness(16, 10);
        return bar;
    }

    // MARK: Content

    private Control ContentArea()
    {
        if (_events.Count == 0)
            return Ui.Empty(IsToday ? L.T("لا يوجد نشاط اليوم بعد") : L.T("لا يوجد نشاط في هذا اليوم"),
                S.Tracker.IsTracking ? L.T("يسجّل وقتي التطبيق الذي أمامك كل ثانيتين. اعمل قليلًا ثم عُد.") : L.T("التتبع متوقف. شغّله من الزر في الأعلى."), "◷");
        var vis = Visible;
        switch (_mode)
        {
            case Mode.Unified:
            {
                var list = Ui.V(0);
                var rows = ActivitySummary.Unified(vis);
                _max = rows.Count > 0 ? rows.Max(r => r.Seconds) : 1;
                foreach (var r in rows) AddRow(list, r, 0);
                list.Margin = new Thickness(12, 6);
                return new Border { Background = Ui.ListBg, Child = Ui.Scroll(list) };
            }
            case Mode.Category:
            {
                var wrap = new WrapPanel { Margin = new Thickness(10) };
                foreach (var (title, glyph, rows) in new[]
                         {
                             (L.T("المواقع"), "🌐", ActivitySummary.Websites(vis)),
                             (L.T("التطبيقات"), "▢", ActivitySummary.Applications(vis)),
                             (L.T("العناوين"), "▭", ActivitySummary.Titles(vis)),
                         })
                {
                    var card = CategoryCard(title, glyph, rows);
                    card.Width = 300; card.Margin = new Thickness(6);
                    wrap.Children.Add(card);
                }
                return Ui.Scroll(wrap);
            }
            default:
            {
                var list = Ui.V(2);
                foreach (var r in ActivitySummary.Chronological(vis))
                {
                    var line = Ui.H(10,
                        new TextBlock { Text = $"{Format.Clock(r.Start)}–{Format.Clock(r.End)}", Foreground = Ui.Secondary, Width = 100, FlowDirection = FlowDirection.LeftToRight, VerticalAlignment = VerticalAlignment.Center },
                        Ui.Dot(Ui.AppColor(r.Bundle)),
                        Ui.T(r.App, 13, FontWeight.Medium),
                        Ui.Sec(r.Detail));
                    var bar = Ui.Bar(new Control[] { line }, new Control[] { Ui.Sec(Format.Duration((r.End - r.Start).TotalSeconds)) });
                    bar.Margin = new Thickness(16, 4);
                    list.Children.Add(bar);
                }
                return Ui.Scroll(list);
            }
        }
    }

    /// <summary>Outline row (app ▸ site/window), like the Mac List(children:).</summary>
    private void AddRow(StackPanel list, ActivityRow r, int depth)
    {
        bool hasKids = r.Children is { Count: > 0 };
        bool open = _expanded.Contains(r.Id);
        Control icon = r.Kind switch
        {
            RowKind.App when r.BundleId == ActivityLabels.ManualBundle => AwayIcon.Create(r.Title, 16),
            RowKind.App => Ui.AppIcon(r.BundleId ?? r.Id),
            RowKind.Site => Ui.SiteIcon(r.Title),
            RowKind.Window => new Border { Opacity = 0.75, Child = Ui.AppIcon(r.BundleId, 13) },
            _ => new Border { Width = 16 },
        };
        var chevron = hasKids ? Ui.Glyph(open ? "chevron.down" : "chevron.forward", 11) : new Border { Width = 11 };
        // Mac layout: chevron · icon · name …… bar · duration.
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions($"{depth * 22 + 4},16,8,Auto,8,{Math.Max(160, 330 - depth * 22 - 24)},16,*,12,76,26") };
        var spans = SpansFor(r);
        if (spans.Count > 0 && r.Kind != RowKind.Small)
        {
            var tag = LabelViews.TagButton(spans);
            Grid.SetColumn(tag, 10); g.Children.Add(tag);
        }
        Grid.SetColumn(chevron, 1); g.Children.Add(chevron);
        Grid.SetColumn(icon, 3); g.Children.Add(icon);
        var title = Ui.T(r.Title, 13, FontWeight.Normal, r.Kind == RowKind.Small ? Ui.Secondary : Ui.Primary);
        Grid.SetColumn(title, 5); g.Children.Add(title);
        if (r.Kind != RowKind.Small && _max > 0)
        {
            double f = Math.Clamp(r.Seconds / _max, 0.01, 1);
            var bar = new Grid { ColumnDefinitions = new ColumnDefinitions($"{1 - f:0.###}*,{f:0.###}*"), Height = 5, VerticalAlignment = VerticalAlignment.Center };
            var track = new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(3) };
            Grid.SetColumnSpan(track, 2);
            var fill = new Border { Background = depth == 0 ? Ui.Accent : Ui.Tint(Ui.Accent, 0.55), CornerRadius = new CornerRadius(3) };
            Grid.SetColumn(fill, 1);
            bar.Children.Add(track); bar.Children.Add(fill);
            bar.FlowDirection = L.IsRightToLeft ? FlowDirection.LeftToRight : FlowDirection.RightToLeft;
            Grid.SetColumn(bar, 7); g.Children.Add(bar);
        }
        var dur = new TextBlock { Text = Format.Duration(r.Seconds), Foreground = Ui.Secondary, FontSize = 13, TextAlignment = TextAlignment.Left, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(dur, 9); g.Children.Add(dur);
        var b = Ui.Plain(g, () =>
        {
            if (!hasKids) return;
            if (!_expanded.Remove(r.Id)) _expanded.Add(r.Id);
            Render();
        });
        b.HorizontalAlignment = HorizontalAlignment.Stretch;
        if (spans.Count > 0 && r.Kind != RowKind.Small) b.ContextMenu = LabelViews.Menu(spans);
        b.Padding = new Thickness(4, 6);
        b.CornerRadius = new CornerRadius(6);
        if (list.Children.Count > 0) list.Children.Add(new Border { Height = 1, Background = Ui.Line, Margin = new Thickness(depth * 22 + 40, 0, 0, 0) });
        list.Children.Add(b);
        if (hasKids && open) foreach (var c in r.Children!) AddRow(list, c, depth + 1);
    }

    /// <summary>The time of this row (its program, or its site / window inside the program) in the visible range.</summary>
    private List<LabelSpan> SpansFor(ActivityRow r)
    {
        if (r.BundleId == null || r.BundleId == ActivityLabels.ManualBundle) return new();
        var vis = Visible.Where(e => e.BundleId == r.BundleId);
        if (r.Kind == RowKind.Site) vis = vis.Where(e => e.Domain == r.Title);
        else if (r.Kind == RowKind.Window) vis = vis.Where(e => e.Domain == null && (e.Title.Length == 0 ? "—" : Format.CleanWindowTitle(e.Title, e.AppName)) == r.Title);
        else if (r.Kind != RowKind.App) return new();
        return LabelSpan.From(vis);
    }

    private static Border CategoryCard(string title, string glyph, List<ActivityRow> rows)
    {
        var v = Ui.V(8, Ui.H(6, Ui.Glyph(glyph, 13), Ui.Headline(title)));
        if (rows.Count == 0) v.Children.Add(Ui.Sec(L.T("لا شيء")));
        foreach (var r in rows.Take(12))
        {
            v.Children.Add(Ui.H(8,
                new TextBlock { Text = Format.Duration(r.Seconds), Foreground = Ui.Secondary, Width = 56, TextAlignment = TextAlignment.End, FontSize = 12, VerticalAlignment = VerticalAlignment.Center },
                r.Kind == RowKind.Site ? Ui.SiteIcon(r.Title, 14) : r.BundleId != null ? Ui.AppIcon(r.BundleId, 14) : null,
                Ui.T(r.Title, 12)));
        }
        return Ui.Card(v, 14);
    }

    /// <summary>Details of the clicked timeline block.</summary>
    private Control PickedCard(TimelineBand.Picked p)
    {
        Control body;
        if (p is TimelineBand.PickedActivity a)
        {
            var e = a.Event;
            bool manual = e.BundleId == ActivityLabels.ManualBundle;
            var pickedSpans = manual ? new List<LabelSpan>() : LabelSpan.From(new[] { e });
            var label = manual ? null : ActivityLabels.Shared.Entry(e);
            body = Ui.Bar(
                new Control[]
                {
                    manual ? AwayIcon.Create(e.AppName, 30) : e.Domain != null ? Ui.SiteIcon(e.Domain, 30) : Ui.AppIcon(e.BundleId, 30),
                    Ui.V(2, Ui.H(6, Ui.Headline(e.Domain ?? e.AppName), label != null ? LabelViews.Tag(label.Label) : null),
                        Ui.Sec(manual ? e.ManualNote() ?? "" : label?.Note ?? Format.CleanWindowTitle(e.Title, e.AppName))),
                },
                new Control?[] { pickedSpans.Count > 0 ? LabelViews.TagButton(pickedSpans) : null, Ui.V(2, Ui.T($"{Format.Clock(e.Start)}–{Format.Clock(e.End)}"), Ui.Sec(Format.Duration(e.Seconds))) });
        }
        else
        {
            var ev = (TimelineBand.PickedEvent)p;
            var vis = Visible;
            var chips = Ui.H(6);
            foreach (var r in ActivitySummary.Applications(vis).Take(4))
            {
                var chip = new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(20), Padding = new Thickness(6, 3), Child = Ui.H(4, Ui.AppIcon(r.BundleId, 16), Ui.Caption(Format.Duration(r.Seconds))) };
                ToolTip.SetTip(chip, r.Title);
                chips.Children.Add(chip);
            }
            foreach (var r in ActivitySummary.Websites(vis).Take(3))
            {
                var chip = new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(20), Padding = new Thickness(6, 3), Child = Ui.H(4, Ui.SiteIcon(r.Title, 16), Ui.Caption(Format.Duration(r.Seconds))) };
                ToolTip.SetTip(chip, r.Title);
                chips.Children.Add(chip);
            }
            body = Ui.Bar(
                new Control[] { Ui.Glyph("▦", 22), Ui.V(2, Ui.Headline(ev.Title), Ui.Sec(L.T("حدث في تقويم %@", ev.Detail))) },
                new Control[] { Ui.V(2, Ui.T($"{Format.Clock(ev.Start)}–{Format.Clock(ev.End)}"), Ui.Caption(L.T("على الجهاز: %@", Format.Duration(ActivitySummary.Total(vis))))), chips });
        }
        var close = Ui.IconBtn("✕", () => { _picked = null; _selection = null; Render(); });
        var d = new DockPanel();
        DockPanel.SetDock(close, Dock.Right);
        d.Children.Add(close);
        d.Children.Add(body);
        var card = Ui.Card(d, 10, 10);
        card.Margin = new Thickness(12, 0, 12, 8);
        return card;
    }

    // MARK: Lanes data

    private List<TimelineBand.Block> CalendarBlocks() =>
        S.Calendar.Events(_day, DayEnd).Where(e => !e.AllDay).Select(e =>
        {
            var f = S.Calendar.Feed(e.FeedId);
            return new TimelineBand.Block(e.Start, e.End, Ui.Hex(f?.Color ?? "#0A84FF"), e.Title, f?.Name ?? "");
        }).ToList();

    private List<(string, DateTime)> PrayerMarks() =>
        S.Prayers.Occurrences().Where(o => o.Date >= _day && o.Date < DayEnd).Select(o => (o.Prayer.LocalizedName(), o.Date)).ToList();
}
