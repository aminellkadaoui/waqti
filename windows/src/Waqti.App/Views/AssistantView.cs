using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Animation;
using Avalonia.Animation.Easings;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Transformation;
using Avalonia.Threading;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Assistant;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Sidebar › «المساعد» (Mac: AssistantView): chat with the chosen AI provider, which uses Waqti's tools. Each
/// action shows as a line; anything that locks or ends asks «نفّذ» first.</summary>
public sealed class AssistantView : Screen
{
    /// <summary>`--fake-chat` (with --snapshot): show a sample chat.</summary>
    public static bool FakeChat;
    /// <summary>`--fake-chat-report` (with --snapshot): a weekly summary with its stats card.</summary>
    public static bool FakeChatReport;
    /// <summary>`--chat-top` (with --snapshot): stay at the top of the chat to check the first card.</summary>
    public static bool ChatTop;
    private static AssistantStore Store => AssistantHost.Store;
    private readonly TextBox _input;
    private readonly ContentControl _chat = new();
    private readonly ContentControl _bottom = new();
    private readonly ContentControl _header = new();
    private ScrollViewer? _scroll;

    public AssistantView()
    {
        if (FakeChatReport && Store.Items.Count == 0) Store.LoadReportSample();
        else if (FakeChat && Store.Items.Count == 0) Store.LoadSample();
        _input = new TextBox
        {
            Watermark = L.T("اكتب طلبك… مثل: ابدأ جلسة مذاكرة 50 دقيقة"), AcceptsReturn = false, TextWrapping = TextWrapping.Wrap,
            MaxHeight = 140, MinHeight = 36, VerticalContentAlignment = VerticalAlignment.Center, Text = Store.Draft,
        };
        // Typing only enables the send button: rebuilding the bar here would re-create it on every key press.
        _input.TextChanged += (_, _) =>
        {
            Store.Draft = _input.Text ?? "";
            if (!Store.Busy && _actionHost.Content is Control a) a.IsEnabled = Store.Draft.Trim().Length > 0;
        };
        Ui.OnEnter(_input, Send);
        Store.Changed += OnChanged;
        DetachedFromVisualTree += (_, _) => Store.Changed -= OnChanged;
    }

    private void OnChanged() => Dispatcher.UIThread.Post(() => { RefreshChat(); RefreshBottom(); RefreshHeader(); });

    private void Send()
    {
        var t = _input.Text ?? "";
        if (t.Trim().Length == 0 || Store.Busy) return;
        _input.Text = "";
        Store.Send(t);
    }

    protected override Control Build()
    {
        var root = new DockPanel();
        if (_header.Parent is Decorator hd) hd.Child = null;
        RefreshHeader();
        var head = new Border { Child = _header, BorderBrush = Ui.Line, BorderThickness = new Thickness(0, 0, 0, 1), Padding = new Thickness(20, 12) };
        DockPanel.SetDock(head, Dock.Top);
        root.Children.Add(head);
        if (_bottom.Parent is Panel bp) bp.Children.Remove(_bottom);
        DockPanel.SetDock(_bottom, Dock.Bottom);
        root.Children.Add(_bottom);
        if (_chat.Parent is ContentControl cp) cp.Content = null;
        _scroll = Ui.Scroll(_chat);
        root.Children.Add(_scroll);
        RefreshChat();
        RefreshBottom();
        return root;
    }

    private void RefreshHeader()
    {
        var providers = AIProviders.All.ToList();
        var pick = Ui.Combo(providers.Select(p => p.Title()).ToList(), providers.IndexOf(Store.Provider), i => { if (providers[i] != Store.Provider) Store.Provider = providers[i]; }, 200);
        var model = Ui.T(Store.Model(Store.Provider), 12, FontWeight.Normal, Ui.Secondary);
        model.FontFamily = new FontFamily("Cascadia Mono, Consolas, Menlo, monospace");
        model.FlowDirection = FlowDirection.LeftToRight;
        Control? mcp = null;
        if (Store.McpActivity.Count > 0)
            mcp = Ui.MenuButton(Ui.H(5, Ui.Glyph("info", 13, Ui.Accent), Ui.T(L.T("ما فعله Claude من خارج وقتي"), 12, FontWeight.Normal, Ui.Accent)), m =>
            {
                foreach (var e in Enumerable.Reverse(Store.McpActivity)) m.Items.Add(Ui.Item(e, () => { }, false));
            });
        var fresh = Ui.ToolBtn("plus.circle", L.T("محادثة جديدة"), () => Store.Clear());
        fresh.IsEnabled = Store.Items.Count > 0;
        _header.Content = Ui.Bar(new Control[] { Ui.Heading(L.T("المساعد"), 20), pick, model }, new Control?[] { mcp, fresh }, 10);
    }

