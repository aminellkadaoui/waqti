using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;

namespace Waqti.App.Views;

/// <summary>Donut of slices.</summary>
public sealed class Donut : Control
{
    private readonly List<(double value, IBrush color)> _slices;
    public Donut(List<(double value, IBrush color)> slices, double size = 150)
    {
        _slices = slices; Width = size; Height = size;
    }

    public override void Render(DrawingContext ctx)
    {
        double total = _slices.Sum(s => s.value);
        var c = new Point(Bounds.Width / 2, Bounds.Height / 2);
        double thick = Bounds.Width * 0.16, r = Bounds.Width / 2 - thick / 2;
        if (total <= 0)
        {
            ctx.DrawEllipse(null, new Pen(Ui.Fill, thick), c, r, r);
            return;
        }
        double a = -Math.PI / 2;
        foreach (var (value, color) in _slices)
        {
            double sweep = value / total * Math.PI * 2;
            if (sweep <= 0) continue;
            if (sweep >= Math.PI * 2 - 1e-6) { ctx.DrawEllipse(null, new Pen(color, thick), c, r, r); break; }
            double gap = Math.Min(0.02, sweep / 4);
            var p0 = new Point(c.X + r * Math.Cos(a + gap), c.Y + r * Math.Sin(a + gap));
            var p1 = new Point(c.X + r * Math.Cos(a + sweep - gap), c.Y + r * Math.Sin(a + sweep - gap));
            var geo = new StreamGeometry();
            using (var g = geo.Open())
            {
                g.BeginFigure(p0, false);
                g.ArcTo(p1, new Size(r, r), 0, sweep - 2 * gap > Math.PI, SweepDirection.Clockwise);
                g.EndFigure(false);
            }
            ctx.DrawGeometry(null, new Pen(color, thick), geo);
            a += sweep;
        }
    }
}

/// <summary>The hover card of a chart (the Mac's HoverCard): a bold title, rows of colour dot · label · value, an
/// optional note. Always drawn inside the plot area, beside a dashed guide line at the hovered x.</summary>
public static class HoverCard
{
    public sealed record Row(IBrush Color, string Label, string Value);

    internal static FormattedText Text(string s, double size, IBrush brush, bool bold = false) =>
        new(s, CultureInfo.CurrentUICulture, L.IsRightToLeft ? FlowDirection.RightToLeft : FlowDirection.LeftToRight,
            new Typeface(Ui.Font, FontStyle.Normal, bold ? FontWeight.Bold : FontWeight.Normal), size, brush);

    /// <summary>Draws the guide line at `x` and the card inside `plot`, on the side of the line with more room.</summary>
    public static void Draw(DrawingContext ctx, Rect plot, double x, string title, IReadOnlyList<Row> rows, string? note = null)
    {
        ctx.DrawLine(new Pen(Ui.Tint(Ui.Secondary, 0.6), 1, new DashStyle(new double[] { 3, 3 }, 0)), new Point(x, plot.Top), new Point(x, plot.Bottom));
        var t = Text(title, 11, Ui.Primary, true);
        var lines = rows.Select(r => (r, label: Text(r.Label, 11, Ui.Primary), value: Text(r.Value, 11, Ui.Primary, true))).ToList();
        FormattedText? n = null;
        if (note != null) { n = Text(note, 10, Ui.Secondary); n.MaxTextWidth = 210; }
        double rowW = lines.Count == 0 ? 0 : lines.Max(l => 7 + 6 + l.label.Width + 12 + l.value.Width);
        double w = Math.Min(240, Math.Max(150, Math.Max(t.Width, Math.Max(rowW, n?.Width ?? 0)) + 16));
        double h = 8 + t.Height + lines.Sum(l => Math.Max(l.label.Height, 14) + 2) + (n != null ? n.Height + 4 : 0) + 6;
        h = Math.Min(h, Math.Max(20, plot.Height));
        double bx = x + 8 + w <= plot.Right ? x + 8 : x - 8 - w;
        bx = Math.Clamp(bx, plot.Left, Math.Max(plot.Left, plot.Right - w));
        double by = plot.Top + 2;
        var rect = new Rect(bx, by, w, h);
        using (ctx.PushClip(rect))
        {
            ctx.DrawRectangle(Ui.Surface, new Pen(Ui.Line, 1), rect, 8, 8);
            bool rtl = L.IsRightToLeft;
            double y = by + 5;
            ctx.DrawText(t, new Point(rtl ? bx + w - 8 - t.Width : bx + 8, y));
            y += t.Height + 2;
            foreach (var (r, label, value) in lines)
            {
                double rh = Math.Max(label.Height, 14);
                double dotX = rtl ? bx + w - 8 - 7 : bx + 8;
                ctx.DrawEllipse(r.Color, null, new Point(dotX + 3.5, y + rh / 2), 3.5, 3.5);
                if (rtl)
                {
                    ctx.DrawText(label, new Point(dotX - 6 - label.Width, y));
                    ctx.DrawText(value, new Point(bx + 8, y));
                }
                else
                {
                    ctx.DrawText(label, new Point(dotX + 13, y));
                    ctx.DrawText(value, new Point(bx + w - 8 - value.Width, y));
                }
                y += rh + 2;
            }
            if (n != null) ctx.DrawText(n, new Point(rtl ? bx + w - 8 - n.Width : bx + 8, y + 2));
        }
    }
}

