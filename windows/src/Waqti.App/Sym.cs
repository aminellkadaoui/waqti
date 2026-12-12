using System;
using System.Collections.Generic;
using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Layout;
using Avalonia.Media;

namespace Waqti.App;

/// <summary>Line icons standing in for the Mac app's SF Symbols: thin strokes on a 24-point grid, drawn in the text
/// colour, no fills or shadows. Shapes follow the Lucide icon set (ISC licence, https://lucide.dev).
/// Inside a right-to-left window they mirror with the layout, like SF Symbols do.</summary>
public static class Sym
{
    private static string Circle(double cx, double cy, double r) =>
        F($"M{cx - r} {cy}A{r} {r} 0 1 0 {cx + r} {cy}A{r} {r} 0 1 0 {cx - r} {cy}Z");

    private static string Rect(double x, double y, double w, double h, double rx) =>
        F($"M{x + rx} {y}H{x + w - rx}A{rx} {rx} 0 0 1 {x + w} {y + rx}V{y + h - rx}A{rx} {rx} 0 0 1 {x + w - rx} {y + h}H{x + rx}A{rx} {rx} 0 0 1 {x} {y + h - rx}V{y + rx}A{rx} {rx} 0 0 1 {x + rx} {y}Z");

    private static string F(FormattableString s) => s.ToString(CultureInfo.InvariantCulture);

