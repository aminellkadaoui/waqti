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
    // macOS colours, light and dark (sampled from the Mac app). Set by ApplyTheme; the window rebuilds when the
    // system switches between light and dark.
    public static bool IsDark { get; private set; } = true;
    public static IBrush Window { get; private set; } = null!;
    public static IBrush SidebarBg { get; private set; } = null!;
    /// <summary>Lists and tables (the Mac's content background under List / Table).</summary>
    public static IBrush ListBg { get; private set; } = null!;
    /// <summary>Card fill (.quaternary at low opacity).</summary>
    public static IBrush Fill { get; private set; } = null!;
    public static IBrush FillStrong { get; private set; } = null!;
    /// <summary>Every other row of a table.</summary>
    public static IBrush Stripe { get; private set; } = null!;
    public static IBrush Hover { get; private set; } = null!;
    /// <summary>Sidebar selection pill.</summary>
    public static IBrush Selection { get; private set; } = null!;
    /// <summary>Popups, menus and hover cards.</summary>
    public static IBrush Surface { get; private set; } = null!;
    /// <summary>Inset boxes inside a card (lists of sites, editors).</summary>
    public static IBrush Well { get; private set; } = null!;
    public static IBrush ButtonBg { get; private set; } = null!;
    public static IBrush ButtonBorder { get; private set; } = null!;
    public static IBrush Line { get; private set; } = null!;
    public static IBrush Primary { get; private set; } = null!;
    public static IBrush Secondary { get; private set; } = null!;
    public static IBrush Tertiary { get; private set; } = null!;
    public static IBrush Accent { get; private set; } = null!;
    public static IBrush Green { get; private set; } = null!;
    public static IBrush Orange { get; private set; } = null!;
    public static IBrush Red { get; private set; } = null!;
    public static IBrush Yellow { get; private set; } = null!;
    public static IBrush Gray { get; private set; } = null!;
    public static IBrush Purple { get; private set; } = null!;
    /// <summary>Chart colours in rank order (the Mac's ChartPalette): blue, yellow, aqua, violet, magenta, green.</summary>
    public static IBrush[] ChartSlots { get; private set; } = Array.Empty<IBrush>();

    static Ui() => ApplyTheme(true);

    public static void ApplyTheme(bool dark)
    {
        IsDark = dark;
        if (dark)
        {
            Window = Hex("#282828"); SidebarBg = Hex("#282828"); ListBg = Hex("#1E1E1E");
            Fill = Alpha("#FFFFFF", 0.05); FillStrong = Alpha("#FFFFFF", 0.10); Stripe = Alpha("#FFFFFF", 0.035);
            Hover = Alpha("#FFFFFF", 0.07); Selection = Alpha("#FFFFFF", 0.13); Surface = Hex("#323232"); Well = Alpha("#000000", 0.18);
            ButtonBg = Alpha("#FFFFFF", 0.14); ButtonBorder = Brushes.Transparent; Line = Alpha("#FFFFFF", 0.09);
            Primary = Alpha("#FFFFFF", 0.88); Secondary = Alpha("#FFFFFF", 0.55); Tertiary = Alpha("#FFFFFF", 0.28);
            Accent = Hex("#0A84FF"); Green = Hex("#30D158"); Orange = Hex("#FF9F0A"); Red = Hex("#FF453A");
            Yellow = Hex("#FFD60A"); Gray = Hex("#98989D"); Purple = Hex("#BF5AF2");
            ChartSlots = new[] { Hex("#338CED"), Hex("#D28E05"), Hex("#00A888"), Hex("#9887EF"), Hex("#E24D8B"), Hex("#0AAC23") };
        }
        else
        {
            Window = Hex("#ECECEC"); SidebarBg = Hex("#F0F0F0"); ListBg = Hex("#FFFFFF");
            Fill = Alpha("#000000", 0.035); FillStrong = Alpha("#000000", 0.07); Stripe = Alpha("#000000", 0.03);
            Hover = Alpha("#000000", 0.05); Selection = Alpha("#000000", 0.10); Surface = Hex("#FFFFFF"); Well = Alpha("#FFFFFF", 0.7);
            ButtonBg = Hex("#FFFFFF"); ButtonBorder = Alpha("#000000", 0.12); Line = Alpha("#000000", 0.09);
            Primary = Alpha("#000000", 0.85); Secondary = Alpha("#000000", 0.50); Tertiary = Alpha("#000000", 0.26);
            Accent = Hex("#007AFF"); Green = Hex("#28A745"); Orange = Hex("#F08A00"); Red = Hex("#FF3B30");
            Yellow = Hex("#E0B000"); Gray = Hex("#8E8E93"); Purple = Hex("#AF52DE");
            ChartSlots = new[] { Hex("#257DE0"), Hex("#F2A600"), Hex("#00B894"), Hex("#6A4CE2"), Hex("#EE7FAC"), Hex("#008A17") };
        }
    }

    /// <summary>Chart colour for the item at `rank` (0-based); past the fifth everything is grey («غير ذلك»).</summary>
    public static IBrush ChartColor(int rank) => rank >= 0 && rank < 5 ? ChartSlots[rank] : Gray;

    /// <summary>The interface font: the system's (Segoe UI on Windows, with Arabic).</summary>
    public static FontFamily Font => OperatingSystem.IsWindows() ? new FontFamily("Segoe UI") : new FontFamily("SF Arabic");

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

    /// <summary>A hover tooltip (the full link behind a shortened chip).</summary>
    public static TC Tip<TC>(TC c, string tip) where TC : Avalonia.Controls.Control { Avalonia.Controls.ToolTip.SetTip(c, tip); return c; }

    public static TextBlock T(string text, double size = 13, FontWeight weight = FontWeight.Normal, IBrush? fg = null, bool wrap = false)
        => new()
        {
            Text = text, FontSize = size, FontWeight = weight, Foreground = fg ?? Primary,
            TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
            TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
            VerticalAlignment = VerticalAlignment.Center,
            // A single line sizes to its text: stretched one-line text in a right-to-left stack is drawn off its box.
            HorizontalAlignment = wrap ? HorizontalAlignment.Stretch : HorizontalAlignment.Left,
            TextAlignment = wrap ? TextAlignment.Start : TextAlignment.Left,
        };

    public static TextBlock Sec(string text, double size = 13, bool wrap = false) => T(text, size, FontWeight.Normal, Secondary, wrap);
    public static TextBlock Caption(string text, bool wrap = false) => T(text, 11, FontWeight.Normal, Secondary, wrap);
    public static TextBlock Headline(string text) => T(text, 13, FontWeight.SemiBold);
    /// <summary>Page title used at the top of every main screen (Typo.heading(26)).</summary>
    public static TextBlock ScreenTitle(string text) => T(text, 26, FontWeight.Bold);
    public static TextBlock Heading(string text, double size) => T(text, size, FontWeight.Bold);

    /// <summary>Glyph standing in for an SF Symbol.</summary>
    public static Control Glyph(string g, double size = 14, IBrush? fg = null) =>
        Sym.Icon(g, size, fg ?? Secondary) ?? (Control)new TextBlock { Text = g, FontSize = size, Foreground = fg ?? Secondary, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.LeftToRight };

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
            Content = new TextBlock
            {
                Text = text, FontSize = small ? 12 : 13,
                TextAlignment = TextAlignment.Left, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center,
            },
            Padding = small ? new Thickness(9, 2) : new Thickness(12, 4),
            MinHeight = small ? 22 : 26,
            FontSize = small ? 12 : 13,
            VerticalAlignment = VerticalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center,
            CornerRadius = new CornerRadius(6),
            Background = prominent ? Accent : ButtonBg, Foreground = prominent ? Brushes.White : Primary,
            BorderBrush = prominent ? Brushes.Transparent : ButtonBorder, BorderThickness = new Thickness(prominent ? 0 : 1),
        };
        if (prominent) b.Classes.Add("accent");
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

    public static Button IconBtn(string glyph, Action onClick, string? tip = null, double size = 14)
    {
        var b = Plain(Glyph(glyph, size, Secondary), onClick, tip);
        b.Padding = new Thickness(5);
        b.CornerRadius = new CornerRadius(6);
        return b;
    }

    /// <summary>Icon + text on a borderless button (toolbar items).</summary>
    public static Button ToolBtn(string icon, string text, Action onClick, IBrush? fg = null, string? tip = null)
    {
        var b = Plain(H(5, Glyph(icon, 14, fg ?? Secondary), T(text, 13, FontWeight.Normal, fg ?? Primary)), onClick, tip);
        b.Padding = new Thickness(6, 3);
        b.CornerRadius = new CornerRadius(6);
        return b;
    }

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
                Content = T(titles[i], 13, on ? FontWeight.SemiBold : FontWeight.Normal),
                Background = on ? (IsDark ? Alpha("#FFFFFF", 0.20) : Brushes.White) : Brushes.Transparent, BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(5), Padding = new Thickness(12, 3), Margin = new Thickness(1),
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Center,
            };
            b.Click += (_, _) => onSelect(idx);
            grid.Children.Add(b);
        }
        return new Border
        {
            Child = grid, Background = IsDark ? Alpha("#FFFFFF", 0.06) : Alpha("#000000", 0.06), CornerRadius = new CornerRadius(7), Padding = new Thickness(1),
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

    /// <summary>A macOS-style switch (small capsule, white knob, accent when on).</summary>
    public static Control Switch(bool value, Action<bool> onChange)
    {
        var on = value;
        var knob = new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), Background = Brushes.White,
            BoxShadow = BoxShadows.Parse("0 1 2 0 #40000000"), VerticalAlignment = VerticalAlignment.Center };
        var track = new Border { Width = 34, Height = 20, CornerRadius = new CornerRadius(10), Padding = new Thickness(2),
            Child = knob, VerticalAlignment = VerticalAlignment.Center, Cursor = new Cursor(StandardCursorType.Hand) };
        void Paint()
        {
            track.Background = on ? Accent : (IsDark ? Alpha("#FFFFFF", 0.18) : Alpha("#000000", 0.12));
            knob.HorizontalAlignment = on ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        }
        Paint();
        // The knob sits on the trailing side when on: mirror with the layout like the Mac.
        track.PointerReleased += (_, e) => { on = !on; Paint(); onChange(on); e.Handled = true; };
        return track;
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
            Glyph(glyph, 40, Tertiary),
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
        var inner = V(0);
        bool first = true;
        foreach (var r in rows)
        {
            if (r == null) continue;
            if (!first) inner.Children.Add(new Border { Height = 1, Background = Line, Margin = new Thickness(0, 0) });
            r.Margin = new Thickness(0, 8);
            inner.Children.Add(r);
            first = false;
        }
        var card = Card(inner, 12, 10);
        card.Padding = new Thickness(14, 4);
        card.BorderBrush = Line; card.BorderThickness = new Thickness(IsDark ? 0 : 1);
        return title == null ? card : V(8, Pad(T(title, 13, FontWeight.Bold), 2, 0), card);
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
        var b = Card(V(2, Caption(label), T(value, valueSize, FontWeight.SemiBold, color ?? Primary)), 10, 8, Fill);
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
