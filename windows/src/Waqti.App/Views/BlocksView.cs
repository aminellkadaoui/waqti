using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Cold Turkey-style Blocks screen: one card per block that reads like a sentence (name · switch / sites ·
/// schedule · break · lock · prayer); each part opens its own sheet.</summary>
public sealed class BlocksView : Screen
{
    private int _tab;
    private readonly HashSet<Guid> _unlocked = new();
    private string? _alert;
    private BlockEngine Engine => S.Engine;

    public override void OnPulse(int tick) { if (tick % 5 == 0) Render(); }

    protected override Control Build()
    {
        var root = new DockPanel();
        var top = Ui.V(0);
        var bar = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("الحظر")) },
            new Control[] { Ui.Segmented(new[] { L.T("المواقع والتطبيقات"), L.T("تجميد الجهاز") }, _tab, i => { _tab = i; Render(); }, 280),
                            Ui.Btn("+ " + L.T("حظر جديد"), AddBlock) });
        bar.Margin = new Thickness(16, 14, 16, 10);
        top.Children.Add(bar);
        if (!S.ServiceInstalled) top.Children.Add(ServiceBanner());
        if (_alert != null)
            top.Children.Add(new Border
            {
                Background = Ui.Tint(Ui.Accent, 0.12), Padding = new Thickness(10),
                Child = Ui.Bar(new Control[] { Ui.T(_alert, 13, wrap: true) }, new Control[] { Ui.Btn(L.T("حسنًا"), () => { _alert = null; Render(); }, small: true) }),
            });
        DockPanel.SetDock(top, Dock.Top);
        root.Children.Add(top);
        var footer = Footer();
        DockPanel.SetDock(footer, Dock.Bottom);
        root.Children.Add(footer);
        root.Children.Add(_tab == 0 ? BlockListPane() : FreezePane());
        return root;
    }

    // MARK: List

    private Control BlockListPane()
    {
        var v = Ui.V(10);
        v.Margin = new Thickness(16);
        if (Engine.Blocks.Count == 0)
            v.Children.Add(Ui.Empty(L.T("لا يوجد لديك أي حظر"), L.T("أنشئ أول حظر: ضع فيه المواقع والتطبيقات التي تشتّتك، وحدّد متى يعمل."), "✋",
                Ui.Btn(L.T("حظر جديد"), AddBlock, prominent: true)));
        // Blocks that are on go to the top, like Cold Turkey.
        foreach (var b in Engine.Blocks.OrderBy(b => b.Enabled ? 0 : 1).ThenBy(b => b.Name, StringComparer.CurrentCulture))
            v.Children.Add(Card(b));
        if (Engine.Blocks.Count > 0)
            v.Children.Add(Ui.Plain(Ui.H(6, Ui.Glyph("⊕", 14, Ui.Accent), Ui.T(L.T("إضافة حظر جديد"), 13, FontWeight.Normal, Ui.Accent)), AddBlock));
        return Ui.Scroll(v);
    }

    private Control Card(BlockList b)
    {
        bool live = Engine.Active.Any(a => a.Id == b.Id);
        var status = live ? Ui.Pill(L.T("يعمل الآن"), Ui.Green) : b.Enabled ? (Control)Ui.Caption(L.T("في انتظار وقته")) : null;
        var head = Ui.Bar(new Control?[] { Ui.Headline(b.Name), status },
            new Control?[] { b.Lock.Kind != LockKind.None && b.Enabled ? Ui.Glyph("🔒", 12) : null, Ui.Switch(b.Enabled, on => SetEnabled(b, on)) });
        var chips = new WrapPanel();
        chips.Children.Add(Chip("🌐", WhatLabel(b), () => Open(b, () => new BlockEditorSheet(b.Id, Done), 560)));
        chips.Children.Add(Chip(b.Schedule.Mode == ScheduleMode.Calendar ? "▦" : "◷", b.Schedule.Label, () => Open(b, () => new ScheduleSheet(b.Id, Done), 780)));
        chips.Children.Add(Chip("☕", b.BreakRule.Label, () => Open(b, () => new BreakSheet(b.Id, Done), 480)));
        chips.Children.Add(Chip(b.Lock.Kind == LockKind.None ? "🔓" : "🔒", b.Lock.Label, () => Open(b, () => new LockSheet(b.Id, Done), 600)));
        chips.Children.Add(Chip("☾", b.PrayerPauseMinutes > 0 ? L.T("يتوقف %lld د عند الأذان", b.PrayerPauseMinutes) : L.T("يستمر وقت الصلاة"), () => Open(b, () => new BreakSheet(b.Id, Done), 480)));
        var body = Ui.V(8, head, chips);
        var stripe = new Border { Width = 3, CornerRadius = new CornerRadius(2), Background = b.Enabled ? (live ? Ui.Green : Ui.Alpha("#EBEBF5", 0.25)) : Brushes.Transparent };
        var d = new DockPanel();
        DockPanel.SetDock(stripe, Dock.Left);
        body.Margin = new Thickness(10, 0, 0, 0);
        d.Children.Add(stripe); d.Children.Add(body);
        var card = Ui.Card(d, 12);
        var menu = new ContextMenu();
        menu.Items.Add(Ui.Item(L.T("تعديل الاسم والمحتوى…"), () => Open(b, () => new BlockEditorSheet(b.Id, Done), 560)));
        menu.Items.Add(Ui.Item(L.T("نسخ"), () =>
        {
            var c = b.Clone(); c.Id = Guid.NewGuid(); c.Name += L.T(" (نسخة)"); c.Enabled = false; c.Lock = new BlockLock();
            Engine.Blocks.Add(c); Engine.Save(); Render();
        }));
        menu.Items.Add(new Separator());
        menu.Items.Add(Ui.Item(L.T("حذف"), () => { if (EnsureEditable(b)) { Engine.Blocks.RemoveAll(x => x.Id == b.Id); Engine.Save(); Render(); } }));
        card.ContextMenu = menu;
        return card;
    }

    private static Control Chip(string glyph, string text, Action action)
    {
        var b = Ui.Plain(Ui.H(5, Ui.Glyph(glyph, 12), Ui.T(text, 12)), action);
        b.Background = Ui.Alpha("#FFFFFF", 0.08);
        b.CornerRadius = new CornerRadius(6);
        b.Padding = new Thickness(8, 3);
        b.Margin = new Thickness(0, 0, 6, 6);
        return b;
    }

    private static string WhatLabel(BlockList b)
    {
        if (b.Sites.Count == 0 && b.Apps.Count == 0) return L.T("فارغ: أضف مواقع وتطبيقات");
        var parts = new List<string>();
        if (b.Sites.Count > 0) parts.Add(L.T("%lld مواقع", b.Sites.Count));
        if (b.Apps.Count > 0) parts.Add(L.T("%lld تطبيقات", b.Apps.Count));
        return string.Join(" · ", parts);
    }

    private void Done() { MainWindow.Current.ClosePopup(); Render(); }

    // MARK: Locks

    private bool EnsureEditable(BlockList b)
    {
        if (_unlocked.Contains(b.Id)) return true;
        var st = Engine.LockStateOf(b);
        switch (st.State)
        {
            case LockState.Free: return true;
            case LockState.NeedsText:
                Main.ShowPopup(new UnlockSheet(b.Id, () => { _unlocked.Add(b.Id); Render(); }), 560);
                return false;
            default:
                if (b.Lock.Kind == LockKind.Delay && b.Lock.UnlockRequestedAt == null)
                {
                    Engine.RequestDelayUnlock(b.Id);
                    _alert = L.T("طلبت فتح القفل. يمكنك تعديل «%@» بعد %lld دقيقة.", b.Name, b.Lock.DelayMinutes);
                }
                else _alert = L.T("«%@» مقفل. %@", b.Name, st.Reason);
                Render();
                return false;
        }
    }

    /// <summary>Adding things (stricter) is always allowed; the sheets check again before loosening.</summary>
    private void Open(BlockList b, Func<Control> sheet, double width)
    {
        if (!EnsureEditable(b)) return;
        Main.ShowPopup(sheet(), width);
    }

    private void SetEnabled(BlockList b, bool on)
    {
        if (on)
        {
            b.Enabled = true;
            if (b.Lock.Kind != LockKind.None) b.Lock.LockedAt = DateTime.Now;
            Engine.Save();
        }
        else if (EnsureEditable(b))
        {
            b.Enabled = false;
            b.Lock.UnlockRequestedAt = null;
            _unlocked.Remove(b.Id);
            Engine.Save();
        }
        Engine.Tick(DateTime.Now);
        Render();
    }

    private void AddBlock()
    {
        string name = L.T("حظر جديد"); int n = 2;
        while (Engine.Blocks.Any(x => x.Name == name)) { name = L.T("حظر جديد %lld", n); n++; }
        var b = BlockList.New(name);
        Engine.Blocks.Add(b);
        Engine.Save();
        Render();
        Main.ShowPopup(new BlockEditorSheet(b.Id, Done), 560);
    }

    // MARK: Banner + footer

    private Control ServiceBanner()
    {
        var install = Ui.Btn(L.T("تثبيت خدمة الحظر"), async () =>
        {
            await S.Service.InstallAsync();
            await Task.Run(S.RefreshServiceState);
            Render();
        });
        install.IsEnabled = OperatingSystem.IsWindows();
        return new Border
        {
            Background = Ui.Tint(Ui.Orange, 0.12), Padding = new Thickness(10),
            Child = Ui.Bar(new Control[] { Ui.Glyph("⛨", 14, Ui.Orange), Ui.T(L.T("تُحظر البرامج الآن. أما المواقع فتحتاج إلى «خدمة الحظر»، ويطلب تثبيتها موافقة المسؤول (UAC) مرة واحدة."), 13, wrap: true) },
                new Control[] { install }),
        };
    }

    private Control Footer()
    {
        bool inst = S.ServiceInstalled;
        var lead = new List<Control?>
        {
            Ui.T((inst ? "⛨ " : "⊘ ") + (inst ? L.T("خدمة الحظر: مثبّتة") : L.T("خدمة الحظر: غير مثبّتة")), 12, FontWeight.Normal, inst ? Ui.Green : Ui.Orange),
            Ui.Caption("🔒 " + (Engine.Blocks.Any(b => b.Enabled && b.Lock.Kind != LockKind.None) ? L.T("يوجد قفل فعّال") : L.T("لا يوجد قفل"))),
        };
        if (inst)
            lead.Add(Ui.Link(L.T("إزالة الخدمة"), async () => { await S.Service.UninstallAsync(); await Task.Run(S.RefreshServiceState); Render(); }));
        var trail = new List<Control?> { Ui.Caption(L.T("محاولات فتح المحظور اليوم: %lld", Engine.AttemptsToday)) };
        if (S.Service.Message != null) trail.Add(Ui.Caption(S.Service.Message));
        var bar = Ui.Bar(lead, trail, 14);
        bar.Margin = new Thickness(16, 8);
        return Ui.V(0, Ui.Separator(), bar);
    }

    // MARK: Freeze (Frozen Turkey)

    private int _freezeMinutes = 30;

    private Control FreezePane()
    {
        var st = S.Settings;
        var mins = new[] { 5, 10, 15, 30, 45, 60, 90, 120 };
        var pf = new[] { 0, 5, 10, 15, 20 };
        var v = Ui.V(16,
            Ui.Section(L.T("جمّد الجهاز الآن"),
                Ui.Sec(L.T("يغطي الشاشة كلها بعدّ تنازلي، ولا يمكنك استخدام الجهاز حتى ينتهي الوقت. مفيد عندما تريد إجبار نفسك على الابتعاد عن المكتب."), 13, wrap: true),
                Ui.FormRow(L.T("المدة"), Ui.Combo(mins.Select(m => L.T("%lld دقيقة", m)).ToList(), Array.IndexOf(mins, _freezeMinutes), i => { _freezeMinutes = mins[i]; Render(); }, 160)),
                Ui.Btn(L.T("جمّد الجهاز %lld دقيقة", _freezeMinutes), () => Main.ShowPopup(Confirm(
                    L.T("تجميد الجهاز %lld دقيقة؟", _freezeMinutes), L.T("لا يمكنك إيقافه قبل انتهاء الوقت."), L.T("جمّد"),
                    () => { S.FreezeFor(_freezeMinutes); Render(); }), 420), prominent: true),
                st.FreezeUntil is DateTime u && u > DateTime.Now ? Ui.T(L.T("مجمّد حتى %@", Format.Clock(u))) : null),
            Ui.Section(L.T("عند الأذان"),
                Ui.FormRow(L.T("جمّد الشاشة عند كل أذان"), Ui.Combo(pf.Select(m => m == 0 ? L.T("لا") : L.T("%lld دقائق", m)).ToList(), Math.Max(0, Array.IndexOf(pf, st.PrayerFreezeMinutes)),
                    i => { st.PrayerFreezeMinutes = pf[i]; st.Save(); }, 160)),
                Ui.Caption(L.T("تُغطّى الشاشة عند وقت كل صلاة من ملف الأوقاف، لتقوم إلى الصلاة."), wrap: true)));
        v.Margin = new Thickness(16);
        v.MaxWidth = 700;
        v.HorizontalAlignment = HorizontalAlignment.Left;
        return Ui.Scroll(v);
    }

    public static Control Confirm(string title, string message, string action, Action yes)
    {
        var v = Ui.V(14, Ui.Heading(title, 18), Ui.Sec(message, 13, wrap: true),
            Ui.Bar(new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()) },
                   new Control[] { Ui.Btn(action, () => { MainWindow.Current.ClosePopup(); yes(); }, prominent: true) }));
        v.Margin = new Thickness(20);
        return v;
    }
}

