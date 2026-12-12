using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Blocking;

namespace Waqti.App.Views;

/// <summary>A week of 15-minute cells, Sunday first (the rightmost column in Arabic, like the Mac grid). Used to paint
/// a block's weekly schedule (drag to colour, drag on colour to erase) and, read-only, as the calendar's week.</summary>
public sealed class WeekGrid : Control
{
    public HashSet<WeekCell> Cells { get; }
    public List<(HashSet<WeekCell> cells, IBrush color)> Ghosts { get; init; } = new();
    public List<(string name, int minute)> PrayerLines { get; init; } = new();
    public bool Editable { get; init; }
    public double HourH { get; init; } = 15;
    public event Action? CellsChanged;

    /// <summary>Calendar boxes: day column 0–6 (Sunday = 0), minutes from midnight.</summary>
    public sealed record Box(int Day, int StartMin, int EndMin, IBrush Color, string Title, string Detail, object? Tag = null);
    public List<Box> Boxes { get; init; } = new();
    public List<(int day, int minute, string name)> DayPrayers { get; init; } = new();
    public string[]? DayTitles { get; init; }
    public int? TodayColumn { get; init; }
    public event Action<Box>? BoxClicked;

    public static string[] DayNames => Enumerable.Range(0, 7).Select(i => L.Culture.DateTimeFormat.GetDayName((DayOfWeek)i)).ToArray();

    private const double TimeW = 44, HeadH = 22;
    private bool? _paintOn;
    private readonly Dictionary<Box, (int col, int cols)> _layout = new();

    public WeekGrid(HashSet<WeekCell>? cells = null)
    {
        Cells = cells ?? new();
        ClipToBounds = true;
    }

    protected override Size MeasureOverride(Size availableSize) =>
        new(double.IsInfinity(availableSize.Width) ? 700 : availableSize.Width, HeadH + 24 * HourH + 4);

    private double ColW => (Bounds.Width - TimeW) / 7;
    private bool Rtl => FlowDirection == FlowDirection.RightToLeft;

    /// <summary>Column x for a day (Sunday-first; in RTL Avalonia mirrors the drawing, so Sunday lands on the right).</summary>
    private double DayX(int day) => TimeW + day * ColW;
    private double MinY(int minute) => HeadH + minute / 60.0 * HourH;

    private static FormattedText Text(string s, double size, IBrush brush, bool bold = false) =>
        new(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface(FontFamily.Default, FontStyle.Normal, bold ? FontWeight.SemiBold : FontWeight.Normal), size, brush);

    /// <summary>Text drawn inside the mirrored (RTL) layout must be un-mirrored to stay readable.</summary>
    private void DrawText(DrawingContext ctx, FormattedText t, double x, double y)
    {
        if (!Rtl) { ctx.DrawText(t, new Point(x, y)); return; }
        using (ctx.PushTransform(new Matrix(-1, 0, 0, 1, 2 * x + t.Width, 0)))
            ctx.DrawText(t, new Point(x, y));
    }