    private void RefreshChat()
    {
        var v = Ui.V(10);
        v.Margin = new Thickness(20, 16);
        v.MaxWidth = 760;
        v.HorizontalAlignment = HorizontalAlignment.Stretch;
        if (Store.Items.Count == 0) v.Children.Add(Welcome());
        foreach (var it in Store.Items) v.Children.Add(Row(it));
        // Report cards hold the stats dashboard: kept between refreshes (a streamed answer refreshes many times a second).
        foreach (var id in _cards.Keys.Where(k => Store.Items.All(i => i.Id != k)).ToList()) _cards.Remove(id);
        if (Store.Busy && Store.Waiting == null && Store.Status is string st)
        {
            if (_thinking.Parent is Panel tp) tp.Children.Remove(_thinking);
            _thinking.Status = st;
            v.Children.Add(_thinking);
        }
        var holder = new Border { Child = v, HorizontalAlignment = HorizontalAlignment.Stretch, MaxWidth = 800 };
        holder.Width = double.NaN;
        _chat.Content = new Grid { Children = { holder } };
        if (!ChatTop) Dispatcher.UIThread.Post(() => _scroll?.ScrollToEnd(), DispatcherPriority.Background);
    }

    private Control Welcome()
    {
        var v = Ui.V(12,
            Ui.H(8, Ui.Glyph("bubble", 20, Ui.Accent), Ui.T(L.T("اطلب من المساعد ما تريد في وقتي"), 17, FontWeight.SemiBold)),
            Ui.Sec(L.T("يضيف المهام، ويبدأ جلسات التركيز، وينشئ قوائم الحظر، ويقرأ تقاريرك ومواقيت الصلاة. يعرض كل خطوة يقوم بها، ويسألك قبل أي قفل أو إنهاء."), 13, wrap: true));
        if (!Store.Ready) v.Children.Add(Ui.Card(new AssistantSetupCard(), 14, 10));
        v.Children.Add(Chips());
        v.Children.Add(Ui.Caption(L.T("تُرسَل المحادثة فقط إلى المزوّد الذي تختاره، أو لا تخرج من جهازك مع Ollama."), wrap: true));
        return v;
    }

    private Control Chips()
    {
        var w = new WrapPanel();
        foreach (var q in AssistantStore.Chips)
        {
            var text = q;
            var b = Ui.Plain(Ui.T(q, 13), () => Store.Send(text));
            b.Background = Ui.FillStrong;
            b.CornerRadius = new CornerRadius(14);
            b.Padding = new Thickness(12, 5);
            b.Margin = new Thickness(0, 0, 8, 8);
            b.IsEnabled = !Store.Busy;
            w.Children.Add(b);
        }
        return w;
    }

    private readonly Dictionary<Guid, ReportCard> _cards = new();
    private readonly ThinkingLine _thinking = new();