// MARK: - Sheets

/// <summary>Common sheet frame: a question as title, content, "close without saving / save" footer.</summary>
public abstract class BlockSheet : UserControl
{
    protected static AppState S => AppState.Shared;
    protected readonly Guid BlockId;
    private readonly Action _done;
    protected BlockList? Block => S.Engine.Blocks.FirstOrDefault(b => b.Id == BlockId);

    protected BlockSheet(Guid id, Action done) { BlockId = id; _done = done; Padding = new Thickness(20); }

    protected void Frame(string title, Control content, string? saveTitle = null, bool canSave = true)
    {
        var save = Ui.Btn(saveTitle ?? L.T("حفظ"), () => { Save(); S.Engine.Save(); S.Engine.Tick(DateTime.Now); _done(); }, prominent: true);
        save.IsEnabled = canSave;
        var t = Ui.Heading(title, 20);
        t.HorizontalAlignment = HorizontalAlignment.Center;
        Content = Ui.V(14, t, content,
            Ui.Bar(new Control[] { Ui.Btn(L.T("إغلاق بدون حفظ"), () => MainWindow.Current.ClosePopup()) }, new Control[] { save }));
    }

    protected abstract void Save();
}

public sealed class BlockEditorSheet : BlockSheet
{
    private string _name;
    private readonly List<string> _sites, _exceptions;
    private readonly List<BlockedApp> _apps;
    private int _tab;
    private string _input = "";
    private readonly HashSet<string> _selection = new();

