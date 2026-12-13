using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Prayer;

namespace Waqti.App.Views;

/// <summary>«قائمة الحظر» of a session: one block list, or every list together (the Mac's PresetPicker).</summary>
public static class PresetPicker
{
    public static Control Build(Guid? selection, Action<Guid?> onChange, double width = 220)
    {
        var lists = AppState.Shared.Engine.Presets;
        var items = new List<string> { L.T("كل القوائم") };
        items.AddRange(lists.Select(b => b.Name));
        int sel = selection is Guid g ? Math.Max(0, lists.FindIndex(b => b.Id == g) + 1) : 0;
        var c = Ui.Combo(items, sel, i => onChange(i == 0 ? null : lists[i - 1].Id), width);
        ToolTip.SetTip(c, L.T("ما يُحظر أثناء هذه الجلسة فقط. «كل القوائم» يجمع كل قوائم الحظر."));
        return c;
    }
}

/// <summary>Chips per site (Instagram, YouTube): tap to switch a rule on or off. Accounts/channels can be added.</summary>
public sealed class SiteRulesPane : UserControl
{
    private readonly BlockList _draft;
    private readonly Action _changed;
    private readonly Dictionary<string, string> _accounts = new();

    public SiteRulesPane(BlockList draft, Action changed)
    {
        _draft = draft; _changed = changed;
        Render();
    }

    private void Render()
    {
        var v = Ui.V(12, Ui.Sec(L.T("اختر ما يُحظر وما يبقى مفتوحًا من كل موقع. الأخضر مسموح، والأحمر محظور. القاعدة الأدق تغلب، وعند التساوي يغلب المسموح."), 13, wrap: true));
        foreach (var site in SiteRuleChips.All) v.Children.Add(SiteBox(site));
        Content = v;
    }

    private void Changed() { Render(); _changed(); }

    private Control SiteBox(SiteRuleChips.Site site)
    {
        var head = Ui.Bar(new Control[] { Ui.SiteIcon(site.Host, 16), Ui.T(site.Name, 14, FontWeight.SemiBold) },
            new Control[]
            {
                Ui.Btn(L.T("الإعداد المقترح"), () => { foreach (var c in SiteRuleChips.Defaults(site)) _draft.Set(c, true); Changed(); }, small: true),
                Ui.Btn(L.T("مسح"), () => { foreach (var c in site.Chips) _draft.Set(c, false); Changed(); }, small: true),
            });
        var chips = new WrapPanel();
        foreach (var c in site.Chips)
        {
            bool on = _draft.Has(c);
            var color = c.Kind == RuleChipKind.Block ? Ui.Red : c.Kind == RuleChipKind.Hide ? Ui.Purple : Ui.Green;
            var icon = !on ? "plus" : c.Kind switch { RuleChipKind.Block => "nosign", RuleChipKind.Allow => "checkmark.circle", RuleChipKind.Outside => "link", _ => "minus.circle" };
            var b = Ui.Plain(Ui.H(5, Ui.Glyph(icon, 11, on ? Ui.Primary : Ui.Secondary), Ui.T(c.Title, 12, FontWeight.Normal, on ? Ui.Primary : Ui.Secondary)), () => { _draft.Set(c, !on); Changed(); }, c.Pattern);
            b.Background = on ? Ui.Tint(color, 0.22) : Ui.FillStrong;
            b.BorderBrush = on ? Ui.Tint(color, 0.5) : Brushes.Transparent; b.BorderThickness = new Thickness(1);
            b.CornerRadius = new CornerRadius(12); b.Padding = new Thickness(9, 3); b.Margin = new Thickness(0, 0, 6, 6);
            chips.Children.Add(b);
        }
        var field = Ui.Field(_accounts.GetValueOrDefault(site.Host, ""), site.AccountPrompt, s => _accounts[site.Host] = s, 260);
        field.FlowDirection = FlowDirection.LeftToRight;
        void AddAccount()
        {
            var raw = _accounts.GetValueOrDefault(site.Host, "").Trim();
            foreach (var part in raw.Split(new[] { ',', ' ', '،' }, StringSplitOptions.RemoveEmptyEntries))
            {
                var n = part.ToLowerInvariant();
                if (BlockListFile.Canonical(n) is string s && s.StartsWith(site.Host + "/")) n = s[(site.Host.Length + 1)..];
                n = n.Trim('/');
                if (n.Length == 0 || n.Contains('/')) continue;
                var p = site.AccountPattern(n);
                if (!_draft.Exceptions.Contains(p)) _draft.Exceptions.Add(p);
            }
            _accounts[site.Host] = "";
            Changed();
        }
        Ui.OnEnter(field, AddAccount);
        var extra = new WrapPanel();
        foreach (var e in _draft.Exceptions.Where(e => e.StartsWith(site.Host + "/") && !site.Chips.Any(c => c.Pattern == e)).ToList())
        {
            var b = Ui.Plain(Ui.H(4, Ui.Tip(Ui.T(ShortLink.Of(e), 12), e), Ui.Glyph("xmark", 9, Ui.Secondary)), () => { _draft.Exceptions.Remove(e); Changed(); }, L.T("إزالة"));
            b.Background = Ui.Tint(Ui.Green, 0.2); b.CornerRadius = new CornerRadius(12); b.Padding = new Thickness(8, 3); b.Margin = new Thickness(0, 0, 6, 6);
            b.FlowDirection = FlowDirection.LeftToRight;
            extra.Children.Add(b);
        }
        return Ui.Card(Ui.V(8, head, chips, Ui.H(6, field, Ui.Btn(L.T("اسمح به"), AddAccount, small: true)), extra), 12, 10);
    }
}