    private Control Row(AssistantStore.Item it)
    {
        switch (it.Kind)
        {
            case AssistantStore.ItemKind.User:
            {
                var t = Ui.T(it.Text, 13, FontWeight.Normal, Brushes.White, wrap: true);
                return new Border
                {
                    Child = t, Background = Ui.Accent, CornerRadius = new CornerRadius(12), Padding = new Thickness(12, 8),
                    HorizontalAlignment = HorizontalAlignment.Right, MaxWidth = 560, Margin = new Thickness(60, 0, 0, 0),
                };
            }
            case AssistantStore.ItemKind.Assistant:
            {
                var md = ChatMarkdownView.Build(it.Text);
                md.Margin = new Thickness(0, 4);
                return md;
            }
            case AssistantStore.ItemKind.Card when it.Card is AssistantStore.ChatCard c:
            {
                if (!_cards.TryGetValue(it.Id, out var card)) _cards[it.Id] = card = new ReportCard(c, it.Text);
                if (card.Parent is Panel cp) cp.Children.Remove(card);
                return card;
            }
            case AssistantStore.ItemKind.Action:
            case AssistantStore.ItemKind.ActionError:
            {
                bool err = it.Kind == AssistantStore.ItemKind.ActionError;
                // One line, like the card's header (icon + text in a horizontal stack); the full text is in the tooltip.
                var line = Ui.H(8, Ui.Glyph(err ? "warning" : "checkmark.circle", 14, err ? Ui.Orange : Ui.Green), Ui.Sec(it.Text, 12));
                line.MaxWidth = 740;
                ToolTip.SetTip(line, it.Text);
                return line;
            }
            default:
            {
                var row = Ui.V(6, Ui.Glyph("info", 15, Ui.Orange), Ui.T(it.Text, 13, wrap: true));
                return new Border { Child = row, Background = Ui.Tint(Ui.Orange, 0.12), CornerRadius = new CornerRadius(10), Padding = new Thickness(10) };
            }
        }
    }


    private readonly StackPanel _bottomStack = new() { Spacing = 8, Margin = new Thickness(20, 0, 20, 12) };
    private readonly ContentControl _actionHost = new();
    private Grid? _line;

    private void RefreshBottom()
    {
        if (_line == null)
        {
            _line = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto") };
            _line.Children.Add(_input);
            Grid.SetColumn(_actionHost, 1);
            _actionHost.Margin = new Thickness(8, 0, 0, 2);
            _actionHost.VerticalAlignment = VerticalAlignment.Bottom;
            _line.Children.Add(_actionHost);
            _bottom.Content = new Border { Child = _bottomStack, BorderBrush = Ui.Line, BorderThickness = new Thickness(0, 1, 0, 0), Padding = new Thickness(0, 10, 0, 0) };
        }
        _bottomStack.Children.Clear();
        if (Store.Waiting is AssistantStore.Pending p)
        {
            var card = Ui.V(8,
                Ui.H(8, Ui.Glyph(p.Locking ? "lock" : "info", 15, p.Locking ? Ui.Orange : Ui.Accent), Ui.Headline(L.T("يريد المساعد أن يقوم بهذا:"))),
                Ui.T(p.Text, 13, wrap: true),
                p.Locking ? Ui.Sec(L.T("بعد القفل لا يمكن تخفيف القائمة أو إيقافها قبل انتهائه."), 12, wrap: true) : null,
                Ui.H(8, Ui.Btn(L.T("نفّذ"), () => Store.Confirm(true), prominent: true), Ui.Btn(L.T("لا"), () => Store.Confirm(false))));
            _bottomStack.Children.Add(Ui.Card(card, 14, 12, Ui.FillStrong));
        }
        if (Store.CanRetry && !Store.Busy) _bottomStack.Children.Add(Ui.Btn(L.T("حاول مرة أخرى"), () => Store.Retry(), prominent: true));
        if (Store.Items.Count > 0 && !Store.Busy && Store.Waiting == null) _bottomStack.Children.Add(Chips());
        _bottomStack.Children.Add(_line);
        var action = Store.Busy
            ? Ui.IconBtn("stop", () => Store.Stop(), L.T("إيقاف"), 20)
            : Ui.IconBtn("send", Send, L.T("إرسال"), 22);
        action.IsEnabled = Store.Busy || (_input.Text ?? "").Trim().Length > 0;
        _actionHost.Content = action;
    }
}

/// <summary>The assistant's Markdown as real blocks (the Mac's ChatMarkdown view): headings, paragraphs, bullet and
/// numbered lists, quotes, code and simple tables, parsed by Waqti.Core's ChatMarkdown. A block with Arabic in it runs
/// right to left even in an English window, so «Brave Browser: 4 ساعات» stays in reading order.</summary>
public static class ChatMarkdownView
{
    private static readonly FontFamily Mono = new("Cascadia Mono, Consolas, Menlo, monospace");