    public override void Render(DrawingContext ctx)
    {
        var line = new Pen(Ui.Alpha("#FFFFFF", 0.07), 1);
        var names = DayTitles ?? DayNames;
        for (int d = 0; d < 7; d++)
        {
            var t = Text(names[d], 11, TodayColumn == d ? Ui.Accent : Ui.Secondary, TodayColumn == d);
            DrawText(ctx, t, DayX(d) + (ColW - t.Width) / 2, 3);
            ctx.DrawLine(line, new Point(DayX(d), HeadH), new Point(DayX(d), HeadH + 24 * HourH));
        }
        int labelStep = HourH < 20 ? 2 : 1;
        for (int h = 0; h <= 24; h++)
        {
            double y = MinY(h * 60);
            ctx.DrawLine(line, new Point(TimeW, y), new Point(Bounds.Width, y));
            if (h < 24 && h % labelStep == 0)
            {
                var t = Text($"{h:00}:00", 9, Ui.Tertiary);
                DrawText(ctx, t, 4, y + 1);
            }
        }
        // Other blocks (faded) and this block's cells
        foreach (var (cells, color) in Ghosts)
            foreach (var c in cells) ctx.FillRectangle(Ui.Tint(color, 0.18), CellRect(c));
        foreach (var c in Cells) ctx.FillRectangle(Ui.Tint(Ui.Accent, 0.75), CellRect(c));
        // Calendar boxes (overlaps side by side)
        LayoutBoxes();
        foreach (var b in Boxes)
        {
            var r = BoxRect(b);
            ctx.FillRectangle(Ui.Tint(b.Color, 0.85), r, 4);
            using (ctx.PushClip(r))
            {
                var t = Text(b.Title, 10, Brushes.White, true);
                DrawText(ctx, t, Rtl ? r.Right - t.Width - 3 : r.X + 3, r.Y + 2);
                if (r.Height > 28)
                {
                    var t2 = Text(b.Detail, 9, Ui.Alpha("#FFFFFF", 0.8));
                    DrawText(ctx, t2, Rtl ? r.Right - t2.Width - 3 : r.X + 3, r.Y + 15);
                }
            }
        }
        // Prayer lines: every day (schedule editor) or per day (calendar)
        var prayerPen = new Pen(Ui.Orange, 1.2, new DashStyle(new double[] { 3, 2 }, 0));
        foreach (var (name, minute) in PrayerLines)
        {
            double y = MinY(minute);
            ctx.DrawLine(prayerPen, new Point(TimeW, y), new Point(Bounds.Width, y));
        }
        foreach (var (day, minute, name) in DayPrayers)
        {
            double y = MinY(minute);
            ctx.DrawLine(prayerPen, new Point(DayX(day), y), new Point(DayX(day) + ColW, y));
            var t = Text(name, 9, Ui.Orange, true);
            DrawText(ctx, t, DayX(day) + 2, y - t.Height);
        }
        // Now
        if (TodayColumn is int tc)
        {
            var n = DateTime.Now;
            double y = MinY(n.Hour * 60 + n.Minute);
            ctx.DrawLine(new Pen(Ui.Red, 1.5), new Point(DayX(tc), y), new Point(DayX(tc) + ColW, y));
        }
    }

    private Rect CellRect(WeekCell c) =>
        new(DayX(c.Weekday - 1) + 1, MinY(c.Minute), ColW - 2, HourH / 4);

    private void LayoutBoxes()
    {
        _layout.Clear();
        foreach (var dayGroup in Boxes.GroupBy(b => b.Day))
        {
            var cols = new List<int>();   // end minute per column
            var placed = new List<(Box b, int col)>();
            foreach (var b in dayGroup.OrderBy(b => b.StartMin))
            {
                int i = cols.FindIndex(e => e <= b.StartMin);
                if (i < 0) { cols.Add(b.EndMin); i = cols.Count - 1; } else cols[i] = b.EndMin;
                placed.Add((b, i));
            }
            foreach (var (b, col) in placed) _layout[b] = (col, Math.Max(1, cols.Count));
        }
    }

    private Rect BoxRect(Box b)
    {
        var (col, cols) = _layout.TryGetValue(b, out var l) ? l : (0, 1);
        double w = (ColW - 4) / cols;
        double y0 = MinY(b.StartMin), y1 = MinY(Math.Max(b.EndMin, b.StartMin + 15));
        return new Rect(DayX(b.Day) + 2 + col * w, y0, Math.Max(4, w - 1), Math.Max(10, y1 - y0 - 1));
    }

    private WeekCell? CellAt(Point p)
    {
        if (p.X < TimeW || p.Y < HeadH) return null;
        int day = (int)((p.X - TimeW) / ColW);
        int minute = (int)((p.Y - HeadH) / HourH * 60) / 15 * 15;
        if (day < 0 || day > 6 || minute < 0 || minute >= 1440) return null;
        return new WeekCell(day + 1, minute);
    }

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        var p = e.GetPosition(this);
        if (!Editable)
        {
            foreach (var b in Boxes) if (BoxRect(b).Contains(p)) { BoxClicked?.Invoke(b); return; }
            return;
        }
        if (CellAt(p) is WeekCell c)
        {
            _paintOn = !Cells.Contains(c);
            Apply(c);
            e.Pointer.Capture(this);
        }
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        if (_paintOn != null && CellAt(e.GetPosition(this)) is WeekCell c) Apply(c);
    }

    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        base.OnPointerReleased(e);
        if (_paintOn != null) { _paintOn = null; e.Pointer.Capture(null); CellsChanged?.Invoke(); }
    }

    private void Apply(WeekCell c)
    {
        bool changed = _paintOn == true ? Cells.Add(c) : Cells.Remove(c);
        if (changed) InvalidateVisual();
    }

    public void Refresh() => InvalidateVisual();
}
