using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Waqti.App.Platform;
using Waqti.Core;

namespace Waqti.App;

/// <summary>Small building blocks so every screen looks like the Mac app in dark mode: same colours (macOS
/// system colours), the same cards, pills, segmented pickers and empty states.</summary>
public static class Ui
{
    // macOS dark appearance
    public static readonly IBrush Window = Hex("#1E1E1E");
    public static readonly IBrush SidebarBg = Hex("#262628");
    public static readonly IBrush Fill = Alpha("#FFFFFF", 0.06);      // .quaternary.opacity(0.35)
    public static readonly IBrush FillStrong = Alpha("#FFFFFF", 0.10);
    public static readonly IBrush Line = Alpha("#FFFFFF", 0.10);
    public static readonly IBrush Primary = Alpha("#FFFFFF", 0.88);
    public static readonly IBrush Secondary = Alpha("#EBEBF5", 0.60);
    public static readonly IBrush Tertiary = Alpha("#EBEBF5", 0.30);
    public static readonly IBrush Accent = Hex("#0A84FF");
    public static readonly IBrush Green = Hex("#30D158");
    public static readonly IBrush Orange = Hex("#FF9F0A");
    public static readonly IBrush Red = Hex("#FF453A");
    public static readonly IBrush Yellow = Hex("#FFD60A");
    public static readonly IBrush Gray = Hex("#98989D");

    public static IBrush Hex(string hex) => new SolidColorBrush(Color.Parse(hex));
    public static IBrush Alpha(string hex, double a)
    {
        var c = Color.Parse(hex);
        return new SolidColorBrush(Color.FromArgb((byte)Math.Round(a * 255), c.R, c.G, c.B));
    }
    public static IBrush Tint(IBrush b, double a) =>
        b is ISolidColorBrush s ? new SolidColorBrush(Color.FromArgb((byte)Math.Round(a * 255), s.Color.R, s.Color.G, s.Color.B)) : b;
    public static IBrush AppColor(string bundle)
    {
        var (r, g, b) = Waqti.Core.Tracking.Format.AppColor(bundle);
        return new SolidColorBrush(Color.FromRgb(r, g, b));
    }

    // MARK: Text

    public static TextBlock T(string text, double size = 13, FontWeight weight = FontWeight.Normal, IBrush? fg = null, bool wrap = false)
        => new()
        {
            Text = text, FontSize = size, FontWeight = weight, Foreground = fg ?? Primary,
            TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
            TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
            VerticalAlignment = VerticalAlignment.Center,
        };

    public static TextBlock Sec(string text, double size = 13, bool wrap = false) => T(text, size, FontWeight.Normal, Secondary, wrap);
    public static TextBlock Caption(string text, bool wrap = false) => T(text, 11, FontWeight.Normal, Secondary, wrap);
    public static TextBlock Headline(string text) => T(text, 13, FontWeight.SemiBold);
    /// <summary>Page title used at the top of every main screen (Typo.heading(26)).</summary>
    public static TextBlock ScreenTitle(string text) => T(text, 26, FontWeight.Bold);
    public static TextBlock Heading(string text, double size) => T(text, size, FontWeight.Bold);

    /// <summary>Glyph standing in for an SF Symbol.</summary>
    public static TextBlock Glyph(string g, double size = 14, IBrush? fg = null) =>
        new() { Text = g, FontSize = size, Foreground = fg ?? Secondary, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.LeftToRight };

    // MARK: Layout