    public BlockEditorSheet(Guid id, Action done) : base(id, done)
    {
        var b = Block!;
        _name = b.Name; _sites = b.Sites.ToList(); _exceptions = b.Exceptions.ToList(); _apps = b.Apps.ToList();
        Render();
    }

    private List<string> CurrentList => _tab == 0 ? _sites : _exceptions;

    private void Render()
    {
        var name = Ui.Field(_name, L.T("اسم الحظر"), s => _name = s, 300);
        name.HorizontalAlignment = HorizontalAlignment.Center;
        var tabs = Ui.Segmented(new[] { L.T("المواقع"), L.T("الاستثناءات"), L.T("التطبيقات") }, _tab, i => { _tab = i; _selection.Clear(); Render(); }, 320);
        tabs.HorizontalAlignment = HorizontalAlignment.Center;
        Frame(L.T("ماذا يحظر «%@»؟", _name), Ui.V(12, name, tabs, _tab < 2 ? SitesPane() : AppsPane()));
    }

    private Control SitesPane()
    {
        var input = Ui.OnEnter(Ui.Field(_input, _tab == 0 ? L.T("اكتب موقعًا واضغط Enter، مثل instagram.com أو youtube.com/shorts") : L.T("موقع يبقى مفتوحًا، مثل youtube.com/@channel"), s => _input = s), Add);
        var row = new DockPanel();
        var buttons = Ui.H(6, Ui.Btn(L.T("إضافة"), Add),
            _tab == 0 ? Ui.MenuButton(Ui.H(4, Ui.T(L.T("استيراد")), Ui.Glyph("▾", 11)), m =>
            {
                foreach (var (cat, sites) in SiteCategories.All)
                    m.Items.Add(Ui.Item(cat, () => { foreach (var s in sites) if (!_sites.Contains(s)) _sites.Add(s); Render(); }));
            }) : null);
        DockPanel.SetDock(buttons, Dock.Right);
        buttons.Margin = new Thickness(6, 0, 0, 0);
        row.Children.Add(buttons); row.Children.Add(input);
        var list = Ui.V(2);
        foreach (var s in CurrentList)
        {
            var site = s;
            bool on = _selection.Contains(s);
            var b = Ui.Plain(Ui.H(8, Ui.Glyph(s.Contains('/') ? "🔗" : "🌐", 12), Ui.T(s)), () => { if (!_selection.Remove(site)) _selection.Add(site); Render(); });
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            b.Background = on ? Ui.Tint(Ui.Accent, 0.25) : Brushes.Transparent;
            list.Children.Add(b);
        }
        var box = new Border { Background = Ui.Alpha("#000000", 0.2), CornerRadius = new CornerRadius(6), Height = 240, Child = Ui.Scroll(list), Padding = new Thickness(4) };
        var del = Ui.Btn(L.T("حذف المحدد"), () => { CurrentList.RemoveAll(_selection.Contains); _selection.Clear(); Render(); });
        del.IsEnabled = _selection.Count > 0;
        return Ui.V(8, row, box, Ui.Bar(new Control[] { del },
            new Control[] { Ui.Caption(_tab == 0 ? L.T("يُحظر الموقع مع كل صفحاته. الرابط الذي فيه مسار (مثل /shorts) يحتاج إلى إضافة المتصفح.") : L.T("تعمل الاستثناءات مع إضافة المتصفح."), wrap: true) }));
    }

