using System;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Assistant;

namespace Waqti.App.Views;

/// <summary>Sidebar › «المساعد» (Mac: AssistantView): chat with the chosen AI provider, which uses Waqti's tools. Each
/// action shows as a line; anything that locks or ends asks «نفّذ» first.</summary>
public sealed class AssistantView : Screen
{
    /// <summary>`--fake-chat` (with --snapshot): show a sample chat.</summary>
    public static bool FakeChat;
    private static AssistantStore Store => AssistantHost.Store;
    private readonly TextBox _input;
    private readonly ContentControl _chat = new();
    private readonly ContentControl _bottom = new();
    private readonly ContentControl _header = new();
    private ScrollViewer? _scroll;

    public AssistantView()
    {
        if (FakeChat && Store.Items.Count == 0) Store.LoadSample();
        _input = new TextBox
        {
            Watermark = L.T("اكتب طلبك… مثل: ابدأ جلسة سكربتات 50 دقيقة"), AcceptsReturn = false, TextWrapping = TextWrapping.Wrap,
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
        if (Store.Busy && Store.Waiting == null) v.Children.Add(new ProgressBar { IsIndeterminate = true, Width = 80, Height = 4, HorizontalAlignment = HorizontalAlignment.Left });
        var holder = new Border { Child = v, HorizontalAlignment = HorizontalAlignment.Center, MaxWidth = 800 };
        holder.Width = double.NaN;
        _chat.Content = new Grid { Children = { holder } };
        Dispatcher.UIThread.Post(() => _scroll?.ScrollToEnd(), DispatcherPriority.Background);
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

    private static string Plain(string s) => s.Replace("**", "").Replace("`", "");

    private static Control Row(AssistantStore.Item it)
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
                var t = new SelectableTextBlock { Text = Plain(it.Text), FontSize = 13, Foreground = Ui.Primary, TextWrapping = TextWrapping.Wrap };
                return new Border
                {
                    Child = t, Background = Ui.FillStrong, CornerRadius = new CornerRadius(12), Padding = new Thickness(12, 8),
                    HorizontalAlignment = HorizontalAlignment.Left, MaxWidth = 620, Margin = new Thickness(0, 0, 60, 0),
                };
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
        if (Store.Items.Count > 0 && !Store.Busy && Store.Waiting == null) _bottomStack.Children.Add(Chips());
        _bottomStack.Children.Add(_line);
        var action = Store.Busy
            ? Ui.IconBtn("stop", () => Store.Stop(), L.T("إيقاف"), 20)
            : Ui.IconBtn("send", Send, L.T("إرسال"), 22);
        action.IsEnabled = Store.Busy || (_input.Text ?? "").Trim().Length > 0;
        _actionHost.Content = action;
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
            Ui.Sec(L.T("خادم MCP محلي: يتكلم Claude مع وقتي على جهازك فقط. اطلب منه مثلًا: «ابدأ جلسة سكربتات 50 دقيقة واحظر إنستغرام»."), 13, wrap: true),
            Ui.H(10, link, linked ? Ui.H(5, Ui.Glyph("checkmark.circle", 14, Ui.Green), Ui.T(L.T("مربوط"), 13, FontWeight.Normal, Ui.Green)) : null),
            Ui.Caption(L.T("اربط بـ Claude Code: انسخ هذا الأمر والصقه في الطرفية."), wrap: true),
            cmdRow,
            _status != null ? Ui.Sec(_status, 12, wrap: true) : null);
    }
}