/// <summary>Vertical bars with labels under them, an hours axis, and a hover card inside the plot. Each bar can be
/// stacked from several coloured parts. Optional: a highlighted bar (the others drawn lighter), a dashed reference
/// line, a value written above each bar.</summary>
public sealed class Bars : Control
{
    public sealed record Bar(string Label, List<(double value, IBrush color, string name)> Parts, string? Hover = null, string? Note = null);

    private readonly List<Bar> _bars;
    private readonly Func<double, string> _format;
    private readonly HashSet<int> _labels;
    private int? _hover;
    /// <summary>Bar drawn in full colour while the others are lighter (busiest day/hour).</summary>
    public int? Highlight { get; init; }
    /// <summary>Dashed line at a value, with its label.</summary>
    public (double value, string label)? Reference { get; init; }
    /// <summary>Text above each bar (total of the day…).</summary>
    public Func<int, string?>? TopText { get; init; }
    /// <summary>Left axis with a few values (hours).</summary>
    public bool Axis { get; init; } = true;
    /// <summary>Custom hover rows (default: the bar's parts).</summary>
    public Func<int, IReadOnlyList<HoverCard.Row>>? HoverRows { get; init; }

    public Bars(List<Bar> bars, Func<double, string> format, double height = 120, int labelEvery = 1)
        : this(bars, format, height, Enumerable.Range(0, bars.Count).Where(i => i % Math.Max(1, labelEvery) == 0).ToHashSet()) { }

    public Bars(List<Bar> bars, Func<double, string> format, double height, HashSet<int> labels)
    {
        _bars = bars; _format = format; _labels = labels;
        Height = height;
        FlowDirection = FlowDirection.LeftToRight;
        ClipToBounds = true;
    }

    private static FormattedText Text(string s, double size, IBrush brush, bool bold = false) =>
        new(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface(Ui.Font, FontStyle.Normal, bold ? FontWeight.SemiBold : FontWeight.Normal), size, brush);

    private double AxisW => Axis ? 34 : 0;
    private Rect Plot => new(AxisW, TopText != null ? 14 : 4, Math.Max(1, Bounds.Width - AxisW), Math.Max(1, Bounds.Height - 16 - (TopText != null ? 14 : 4)));

    private double Max()
    {
        double m = _bars.Count == 0 ? 0 : _bars.Max(b => b.Parts.Sum(p => p.value));
        if (Reference is { } r) m = Math.Max(m, r.value * 1.15);
        return Math.Max(1e-9, m * 1.05);
    }