    private void Add()
    {
        foreach (var part in _input.Split(new[] { ',', ' ', '\n' }, StringSplitOptions.RemoveEmptyEntries))
            if (Sites.Normalize(part) is string s && !CurrentList.Contains(s)) CurrentList.Add(s);
        _input = "";
        Render();
    }

    private Control AppsPane()
    {
        var pick = Ui.Btn(L.T("إضافة تطبيق…"), () => _ = PickApps());
        var running = Ui.MenuButton(Ui.H(4, Ui.T(L.T("من البرامج المستخدمة مؤخرًا")), Ui.Glyph("▾", 11)), m =>
        {
            foreach (var r in ActivitySummary.Applications(S.Events(DateTime.Now.AddDays(-7), DateTime.Now)).Take(20))
            {
                var row = r;
                if (row.BundleId == null || _apps.Any(a => a.BundleId == row.BundleId)) continue;
                m.Items.Add(Ui.Item(row.Title, () => { _apps.Add(new BlockedApp { BundleId = row.BundleId, Name = row.Title }); Render(); }));
            }
        });
        var list = Ui.V(2);
        foreach (var a in _apps)
        {
            var id = a.BundleId;
            bool on = _selection.Contains(id);
            var b = Ui.Plain(Ui.H(8, Ui.AppIcon(a.BundleId, 18), Ui.T(a.Name), Ui.Caption(a.BundleId)), () => { if (!_selection.Remove(id)) _selection.Add(id); Render(); });
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            b.Background = on ? Ui.Tint(Ui.Accent, 0.25) : Brushes.Transparent;
            list.Children.Add(b);
        }
        var box = new Border { Background = Ui.Alpha("#000000", 0.2), CornerRadius = new CornerRadius(6), Height = 260, Child = Ui.Scroll(list), Padding = new Thickness(4) };
        var del = Ui.Btn(L.T("حذف المحدد"), () => { _apps.RemoveAll(a => _selection.Contains(a.BundleId)); _selection.Clear(); Render(); });
        del.IsEnabled = _selection.Count > 0;
        return Ui.V(8, Ui.Bar(new Control[] { pick, running }, new Control[] { Ui.Caption(L.T("يُغلق التطبيق المحظور بمجرد فتحه.")) }), box, del);
    }