    public static Control Build(string text)
    {
        var v = Ui.V(8);
        foreach (var b in ChatMarkdown.Blocks(text)) v.Children.Add(Block(b));
        return v;
    }

    private static Control Block(MdBlock b)
    {
        switch (b)
        {
            case MdBlock.Heading h:
            {
                var t = Text(h.Text, h.Level <= 1 ? 20 : h.Level == 2 ? 17 : 15, h.Level <= 2 ? FontWeight.Bold : FontWeight.SemiBold);
                t.Margin = new Thickness(0, 4, 0, 0);
                return Dir(t, h.Text);
            }
            case MdBlock.Paragraph p: return Dir(Text(p.Text), p.Text);
            case MdBlock.Bullet bl: return Dir(Marked(Ui.T(bl.Depth == 0 ? "•" : "◦", 13, FontWeight.Normal, Ui.Secondary), bl.Text, bl.Depth), bl.Text);
            case MdBlock.Numbered n:
            {
                var num = Ui.T(n.Number, 13, FontWeight.Normal, Ui.Secondary);
                num.MinWidth = 18;
                return Dir(Marked(num, n.Text, n.Depth), n.Text);
            }
            case MdBlock.Quote q:
            {
                var g = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*") };
                g.Children.Add(new Border { Width = 3, CornerRadius = new CornerRadius(1.5), Background = Ui.Tertiary, VerticalAlignment = VerticalAlignment.Stretch });
                var t = Text(q.Text, fg: Ui.Secondary);
                t.Margin = new Thickness(10, 0, 0, 0);
                Grid.SetColumn(t, 1);
                g.Children.Add(t);
                return Dir(g, q.Text);
            }
            case MdBlock.Code c:
                return new Border
                {
                    Background = Ui.Well, CornerRadius = new CornerRadius(8), Padding = new Thickness(10),
                    Child = new SelectableTextBlock
                    {
                        Text = c.Text, FontFamily = Mono, FontSize = 12, Foreground = Ui.Primary, TextWrapping = TextWrapping.Wrap,
                        FlowDirection = FlowDirection.LeftToRight,
                    },
                };
            case MdBlock.Table tb:
            {
                int cols = tb.Rows.Max(r => r.Count);
                var g = new Grid { ColumnDefinitions = new ColumnDefinitions(string.Join(",", Enumerable.Range(0, cols).Select(i => i == cols - 1 ? "*" : "Auto"))) };
                int row = 0;
                for (int i = 0; i < tb.Rows.Count; i++)
                {
                    g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
                    for (int j = 0; j < tb.Rows[i].Count; j++)
                    {
                        var t = Text(tb.Rows[i][j], weight: i == 0 ? FontWeight.SemiBold : FontWeight.Normal);
                        t.TextWrapping = TextWrapping.Wrap;
                        t.Margin = new Thickness(0, 3, j == cols - 1 ? 0 : 14, 3);
                        Grid.SetRow(t, row); Grid.SetColumn(t, j);
                        g.Children.Add(t);
                    }
                    row++;
                    if (i == 0)
                    {
                        g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
                        var line = Ui.Separator();
                        line.Margin = new Thickness(0, 2);
                        Grid.SetRow(line, row); Grid.SetColumnSpan(line, cols);
                        g.Children.Add(line);
                        row++;
                    }
                }
                var all = string.Join(" ", tb.Rows.SelectMany(r => r));
                return Dir(new Border { Child = g, Background = Ui.Fill, CornerRadius = new CornerRadius(8), Padding = new Thickness(10) }, all);
            }
            default:
            {
                var line = Ui.Separator();
                line.Margin = new Thickness(0, 2);
                return line;
            }
        }
    }

    /// <summary>Bullet or number, then the wrapped text, indented by depth.</summary>
    private static Control Marked(TextBlock mark, string text, int depth)
    {
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*"), Margin = new Thickness(depth * 18, 0, 0, 0) };
        mark.VerticalAlignment = VerticalAlignment.Top;
        mark.LineHeight = Math.Round(13 * 1.6);
        g.Children.Add(mark);
        var t = Text(text);
        t.Margin = new Thickness(8, 0, 0, 0);
        Grid.SetColumn(t, 1);
        g.Children.Add(t);
        return g;
    }