    public static StackPanel H(double spacing, params Control?[] kids)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal, Spacing = spacing };
        foreach (var k in kids) if (k != null) p.Children.Add(k);
        return p;
    }

    public static StackPanel V(double spacing, params Control?[] kids)
    {
        var p = new StackPanel { Orientation = Orientation.Vertical, Spacing = spacing };
        foreach (var k in kids) if (k != null) p.Children.Add(k);
        return p;
    }

    /// <summary>HStack { leading…; Spacer(); trailing… } — mirrors in right-to-left.</summary>
    public static DockPanel Bar(IEnumerable<Control?> leading, IEnumerable<Control?> trailing, double spacing = 8)
    {
        var d = new DockPanel { LastChildFill = true };
        var t = H(spacing, trailing.ToArray());
        t.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(t, Dock.Right);
        d.Children.Add(t);
        var l = H(spacing, leading.ToArray());
        l.VerticalAlignment = VerticalAlignment.Center;
        d.Children.Add(l);
        return d;
    }

    public static Border Card(Control child, double pad = 12, double radius = 10, IBrush? bg = null) => new()
    {
        Child = child, Padding = new Thickness(pad), CornerRadius = new CornerRadius(radius), Background = bg ?? Fill,
    };

    public static Border Separator(bool vertical = false) => vertical
        ? new Border { Width = 1, Background = Line }
        : new Border { Height = 1, Background = Line };

    public static Control Pad(Control c, double h, double v) { c.Margin = new Thickness(h, v); return c; }

    public static ScrollViewer Scroll(Control c, bool horizontal = false) => new()
    {
        Content = c,
        HorizontalScrollBarVisibility = horizontal ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
    };

    // MARK: Controls

    public static Button Btn(string text, Action onClick, bool prominent = false, bool small = false, string? tip = null)
    {
        var b = new Button
        {
            Content = text,
            Padding = small ? new Thickness(8, 2) : new Thickness(12, 5),
            FontSize = small ? 12 : 13,
            VerticalAlignment = VerticalAlignment.Center,
            CornerRadius = new CornerRadius(6),
        };
        if (prominent) { b.Background = Accent; b.Foreground = Brushes.White; }
        if (tip != null) ToolTip.SetTip(b, tip);
        b.Click += (_, _) => onClick();
        return b;
    }

    /// <summary>Borderless button (SwiftUI .borderless / .plain).</summary>
    public static Button Plain(Control content, Action onClick, string? tip = null)
    {
        var b = new Button
        {
            Content = content, Background = Brushes.Transparent, BorderThickness = new Thickness(0),
            Padding = new Thickness(4, 2), VerticalAlignment = VerticalAlignment.Center, Cursor = new Cursor(StandardCursorType.Hand),
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        if (tip != null) ToolTip.SetTip(b, tip);
        b.Click += (_, _) => onClick();
        return b;
    }

    /// <summary>A button that opens a menu (SwiftUI Menu). The menu is filled when it opens.</summary>
    public static Button MenuButton(Control content, Action<ContextMenu> fill, string? tip = null)
    {
        var b = Plain(content, () => { }, tip);
        b.Click += (_, _) =>
        {
            var m = new ContextMenu { PlacementTarget = b };
            fill(m);
            m.Open(b);
        };
        return b;
    }

    public static MenuItem Item(string header, Action onClick, bool enabled = true)
    {
        var mi = new MenuItem { Header = header, IsEnabled = enabled };
        mi.Click += (_, _) => onClick();
        return mi;
    }

    public static Button Link(string text, Action onClick) => Plain(T(text, 13, FontWeight.Normal, Accent), onClick);

    public static Button IconBtn(string glyph, Action onClick, string? tip = null, double size = 14) =>
        Plain(Glyph(glyph, size, Primary), onClick, tip);

    /// <summary>Capsule with a tinted background, like StatusPill.</summary>
    public static Border Pill(string text, IBrush color, bool dot = false, double size = 11)
    {
        var row = H(5, dot ? new Avalonia.Controls.Shapes.Ellipse { Width = 7, Height = 7, Fill = color } : null,
            T(text, size, FontWeight.SemiBold, dot ? Primary : color));
        return new Border
        {
            Child = row, Background = Tint(color, 0.18), CornerRadius = new CornerRadius(20),
            Padding = new Thickness(8, 2), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
        };
    }

    public static Avalonia.Controls.Shapes.Ellipse Dot(IBrush color, double size = 8) => new() { Width = size, Height = size, Fill = color, VerticalAlignment = VerticalAlignment.Center };

    /// <summary>Segmented picker (.pickerStyle(.segmented)).</summary>
    public static Border Segmented(IReadOnlyList<string> titles, int selected, Action<int> onSelect, double minWidth = 0)
    {
        var grid = new UniformGrid { Rows = 1, Columns = titles.Count };
        for (int i = 0; i < titles.Count; i++)
        {
            int idx = i;
            var on = i == selected;
            var b = new Button
            {
                Content = T(titles[i], 12, on ? FontWeight.SemiBold : FontWeight.Normal),
                Background = on ? FillStrong : Brushes.Transparent, BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(5), Padding = new Thickness(10, 3), Margin = new Thickness(1),
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Center,
            };
            b.Click += (_, _) => onSelect(idx);
            grid.Children.Add(b);
        }
        return new Border
        {
            Child = grid, Background = Fill, CornerRadius = new CornerRadius(6), Padding = new Thickness(1),
            MinWidth = minWidth, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
        };
    }

    public static ComboBox Combo(IReadOnlyList<string> items, int selected, Action<int> onChange, double width = 0)
    {
        var c = new ComboBox { ItemsSource = items.ToList(), SelectedIndex = selected, VerticalAlignment = VerticalAlignment.Center, FontSize = 13 };
        if (width > 0) c.Width = width;
        c.SelectionChanged += (_, _) => { if (c.SelectedIndex >= 0) onChange(c.SelectedIndex); };
        return c;
    }

    public static CheckBox Check(string text, bool value, Action<bool> onChange)
    {
        var c = new CheckBox { Content = T(text, 13, wrap: true), IsChecked = value, VerticalAlignment = VerticalAlignment.Center };
        c.Click += (_, _) => onChange(c.IsChecked == true);
        return c;
    }

    public static ToggleSwitch Switch(bool value, Action<bool> onChange)
    {
        var t = new ToggleSwitch { IsChecked = value, OnContent = null, OffContent = null, VerticalAlignment = VerticalAlignment.Center, MinWidth = 0 };
        t.Click += (_, _) => onChange(t.IsChecked == true);
        return t;
    }

    public static TextBox Field(string text, string watermark, Action<string> onChange, double width = 0, bool multiline = false)
    {
        var tb = new TextBox
        {
            Text = text, Watermark = watermark, VerticalAlignment = VerticalAlignment.Center,
            AcceptsReturn = multiline, TextWrapping = multiline ? TextWrapping.Wrap : TextWrapping.NoWrap,
        };
        if (width > 0) tb.Width = width;
        tb.TextChanged += (_, _) => onChange(tb.Text ?? "");
        return tb;
    }

    /// <summary>Calls `onEnter` when Return is pressed in a single-line field.</summary>
    public static TBox OnEnter<TBox>(TBox tb, Action onEnter) where TBox : TextBox
    {
        tb.AddHandler(InputElement.KeyDownEvent, (object? _, KeyEventArgs e) =>
        {
            if (e.Key == Key.Enter && !tb.AcceptsReturn) { onEnter(); e.Handled = true; }
        }, RoutingStrategies.Tunnel);
        return tb;
    }

    /// <summary>Stepper: "−  label  +".</summary>
    public static StackPanel Stepper(Func<string> label, int value, int min, int max, int step, Action<int> onChange)
    {
        var v = value;
        var text = T(label(), 13);
        var row = H(8);
        row.Children.Add(text);
        row.Children.Add(IconBtn("−", () => { v = Math.Max(min, v - step); onChange(v); text.Text = label(); }));
        row.Children.Add(IconBtn("+", () => { v = Math.Min(max, v + step); onChange(v); text.Text = label(); }));
        return row;
    }

    /// <summary>ContentUnavailableView.</summary>
    public static Control Empty(string title, string description, string glyph = "◌", Control? action = null)
    {
        var v = V(8,
            Glyph(glyph, 36, Tertiary),
            T(title, 17, FontWeight.SemiBold),
            new TextBlock { Text = description, Foreground = Secondary, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, MaxWidth = 420, FontSize = 13 },
            action);
        foreach (var c in v.Children) c.HorizontalAlignment = HorizontalAlignment.Center;
        v.HorizontalAlignment = HorizontalAlignment.Center;
        v.VerticalAlignment = VerticalAlignment.Center;
        v.Margin = new Thickness(20, 40);
        return v;
    }

    /// <summary>Grouped form section (Form { Section("…") { … } }.formStyle(.grouped)).</summary>
    public static Control Section(string? title, params Control?[] rows)
    {
        var inner = V(10);
        foreach (var r in rows) if (r != null) inner.Children.Add(r);
        var card = Card(inner, 14, 10);
        return title == null ? card : V(6, Pad(Caption(title), 4, 0), card);
    }

    /// <summary>Label + control on one form row.</summary>
    public static DockPanel FormRow(string label, Control control) => Bar(new Control[] { T(label, 13) }, new[] { control });

    // MARK: Icons

    /// <summary>A program's icon (or a neutral glyph while it loads / when unknown).</summary>
    public static Control AppIcon(string? exe, double size = 16)
    {
        var holder = new Border { Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center };
        holder.Child = new TextBlock { Text = "▢", FontSize = size * 0.8, Foreground = Tertiary, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        if (!string.IsNullOrEmpty(exe) && exe != "waqt.manual")
            Icons.Load(Icons.App(exe), bmp => holder.Child = new Image { Source = bmp, Width = size, Height = size });
        return holder;
    }

    /// <summary>A website's own logo, rounded like the Mac app's SiteIcon.</summary>
    public static Control SiteIcon(string domain, double size = 16)
    {
        var holder = new Border { Width = size, Height = size, CornerRadius = new CornerRadius(size * 0.22), ClipToBounds = true, VerticalAlignment = VerticalAlignment.Center };
        holder.Child = new TextBlock { Text = "🌐", FontSize = size * 0.75, Foreground = Secondary, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        Icons.Load(Icons.Site(domain), bmp => holder.Child = new Image { Source = bmp, Width = size, Height = size, Stretch = Stretch.Uniform });
        return holder;
    }

    /// <summary>Stat tile: caption + big value.</summary>
    public static Border Stat(string label, string value, IBrush? color = null, double valueSize = 20)
    {
        var b = Card(V(2, Caption(label), T(value, valueSize, FontWeight.SemiBold, color ?? Primary)), 10, 8, Alpha("#FFFFFF", 0.07));
        b.HorizontalAlignment = HorizontalAlignment.Stretch;
        return b;
    }

    /// <summary>Equal-width row of controls (HStack with .frame(maxWidth: .infinity) children).</summary>
    public static UniformGrid Row(double gap, params Control[] kids)
    {
        var g = new UniformGrid { Rows = 1, Columns = kids.Length };
        foreach (var k in kids) { k.Margin = new Thickness(gap / 2, 0); g.Children.Add(k); }
        return g;
    }

    public static string Stars(int n) => new('★', Math.Max(0, n));
}