    private async Task PickApps()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            AllowMultiple = true,
            FileTypeFilter = new[] { new FilePickerFileType(L.T("البرامج")) { Patterns = new[] { "*.exe", "*.lnk" } } },
        });
        foreach (var f in files)
        {
            var path = f.TryGetLocalPath() ?? f.Name;
            var exe = Path.GetFileName(path).ToLowerInvariant();
            if (exe.EndsWith(".lnk")) exe = Path.GetFileNameWithoutExtension(exe) + ".exe";   // best effort for shortcuts
            if (_apps.Any(a => a.BundleId == exe)) continue;
            string name;
            try { name = FileVersionInfo.GetVersionInfo(path).FileDescription ?? ""; } catch { name = ""; }
            if (string.IsNullOrWhiteSpace(name)) name = Path.GetFileNameWithoutExtension(path);
            if (File.Exists(path) && path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) Icons.RememberExe(exe, path);
            _apps.Add(new BlockedApp { BundleId = exe, Name = name });
        }
        Render();
    }

    protected override void Save()
    {
        var b = Block;
        if (b == null) return;
        b.Name = _name.Trim().Length == 0 ? L.T("حظر") : _name.Trim();
        b.Sites = _sites; b.Exceptions = _exceptions; b.Apps = _apps;
    }
}

public sealed class ScheduleSheet : BlockSheet
{
    private ScheduleMode _mode;
    private readonly HashSet<WeekCell> _cells;
    private readonly List<string> _calendarIds;
    private int _addDay;                 // 0 = every day, 8 = Sunday–Thursday, else weekday 1…7
    private TimeSpan _from = TimeSpan.FromHours(9), _to = TimeSpan.FromHours(12);

    public ScheduleSheet(Guid id, Action done) : base(id, done)
    {
        var b = Block!;
        _mode = b.Schedule.Mode; _cells = b.Schedule.Cells; _calendarIds = b.Schedule.CalendarIds.ToList();
        Render();
    }

    private void Render()
    {
        var b = Block!;
        var modes = Ui.Segmented(new[] { L.T("دائم"), L.T("جدول أسبوعي"), L.T("من التقويم") }, (int)_mode, i => { _mode = (ScheduleMode)i; Render(); }, 340);
        modes.HorizontalAlignment = HorizontalAlignment.Center;
        Control body = _mode switch
        {
            ScheduleMode.Always => Ui.Empty(L.T("يعمل طوال مدة تفعيله"), L.T("من لحظة تشغيله حتى تُوقفه (إن سمح القفل بذلك)."), "∞"),
            ScheduleMode.Weekly => Weekly(),
            _ => CalendarPicker(),
        };
        Frame(L.T("متى يعمل حظر «%@»؟", b.Name), Ui.V(12, modes, body));
    }