    private static T Dir<T>(T c, string text) where T : Control
    {
        if (ChatMarkdown.HasArabic(text)) c.FlowDirection = FlowDirection.RightToLeft;
        return c;
    }

    /// <summary>Selectable, wrapped text with its bold, italic and code runs.</summary>
    private static SelectableTextBlock Text(string s, double size = 13, FontWeight weight = FontWeight.Normal, IBrush? fg = null)
    {
        var t = new SelectableTextBlock
        {
            FontSize = size, FontWeight = weight, Foreground = fg ?? Ui.Primary, TextWrapping = TextWrapping.Wrap,
            LineHeight = Math.Round(size * 1.6), VerticalAlignment = VerticalAlignment.Top,
        };
        t.Inlines ??= new InlineCollection();
        foreach (var r in ChatMarkdown.Inline(s))
        {
            var run = new Run(r.Text);
            if (r.Bold) run.FontWeight = FontWeight.Bold;
            if (r.Italic) run.FontStyle = FontStyle.Italic;
            if (r.Code) { run.FontFamily = Mono; run.FontSize = size - 1; run.Background = Ui.Well; }
            t.Inlines.Add(run);
        }
        return t;
    }
}

/// <summary>«جاري التفكير…» with a light sweeping across the words (the Mac's ThinkingLine), so a slow reply never
/// looks frozen. A long plain wait moves through a few phrases, every 4 seconds.</summary>
public sealed class ThinkingLine : UserControl
{
    private readonly TextBlock _text = Ui.T("", 13);
    private readonly Control _icon = Ui.Glyph("sparkles", 15, Ui.Accent);
    private readonly ScaleTransform _scale = new(1, 1);
    private readonly LinearGradientBrush _shine = new()
    {
        StartPoint = new RelativePoint(1, 0.5, RelativeUnit.Relative), EndPoint = new RelativePoint(0, 0.5, RelativeUnit.Relative),
    };
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromMilliseconds(33) };
    private string _status = "";
    private DateTime _since = DateTime.Now;

    private static string[] Waiting => new[] { L.T("جاري التفكير…"), L.T("أراجع بياناتك…"), L.T("أجهّز الرد…") };

    public ThinkingLine()
    {
        _icon.RenderTransform = _scale;
        _icon.RenderTransformOrigin = RelativePoint.Center;
        _text.Foreground = _shine;
        Content = Ui.H(8, _icon, _text);
        Margin = new Thickness(0, 4);
        _timer.Tick += (_, _) => Tick();
        AttachedToVisualTree += (_, _) => { Tick(); _timer.Start(); };
        DetachedFromVisualTree += (_, _) => _timer.Stop();
    }

    public string Status
    {
        get => _status;
        set { if (value == _status) return; _status = value; _since = DateTime.Now; Tick(); }
    }

    private static Color ColorOf(IBrush b, double alpha = 1) =>
        b is ISolidColorBrush s ? Color.FromArgb((byte)(s.Color.A * alpha), s.Color.R, s.Color.G, s.Color.B) : Colors.Gray;

    private void Tick()
    {
        var t = (DateTime.Now - _since).TotalSeconds;
        var w = Waiting;
        _text.Text = _status == w[0] ? w[Math.Min(w.Length - 1, (int)(t / 4))] : _status;
        double x = t % 1.6;
        var baseColor = ColorOf(Ui.Secondary);
        var shine = ColorOf(Ui.Primary);
        double a = Math.Clamp(x - 0.5, 0, 1), b = Math.Clamp(x - 0.25, 0, 1), c = Math.Clamp(x, 0, 1);
        _shine.GradientStops = new GradientStops
        {
            new GradientStop(baseColor, 0), new GradientStop(baseColor, a), new GradientStop(shine, b),
            new GradientStop(baseColor, c), new GradientStop(baseColor, 1),
        };
        var k = 0.85 + 0.15 * Math.Sin(t * 3);
        _scale.ScaleX = k; _scale.ScaleY = k;
    }
}