/// <summary>«القوالب»: every list as a card (icon, what it blocks at a glance, «ابدأ 50 د», «تعديل», «نسخة»), then the
/// ready-made templates not added yet.</summary>
public sealed class TemplatesPane : UserControl
{
    private static BlockEngine Engine => AppState.Shared.Engine;
    private readonly Action<Guid> _onEdit;
    private readonly Action<string> _onMessage;

    public TemplatesPane(Action<Guid> onEdit, Action<string> onMessage)
    {
        _onEdit = onEdit; _onMessage = onMessage;
        var ai = Ui.Btn(L.T("أنشئ قائمة بمساعدة الذكاء الاصطناعي"), () => MainWindow.Current.ShowPopup(new BlockListWizard(onEdit), 640));
        var v = Ui.V(14, Ui.Bar(new Control[] { Ui.Sec(L.T("اختر قائمة وابدأ التركيز بضغطة، أو اخترها عند بدء جلسة تركيز. القالب قائمة حظر عادية: عدّلها كما تشاء."), 13, wrap: true) }, new Control[] { ai }));
        if (Engine.Presets.Count > 0)
        {
            v.Children.Add(Ui.T(L.T("قوائمك"), 15, FontWeight.SemiBold));
            v.Children.Add(Grid(Engine.Presets.Select(b => Card(b, null))));
        }
        var ready = BlockTemplates.All.Where(t => !Engine.Presets.Any(b => b.Name == t.Name)).ToList();
        if (ready.Count > 0)
        {
            v.Children.Add(Ui.T(L.T("قوالب جاهزة"), 15, FontWeight.SemiBold));
            v.Children.Add(Grid(ready.Select(t => Card(t.List, t))));
        }
        v.Margin = new Thickness(24, 0, 24, 16);
        Content = Ui.Scroll(v);
    }

    private static Control Grid(IEnumerable<Control> cards)
    {
        var w = new WrapPanel();
        foreach (var c in cards) { c.Width = 320; c.Margin = new Thickness(0, 0, 12, 12); w.Children.Add(c); }
        return w;
    }

    public static string IconOf(string? sf) => sf switch
    {
        "doc.text" => "doc", "film" => "board", "magnifyingglass" => "search", "book" => "book", "brain.head.profile" or "brain" => "brain",
        _ => "hand",
    };

    private Control Card(BlockList b, BlockTemplates.Template? t)
    {
        var icon = new Border { Width = 36, Height = 36, CornerRadius = new CornerRadius(8), Background = Ui.Tint(Ui.Accent, 0.14), Child = Ui.Glyph(IconOf(b.Icon), 18, Ui.Accent) };
        ((Control)icon.Child).HorizontalAlignment = HorizontalAlignment.Center;
        var title = Ui.V(2, Ui.T(b.Name, 14, FontWeight.SemiBold), Ui.Sec(BlockSummary.What(b), 12));
        var head = Ui.Bar(new Control[] { icon, title }, new Control?[] { t != null ? Ui.Pill(L.T("جاهز"), Ui.Secondary) : null });
        var glance = new WrapPanel();
        foreach (var g in Glance(b))
            glance.Children.Add(new Border { Background = Ui.FillStrong, CornerRadius = new CornerRadius(10), Padding = new Thickness(7, 2), Margin = new Thickness(0, 0, 5, 5), Child = Ui.T(g, 11), FlowDirection = FlowDirection.LeftToRight });
        var start = Ui.Btn(L.T("ابدأ 50 د"), () =>
        {
            var id = Add(b, t);
            Engine.StartQuickFocus(50, id);
            AppState.Shared.Settings.QuickFocusPreset = id.ToString("D").ToUpperInvariant();
            AppState.Shared.Settings.Save();
            _onMessage(L.T("بدأ تركيز 50 دقيقة بقائمة «%@».", b.Name));
        }, prominent: true, small: true);
        var edit = Ui.Btn(L.T("تعديل"), () => _onEdit(Add(b, t)), small: true);
        var copy = Ui.Btn(L.T("نسخة"), () =>
        {
            var c = b.Clone(); c.Id = Guid.NewGuid(); c.Enabled = false; c.Lock = new BlockLock();
            var name = b.Name + L.T(" (نسخة)"); int n = 2;
            while (Engine.Blocks.Any(x => x.Name == name)) { name = b.Name + L.T(" (نسخة %lld)", n); n++; }
            c.Name = name;
            Engine.Blocks.Add(c); Engine.Save();
            _onEdit(c.Id);
        }, small: true);
        return Ui.Card(Ui.V(10, head, glance, Ui.H(8, start, edit, copy)), 12, 12);
    }

