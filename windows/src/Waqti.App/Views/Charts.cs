using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;

namespace Waqti.App.Views;

/// <summary>Donut of slices (Stats' apps / sites cards).</summary>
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

/// <summary>Simple vertical bars with labels under them and a hover card (Stats' weekday / hour tiles, Reports chart).
/// Each bar can be stacked from several coloured parts.</summary>
public sealed class Bars : Control
{
    public sealed record Bar(string Label, List<(double value, IBrush color, string name)> Parts, string? Hover = null);

    private readonly List<Bar> _bars;
    private readonly Func<double, string> _format;
    private readonly int _labelEvery;
    private int? _hover;

    public Bars(List<Bar> bars, Func<double, string> format, double height = 120, int labelEvery = 1)
    {
        _bars = bars; _format = format; _labelEvery = Math.Max(1, labelEvery);
        Height = height;
        FlowDirection = FlowDirection.LeftToRight;
    }

    private static FormattedText Text(string s, double size, IBrush brush, bool bold = false) =>
        new(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface(FontFamily.Default, FontStyle.Normal, bold ? FontWeight.SemiBold : FontWeight.Normal), size, brush);

    public override void Render(DrawingContext ctx)
    {
        if (_bars.Count == 0) return;
        const double labelH = 14;
        double max = Math.Max(1e-9, _bars.Max(b => b.Parts.Sum(p => p.value)));
        double slot = Bounds.Width / _bars.Count, w = Math.Max(2, slot * 0.62);
        double chartH = Bounds.Height - labelH - 2;
        for (int i = 0; i < _bars.Count; i++)
        {
            var b = _bars[i];
            double x = i * slot + (slot - w) / 2, y = chartH;
            foreach (var (value, color, _) in b.Parts)
            {
                double h = value / max * (chartH - 4);
                if (h <= 0) continue;
                y -= h;
                ctx.FillRectangle(color, new Rect(x, y, w, h), 2);
            }
            if (_hover == i) ctx.FillRectangle(Ui.Alpha("#FFFFFF", 0.08), new Rect(i * slot, 0, slot, chartH));
            if (i % _labelEvery == 0)
            {
                var t = Text(b.Label, 9, Ui.Secondary);
                ctx.DrawText(t, new Point(i * slot + (slot - t.Width) / 2, chartH + 2));
            }
        }
        if (_hover is int hi && hi < _bars.Count)
        {
            var b = _bars[hi];
            var lines = new List<FormattedText> { Text(b.Hover ?? b.Label, 11, Ui.Primary, true) };
            foreach (var (value, _, name) in b.Parts.Where(p => p.value > 0).OrderByDescending(p => p.value).Take(6))
                lines.Add(Text($"{name} {_format(value)}", 11, Ui.Secondary));
            double bw = lines.Max(l => l.Width) + 14, bh = lines.Sum(l => l.Height) + 8;
            double bx = Math.Clamp(hi * slot + slot / 2 - bw / 2, 0, Math.Max(0, Bounds.Width - bw));
            ctx.DrawRectangle(Ui.Hex("#3A3A3C"), new Pen(Ui.Line, 1), new Rect(bx, 0, bw, bh), 6, 6);
            double y = 4;
            foreach (var l in lines) { ctx.DrawText(l, new Point(bx + 7, y)); y += l.Height; }
        }
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        if (_bars.Count == 0) return;
        int i = (int)(e.GetPosition(this).X / (Bounds.Width / _bars.Count));
        int? h = i >= 0 && i < _bars.Count ? i : null;
        if (h != _hover) { _hover = h; InvalidateVisual(); }
    }

    protected override void OnPointerExited(PointerEventArgs e)
    {
        base.OnPointerExited(e);
        _hover = null;
        InvalidateVisual();
    }
}