/// <summary>The «report» tool result as Waqti's own screens (the Mac's ReportCard): the session, prayer and task
/// numbers on top, then the statistics dashboard itself (same tiles, charts and app/site lists) for that period.
/// The header folds it away with the app's ease (cubic-bezier 0.75, 0, 0.25, 1).</summary>
public sealed class ReportCard : UserControl
{
    private static readonly Easing Ease = new SplineEasing(0.75, 0, 0.25, 1);
    private static readonly TimeSpan Duration = TimeSpan.FromMilliseconds(350);
    private readonly Border _body;
    private readonly Control _chevron;
    private bool _open = true;
    private int _turn;

    public ReportCard(AssistantStore.ChatCard card, string title)
    {
        var v = card.Value;
        int N(string k) => v.Get(k).Int() ?? 0;
        var pr = v.Get("prayers");
        var done = v.Get("tasks_done").Array()?.Select(x => x.Str()).OfType<string>().ToList() ?? new List<string>();
        var tiles = new UniformGrid { Rows = 1, Columns = 4 };
        tiles.Children.Add(StatsView.Tile(L.T("جلسات التركيز"), StatsView.Big(N("focus_sessions").ToString()),
            Ui.Sec(Format.Duration(N("focus_minutes") * 60.0))));
        tiles.Children.Add(v.Get("focus_percent").Int() is int p
            ? StatsView.Tile(L.T("نسبة التركيز"), StatsView.Big($"{p}%"), Ui.Sec(L.T("تشتت %@", Format.Duration(N("distraction_minutes_in_sessions") * 60.0))))
            : StatsView.Tile(L.T("نسبة التركيز"), Ui.Sec(L.T("لا جلسات بعد"), 13, wrap: true)));
        tiles.Children.Add(StatsView.Tile(L.T("الصلاة في وقتها"), StatsView.Big($"{pr.Get("on_time").Int() ?? 0}/{pr.Get("total").Int() ?? 0}"),
            Ui.Sec(L.T("صُلّيت %lld", pr.Get("prayed").Int() ?? 0))));
        var taskTile = Ui.V(1, done.Take(3).Select(t => (Control?)Ui.Caption(t)).ToArray());
        tiles.Children.Add(StatsView.Tile(L.T("مهام منجزة"), StatsView.Big(done.Count.ToString()), taskTile));

        var to = card.To > card.From.AddMinutes(1) ? card.To : card.From.AddMinutes(1);
        var body = Ui.V(0, tiles, new StatsView((card.From, to)));
        body.Margin = new Thickness(-6, 6, -6, -6);
        _body = new Border { Child = body, ClipToBounds = true };

        _chevron = Ui.Glyph("chevron.down", 13, Ui.Secondary);
        _chevron.RenderTransformOrigin = RelativePoint.Center;
        _chevron.RenderTransform = TransformOperations.Parse("rotate(0deg)");
        var head = Ui.Bar(new Control?[] { Ui.Glyph("chart", 15, Ui.Accent), Ui.Headline(title), Ui.Sec(Period(card.From, card.To), 12) }, new[] { _chevron });
        var toggle = Ui.Plain(head, Toggle);
        toggle.Padding = new Thickness(0);
        toggle.HorizontalAlignment = HorizontalAlignment.Stretch;

        Content = new Border
        {
            Child = Ui.V(0, toggle, _body), Padding = new Thickness(14), CornerRadius = new CornerRadius(14),
            Background = Ui.Stripe, BorderBrush = Ui.Line, BorderThickness = new Thickness(1),
        };
    }

    private static string Period(DateTime from, DateTime to)
    {
        string F(DateTime d) => d.ToString("d MMM", L.Culture);
        return from.Date == to.Date ? F(from) : $"{F(from)} – {F(to)}";
    }