    /// <summary>What the list blocks, at a glance: up to 5 items, then «+N».</summary>
    private static List<string> Glance(BlockList b)
    {
        var items = new List<string>();
        if (b.BlocksAllWeb) items.Add(L.T("الإنترنت كله"));
        items.AddRange(b.Sites.Where(s => s != "*").Select(s => s.EndsWith("/$") ? s[..^2] : s));
        items.AddRange(b.Apps.Select(a => a.Name));
        if (b.Exceptions.Count > 0) items.Add(L.T("%lld مسموح", b.Exceptions.Count));
        var shown = items.Take(5).ToList();
        if (items.Count > 5) shown.Add($"+{items.Count - 5}");
        return shown;
    }

    /// <summary>A template becomes a real list the first time it is used.</summary>
    private static Guid Add(BlockList b, BlockTemplates.Template? t)
    {
        if (t == null) return b.Id;
        if (Engine.Presets.FirstOrDefault(x => x.Name == b.Name) is BlockList same) return same.Id;
        var n = b.Clone(); n.Id = Guid.NewGuid();
        Engine.Blocks.Add(n); Engine.Save();
        return n.Id;
    }
}

/// <summary>«أنشئ قائمة بمساعدة الذكاء الاصطناعي»: copy the prompt, then upload / drop / paste the file the AI wrote.
/// Waqti itself talks to no AI here.</summary>
public sealed class BlockListWizard : UserControl
{
    private readonly Action<Guid> _onCreated;
    private BlockListFile.Parsed? _parsed;
    private string? _error, _fileName;
    private bool _copied;

