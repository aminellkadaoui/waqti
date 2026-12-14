using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Horizontal day timeline (Timing's top band): an hour ruler, a lane of app usage coloured per app, a lane
/// of calendar events, and prayer lines across all lanes. Drag to select a range; click a block for its details;
/// hover shows what was open. Time runs left → right like a clock ruler, also in the Arabic interface.</summary>
public sealed class TimelineBand : Control
{
    public sealed record Block(DateTime Start, DateTime End, IBrush Color, string Label, string Detail);

    public abstract record Picked;
    public sealed record PickedActivity(ActivityEvent Event) : Picked;
    public sealed record PickedEvent(string Title, string Detail, DateTime Start, DateTime End) : Picked;

    /// <summary>The day's real bounds (WorkDay: from Fajr to the next Fajr).</summary>
    private readonly DateTime _day, _dayEnd;
    private readonly List<ActivityEvent> _events;
    private readonly List<Block> _calendar;
    private readonly List<(string name, DateTime at)> _prayers;
    private readonly Dictionary<Block, int> _rows = new();
    private readonly int _rowCount;
    public (DateTime from, DateTime to)? Selection { get; private set; }
    public event Action<(DateTime from, DateTime to)?, Picked?>? Changed;
    /// <summary>Activity that was a distraction during a focus session is drawn red (Mac: isDistraction).</summary>
    public Func<ActivityEvent, bool> IsDistraction { get; init; } = _ => false;

    private const double LabelWidth = 64, LaneH = 26, Top = 22;
    private DateTime? _dragStart;
    private Point? _pressAt;
    private double? _hoverX;

    public TimelineBand(DateTime day, DateTime dayEnd, List<ActivityEvent> events, List<Block> calendar, List<(string, DateTime)> prayers, (DateTime, DateTime)? selection)
    {
        _day = day; _dayEnd = dayEnd; _events = events; _calendar = calendar; _prayers = prayers; Selection = selection;
        // Overlapping calendar events get their own rows, so each one can be seen and clicked.
        var ends = new List<DateTime>();
        foreach (var b in calendar.OrderBy(b => b.Start))
        {
            int i = ends.FindIndex(e => e <= b.Start);
            if (i >= 0) { ends[i] = b.End; _rows[b] = i; } else { ends.Add(b.End); _rows[b] = ends.Count - 1; }
        }
        _rowCount = Math.Max(1, ends.Count);
        Height = 22 + 26 + 8 + _rowCount * 29 + 40;
        FlowDirection = FlowDirection.LeftToRight;
        ClipToBounds = true;
        Cursor = new Cursor(StandardCursorType.Cross);
    }

    private double BottomY => Top + LaneH + 8 + _rowCount * 29 - 3;

    private (DateTime start, DateTime end)? _range;

    /// <summary>Visible hours: zoomed to the day's activity, at least 06–22.</summary>
    private (DateTime start, DateTime end) Range => _range ??= ComputeRange();

    private (DateTime start, DateTime end) ComputeRange()
    {
        {
            var all = _events.SelectMany(e => new[] { e.Start, e.End }).Concat(_calendar.SelectMany(b => new[] { b.Start, b.End }))
                .Concat(_prayers.Select(p => p.at)).ToList();
            // From the hour the day begins (after Fajr, or midnight) to at least 22:00, and as late as the day's
            // activity goes (past midnight when you stay up), never past the day's end.
            static DateTime Floor(DateTime d) => new(d.Year, d.Month, d.Day, d.Hour, 0, 0, d.Kind);
            static DateTime Ceil(DateTime d) { var f = Floor(d); return f == d ? d : f.AddHours(1); }
            var inDay = all.Where(d => d >= _day && d <= _dayEnd).ToList();
            var start = Floor(_day);
            var minEnd = _day.Date.AddHours(22) < _dayEnd ? _day.Date.AddHours(22) : _dayEnd;
            var latest = inDay.Count > 0 && inDay.Max() > minEnd ? inDay.Max() : minEnd;
            var end = Ceil(latest) < Ceil(_dayEnd) ? Ceil(latest) : Ceil(_dayEnd);
            return (start, end > start.AddHours(1) ? end : start.AddHours(1));
        }
    }

    private double X(DateTime d)
    {
        var r = Range;
        double width = Bounds.Width - LabelWidth;
        return LabelWidth + (d - r.start).TotalSeconds / (r.end - r.start).TotalSeconds * width;
    }

    private DateTime DateAt(double x)
    {
        var r = Range;
        double width = Math.Max(1, Bounds.Width - LabelWidth);
        double f = Math.Clamp((x - LabelWidth) / width, 0, 1);
        return r.start.AddSeconds(f * (r.end - r.start).TotalSeconds);
    }

    private static FormattedText Text(string s, double size, IBrush brush, bool bold = false) =>
        new(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface(FontFamily.Default, FontStyle.Normal, bold ? FontWeight.SemiBold : FontWeight.Normal), size, brush);

    public override void Render(DrawingContext ctx)
    {
        var r = Range;
        double h = Bounds.Height;
        var linePen = new Pen(Ui.Hover, 1);
        // Hour ruler
        int step = (r.end - r.start).TotalHours > 14 ? 2 : 1;
        for (var d = r.start; d <= r.end; d = d.AddHours(step))
        {
            double hx = X(d);
            ctx.DrawLine(linePen, new Point(hx, 16), new Point(hx, h));
            var t = Text(d.ToString("HH:mm", CultureInfo.InvariantCulture), 10, Ui.Secondary);
            ctx.DrawText(t, new Point(hx - t.Width / 2, 1));
        }
        // Lane labels
        var lanes = new[] { L.T("الجهاز"), L.T("التقويم") };
        for (int i = 0; i < lanes.Length; i++)
        {
            var t = Text(lanes[i], 10, Ui.Secondary, true);
            ctx.DrawText(t, new Point(4, Top + i * (LaneH + 8) + LaneH / 2 - t.Height / 2));
        }
        // App usage lane
        foreach (var e in _events)
        {
            double x0 = X(e.Start), w = Math.Max(1, X(e.End) - x0);
            IBrush fill = e.BundleId == ActivityLabels.ManualBundle ? AwayIcon.Color(AwayKinds.Of(e.AppName))
                : IsDistraction(e) ? Ui.Red : Ui.AppColor(e.BundleId);
            ctx.FillRectangle(fill, new Rect(x0, Top, w, LaneH));
        }
        // Calendar lane
        foreach (var b in _calendar)
        {
            double x0 = X(b.Start), w = Math.Max(2, X(b.End) - x0);
            int row = _rows.TryGetValue(b, out var rr) ? rr : 0;
            var rect = new Rect(x0, Top + LaneH + 8 + row * (LaneH + 3), w, LaneH);
            ctx.FillRectangle(Ui.Tint(b.Color, 0.85), rect, 4);
            using (ctx.PushClip(rect))
            {
                var t = Text(b.Label, 10, Brushes.White, true);
                ctx.DrawText(t, new Point(x0 + 4, rect.Y + LaneH / 2 - t.Height / 2));
            }
        }
        // Prayer lines
        var prayerPen = new Pen(Ui.Accent, 1.5, new DashStyle(new double[] { 2, 2 }, 0));
        foreach (var (name, at) in _prayers)
        {
            double px = X(at);
            ctx.DrawLine(prayerPen, new Point(px, Top - 4), new Point(px, BottomY + 14));
            var t = Text(name, 10, Ui.Accent, true);
            ctx.DrawText(t, new Point(px - t.Width / 2, BottomY + 17));
        }
        // Now: a red line like Calendar, showing where the day has reached.
        if (DateTime.Now >= _day && DateTime.Now < _dayEnd)
        {
            double nx = X(DateTime.Now);
            ctx.DrawLine(new Pen(Ui.Red, 1.5), new Point(nx, 14), new Point(nx, h));
            ctx.DrawEllipse(Ui.Red, null, new Point(nx, 14), 4, 4);
        }
        // Selection
        if (Selection is { } sel)
        {
            double sx = X(sel.from), sw = Math.Max(2, X(sel.to) - sx);
            ctx.DrawRectangle(Ui.Tint(Ui.Accent, 0.18), new Pen(Ui.Accent, 1), new Rect(sx, 16, sw, h - 16));
        }
        // Hover
        if (_hoverX is double hxv && hxv >= LabelWidth)
        {
            ctx.DrawLine(new Pen(Ui.Secondary, 1), new Point(hxv, 16), new Point(hxv, h));
            var d = DateAt(hxv);
            var e = _events.FirstOrDefault(x => x.Start <= d && x.End >= d);
            var lines = new List<FormattedText> { Text(d.ToString("HH:mm", CultureInfo.InvariantCulture), 12, Ui.Primary, true) };
            if (e != null)
            {
                lines.Add(Text(e.AppName, 11, Ui.Primary, true));
                var detail = e.BundleId == ActivityLabels.ManualBundle ? e.ManualNote() ?? "" : e.Domain ?? e.Title;
                if (detail.Length > 40) detail = detail[..40] + "…";
                if (detail.Length > 0) lines.Add(Text(detail, 11, Ui.Secondary));
                if (ActivityLabels.Shared.Entry(e) is ActivityLabel lb)
                {
                    var tag = lb.Label == LabelKind.Distraction ? L.T("تشتت") : L.T("عمل");
                    var note = lb.Note is string n ? " · " + (n.Length > 40 ? n[..40] + "…" : n) : "";
                    lines.Add(Text(tag + note, 11, lb.Label == LabelKind.Distraction ? Ui.Red : Ui.Green, true));
                }
            }
            double bw = lines.Max(l => l.Width) + 16, bh = lines.Sum(l => l.Height) + 10;
            double bx = Math.Clamp(hxv - bw / 2, LabelWidth, Math.Max(LabelWidth, Bounds.Width - bw));
            double by = h - bh - 2;
            ctx.DrawRectangle(Ui.Surface, new Pen(Ui.Line, 1), new Rect(bx, by, bw, bh), 6, 6);
            double y = by + 5;
            foreach (var l in lines) { ctx.DrawText(l, new Point(bx + 8, y)); y += l.Height; }
        }
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        var p = e.GetPosition(this);
        _hoverX = p.X;
        if (_dragStart is DateTime a && _pressAt is Point pa && Math.Abs(p.X - pa.X) >= 3)
        {
            var b = DateAt(p.X);
            Selection = (a < b ? a : b, a < b ? b : a);
            Changed?.Invoke(Selection, null);
        }
        InvalidateVisual();
    }

    protected override void OnPointerExited(PointerEventArgs e)
    {
        base.OnPointerExited(e);
        _hoverX = null;
        InvalidateVisual();
    }

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        var p = e.GetPosition(this);
        if (e.GetCurrentPoint(this).Properties.IsRightButtonPressed)
        {
            ShowLabelMenu(p);
            e.Handled = true;
            return;
        }
        _pressAt = p;
        _dragStart = DateAt(p.X);
        e.Pointer.Capture(this);
    }

    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        base.OnPointerReleased(e);
        var p = e.GetPosition(this);
        bool click = _pressAt is Point pa && Math.Abs(p.X - pa.X) < 3;
        _dragStart = null; _pressAt = null;
        e.Pointer.Capture(null);
        if (click) Tap(p);
        InvalidateVisual();
    }

    /// <summary>Right-click: label the selected time (or the block under the pointer) as distraction or work.</summary>
    private void ShowLabelMenu(Point p)
    {
        var d = DateAt(p.X);
        List<ActivityEvent> chosen;
        if (Selection is { } sel && d >= sel.from && d <= sel.to)
            chosen = _events.Where(x => x.End > sel.from && x.Start < sel.to)
                .Select(x => x with { Start = x.Start > sel.from ? x.Start : sel.from, End = x.End < sel.to ? x.End : sel.to }).ToList();
        else
        {
            var under = _events.FirstOrDefault(x => x.Start <= d && x.End >= d && x.BundleId != ActivityLabels.ManualBundle);
            if (under == null) return;
            chosen = _events.Where(x => x.BundleId == under.BundleId && (x.Domain ?? x.Title) == (under.Domain ?? under.Title)
                                        && x.End >= under.Start.AddSeconds(-30) && x.Start <= under.End.AddSeconds(30)).ToList();
        }
        var spans = LabelSpan.From(chosen);
        if (spans.Count == 0) return;
        var names = chosen.GroupBy(x => x.Domain ?? x.BundleId).ToDictionary(g => g.Key, g => g.First().Domain ?? g.First().AppName);
        var menu = LabelViews.Menu(spans, names);
        menu.Closed += (_, _) => Changed?.Invoke(Selection, null);
        menu.Open(this);
    }

    /// <summary>What each colour means (the Mac's TimelineLegend).</summary>
    public static Control Legend()
    {
        var wrap = new WrapPanel { Margin = new Thickness(16, 0, 16, 4) };
        void Add(IBrush color, string label) =>
            wrap.Children.Add(Ui.H(5, new Border { Width = 14, Height = 8, CornerRadius = new CornerRadius(2), Background = color }, Ui.Caption(label)).Also(x => x.Margin = new Thickness(0, 0, 14, 2)));
        Add(new LinearGradientBrush
        {
            StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 0, RelativeUnit.Relative),
            GradientStops = { new GradientStop(Colors.DodgerBlue, 0), new GradientStop(Colors.LimeGreen, 0.5), new GradientStop(Colors.Cyan, 1) },
        }, L.T("تطبيقات"));
        foreach (var k in Enum.GetValues<AwayKind>()) Add(k == AwayKind.Distraction ? Ui.Red : AwayIcon.Color(k), AwayKinds.Title(k));
        return wrap;
    }

    private void Tap(Point p)
    {
        var d = DateAt(p.X);
        double calTop = Top + LaneH + 8;
        if (p.Y >= Top && p.Y < Top + LaneH && _events.FirstOrDefault(x => x.Start <= d && x.End >= d) is ActivityEvent e)
        {
            // Merge the neighbouring pieces of the same app+page into one block.
            var same = _events.Where(x => x.BundleId == e.BundleId && (x.Domain ?? x.Title) == (e.Domain ?? e.Title)).OrderBy(x => x.Start);
            DateTime s = e.Start, en = e.End;
            foreach (var x in same)
                if (x.End >= s.AddSeconds(-30) && x.Start <= en.AddSeconds(30)) { if (x.Start < s) s = x.Start; if (x.End > en) en = x.End; }
            var m = e with { Start = s, End = en };
            Selection = (s, en);
            Changed?.Invoke(Selection, new PickedActivity(m));
        }
        else if (p.Y >= calTop && p.Y < calTop + _rowCount * (LaneH + 3)
                 && _calendar.FirstOrDefault(x => x.Start <= d && x.End >= d && (_rows.TryGetValue(x, out var r) ? r : 0) == (int)((p.Y - calTop) / (LaneH + 3))) is Block b)
        {
            Selection = (b.Start, b.End);
            Changed?.Invoke(Selection, new PickedEvent(b.Label, b.Detail, b.Start, b.End));
        }
        else
        {
            Selection = null;
            Changed?.Invoke(null, null);
        }
    }
}