    private void Toggle()
    {
        _open = !_open;
        int turn = ++_turn;
        var easeT = new Transitions
        {
            new DoubleTransition { Property = HeightProperty, Duration = Duration, Easing = Ease },
            new DoubleTransition { Property = OpacityProperty, Duration = Duration, Easing = Ease },
        };
        _chevron.Transitions ??= new Transitions { new TransformOperationsTransition { Property = RenderTransformProperty, Duration = Duration, Easing = Ease } };
        // Folded, the chevron points along the reading direction (left in Arabic).
        _chevron.RenderTransform = TransformOperations.Parse(_open ? "rotate(0deg)" : L.IsRightToLeft ? "rotate(90deg)" : "rotate(-90deg)");
        if (_open)
        {
            _body.IsVisible = true;
            var w = Math.Max(100, Bounds.Width - 30);
            _body.Child!.Measure(new Size(w, double.PositiveInfinity));
            var target = _body.Child.DesiredSize.Height;
            _body.Transitions = null; _body.Height = 0; _body.Opacity = 0;
            _body.Transitions = easeT;
            _body.Height = target; _body.Opacity = 1;
            DispatcherTimer.RunOnce(() => { if (turn != _turn) return; _body.Transitions = null; _body.Height = double.NaN; }, Duration + TimeSpan.FromMilliseconds(30));
        }
        else
        {
            _body.Transitions = null; _body.Height = _body.Bounds.Height;
            _body.Transitions = easeT;
            _body.Height = 0; _body.Opacity = 0;
            DispatcherTimer.RunOnce(() => { if (turn != _turn) return; _body.Transitions = null; _body.IsVisible = false; }, Duration + TimeSpan.FromMilliseconds(30));
        }
    }
}

/// <summary>Provider, key and model, in the chat (when not set up yet) and in Settings (Mac: AssistantSetupCard).</summary>
public sealed class AssistantSetupCard : UserControl
{
    private static AssistantStore Store => AssistantHost.Store;
    private bool _saved;
    private string _ollama = "";

    public AssistantSetupCard() { Render(); }

    private void Render()
    {
        var providers = AIProviders.All.ToList();
        var p = Store.Provider;
        var v = Ui.V(10, Ui.Segmented(providers.Select(x => x.Title()).ToList(), providers.IndexOf(p), i => { Store.Provider = providers[i]; _saved = false; Render(); }));
        if (p.NeedsKey())
        {
            var has = Store.Keys.Key(p) != null;
            var key = new TextBox { PasswordChar = '•', Watermark = has ? L.T("المفتاح محفوظ · الصق مفتاحًا جديدًا لتغييره") : L.T("الصق مفتاح API هنا"), FlowDirection = FlowDirection.LeftToRight };
            var save = Ui.Btn(L.T("حفظ"), () => { Store.SaveKey(p, key.Text ?? ""); _saved = true; Render(); }, small: true);
            save.IsEnabled = false;
            key.TextChanged += (_, _) => save.IsEnabled = (key.Text ?? "").Trim().Length > 0;
            var row = new DockPanel();
            var buttons = Ui.H(6, save, has ? Ui.Btn(L.T("حذف المفتاح"), () => { Store.SaveKey(p, ""); _saved = false; Render(); }, small: true) : null);
            DockPanel.SetDock(buttons, Dock.Right);
            buttons.Margin = new Thickness(8, 0, 0, 0);
            row.Children.Add(buttons);
            row.Children.Add(key);
            v.Children.Add(row);
            v.Children.Add(Ui.Caption(L.T("المفتاح يُحفظ في ملف على جهازك فقط، ولا يظهر في السجلات. التكلفة على حسابك عند المزوّد."), wrap: true));
            v.Children.Add(Ui.Link(L.T("احصل على مفتاح"), () => PrayerView.OpenUrl(p.KeyPage())));
        }
        else
        {
            v.Children.Add(Ui.Caption(L.T("مجاني ويعمل بدون إنترنت: ثبّت Ollama، ثم نزّل نموذجًا يدعم الأدوات، مثل: ollama pull qwen3"), wrap: true));
            v.Children.Add(Ui.Link(L.T("تنزيل Ollama"), () => PrayerView.OpenUrl(p.KeyPage())));
        }
        var model = Ui.Field(Store.ModelSetting(p), p.DefaultModel(), t => Store.SetModel(p, t), 260);
        model.FlowDirection = FlowDirection.LeftToRight;
        var modelRow = Ui.H(8, Ui.Sec(L.T("النموذج")), model);
        if (p == AIProvider.Ollama)
        {
            modelRow.Children.Add(Ui.Btn(L.T("تحديث القائمة"), async () =>
            {
                var list = await AIClient.OllamaModels();
                _ollama = list.Count == 0 ? L.T("لا شيء") : string.Join("، ", list);
                Render();
            }, small: true));
        }
        v.Children.Add(modelRow);
        if (_ollama.Length > 0 && p == AIProvider.Ollama) v.Children.Add(Ui.Caption(L.T("نماذجك") + ": " + _ollama, wrap: true));
        if (_saved) v.Children.Add(Ui.T(L.T("حُفظ المفتاح."), 12, FontWeight.Normal, Ui.Green));
        Content = v;
    }
}