    private Control Weekly()
    {
        var ghosts = S.Engine.Blocks.Where(x => x.Id != BlockId && x.Enabled && x.Schedule.Mode == ScheduleMode.Weekly)
            .Select(x => (x.Schedule.Cells, Ui.Secondary)).ToList();
        var lines = S.Prayers.Occurrences().Where(o => o.Date.Date == DateTime.Today).Select(o => (o.Prayer.LocalizedName(), o.Date.Hour * 60 + o.Date.Minute)).ToList();
        var grid = new WeekGrid(_cells) { Ghosts = ghosts, PrayerLines = lines, Editable = true, HourH = 15 };
        var days = new List<string> { L.T("كل يوم"), L.T("الأحد–الخميس") };
        days.AddRange(WeekGrid.DayNames);
        var from = new TimePicker { SelectedTime = _from, ClockIdentifier = "24HourClock", MinuteIncrement = 15 };
        from.SelectedTimeChanged += (_, _) => { if (from.SelectedTime is TimeSpan t) _from = t; };
        var to = new TimePicker { SelectedTime = _to, ClockIdentifier = "24HourClock", MinuteIncrement = 15 };
        to.SelectedTimeChanged += (_, _) => { if (to.SelectedTime is TimeSpan t) _to = t; };
        var addRow = Ui.H(8,
            Ui.Sec(L.T("أضف وقتًا")),
            Ui.Combo(days, _addDay == 0 ? 0 : _addDay == 8 ? 1 : _addDay + 1, i => _addDay = i == 0 ? 0 : i == 1 ? 8 : i - 1, 150),
            Ui.Sec(L.T("من")), from, Ui.Sec(L.T("إلى")), to,
            Ui.Btn(L.T("إضافة"), () =>
            {
                int a = (int)_from.TotalMinutes / 15 * 15, bEnd = (int)_to.TotalMinutes / 15 * 15;
                var dayList = _addDay == 0 ? Enumerable.Range(1, 7) : _addDay == 8 ? Enumerable.Range(1, 5) : new[] { _addDay };
                foreach (var d in dayList) for (int m = a; m < (bEnd > a ? bEnd : 1440); m += 15) _cells.Add(new WeekCell(d, m));
                grid.Refresh();
            }, small: true));
        var copy = Ui.H(8,
            Ui.Btn(L.T("نسخ الأحد إلى كل الأيام"), () => { CopySunday(Enumerable.Range(1, 7), keepWeekend: false); grid.Refresh(); }, small: true),
            Ui.Btn(L.T("نسخ الأحد إلى أيام الأسبوع (دون الجمعة والسبت)"), () => { CopySunday(Enumerable.Range(1, 5), keepWeekend: true); grid.Refresh(); }, small: true));
        var clear = Ui.Btn(L.T("مسح الكل"), () => { _cells.Clear(); grid.Refresh(); }, small: true);
        return Ui.V(10,
            Ui.Caption(L.T("اسحب على الشبكة لتلوين أوقات الحظر، واسحب على الملوّن لمسحه. الخانات الباهتة حظر آخر، والخط البرتقالي وقت الصلاة."), wrap: true),
            new Border { Child = grid, Height = 22 + 24 * 15 + 6 },
            new ScrollViewer { Content = addRow, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Auto },
            Ui.Bar(new Control[] { copy }, new Control[] { clear }));
    }

    private void CopySunday(IEnumerable<int> days, bool keepWeekend)
    {
        var sunday = _cells.Where(c => c.Weekday == 1).Select(c => c.Minute).ToList();
        var keep = keepWeekend ? _cells.Where(c => c.Weekday == 6 || c.Weekday == 7).ToList() : new List<WeekCell>();
        _cells.Clear();
        foreach (var c in keep) _cells.Add(c);
        foreach (var d in days) foreach (var m in sunday) _cells.Add(new WeekCell(d, m));
    }

    private Control CalendarPicker()
    {
        if (!S.Calendar.HasFeeds)
            return Ui.V(10, Ui.Sec(L.T("أضف تقويمك برابط iCal من شاشة «التقويم» أولًا."), 13, wrap: true),
                Ui.Btn(L.T("فتح التقويم"), () => { MainWindow.Current.ClosePopup(); MainWindow.Current.Select(AppSection.Schedule); }));
        var v = Ui.V(8, Ui.Caption(L.T("يعمل الحظر ما دام هناك حدث جارٍ في التقاويم التي تختارها، وينتهي بانتهاء الحدث. وإذا أجّلت الحدث، يتأجل الحظر معه."), wrap: true));
        foreach (var f in S.Calendar.Feeds)
        {
            var id = f.Id;
            var c = new CheckBox { IsChecked = _calendarIds.Contains(id), Content = Ui.H(6, Ui.Dot(Ui.Hex(f.Color), 10), Ui.T(f.Name)) };
            c.Click += (_, _) => { if (c.IsChecked == true) { if (!_calendarIds.Contains(id)) _calendarIds.Add(id); } else _calendarIds.Remove(id); };
            v.Children.Add(c);
        }
        return v;
    }

    protected override void Save()
    {
        var b = Block;
        if (b == null) return;
        b.Schedule = new BlockSchedule { Mode = _mode, Slots = BlockSchedule.Merged(_cells), CalendarIds = _calendarIds };
    }
}