    public BlockListWizard(Action<Guid> onCreated)
    {
        _onCreated = onCreated;
        Padding = new Thickness(22);
        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DropEvent, async (_, e) =>
        {
#pragma warning disable CS0618 // Data.GetFiles is the Avalonia 11.2 API
            var f = e.Data.GetFiles()?.FirstOrDefault();
#pragma warning restore CS0618
            if (f?.TryGetLocalPath() is string p) await ReadFile(p);
        });
        Render();
    }

    private void Render()
    {
        var copy = Ui.Btn(_copied ? L.T("تم نسخ البرومبت") : L.T("نسخ البرومبت"), async () =>
        {
            if (TopLevel.GetTopLevel(this)?.Clipboard is { } clip) { await clip.SetTextAsync(BlockListFile.AiPrompt(L.Code)); _copied = true; Render(); }
        }, prominent: true);
        var step1 = Ui.Card(Ui.V(8, Ui.T(L.T("1 · انسخ البرومبت"), 14, FontWeight.SemiBold),
            Ui.H(8, copy, Ui.Btn(L.T("فتح Claude"), () => PrayerView.OpenUrl(PrayerWizard.ClaudeUrl)), Ui.Btn(L.T("فتح ChatGPT"), () => PrayerView.OpenUrl(PrayerWizard.ChatGptUrl)))), 12, 10);
        var drop = new Border
        {
            MinHeight = 100, CornerRadius = new CornerRadius(10), Background = Ui.Fill, BorderBrush = Ui.Line, BorderThickness = new Thickness(1.5),
            Child = Ui.V(8, Ui.Glyph("download", 20, Ui.Secondary), Ui.Sec(L.T("اسحب ملف .json وأفلته هنا")),
                Ui.H(8, Ui.Btn(L.T("ارفع الملف…"), () => _ = Choose(), prominent: true),
                    Ui.Btn(L.T("لصق الرد من الحافظة"), async () =>
                    {
                        if (TopLevel.GetTopLevel(this)?.Clipboard is { } clip) Read(await clip.GetTextAsync() ?? "", null);
                    }))),
            Padding = new Thickness(12),
        };
        foreach (var c in ((StackPanel)drop.Child).Children) c.HorizontalAlignment = HorizontalAlignment.Center;
        var step2 = Ui.V(8, Ui.T(L.T("2 · ارفع الملف"), 14, FontWeight.SemiBold), drop);
        if (_parsed is { } p)
        {
            var l = p.List;
            step2.Children.Add(Ui.T(L.T("«%@»: %lld محظور · %lld مسموح · %lld تطبيقات", l.Name, l.Sites.Count, l.Exceptions.Count + (l.AllowFromOutside ?? new()).Count, l.Apps.Count), 13, FontWeight.SemiBold, wrap: true));
            if (p.SkippedRules.Count > 0) step2.Children.Add(Ui.T(L.T("تُركت قواعد غير صالحة: %@", string.Join("، ", p.SkippedRules)), 12, FontWeight.Normal, Ui.Orange, wrap: true));
            if (p.MissingApps.Count > 0) step2.Children.Add(Ui.T(L.T("تطبيقات غير موجودة على هذا الجهاز: %@", string.Join("، ", p.MissingApps)), 12, FontWeight.Normal, Ui.Orange, wrap: true));
        }
        else if (_error != null)
        {
            step2.Children.Add(Ui.H(6, Ui.Glyph("xmark", 13, Ui.Red), Ui.T(L.T("لم يُقبل الملف"), 13, FontWeight.SemiBold, Ui.Red)));
            if (_fileName != null) step2.Children.Add(Ui.Caption(_fileName));
            step2.Children.Add(Ui.T(_error, 13, wrap: true));
            step2.Children.Add(Ui.Sec(L.T("انسخ هذه الرسالة إلى الذكاء الاصطناعي واطلب منه تصحيح الملف، ثم ارفعه مرة أخرى."), 12, wrap: true));
        }
        var trail = new List<Control?>();
        if (_parsed is { } pp)
        {
            var engine = AppState.Shared.Engine;
            bool exists = engine.Blocks.Any(b => b.Name == pp.List.Name && !BlockList.IsQuickFocus(b));
            trail.Add(Ui.Btn(exists ? L.T("تحديث «%@»", pp.List.Name) : L.T("إنشاء «%@»", pp.List.Name), () =>
            {
                var id = BlockListFile.Apply(pp, engine.Blocks);
                engine.Save();
                MainWindow.Current.ClosePopup();
                if (engine.LastRefusal == null) _onCreated(id);
            }, prominent: true));
        }
        Content = Ui.V(14,
            Ui.Heading(L.T("أنشئ قائمة بمساعدة الذكاء الاصطناعي"), 20),
            Ui.Sec(L.T("انسخ البرومبت والصقه في Claude أو ChatGPT أو أي ذكاء اصطناعي. سيسألك عن مهمتك وما تحتاجه وما يشتّتك، ثم يعطيك ملفًا واحدًا ترفعه هنا. لا يتصل وقتي بأي ذكاء اصطناعي."), 13, wrap: true),
            step1, Ui.Card(step2, 12, 10),
            Ui.Bar(new Control[] { Ui.Btn(L.T("إغلاق"), () => MainWindow.Current.ClosePopup()) }, trail));
    }

    private void Read(string text, string? file)
    {
        _fileName = file;
        try { _parsed = BlockListFile.Parse(text, FindApp); _error = null; }
        catch (BlockListFile.Failure f) { _parsed = null; _error = f.Message; }
        catch (Exception e) { _parsed = null; _error = e.Message; }
        Render();
    }

    /// <summary>A program name from the file → its exe among the installed programs.</summary>
    private static string? FindApp(string name)
    {
        var n = name.Trim();
        if (n.Length == 0) return null;
        var all = InstalledApps.All();
        return all.FirstOrDefault(a => string.Equals(a.Name, n, StringComparison.CurrentCultureIgnoreCase))?.Exe
            ?? all.FirstOrDefault(a => string.Equals(Path.GetFileNameWithoutExtension(a.Exe), n, StringComparison.OrdinalIgnoreCase))?.Exe;
    }

    private async Task ReadFile(string path)
    {
        try { Read(await File.ReadAllTextAsync(path), Path.GetFileName(path)); }
        catch (Exception e) { _error = e.Message; _parsed = null; Render(); }
    }

    private async Task Choose()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        try
        {
            var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                FileTypeFilter = new[] { new FilePickerFileType("JSON") { Patterns = new[] { "*.json", "*.txt" } } },
            });
            if (files.FirstOrDefault()?.TryGetLocalPath() is string p) await ReadFile(p);
        }
        catch { }
    }
}