    /// <summary>Icon name → path data (24×24).</summary>
    private static readonly Dictionary<string, string> Paths = new()
    {
        ["tasks"] = "M3 17L5 19L9 15 M3 7L5 9L9 5 M13 6H21 M13 12H21 M13 18H21",
        // Assistant: a chat bubble, and the send arrow.
        ["bubble"] = "M7.9 20A9 9 0 1 0 4 16.1L2 22Z M8 10H16 M8 14H13",
        ["send"] = Circle(12, 12, 10) + " M12 16V8 M8 12L12 8L16 12",
        ["timeline"] = Rect(3, 4, 18, 16, 2) + " M7 9H13 M10 12.5H17 M7 16H12",
        ["target"] = Circle(12, 12, 10) + Circle(12, 12, 6) + Circle(12, 12, 2),
        ["chart"] = "M3 3V21H21 M8 17V13 M13 17V6 M18 17V10",
        ["pie"] = "M21.2 15.9A10 10 0 1 1 8 2.8 M22 12A10 10 0 0 0 12 2V12Z",
        ["hand"] = "M18 11V6A2 2 0 0 0 14 6 M14 10V4A2 2 0 0 0 10 4V6 M10 10.5V6A2 2 0 0 0 6 6V14 M18 8A2 2 0 1 1 22 8V14A8 8 0 0 1 14 22H12C9.2 22 7.5 21.1 6 19.7L2.4 16.1A2 2 0 0 1 5.3 13.3L7 15",
        ["calendar"] = Rect(3, 4, 18, 18, 2) + " M16 2V6 M8 2V6 M3 10H21",
        ["moon"] = "M12 3A6 6 0 0 0 21 12A9 9 0 1 1 12 3Z",
        ["gear"] = "M12.2 2H11.8A2 2 0 0 0 9.8 4V4.2A2 2 0 0 1 8.8 5.9L8.4 6.2A2 2 0 0 1 6.4 6.2L6.2 6.1A2 2 0 0 0 3.5 6.8L3.3 7.2A2 2 0 0 0 4 9.9L4.2 10A2 2 0 0 1 5.2 11.7V12.3A2 2 0 0 1 4.2 14L4 14.1A2 2 0 0 0 3.3 16.8L3.5 17.2A2 2 0 0 0 6.2 17.9L6.4 17.8A2 2 0 0 1 8.4 17.8L8.8 18.1A2 2 0 0 1 9.8 19.8V20A2 2 0 0 0 11.8 22H12.2A2 2 0 0 0 14.2 20V19.8A2 2 0 0 1 15.2 18.1L15.6 17.8A2 2 0 0 1 17.6 17.8L17.8 17.9A2 2 0 0 0 20.5 17.2L20.7 16.8A2 2 0 0 0 20 14.1L19.8 14A2 2 0 0 1 18.8 12.3V11.7A2 2 0 0 1 19.8 10L20 9.9A2 2 0 0 0 20.7 7.2L20.5 6.8A2 2 0 0 0 17.8 6.1L17.6 6.2A2 2 0 0 1 15.6 6.2L15.2 5.9A2 2 0 0 1 14.2 4.2V4A2 2 0 0 0 12.2 2Z" + Circle(12, 12, 3),
        // Blocking: lock cards, template cards, extension.
        ["plusminus"] = "M5 7H11 M8 4V10 M13 17H19 M17 4L7 20",
        ["person2"] = Circle(9, 7, 4) + " M2 21V19A4 4 0 0 1 6 15H12A4 4 0 0 1 16 19V21 M16 3.1A4 4 0 0 1 16 10.9 M22 21V19A4 4 0 0 0 19 15.1",
        ["usb"] = Rect(7, 2, 10, 8, 1) + " M10 5H10.01 M14 5H14.01 M5 10H19V14A7 7 0 0 1 5 14Z M12 21V22",
        ["qrcode"] = Rect(3, 3, 7, 7, 1) + Rect(14, 3, 7, 7, 1) + Rect(3, 14, 7, 7, 1) + " M14 14H17V17 M21 14V21H18 M14 21V18",
        ["pencil"] = "M17 3A2.8 2.8 0 1 1 21 7L7.5 20.5L2 22L3.5 16.5Z M15 5L19 9",
        ["doc"] = "M15 2H6A2 2 0 0 0 4 4V20A2 2 0 0 0 6 22H18A2 2 0 0 0 20 20V7Z M14 2V8H20 M8 13H16 M8 17H16",
        ["brain"] = Circle(12, 12, 9) + " M12 3V21 M7 8H12 M12 14H17 M7 16H10",
        ["book"] = "M4 19.5V4.5A2.5 2.5 0 0 1 6.5 2H20V22H6.5A2.5 2.5 0 0 1 4 19.5ZA2.5 2.5 0 0 1 6.5 17H20",
        ["sparkles"] = "M12 3L13.9 8.1L19 10L13.9 11.9L12 17L10.1 11.9L5 10L10.1 8.1Z M19 3V7 M21 5H17 M5 17V21 M7 19H3",
        ["puzzle"] = "M19.4 15.7A2.5 2.5 0 1 0 19.4 12.3H21V7H16V5.4A2.5 2.5 0 1 0 12.6 5.4V7H7V12.3H5.4A2.5 2.5 0 1 0 5.4 15.7H7V21H12.6V19.4A2.5 2.5 0 1 1 16 19.4V21H21V15.7Z",
        ["link"] = "M10 13A5 5 0 0 0 17.5 13.5L20.5 10.5A5 5 0 0 0 13.5 3.5L11.8 5.2 M14 11A5 5 0 0 0 6.5 10.5L3.5 13.5A5 5 0 0 0 10.5 20.5L12.2 18.8",
        ["bolt"] = "M13 2L3 14H12L11 22L21 10H12Z",
        ["nosign"] = Circle(12, 12, 10) + " M4.9 4.9L19.1 19.1",
        ["chevron.back"] = "M15 18L9 12L15 6",
        ["chevron.forward"] = "M9 18L15 12L9 6",
        ["chevron.down"] = "M6 9L12 15L18 9",
        ["chevron.up"] = "M18 15L12 9L6 15",
        ["xmark"] = "M18 6L6 18 M6 6L18 18",
        ["plus"] = "M5 12H19 M12 5V19",
        ["minus"] = "M5 12H19",
        ["plus.circle"] = Circle(12, 12, 10) + " M8 12H16 M12 8V16",
        ["minus.circle"] = Circle(12, 12, 10) + " M8 12H16",
        ["trash"] = "M3 6H21 M19 6V20A2 2 0 0 1 17 22H7A2 2 0 0 1 5 20V6 M8 6V4A2 2 0 0 1 10 2H14A2 2 0 0 1 16 4V6",
        ["search"] = Circle(11, 11, 8) + " M21 21L16.7 16.7",
        ["lock"] = Rect(3, 11, 18, 11, 2) + " M7 11V7A5 5 0 0 1 17 7V11",
        ["lock.open"] = Rect(3, 11, 18, 11, 2) + " M7 11V7A5 5 0 0 1 16.9 6",
        ["check"] = "M20 6L9 17L4 12",
        ["checkmark.circle"] = Circle(12, 12, 10) + " M8.5 12L11 14.5L15.5 9.5",
        ["shield"] = "M20 13C20 18 16.5 20.5 12.3 22A1 1 0 0 1 11.7 22C7.5 20.5 4 18 4 13V6A1 1 0 0 1 5 5C7 5 9.5 3.8 11.2 2.3A1.2 1.2 0 0 1 12.8 2.3C14.5 3.8 17 5 19 5A1 1 0 0 1 20 6Z",
        ["shield.check"] = "M20 13C20 18 16.5 20.5 12.3 22A1 1 0 0 1 11.7 22C7.5 20.5 4 18 4 13V6A1 1 0 0 1 5 5C7 5 9.5 3.8 11.2 2.3A1.2 1.2 0 0 1 12.8 2.3C14.5 3.8 17 5 19 5A1 1 0 0 1 20 6Z M9 12L11 14L15 10",
        ["warning"] = "M21.7 18L13.7 4A2 2 0 0 0 10.3 4L2.3 18A2 2 0 0 0 4 21H20A2 2 0 0 0 21.7 18Z M12 9V13 M12 17H12.01",
        ["info"] = Circle(12, 12, 10) + " M12 16V12 M12 8H12.01",
        ["ellipsis"] = "M5 12H5.01 M12 12H12.01 M19 12H19.01",
        ["globe"] = Circle(12, 12, 10) + " M12 2A14.5 14.5 0 0 0 12 22A14.5 14.5 0 0 0 12 2 M2 12H22",
        ["clock"] = Circle(12, 12, 10) + " M12 6V12L16 14",
        ["cup"] = "M17 8H18A4 4 0 0 1 18 16H17 M3 8H17V17A4 4 0 0 1 13 21H7A4 4 0 0 1 3 17Z M6 2V4 M10 2V4 M14 2V4",
        ["sort"] = "M21 16L17 20L13 16 M17 20V4 M3 8L7 4L11 8 M7 4V20",
        ["filter"] = "M3 6H21 M7 12H17 M10 18H14",
        ["note"] = "M13 4V20 M17 4V20 M19 4H9.5A4.5 4.5 0 0 0 9.5 13H13",
        ["board"] = Rect(3, 3, 18, 18, 2) + " M9 3V21 M15 3V21",
        ["list"] = "M3 6H3.01 M3 12H3.01 M3 18H3.01 M8 6H21 M8 12H21 M8 18H21",
        ["table"] = Rect(3, 3, 18, 18, 2) + " M3 9H21 M3 15H21 M12 3V21",
        ["tag"] = "M12.6 2.6A2 2 0 0 0 11.2 2H4A2 2 0 0 0 2 4V11.2A2 2 0 0 0 2.6 12.6L11.3 21.3A2.4 2.4 0 0 0 14.7 21.3L21.3 14.7A2.4 2.4 0 0 0 21.3 11.3Z M7.5 7.5H7.51",
        ["app"] = Rect(2, 4, 20, 16, 2) + " M2 9H22",
        ["bell"] = "M10.3 21A2 2 0 0 0 13.7 21 M3.3 15.3A1 1 0 0 0 4 17H20A1 1 0 0 0 20.7 15.3C19.4 14 18 12.5 18 8A6 6 0 0 0 6 8C6 12.5 4.6 14 3.3 15.3",
        ["snowflake"] = "M2 12H22 M12 2V22 M20 16L16 12L20 8 M4 8L8 12L4 16 M16 4L12 8L8 4 M8 20L12 16L16 20",
        ["play"] = "M6 4L19 12L6 20Z",
        ["stop"] = Rect(5, 5, 14, 14, 2),
        ["pause"] = "M8 5V19 M16 5V19",
        ["record"] = Circle(12, 12, 9) + Circle(12, 12, 4),
        ["refresh"] = "M3 12A9 9 0 0 1 12 3A9.75 9.75 0 0 1 18.7 5.7L21 8 M21 3V8H16 M21 12A9 9 0 0 1 12 21A9.75 9.75 0 0 1 5.3 18.3L3 16 M8 16H3V21",
        ["download"] = "M21 15V19A2 2 0 0 1 19 21H5A2 2 0 0 1 3 19V15 M7 10L12 15L17 10 M12 15V3",
        ["key"] = Circle(7.5, 15.5, 5.5) + " M11.4 11.6L21 2 M15.5 7.5L18.5 10.5 M18 5L20.5 7.5",
        ["text"] = "M4 7V4H20V7 M9 20H15 M12 4V20",
        ["power"] = "M12 2V12 M18.4 6.6A9 9 0 1 1 5.6 6.6",
        ["hourglass"] = "M5 22H19 M5 2H19 M17 22V17.8A2 2 0 0 0 16.4 16.4L12 12L7.6 16.4A2 2 0 0 0 7 17.8V22 M7 2V6.2A2 2 0 0 0 7.6 7.6L12 12L16.4 7.6A2 2 0 0 0 17 6.2V2",
        ["arrow.down.circle"] = Circle(12, 12, 10) + " M12 8V16 M8 12L12 16L16 12",
        ["sidebar"] = Rect(3, 3, 18, 18, 2) + " M15 3V21",
        ["folder"] = "M20 20A2 2 0 0 0 22 18V8A2 2 0 0 0 20 6H12.1A2 2 0 0 1 10.4 5.1L9.6 3.9A2 2 0 0 0 7.9 3H4A2 2 0 0 0 2 5V18A2 2 0 0 0 4 20Z",
        ["export"] = "M12 3V15 M8 7L12 3L16 7 M20 15V19A2 2 0 0 1 18 21H6A2 2 0 0 1 4 19V15",
    };