public sealed class BreakSheet : BlockSheet
{
    private readonly BreakRule _rule;
    private int _pause;

    public BreakSheet(Guid id, Action done) : base(id, done)
    {
        var b = Block!;
        _rule = new BreakRule { Kind = b.BreakRule.Kind, WorkMinutes = b.BreakRule.WorkMinutes, RestMinutes = b.BreakRule.RestMinutes, AllowanceMinutes = b.BreakRule.AllowanceMinutes };
        _pause = b.PrayerPauseMinutes;
        Render();
    }

    private void Render()
    {
        var kinds = Ui.Segmented(new[] { L.T("بدون"), L.T("بومودورو"), L.T("وقت مسموح") }, (int)_rule.Kind, i => { _rule.Kind = (BreakKind)i; Render(); }, 320);
        kinds.HorizontalAlignment = HorizontalAlignment.Center;
        Control body = _rule.Kind switch
        {
            BreakKind.None => Ui.Sec(L.T("يعمل الحظر دون توقف طوال وقته.")),
            BreakKind.Pomodoro => Ui.V(10,
                Ui.Stepper(() => L.T("عمل %lld دقيقة", _rule.WorkMinutes), _rule.WorkMinutes, 5, 180, 5, n => _rule.WorkMinutes = n),
                Ui.Stepper(() => L.T("استراحة %lld دقيقة", _rule.RestMinutes), _rule.RestMinutes, 1, 60, 1, n => _rule.RestMinutes = n),
                Ui.Sec(L.T("يبدأ بالعمل. يتوقف الحظر أثناء الاستراحة، ثم يعود تلقائيًا."), 13, wrap: true)),
            _ => Ui.V(10,
                Ui.Stepper(() => L.T("مسموح %lld دقيقة في اليوم", _rule.AllowanceMinutes), _rule.AllowanceMinutes, 5, 240, 5, n => _rule.AllowanceMinutes = n),
                Ui.Sec(L.T("يمكنك استخدام المحظور حتى تنتهي الدقائق، ثم يُحظر حتى نهاية اليوم."), 13, wrap: true)),
        };
        var pauses = new[] { 0, 5, 10, 15, 20, 30 };
        var prayer = Ui.Section(L.T("وقت الصلاة"), Ui.FormRow(L.T("عند الأذان"),
            Ui.Combo(pauses.Select(p => p == 0 ? L.T("يستمر الحظر") : L.T("يتوقف %lld دقائق", p)).ToList(), Math.Max(0, Array.IndexOf(pauses, _pause)), i => _pause = pauses[i], 180)));
        Frame(L.T("اختر استراحة «%@»", Block?.Name ?? ""), Ui.V(14, kinds, Ui.Card(body, 14), prayer));
    }

    protected override void Save()
    {
        var b = Block;
        if (b == null) return;
        b.BreakRule = _rule;
        b.PrayerPauseMinutes = _pause;
    }
}

public sealed class LockSheet : BlockSheet
{
    private readonly BlockLock _lock;

    public LockSheet(Guid id, Action done) : base(id, done)
    {
        var l = Block!.Lock;
        _lock = new BlockLock
        {
            Kind = l.Kind, Until = l.Until, TextLength = l.TextLength, RangeStart = l.RangeStart, RangeEnd = l.RangeEnd,
            DelayMinutes = l.DelayMinutes, UnlockRequestedAt = l.UnlockRequestedAt, LockedAt = l.LockedAt,
        };
        Render();
    }