    public override void Render(DrawingContext ctx)
    {
        if (_bars.Count == 0) return;
        var plot = Plot;
        double max = Max();
        if (Axis)
        {
            var gridPen = new Pen(Ui.Tint(Ui.Secondary, 0.18), 1);
            for (int k = 0; k <= 3; k++)
            {
                double v = max / 3 * k, y = plot.Bottom - v / max * plot.Height;
                ctx.DrawLine(gridPen, new Point(plot.Left, y), new Point(plot.Right, y));
                if (k == 0) continue;
                var t = Text(_format(v), 9, Ui.Secondary);
                ctx.DrawText(t, new Point(Math.Max(0, AxisW - 4 - t.Width), y - t.Height / 2));
            }
        }
        double slot = plot.Width / _bars.Count, w = Math.Max(2, slot * (_bars.Count <= 7 ? 0.4 : 0.62));
        for (int i = 0; i < _bars.Count; i++)
        {
            var b = _bars[i];
            double x = plot.Left + i * slot + (slot - w) / 2, y = plot.Bottom;
            bool dim = Highlight != null && Highlight != i;
            foreach (var (value, color, _) in b.Parts)
            {
                double h = value / max * plot.Height;
                if (h <= 0) continue;
                y -= h;
                ctx.FillRectangle(dim ? Ui.Tint(color, 0.45) : color, new Rect(x, y, w, h), 2);
            }
            if (TopText?.Invoke(i) is string top && b.Parts.Sum(p => p.value) > 0)
            {
                var t = Text(top, 9, Ui.Secondary);
                ctx.DrawText(t, new Point(x + w / 2 - t.Width / 2, Math.Max(0, y - t.Height - 1)));
            }
            if (_labels.Contains(i))
            {
                var t = Text(b.Label, 9, Ui.Secondary);
                ctx.DrawText(t, new Point(plot.Left + i * slot + (slot - t.Width) / 2, plot.Bottom + 2));
            }
        }
        if (Reference is { } rf)
        {
            double ry = plot.Bottom - rf.value / max * plot.Height;
            ctx.DrawLine(new Pen(Ui.Tint(Ui.Secondary, 0.7), 1, new DashStyle(new double[] { 4, 3 }, 0)), new Point(plot.Left, ry), new Point(plot.Right, ry));
            var t = Text(rf.label, 9, Ui.Secondary);
            ctx.DrawText(t, new Point(plot.Left + 2, ry - t.Height - 1));
        }
        if (_hover is int hi && hi < _bars.Count)
        {
            var b = _bars[hi];
            var rows = HoverRows?.Invoke(hi) ?? b.Parts.Where(p => p.value > 0).OrderByDescending(p => p.value).Take(7)
                .Select(p => new HoverCard.Row(p.color, p.name, _format(p.value))).ToList();
            HoverCard.Draw(ctx, plot, plot.Left + hi * slot + slot / 2, b.Hover ?? b.Label, rows, b.Note);
        }
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        if (_bars.Count == 0) return;
        var plot = Plot;
        int i = (int)Math.Floor((e.GetPosition(this).X - plot.Left) / (plot.Width / _bars.Count));
        int? h = i >= 0 && i < _bars.Count ? i : null;
        if (h != _hover) { _hover = h; InvalidateVisual(); }
    }

    protected override void OnPointerExited(PointerEventArgs e)
    {
        base.OnPointerExited(e);
        _hover = null;
        InvalidateVisual();
    }

    /// <summary>Hidden `--fake-hover` for snapshots: show the card on a bar.</summary>
    public void ShowHover(int i) { _hover = i >= 0 && i < _bars.Count ? i : null; InvalidateVisual(); }
}

/// <summary>Lines over the same x categories (trends, focus %), with points, a light grid, a left axis and a hover card
/// listing every line at that x.</summary>
public sealed class LineChart : Control
{
    public sealed record Series(string Name, IBrush Color, IReadOnlyList<double?> Values);

    private readonly IReadOnlyList<string> _x;
    private readonly IReadOnlyList<string> _hoverTitles;
    private readonly List<Series> _series;
    private readonly Func<double, string> _axis;
    private readonly Func<Series, int, string> _value;
    private readonly HashSet<int> _labels;
    private int? _hover;
    public double? FixedMax { get; init; }
    public double[]? Ticks { get; init; }
    public string? Note { get; init; }

    public LineChart(IReadOnlyList<string> x, IReadOnlyList<string> hoverTitles, List<Series> series, Func<double, string> axis, Func<Series, int, string> value,
        double height, HashSet<int> labels)
    {
        _x = x; _hoverTitles = hoverTitles; _series = series; _axis = axis; _value = value; _labels = labels;
        Height = height;
        FlowDirection = FlowDirection.LeftToRight;
        ClipToBounds = true;
    }

    private static FormattedText Text(string s, double size, IBrush brush) =>
        new(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface(Ui.Font), size, brush);

    private Rect Plot => new(38, 6, Math.Max(1, Bounds.Width - 38 - 6), Math.Max(1, Bounds.Height - 6 - 16));

    private double X(int i, Rect p) => _x.Count <= 1 ? p.Left + p.Width / 2 : p.Left + p.Width * (i + 0.5) / _x.Count;