    /// <summary>The Unicode stand-ins used before the icons existed → icon names.</summary>
    private static readonly Dictionary<string, string> Legacy = new()
    {
        ["☑"] = "tasks", ["▤"] = "timeline", ["◎"] = "target", ["▥"] = "chart", ["◔"] = "pie", ["✋"] = "hand",
        ["▦"] = "calendar", ["☾"] = "moon", ["⚙"] = "gear", ["‹"] = "chevron.back", ["›"] = "chevron.forward",
        ["▾"] = "chevron.down", ["⏷"] = "filter", ["✕"] = "xmark", ["🗑"] = "trash", ["🔍"] = "search",
        ["⊖"] = "minus.circle", ["⊕"] = "plus.circle", ["−"] = "minus", ["+"] = "plus", ["🔒"] = "lock", ["✓"] = "check",
        ["⛨"] = "shield", ["⚠"] = "warning", ["⋯"] = "ellipsis", ["⇅"] = "sort", ["¶"] = "note", ["🌐"] = "globe",
        ["◷"] = "clock", ["☕"] = "cup", ["▶"] = "play", ["■"] = "stop", ["❚❚"] = "pause", ["●"] = "record",
        ["⏻"] = "power", ["❄"] = "snowflake", ["⏳"] = "hourglass", ["🔔"] = "bell", ["ℹ"] = "info",
    };