/// <summary>How to install the browser extension (load unpacked from the folder Waqti writes).</summary>
public sealed class ExtensionHelp : UserControl
{
    private string? _copied;

    public ExtensionHelp()
    {
        Padding = new Thickness(22);
        Render();
    }

    private void Render()
    {
        bool on = ExtensionBridge.Installed(AppState.Shared.Settings);
        Control Step(int n, string text, Control? extra = null)
        {
            var num = new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(11), Background = Ui.Tint(Ui.Accent, 0.2),
                Child = new TextBlock { Text = n.ToString(), FontSize = 12, FontWeight = FontWeight.Bold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Foreground = Ui.Primary } };
            num.VerticalAlignment = VerticalAlignment.Top;
            var row = new DockPanel();
            DockPanel.SetDock(num, Dock.Left); num.Margin = new Thickness(0, 0, 10, 0);
            row.Children.Add(num);
            row.Children.Add(Ui.V(6, Ui.T(text, 13, wrap: true), extra));
            return row;
        }
        var addresses = Ui.H(6);
        foreach (var a in new[] { "chrome://extensions", "edge://extensions", "brave://extensions" })
            addresses.Children.Add(Ui.Btn((_copied == a ? "✓ " : "") + a, async () =>
            {
                if (TopLevel.GetTopLevel(this)?.Clipboard is { } clip) { await clip.SetTextAsync(a); _copied = a; Render(); }
            }, small: true));
        addresses.FlowDirection = FlowDirection.LeftToRight;
        var folder = Ui.Caption(ExtensionBridge.Folder);
        folder.FlowDirection = FlowDirection.LeftToRight;
        var done = Ui.Bar(Array.Empty<Control>(), new Control[] { Ui.Btn(L.T("تم"), () => MainWindow.Current.ClosePopup(), prominent: true) });
        var head = new Control[]
        {
            Ui.Heading(L.T("تثبيت إضافة المتصفح"), 20),
            Ui.Sec(L.T("إضافة مجانية تعمل على هذا الجهاز فقط: تقرأ قواعد الحظر من وقتي عبر 127.0.0.1، ولا ترسل أي شيء إلى الإنترنت. تعمل في Brave وChrome وEdge."), 13, wrap: true),
            Ui.H(6, Ui.Glyph(on ? "checkmark.circle" : "info", 14, on ? Ui.Green : Ui.Secondary), Ui.T(on ? L.T("الإضافة متصلة بوقتي.") : L.T("الإضافة غير متصلة بعد."), 13)),
        };
        // After the Chrome Web Store approves the extension (ExtensionBridgeProtocol.StoreId filled): the store link.
        if (Waqti.Core.Blocking.ExtensionBridgeProtocol.StoreUrl is string store)
        {
            Content = Ui.V(14, head[0], head[1], head[2],
                Step(1, L.T("افتح صفحة «وقتي» في Chrome Web Store (تعمل في Chrome وBrave وEdge)."), Ui.Btn(L.T("افتح متجر Chrome"), () =>
                {
                    try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(store) { UseShellExecute = true }); } catch { }
                }, prominent: true, small: true)),
                Step(2, L.T("اضغط «إضافة إلى Chrome» (Add to Chrome) ثم «إضافة الإضافة».")),
                Step(3, L.T("أبقِ وقتي مفتوحًا. تتحدّث الإضافة وحدها من المتجر.")),
                done);
            return;
        }
        Content = Ui.V(14, head[0], head[1], head[2],
            Step(1, L.T("أظهر مجلد الإضافة في مستكشف الملفات."), Ui.V(4, Ui.Btn(L.T("أظهر مجلد الإضافة"), () => { ExtensionBridge.CopyFolder(); BlockEditor.OpenFolder(ExtensionBridge.Folder); }, small: true), folder)),
            Step(2, L.T("افتح صفحة الإضافات في متصفحك: الصق العنوان في شريط العناوين."), addresses),
            Step(3, L.T("فعّل «وضع المطوّر» (Developer mode) أعلى الصفحة.")),
            Step(4, L.T("اضغط «تحميل غير مُعبّأ» (Load unpacked) واختر مجلد browser-extension الذي فتحته في الخطوة 1.")),
            Step(5, L.T("أبقِ وقتي مفتوحًا. بعد كل تحديث لوقتي اضغط زر إعادة التحميل ↻ على بطاقة الإضافة.")),
            done);
    }
}