    public override void Render(DrawingContext ctx)
    {
        if (_x.Count == 0) return;
        var plot = Plot;
        double max = FixedMax ?? Math.Max(1e-9, _series.SelectMany(s => s.Values).Where(v => v != null).Select(v => v!.Value).DefaultIfEmpty(0).Max() * 1.15);
        if (max <= 0) max = 1;
        var gridPen = new Pen(Ui.Tint(Ui.Secondary, 0.18), 1);
        var ticks = Ticks ?? new[] { 0, max / 3, max / 3 * 2, max };
        foreach (var v in ticks)
        {
            double y = plot.Bottom - v / max * plot.Height;
            ctx.DrawLine(gridPen, new Point(plot.Left, y), new Point(plot.Right, y));
            var t = Text(_axis(v), 9, Ui.Secondary);
            ctx.DrawText(t, new Point(Math.Max(0, plot.Left - 4 - t.Width), y - t.Height / 2));
        }
        for (int i = 0; i < _x.Count; i++)
            if (_labels.Contains(i))
            {
                var t = Text(_x[i], 9, Ui.Secondary);
                ctx.DrawText(t, new Point(X(i, plot) - t.Width / 2, plot.Bottom + 2));
            }
        foreach (var s in _series)
        {
            var pen = new Pen(s.Color, 2);
            Point? prev = null;
            for (int i = 0; i < s.Values.Count && i < _x.Count; i++)
            {
                if (s.Values[i] is not double v) { prev = null; continue; }
                var p = new Point(X(i, plot), plot.Bottom - Math.Clamp(v / max, 0, 1) * plot.Height);
                if (prev is Point q) ctx.DrawLine(pen, q, p);
                ctx.DrawEllipse(s.Color, null, p, 2.6, 2.6);
                prev = p;
            }
        }
        if (_hover is int hi && hi < _x.Count)
        {
            var rows = _series.Where(s => hi < s.Values.Count && s.Values[hi] != null).Select(s => new HoverCard.Row(s.Color, s.Name, _value(s, hi))).ToList();
            HoverCard.Draw(ctx, plot, X(hi, plot), hi < _hoverTitles.Count ? _hoverTitles[hi] : _x[hi], rows, Note);
        }
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        if (_x.Count == 0) return;
        var plot = Plot;
        int i = (int)Math.Floor((e.GetPosition(this).X - plot.Left) / (plot.Width / _x.Count));
        int? h = i >= 0 && i < _x.Count ? i : null;
        if (h != _hover) { _hover = h; InvalidateVisual(); }
    }

    protected override void OnPointerExited(PointerEventArgs e)
    {
        base.OnPointerExited(e);
        _hover = null;
        InvalidateVisual();
    }

    public void ShowHover(int i) { _hover = i >= 0 && i < _x.Count ? i : null; InvalidateVisual(); }
}

/// <summary>Shared building blocks for the Stats and Reports cards.</summary>
public static class ChartParts
{
    /// <summary>«● تركيز 3س 20د» legend chip.</summary>
    public static Control Legend(IBrush color, string label, string? value = null) =>
        Ui.H(5, Ui.Dot(color), Ui.Caption(label), value != null ? Ui.T(value, 11, FontWeight.SemiBold) : null);

    /// <summary>A thin bar (0…1) growing from the leading edge.</summary>
    public static Control Meter(double fraction, IBrush color, double height = 6)
    {
        double f = Math.Clamp(fraction, 0.005, 1);
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions($"{f:0.###}*,{1 - f:0.###}*"), Height = height, VerticalAlignment = VerticalAlignment.Center };
        var track = new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(height / 2) };
        Grid.SetColumnSpan(track, 2);
        g.Children.Add(track);
        g.Children.Add(new Border { Background = color, CornerRadius = new CornerRadius(height / 2) });
        return g;
    }

    /// <summary>One ranked row: icon · name · bar · time · share (the Mac's StatsRankCard row).</summary>
    public static Control RankRow(Control? icon, string name, double fraction, IBrush color, string time, string? share)
    {
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("18,150,*,66,44"), Margin = new Thickness(4, 3) };
        if (icon != null) { g.Children.Add(icon); }
        var n = Ui.T(name, 12); n.Margin = new Thickness(6, 0, 6, 0);
        Grid.SetColumn(n, 1); g.Children.Add(n);
        var m = Meter(fraction, color); Grid.SetColumn(m, 2); g.Children.Add(m);
        var t = new TextBlock { Text = time, FontSize = 12, Foreground = Ui.Primary, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Right };
        Grid.SetColumn(t, 3); g.Children.Add(t);
        if (share != null)
        {
            var s = new TextBlock { Text = share, FontSize = 12, Foreground = Ui.Secondary, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Right };
            Grid.SetColumn(s, 4); g.Children.Add(s);
        }
        return g;
    }
}