    private static readonly HashSet<string> Directional = new() { "chevron.back", "chevron.forward", "tasks", "timeline", "list", "filter", "note", "sidebar" };

    public static bool Has(string nameOrGlyph) => Paths.ContainsKey(nameOrGlyph) || Legacy.ContainsKey(nameOrGlyph);

    /// <summary>An icon by name (or by its old Unicode stand-in). Unknown names give null.</summary>
    public static Control? Icon(string nameOrGlyph, double size, IBrush color, bool mirror = true)
    {
        var name = Legacy.TryGetValue(nameOrGlyph, out var n) ? n : nameOrGlyph;
        if (!Paths.TryGetValue(name, out var data)) return null;
        bool filled = name is "play" or "stop";
        var path = new Path
        {
            Data = Geometry.Parse(data), Stroke = color, StrokeThickness = name is "ellipsis" ? 3 : 1.8,
            StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round, Fill = filled ? color : null,
        };
        var canvas = new Canvas { Width = 24, Height = 24, Children = { path } };
        var box = new Viewbox { Width = size, Height = size, Child = canvas, VerticalAlignment = VerticalAlignment.Center };
        // Like SF Symbols, only directional shapes follow right-to-left (arrows, lists); checkmarks, clocks and the
        // rest keep their drawing.
        if (!mirror || !Directional.Contains(name)) box.FlowDirection = FlowDirection.LeftToRight;
        return box;
    }
}