    private void Render()
    {
        var kinds = Ui.Segmented(new[] { L.T("بدون"), L.T("مؤقت"), L.T("نص عشوائي"), L.T("فترة"), L.T("مهلة"), L.T("إعادة تشغيل") }, (int)_lock.Kind, i => { _lock.Kind = (LockKind)i; Render(); });
        kinds.HorizontalAlignment = HorizontalAlignment.Center;
        Control body;
        switch (_lock.Kind)
        {
            case LockKind.None: body = Ui.Sec(L.T("يمكنك إيقاف الحظر أو تعديله في أي وقت.")); break;
            case LockKind.Timer:
            {
                var until = _lock.Until ?? DateTime.Now.AddHours(1);
                var date = new CalendarDatePicker { SelectedDate = until.Date, DisplayDateStart = DateTime.Today, SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
                var time = new TimePicker { SelectedTime = until.TimeOfDay, ClockIdentifier = "24HourClock" };
                date.SelectedDateChanged += (_, _) => { if (date.SelectedDate is DateTime d) _lock.Until = d.Date + (_lock.Until ?? until).TimeOfDay; };
                time.SelectedTimeChanged += (_, _) => { if (time.SelectedTime is TimeSpan t) _lock.Until = (_lock.Until ?? until).Date + t; };
                _lock.Until ??= until;
                body = Ui.V(10, Ui.FormRow(L.T("مقفل حتى"), Ui.H(8, date, time)),
                    Ui.Sec(L.T("لا يمكنك إيقافه أو تعديله قبل هذا الوقت. وتبقى المواقع محظورة عبر خدمة الحظر حتى لو حذفت التطبيق."), 13, wrap: true));
                break;
            }
            case LockKind.RandomText:
                body = Ui.V(10, Ui.Stepper(() => L.T("%lld حرف", _lock.TextLength), _lock.TextLength, 10, 999, 10, n => _lock.TextLength = n),
                    Ui.Sec(L.T("لإيقافه أو تعديله، يجب أن تكتب %lld حرفًا عشوائيًا دون خطأ.", _lock.TextLength), 13, wrap: true));
                break;
            case LockKind.Range:
            {
                var a = new TimePicker { SelectedTime = TimeSpan.FromMinutes(_lock.RangeStart), ClockIdentifier = "24HourClock" };
                var b = new TimePicker { SelectedTime = TimeSpan.FromMinutes(_lock.RangeEnd), ClockIdentifier = "24HourClock" };
                a.SelectedTimeChanged += (_, _) => { if (a.SelectedTime is TimeSpan t) _lock.RangeStart = (int)t.TotalMinutes; };
                b.SelectedTimeChanged += (_, _) => { if (b.SelectedTime is TimeSpan t) _lock.RangeEnd = (int)t.TotalMinutes; };
                body = Ui.V(10, Ui.FormRow(L.T("من"), a), Ui.FormRow(L.T("إلى"), b), Ui.Sec(L.T("التعديل مسموح فقط بين هاتين الساعتين.")));
                break;
            }
            case LockKind.Delay:
                body = Ui.V(10, Ui.Stepper(() => L.T("%lld دقيقة", _lock.DelayMinutes), _lock.DelayMinutes, 1, 1440, 5, n => _lock.DelayMinutes = n),
                    Ui.Sec(L.T("تطلب فتح القفل، فيصبح متاحًا بعد هذه المدة. وغالبًا تزول الرغبة قبلها."), 13, wrap: true));
                break;
            default: body = Ui.Sec(L.T("لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز.")); break;
        }
        Frame(L.T("اختر قفل «%@»", Block?.Name ?? ""), Ui.V(14, kinds, Ui.Card(body, 14)), _lock.Kind == LockKind.None ? L.T("حفظ") : L.T("قفل"));
    }

    protected override void Save()
    {
        var b = Block;
        if (b == null) return;
        if (_lock.Kind == LockKind.Timer && _lock.Until == null) _lock.Until = DateTime.Now.AddHours(1);
        _lock.LockedAt = DateTime.Now;
        _lock.UnlockRequestedAt = null;
        b.Lock = _lock;
    }
}

/// <summary>Random-text challenge before a locked block can be changed.</summary>
public sealed class UnlockSheet : UserControl
{
    public UnlockSheet(Guid id, Action onUnlock)
    {
        var n = AppState.Shared.Engine.Blocks.FirstOrDefault(b => b.Id == id)?.Lock.TextLength ?? 100;
        var target = LockCheck.RandomText(n);
        var count = Ui.Sec($"0 / {target.Length}");
        var open = Ui.Btn(L.T("فتح"), () => { onUnlock(); MainWindow.Current.ClosePopup(); }, prominent: true);
        open.IsEnabled = false;
        var typed = new TextBox { AcceptsReturn = false, TextWrapping = TextWrapping.Wrap, Height = 90, FontFamily = new FontFamily("Consolas, Menlo, monospace"), FlowDirection = FlowDirection.LeftToRight };
        typed.TextChanged += (_, _) =>
        {
            var t = typed.Text ?? "";
            count.Text = $"{t.Length} / {target.Length}";
            open.IsEnabled = t == target;
        };
        // No pasting: the text must be typed.
        typed.ContextFlyout = null;
        typed.AddHandler(KeyDownEvent, (object? _, Avalonia.Input.KeyEventArgs e) =>
        {
            if (e.Key == Avalonia.Input.Key.V && (e.KeyModifiers & Avalonia.Input.KeyModifiers.Control) != 0) e.Handled = true;
            if (e.Key == Avalonia.Input.Key.Insert && (e.KeyModifiers & Avalonia.Input.KeyModifiers.Shift) != 0) e.Handled = true;
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        var shown = new TextBlock
        {
            Text = target, FontFamily = new FontFamily("Consolas, Menlo, monospace"), TextWrapping = TextWrapping.Wrap, FlowDirection = FlowDirection.LeftToRight,
        };
        Padding = new Thickness(20);
        Content = Ui.V(12,
            Ui.Heading(L.T("اكتب النص كما هو تمامًا لفتح القفل"), 18),
            Ui.Card(shown, 10, 8),
            typed, count,
            Ui.Bar(new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()) }, new Control[] { open }));
    }
}