/// <summary>Settings › «المساعد الذكي» (Mac: AssistantSettings): provider setup, and linking Claude Desktop / Claude Code
/// to Waqti's local MCP server (only on click, after a confirmation).</summary>
public sealed class AssistantSettings : UserControl
{
    private string? _status;
    private bool _copied;

    public AssistantSettings() { Render(); }

    private void Render()
    {
        var exe = AssistantHost.ExePath;
        bool linked = ClaudeConnect.DesktopLinked();
        var link = Ui.Btn(linked ? L.T("أعد الربط بـ Claude Desktop") : L.T("اربط بـ Claude Desktop"), () =>
            MainWindow.Current.ShowPopup(BlocksView.Confirm(L.T("ربط وقتي بـ Claude Desktop؟"),
                L.T("سيضيف وقتي سطر «waqti» إلى ملف إعدادات Claude Desktop (claude_desktop_config.json) ويحتفظ بباقي الإعدادات ونسخة احتياطية."),
                L.T("اربط"), () =>
                {
                    try
                    {
                        ClaudeConnect.LinkDesktop(exe);
                        _status = L.T("تم. أغلق Claude Desktop وافتحه من جديد، وستجد أدوات وقتي فيه.");
                    }
                    catch (Exception e) { _status = e.Message; }
                    Render();
                }), 460));
        link.IsEnabled = OperatingSystem.IsWindows();
        var cmd = ClaudeConnect.CodeCommand(exe);
        var cmdText = new SelectableTextBlock
        {
            Text = cmd, FontSize = 12, TextWrapping = TextWrapping.Wrap, FlowDirection = FlowDirection.LeftToRight,
            FontFamily = new FontFamily("Cascadia Mono, Consolas, Menlo, monospace"), Foreground = Ui.Primary,
        };
        var copy = Ui.Btn(_copied ? L.T("نُسخ") : L.T("نسخ"), async () =>
        {
            var clip = TopLevel.GetTopLevel(this)?.Clipboard;
            if (clip != null) { await clip.SetTextAsync(cmd); _copied = true; Render(); }
        }, small: true);
        var cmdRow = new DockPanel();
        DockPanel.SetDock(copy, Dock.Right);
        copy.Margin = new Thickness(8, 0, 0, 0);
        copy.VerticalAlignment = VerticalAlignment.Top;
        cmdRow.Children.Add(copy);
        cmdRow.Children.Add(new Border { Child = cmdText, Background = Ui.Well, CornerRadius = new CornerRadius(6), Padding = new Thickness(8, 6) });
        Content = Ui.V(10,
            Ui.Sec(L.T("مساعد داخل وقتي ينفّذ طلباتك من المحادثة (الشريط الجانبي › المساعد). اختر المزوّد:"), 13, wrap: true),
            new AssistantSetupCard(),
            Ui.Separator(),
            Ui.Headline(L.T("التحكم بوقتي من Claude")),
            Ui.Sec(L.T("خادم MCP محلي: يتكلم Claude مع وقتي على جهازك فقط. اطلب منه مثلًا: «ابدأ جلسة مذاكرة 50 دقيقة واحظر إنستغرام»."), 13, wrap: true),
            Ui.H(10, link, linked ? Ui.H(5, Ui.Glyph("checkmark.circle", 14, Ui.Green), Ui.T(L.T("مربوط"), 13, FontWeight.Normal, Ui.Green)) : null),
            Ui.Caption(L.T("اربط بـ Claude Code: انسخ هذا الأمر والصقه في الطرفية."), wrap: true),
            cmdRow,
            _status != null ? Ui.Sec(_status, 12, wrap: true) : null);
    }
}
