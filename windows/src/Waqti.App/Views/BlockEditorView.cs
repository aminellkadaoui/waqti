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
using Avalonia.Threading;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>The Mac's block editor: one popup with four steps (① ماذا تحظر: sites and apps together · ② متى · ③ الاستراحة ·
/// ④ القفل: a card per lock), a one-line summary and «حفظ». Works on a copy; a locked block refuses what loosens it.</summary>
public sealed class BlockEditor : UserControl
{
    private static AppState S => AppState.Shared;
    private BlockEngine Engine => S.Engine;
    private readonly Guid _id;
    private readonly bool _isNew;
    private readonly Action _onSaved, _onRequestUnlock;
    private readonly BlockList _original;
    private BlockList _draft;
    private HashSet<WeekCell> _cells;
    private int _step, _reached;
    private readonly bool _locked;
    private List<string> _refusal = new();
    private string? _problem;
    private string _blockInput = "", _allowInput = "", _keywordInput = "", _appSearch = "";
    private bool _outsideOnly, _showRules, _showInstalled, _showReasons;
    private List<InstalledApps.App>? _installed;
    private List<UsbKeys.Device>? _usb;
    private string _pw1 = "", _pw2 = "";
    private bool _pwSaved;
    private int _addDay;
    private TimeSpan _addFrom = TimeSpan.FromHours(9), _addTo = TimeSpan.FromHours(12);

    public BlockEditor(BlockList b, int step, bool isNew, bool unlocked, Action onSaved, Action onRequestUnlock)
    {
        _id = b.Id; _isNew = isNew; _onSaved = onSaved; _onRequestUnlock = onRequestUnlock;
        _original = b.Clone();
        _draft = b.Clone();
        _cells = _draft.Schedule.Cells;
        _step = Math.Clamp(step, 0, 3);
        _reached = isNew ? _step : 3;
        _locked = !unlocked && Engine.LockStateOf(b).State != LockState.Free;
        Padding = new Thickness(20);
        Render();
    }

    private void Render() => Content = Build();

    private static string StepTitle(int s) => s switch { 0 => L.T("ماذا تحظر"), 1 => L.T("متى"), 2 => L.T("الاستراحة"), _ => L.T("القفل") };

    private Control Build()
    {
        var name = Ui.Field(_draft.Name, L.T("اسم الحظر"), t => _draft.Name = t, 240);
        name.FontSize = 16;
        var head = Ui.Bar(new Control[] { name }, new Control[] { StepBar() });
        var v = Ui.V(12, head);
        if (_locked) v.Children.Add(LockedBanner());
        v.Children.Add(_step switch { 0 => WhatStep(), 1 => WhenStep(), 2 => BreaksStep(), _ => LockStep() });
        if (_refusal.Count > 0)
            v.Children.Add(Ui.H(6, Ui.Glyph("lock", 13, Ui.Orange), Ui.T(L.T("الحظر مقفل، فلا يُحفظ ما يخفّفه: %@.", string.Join("، ", _refusal)), 13, FontWeight.Normal, Ui.Orange, wrap: true)));
        if (_problem != null) v.Children.Add(Ui.H(6, Ui.Glyph("warning", 13, Ui.Orange), Ui.T(_problem, 13, FontWeight.Normal, Ui.Orange, wrap: true)));
        if (_step == 3 || !_isNew)
        {
            var preview = _draft.Clone();
            preview.Schedule.Slots = BlockSchedule.Merged(_cells);
            v.Children.Add(Ui.Card(Ui.H(8, Ui.Glyph("list", 13, Ui.Secondary), Ui.T(BlockSummary.Line(preview), 13)), 8, 8));
        }
        var trail = new List<Control?>();
        if (_step > 0) trail.Add(Ui.Btn(L.T("السابق"), () => Go(_step - 1)));
        if (_step < 3) trail.Add(Ui.Btn(L.T("التالي"), () => Go(_step + 1), prominent: _isNew));
        if (_step == 3 || !_isNew) trail.Add(Ui.Btn(L.T("حفظ"), Save, prominent: true));
        v.Children.Add(Ui.Bar(new Control[] { Ui.Btn(L.T("إغلاق بدون حفظ"), () => MainWindow.Current.ClosePopup()) }, trail));
        return v;
    }

    private void Go(int s)
    {
        _step = Math.Clamp(s, 0, 3);
        if (_step > _reached) _reached = _step;
        Render();
    }

    /// <summary>① ماذا تحظر ── ② متى ── ③ الاستراحة ── ④ القفل</summary>
    private Control StepBar()
    {
        var row = Ui.H(6);
        for (int s = 0; s < 4; s++)
        {
            int step = s;
            if (s > 0) row.Children.Add(new Border { Width = 14, Height = 1, Background = Ui.Line, VerticalAlignment = VerticalAlignment.Center });
            bool current = s == _step, done = s < _step;
            var dot = new Border
            {
                Width = 20, Height = 20, CornerRadius = new CornerRadius(10),
                Background = current ? Ui.Accent : done ? Ui.Tint(Ui.Accent, 0.25) : Ui.FillStrong,
                Child = done ? Ui.Glyph("check", 11, Ui.Primary) : new TextBlock
                {
                    Text = (s + 1).ToString(), FontSize = 11, FontWeight = FontWeight.Bold, Foreground = current ? Brushes.White : Ui.Secondary,
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                },
            };
            var b = Ui.Plain(Ui.H(5, dot, Ui.T(StepTitle(s), 13, current ? FontWeight.SemiBold : FontWeight.Normal, current ? Ui.Primary : Ui.Secondary)), () => Go(step));
            b.IsEnabled = !_isNew || s <= _reached;
            row.Children.Add(b);
        }
        return row;
    }

    private Control LockedBanner()
    {
        Control? action = null;
        var st = Engine.LockStateOf(_original);
        if (st.State is LockState.NeedsText) action = Ui.Btn(L.T("اكتب النص لفتح القفل"), () => { MainWindow.Current.ClosePopup(); _onRequestUnlock(); }, small: true);
        else if (st.State is LockState.NeedsChallenge) action = Ui.Btn(L.T("افتح القفل"), () => { MainWindow.Current.ClosePopup(); _onRequestUnlock(); }, small: true);
        else if (_original.Lock.Kind == LockKind.Delay && _original.Lock.UnlockRequestedAt == null)
            action = Ui.Btn(L.T("اطلب فتح القفل"), () => { Engine.RequestDelayUnlock(_id); _original.Lock.UnlockRequestedAt = TrustedClock.Now; _draft.Lock.UnlockRequestedAt = _original.Lock.UnlockRequestedAt; Render(); }, small: true);
        var row = new DockPanel();
        var ic = Ui.Glyph("lock", 15, Ui.Orange); ic.Margin = new Thickness(0, 0, 8, 0);
        DockPanel.SetDock(ic, Dock.Left); row.Children.Add(ic);
        if (action != null) { DockPanel.SetDock(action, Dock.Right); action.Margin = new Thickness(8, 0, 0, 0); row.Children.Add(action); }
        row.Children.Add(Ui.T(L.T("هذا الحظر مقفل (%@). يمكنك أن تضيف مواقع وتطبيقات وأوقاتًا، لكن لا يمكنك الحذف أو التخفيف حتى يُفتح القفل.", _original.Lock.Label), 13, wrap: true));
        return new Border { Background = Ui.Tint(Ui.Orange, 0.10), CornerRadius = new CornerRadius(8), Padding = new Thickness(10), Child = row };
    }

    // MARK: ① What

    private static IEnumerable<string> Tokens(string raw) => raw.Split(new[] { ',', ' ', '\n', '،' }, StringSplitOptions.RemoveEmptyEntries);

    private void AddBlocked()
    {
        foreach (var t in Tokens(_blockInput))
        {
            if (t == WebRules.Everything) { _draft.BlockAllWeb = true; continue; }
            if ((t.StartsWith('*') && t.EndsWith('*') && t.Length > 2) || !t.Contains('.')) { AddWord(t); continue; }
            if (BlockListFile.Canonical(t) is string s && WebRules.Parse(s) != null && !_draft.Sites.Contains(s)) _draft.Sites.Add(s);
        }
        _blockInput = "";
        Render();
    }

    private void AddAllowed()
    {
        foreach (var t in Tokens(_allowInput))
        {
            if (BlockListFile.Canonical(t) is not string s || WebRules.Parse(s) == null) continue;
            if (_outsideOnly) { var a = _draft.AllowFromOutside ?? new(); if (!a.Contains(s)) a.Add(s); _draft.AllowFromOutside = a; }
            else if (!_draft.Exceptions.Contains(s)) _draft.Exceptions.Add(s);
        }
        _allowInput = "";
        Render();
    }

    private void AddWord(string t)
    {
        if (WebRules.Keyword(t) is not string w) return;
        var k = _draft.Keywords ?? new();
        if (!k.Contains(w)) k.Add(w);
        _draft.Keywords = k;
    }

    private Control WhatStep()
    {
        bool all = _draft.BlocksAllWeb;
        var allRow = Ui.H(8, Ui.Switch(all, v => { _draft.BlockAllWeb = v ? true : null; if (!v) _draft.Sites.Remove("*"); Render(); }), Ui.T(L.T("احظر الإنترنت كله إلا الاستثناءات"), 13));
        var ready = Ui.MenuButton(Ui.H(4, Ui.T(L.T("قوائم جاهزة"), 13, FontWeight.Normal, Ui.Accent), Ui.Glyph("chevron.down", 10, Ui.Accent)), m =>
        {
            foreach (var (cat, sites) in SiteCategories.All)
                m.Items.Add(Ui.Item(cat, () => { foreach (var s in sites) if (!_draft.Sites.Contains(s)) _draft.Sites.Add(s); Render(); }));
        });
        var rules = Ui.Btn(L.T("قواعد Instagram وYouTube…"), () => { _showRules = !_showRules; Render(); }, small: true);
        var top = Ui.Bar(new Control[] { allRow }, new Control[] { ready, rules });

        var blockRows = new List<Control>();
        if (all) blockRows.Add(Ui.H(6, Ui.Glyph("globe", 14, Ui.Secondary), Ui.Sec(L.T("كل المواقع"))));
        foreach (var s in _draft.Sites.Where(s => s != "*").ToList())
            blockRows.Add(Row(s, s.Contains('/') ? "link" : "globe", null, !_locked, () => { _draft.Sites.Remove(s); Render(); }));
        var allowRows = new List<Control>();
        foreach (var s in _draft.Exceptions.ToList())
            allowRows.Add(Row(s, s.Contains('/') ? "link" : "globe", null, true, () => { _draft.Exceptions.Remove(s); Render(); }));
        foreach (var s in (_draft.AllowFromOutside ?? new()).ToList())
            allowRows.Add(Row(s, "export", L.T("من رابط خارجي فقط"), true, () =>
            {
                var rest = (_draft.AllowFromOutside ?? new()).Where(x => x != s).ToList();
                _draft.AllowFromOutside = rest.Count == 0 ? null : rest; Render();
            }));
        var cols = new Grid { ColumnDefinitions = new ColumnDefinitions("*,12,*") };
        var bc = Column(all ? L.T("محظور أيضًا") : L.T("المحظور"), "nosign", Ui.Red, "instagram.com أو youtube.com/shorts", _blockInput, v => _blockInput = v, AddBlocked, blockRows);
        var ac = Column(L.T("الاستثناءات (مسموح)"), "checkmark.circle", Ui.Green, "youtube.com/@channel", _allowInput, v => _allowInput = v, AddAllowed, allowRows);
        cols.Children.Add(bc); Grid.SetColumn(ac, 2); cols.Children.Add(ac);
        var v = Ui.V(12, top);
        if (_showRules) v.Children.Add(new SiteRulesPane(_draft, Render));
        v.Children.Add(cols);
        v.Children.Add(Ui.Check(L.T("الاستثناء الجديد يُسمح فقط إذا فُتح من رابط خارج الموقع (مثل فيديو YouTube أرسله لك أحد)"), _outsideOnly, x => _outsideOnly = x));
        v.Children.Add(KeywordsBox());
        v.Children.Add(Ui.Caption(L.T("الموقع وحده (instagram.com) يُحظر بكل صفحاته وفروعه، ومثله *.instagram.com. وفي المسار: * أي اسم (instagram.com/p/*)، و$ هذه الصفحة فقط (youtube.com/$). المسموح يغلب المحظور. قواعد الصفحات والكلمات والإنترنت كله تحتاج إلى إضافة المتصفح."), wrap: true));
        if (WebRules.Of(_draft).NeedsExtension && !ExtensionBridge.Installed(S.Settings))
            v.Children.Add(Ui.Bar(new Control[] { Ui.H(6, Ui.Glyph("puzzle", 14, Ui.Orange), Ui.T(L.T("قواعد الصفحات (مثل Reels أو الصفحة الرئيسية) تحتاج إلى إضافة «وقتي» في المتصفح. بدونها لا تعمل، ولا يُحظر الموقع كاملًا ما دام فيه شيء مسموح."), 12, FontWeight.Normal, Ui.Orange, wrap: true)) },
                new Control[] { Ui.Btn(L.T("طريقة التثبيت"), () => { ExtensionBridge.CopyFolder(); OpenFolder(ExtensionBridge.Folder); }, small: true) }));
        v.Children.Add(AppsBox());
        return v;
    }

    private static Control Row(string s, string icon, string? note, bool removable, Action remove)
    {
        var row = new DockPanel { Margin = new Thickness(6, 3) };
        var x = Ui.IconBtn("xmark", remove, removable ? L.T("إزالة") : L.T("مقفل: لا يمكن الحذف"), 11);
        x.IsEnabled = removable;
        DockPanel.SetDock(x, Dock.Right);
        row.Children.Add(x);
        var label = Ui.H(6, Ui.Glyph(icon, 13, Ui.Secondary), Ui.Tip(Ui.T(ShortLink.Of(s, 48), 13), s), note == null ? null : Ui.Caption(note));
        label.FlowDirection = FlowDirection.LeftToRight;
        label.HorizontalAlignment = L.IsRightToLeft ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        row.Children.Add(label);
        return row;
    }

    private static Control Column(string title, string icon, IBrush color, string hint, string input, Action<string> setInput, Action add, List<Control> rows)
    {
        var field = Ui.Field(input, hint, setInput);
        field.FlowDirection = FlowDirection.LeftToRight;
        Ui.OnEnter(field, add);
        var btn = Ui.Btn(L.T("إضافة"), add, small: true);
        var inputRow = new DockPanel();
        DockPanel.SetDock(btn, Dock.Right); btn.Margin = new Thickness(6, 0, 0, 0);
        inputRow.Children.Add(btn); inputRow.Children.Add(field);
        var list = Ui.V(0);
        foreach (var r in rows) list.Children.Add(r);
        if (rows.Count == 0) list.Children.Add(Ui.Pad(Ui.Caption(L.T("لا شيء بعد")), 8, 8));
        var box = new Border { Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(6), Height = 170, Child = Ui.Scroll(list) };
        return Ui.V(6, Ui.H(6, Ui.Glyph(icon, 14, color), Ui.T(title, 14, FontWeight.SemiBold, color)), inputRow, box);
    }

    private Control KeywordsBox()
    {
        var field = Ui.Field(_keywordInput, L.T("كلمة، مثل poker"), s => _keywordInput = s, 260);
        void Add() { foreach (var t in Tokens(_keywordInput)) AddWord(t); _keywordInput = ""; Render(); }
        Ui.OnEnter(field, Add);
        var chips = new WrapPanel();
        foreach (var w in (_draft.Keywords ?? new()).ToList())
        {
            var x = Ui.IconBtn("xmark", () => { var r = (_draft.Keywords ?? new()).Where(k => k != w).ToList(); _draft.Keywords = r.Count == 0 ? null : r; Render(); },
                _locked ? L.T("مقفل: لا يمكن الحذف") : L.T("إزالة"), 9);
            x.IsEnabled = !_locked;
            chips.Children.Add(new Border { Background = Ui.Tint(Ui.Red, 0.16), CornerRadius = new CornerRadius(12), Padding = new Thickness(9, 2, 3, 2), Margin = new Thickness(0, 0, 6, 6), Child = Ui.H(4, Ui.Tip(Ui.T(ShortLink.Of(w), 12), w), x) });
        }
        return Ui.Card(Ui.V(6, Ui.H(6, Ui.Glyph("text", 14, Ui.Primary), Ui.T(L.T("كلمات محظورة"), 14, FontWeight.SemiBold)),
            Ui.Sec(L.T("تُحظر أي صفحة في عنوانها أو اسم تبويبها هذه الكلمة، وتُخفى أي نافذة تطبيق في عنوانها."), 12, wrap: true),
            Ui.H(6, field, Ui.Btn(L.T("إضافة"), Add, small: true)), chips), 10, 8);
    }

    private Control AppsBox()
    {
        var installed = Ui.Btn(L.T("إضافة تطبيق…"), () =>
        {
            _showInstalled = !_showInstalled;
            if (_showInstalled && _installed == null)
                Task.Run(() => { var all = InstalledApps.All(); Dispatcher.UIThread.Post(() => { _installed = all; Render(); }); });
            Render();
        }, small: true);
        var browse = Ui.Btn(L.T("اختر ملف برنامج (.exe)…"), () => _ = PickExe(), small: true);
        var recent = Ui.MenuButton(Ui.H(4, Ui.T(L.T("من البرامج المستخدمة مؤخرًا"), 13, FontWeight.Normal, Ui.Accent), Ui.Glyph("chevron.down", 10, Ui.Accent)), m =>
        {
            foreach (var r in ActivitySummary.Applications(S.Events(DateTime.Now.AddDays(-14), DateTime.Now)).Take(30))
            {
                var row = r;
                if (row.BundleId == null || row.BundleId == "waqt.manual" || _draft.Apps.Any(a => a.BundleId == row.BundleId)) continue;
                m.Items.Add(Ui.Item(row.Title, () => { _draft.Apps.Add(new BlockedApp { BundleId = row.BundleId, Name = row.Title }); Render(); }));
            }
            if (m.Items.Count == 0) m.Items.Add(Ui.Item(L.T("لا يوجد بعد"), () => { }, false));
        });
        var head = Ui.Bar(new Control[] { Ui.H(6, Ui.Glyph("app", 14, Ui.Orange), Ui.T(L.T("التطبيقات"), 14, FontWeight.SemiBold, Ui.Orange)) }, new Control[] { installed, browse, recent });
        var v = Ui.V(8, head);
        if (_showInstalled) v.Children.Add(InstalledPicker());
        if (_draft.Apps.Count == 0) v.Children.Add(Ui.Sec(L.T("لا تطبيقات بعد.")));
        else
        {
            var chips = new WrapPanel();
            foreach (var a in _draft.Apps.ToList())
            {
                var x = Ui.IconBtn("xmark", () => { _draft.Apps.RemoveAll(p => p.BundleId == a.BundleId); Render(); }, _locked ? L.T("مقفل: لا يمكن الحذف") : L.T("إزالة"), 9);
                x.IsEnabled = !_locked;
                chips.Children.Add(new Border { Background = Ui.Tint(Ui.Orange, 0.14), CornerRadius = new CornerRadius(12), Padding = new Thickness(8, 2, 3, 2), Margin = new Thickness(0, 0, 6, 6),
                    Child = Ui.H(5, Ui.AppIcon(a.BundleId, 16), Ui.T(a.Name, 12), x) });
            }
            v.Children.Add(chips);
        }
        v.Children.Add(Ui.Sec(L.T("يُغلق البرنامج المحظور بمجرد فتحه، ويُحسب ذلك محاولة."), 12, wrap: true));
        return Ui.Card(v, 10, 8);
    }

    private Control InstalledPicker()
    {
        if (_installed == null) return Ui.Caption(L.T("جارٍ التحميل…"));
        var search = Ui.Field(_appSearch, L.T("ابحث"), s => _appSearch = s, 260);
        var list = Ui.V(0);
        void Fill()
        {
            list.Children.Clear();
            var q = _appSearch.Trim();
            var items = _installed!.Where(a => q.Length == 0 || a.Name.Contains(q, StringComparison.CurrentCultureIgnoreCase) || a.Exe.Contains(q, StringComparison.OrdinalIgnoreCase))
                .Where(a => !_draft.Apps.Any(x => x.BundleId == a.Exe)).Take(150).ToList();
            foreach (var a in items)
            {
                var b = Ui.Plain(Ui.H(8, Ui.AppIcon(a.Exe, 16), Ui.T(a.Name, 13), Ui.Caption(a.Exe)), () =>
                {
                    if (a.Path != null && File.Exists(a.Path)) Icons.RememberExe(a.Exe, a.Path);
                    _draft.Apps.Add(new BlockedApp { BundleId = a.Exe, Name = a.Name });
                    Render();
                });
                b.HorizontalAlignment = HorizontalAlignment.Stretch;
                list.Children.Add(b);
            }
            if (items.Count == 0) list.Children.Add(Ui.Pad(Ui.Caption(L.T("لا شيء بعد")), 8, 8));
        }
        Fill();
        search.TextChanged += (_, _) => Fill();
        return Ui.V(6, search, new Border { Height = 200, Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(6), Child = Ui.Scroll(list) });
    }

    private async Task PickExe()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        try
        {
            var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                AllowMultiple = true, FileTypeFilter = new[] { new FilePickerFileType(L.T("البرامج")) { Patterns = new[] { "*.exe" } } },
            });
            foreach (var f in files)
            {
                var path = f.TryGetLocalPath() ?? f.Name;
                var exe = Path.GetFileName(path).ToLowerInvariant();
                if (!exe.EndsWith(".exe") || _draft.Apps.Any(a => a.BundleId == exe)) continue;
                string name;
                try { name = FileVersionInfo.GetVersionInfo(path).FileDescription ?? ""; } catch { name = ""; }
                if (string.IsNullOrWhiteSpace(name)) name = Path.GetFileNameWithoutExtension(path);
                if (File.Exists(path)) Icons.RememberExe(exe, path);
                _draft.Apps.Add(new BlockedApp { BundleId = exe, Name = name });
            }
            Render();
        }
        catch { }
    }

    public static void OpenFolder(string path)
    {
        try
        {
            Directory.CreateDirectory(path);
            if (OperatingSystem.IsWindows()) Process.Start(new ProcessStartInfo("explorer.exe", $"\"{path}\"") { UseShellExecute = true });
        }
        catch { }
    }

    // MARK: ② When

    private int WhenMode => _draft.Schedule.Mode switch
    {
        ScheduleMode.Always => _draft.Schedule.StartAt == null ? 0 : 3,
        ScheduleMode.Weekly => 1,
        _ => 2,
    };

    private void SetWhen(int m)
    {
        var s = _draft.Schedule;
        switch (m)
        {
            case 0: s.Mode = ScheduleMode.Always; s.StartAt = null; break;
            case 1: s.Mode = ScheduleMode.Weekly; s.StartAt = null; break;
            case 2: s.Mode = ScheduleMode.Calendar; s.StartAt = null; break;
            default: s.Mode = ScheduleMode.Always; s.StartAt ??= DateTime.Now.AddMinutes(30); break;
        }
        Render();
    }

    private Control WhenStep()
    {
        var picker = Ui.Segmented(new[] { L.T("دائم"), L.T("جدول أسبوعي"), L.T("من التقويم"), L.T("يبدأ بعد وقت معيّن") }, WhenMode, SetWhen, 520);
        Control body = WhenMode switch
        {
            0 => Ui.V(8, Ui.Glyph("refresh", 34, Ui.Secondary), Ui.T(L.T("يعمل طوال مدة تفعيله"), 17, FontWeight.SemiBold), Ui.Sec(L.T("من لحظة تشغيله حتى تُوقفه (إن سمح القفل بذلك)."))),
            3 => LaterBox(),
            1 => Weekly(),
            _ => CalendarPicker(),
        };
        if (WhenMode == 0) { body.HorizontalAlignment = HorizontalAlignment.Center; body.Margin = new Thickness(0, 30); foreach (var c in ((StackPanel)body).Children) c.HorizontalAlignment = HorizontalAlignment.Center; }
        return Ui.V(10, picker, body);
    }

    private Control LaterBox()
    {
        var at = _draft.Schedule.StartAt ?? DateTime.Now.AddMinutes(30);
        var date = new CalendarDatePicker { SelectedDate = at.Date, DisplayDateStart = DateTime.Today, SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
        var time = new TimePicker { SelectedTime = at.TimeOfDay, ClockIdentifier = "24HourClock" };
        date.SelectedDateChanged += (_, _) => { if (date.SelectedDate is DateTime x) _draft.Schedule.StartAt = x.Date + (_draft.Schedule.StartAt ?? at).TimeOfDay; };
        time.SelectedTimeChanged += (_, _) => { if (time.SelectedTime is TimeSpan t) _draft.Schedule.StartAt = (_draft.Schedule.StartAt ?? at).Date + t; };
        var quick = Ui.H(8);
        foreach (var m in new[] { 15, 30, 60, 120 })
            quick.Children.Add(Ui.Btn(m < 60 ? L.T("بعد %lld د", m) : L.T("بعد %lld س", m / 60), () => { _draft.Schedule.StartAt = DateTime.Now.AddMinutes(m); Render(); }, small: true));
        return Ui.V(10, Ui.Sec(L.T("يبقى الحظر منتظرًا حتى هذا الوقت، ثم يعمل دائمًا حتى تُوقفه."), 13, wrap: true),
            Ui.H(8, Ui.T(L.T("يبدأ في")), date, time), quick);
    }

    private Control Weekly()
    {
        var ghosts = Engine.Blocks.Where(x => x.Id != _id && x.Enabled && x.Schedule.Mode == ScheduleMode.Weekly).Select(x => (x.Schedule.Cells, Ui.Secondary)).ToList();
        var lines = S.Prayers.Occurrences().Where(o => o.Date.Date == DateTime.Today).Select(o => (o.Prayer.LocalizedName(), o.Date.Hour * 60 + o.Date.Minute)).ToList();
        var grid = new WeekGrid(_cells) { Ghosts = ghosts, PrayerLines = lines, Editable = true, HourH = 14 };
        grid.CellsChanged += () => _cells = new HashSet<WeekCell>(grid.Cells);
        var days = new List<string> { L.T("كل يوم"), L.T("الأحد–الخميس") };
        days.AddRange(WeekGrid.DayNames);
        var from = new TimePicker { SelectedTime = _addFrom, ClockIdentifier = "24HourClock" };
        var to = new TimePicker { SelectedTime = _addTo, ClockIdentifier = "24HourClock" };
        from.SelectedTimeChanged += (_, _) => { if (from.SelectedTime is TimeSpan t) _addFrom = t; };
        to.SelectedTimeChanged += (_, _) => { if (to.SelectedTime is TimeSpan t) _addTo = t; };
        var addRow = Ui.H(8, Ui.Combo(days, _addDay, i => _addDay = i, 160), Ui.Sec(L.T("من")), from, Ui.Sec(L.T("إلى")), to,
            Ui.Btn(L.T("إضافة"), () =>
            {
                int a = (int)_addFrom.TotalMinutes / 15 * 15, b = (int)_addTo.TotalMinutes / 15 * 15;
                var ds = _addDay == 0 ? Enumerable.Range(1, 7) : _addDay == 1 ? Enumerable.Range(1, 5) : new[] { _addDay - 1 };
                foreach (var d in ds) for (int m = a; m < (b > a ? b : 1440); m += 15) _cells.Add(new WeekCell(d, m));
                Render();
            }, small: true));
        void Copy(int lastDay)
        {
            var sunday = _cells.Where(c => c.Weekday == 1).ToList();
            foreach (var d in Enumerable.Range(1, lastDay)) foreach (var c in sunday) _cells.Add(new WeekCell(d, c.Minute));
            Render();
        }
        var clear = Ui.Btn(L.T("مسح الكل"), () => { _cells.Clear(); Render(); }, small: true);
        clear.IsEnabled = !_locked;
        return Ui.V(10,
            Ui.Caption(L.T("اسحب على الشبكة لتلوين أوقات الحظر (كل خانة نصف ساعة)، واسحب على الملوّن لمسحه. الخانات الباهتة حظر آخر، والخط البرتقالي وقت الصلاة."), wrap: true),
            new Border { Child = grid, Height = 22 + 24 * 14 + 6, Background = Ui.ListBg, CornerRadius = new CornerRadius(8), ClipToBounds = true },
            addRow,
            Ui.Bar(new Control[] { Ui.Btn(L.T("نسخ الأحد إلى كل الأيام"), () => Copy(7), small: true), Ui.Btn(L.T("نسخ الأحد إلى أيام الأسبوع (دون الجمعة والسبت)"), () => Copy(5), small: true) }, new Control[] { clear }));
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
            var c = new CheckBox { IsChecked = _draft.Schedule.CalendarIds.Contains(id), Content = Ui.H(6, Ui.Dot(Ui.Hex(f.Color), 10), Ui.T(f.Name)) };
            c.Click += (_, _) => { if (c.IsChecked == true) { if (!_draft.Schedule.CalendarIds.Contains(id)) _draft.Schedule.CalendarIds.Add(id); } else _draft.Schedule.CalendarIds.Remove(id); };
            v.Children.Add(c);
        }
        return v;
    }

    // MARK: ③ Breaks

    private Control BreaksStep()
    {
        var r = _draft.BreakRule;
        var picker = Ui.Segmented(new[] { L.T("بدون"), L.T("بومودورو"), L.T("وقت مسموح") }, (int)r.Kind, i => { r.Kind = (BreakKind)i; Render(); }, 340);
        Control body = r.Kind switch
        {
            BreakKind.None => Ui.Sec(L.T("يعمل الحظر دون توقف طوال وقته.")),
            BreakKind.Pomodoro => Ui.V(8,
                Ui.Stepper(() => L.T("عمل %lld دقيقة", r.WorkMinutes), r.WorkMinutes, 5, 180, 5, n => r.WorkMinutes = n),
                Ui.Stepper(() => L.T("استراحة %lld دقيقة", r.RestMinutes), r.RestMinutes, 1, 60, 1, n => r.RestMinutes = n),
                Ui.Sec(L.T("يبدأ بالعمل. يتوقف الحظر أثناء الاستراحة، ثم يعود تلقائيًا. ترى على البطاقة كم بقي من الاستراحة."), 13, wrap: true)),
            _ => Ui.V(8, Ui.Stepper(() => L.T("مسموح %lld دقيقة في اليوم", r.AllowanceMinutes), r.AllowanceMinutes, 5, 240, 5, n => r.AllowanceMinutes = n),
                Ui.Sec(L.T("يمكنك استخدام المحظور حتى تنتهي الدقائق، ثم يُحظر حتى نهاية اليوم."), 13, wrap: true)),
        };
        var pauses = new[] { 0, 5, 10, 15, 20, 30 };
        var prayer = Ui.Section(L.T("وقت الصلاة"), Ui.FormRow(L.T("عند الأذان"),
            Ui.Combo(pauses.Select(p => p == 0 ? L.T("يستمر الحظر") : L.T("يتوقف %lld دقائق", p)).ToList(), Math.Max(0, Array.IndexOf(pauses, _draft.PrayerPauseMinutes)),
                i => _draft.PrayerPauseMinutes = pauses[i], 180)));
        var v = Ui.V(12, picker, Ui.Card(body, 12, 8), prayer);
        if (_locked) v.Children.Add(Ui.Sec(L.T("الحظر مقفل: يمكنك تقصير الاستراحة أو إلغاؤها، لا إطالتها."), 13, wrap: true));
        return v;
    }

    // MARK: ④ Lock

    private Control LockStep()
    {
        var grid = new WrapPanel();
        foreach (var k in Enum.GetValues<LockKind>())
        {
            bool on = _draft.Lock.Kind == k;
            // The QR lock opens only from the paired iPhone over Wi-Fi sync, which Windows doesn't have yet.
            bool unavailable = k == LockKind.QrCode && _original.Lock.Kind != LockKind.QrCode;
            bool disabled = (_locked && k != _original.Lock.Kind) || unavailable;
            var text = Ui.V(3, Ui.T(BlockLock.Title(k), 14, FontWeight.SemiBold), Ui.T(BlockLock.CardLine(k), 12, FontWeight.Normal, Ui.Secondary, wrap: true));
            var row = new DockPanel();
            var ic = Ui.Glyph(BlockLock.Glyph(k), 18, on ? Ui.Accent : Ui.Secondary);
            ic.Margin = new Thickness(0, 0, 10, 0); ic.VerticalAlignment = VerticalAlignment.Top;
            DockPanel.SetDock(ic, Dock.Left);
            row.Children.Add(ic); row.Children.Add(text);
            var card = new Border
            {
                Width = 250, MinHeight = 78, Margin = new Thickness(0, 0, 10, 10), Padding = new Thickness(10), CornerRadius = new CornerRadius(10),
                Background = on ? Ui.Tint(Ui.Accent, 0.14) : Ui.Fill, BorderBrush = on ? Ui.Accent : Ui.Line, BorderThickness = new Thickness(on ? 1.5 : 1),
                Child = row, Opacity = disabled ? 0.45 : 1, Cursor = disabled ? null : new Avalonia.Input.Cursor(Avalonia.Input.StandardCursorType.Hand),
            };
            if (unavailable) ToolTip.SetTip(card, L.T("يحتاج المزامنة مع الآيفون عبر Wi-Fi، وهي غير متاحة في نسخة ويندوز بعد."));
            if (!disabled) card.PointerReleased += (_, _) => Choose(k);
            grid.Children.Add(card);
        }
        var settings = Ui.Card(LockSettings(), 12, 10);
        return Ui.V(12, Ui.Sec(L.T("القفل يمنعك من إيقاف الحظر أو تخفيفه في لحظة ضعف. يبدأ عند تشغيل الحظر، ويمكنك دائمًا إضافة المزيد إلى حظر مقفل."), 13, wrap: true), grid, settings);
    }

    private void Choose(LockKind k)
    {
        _draft.Lock.Kind = k;
        if (k == LockKind.UsbKey) _usb = UsbKeys.Connected();
        Render();
    }

    private Control LockSettings()
    {
        var l = _draft.Lock;
        var o = _original.Lock;
        switch (l.Kind)
        {
            case LockKind.None: return Ui.Sec(L.T("بدون قفل: تستطيع إيقاف الحظر متى شئت."));
            case LockKind.Restart: return Ui.Sec(L.T("لا يُفتح إلا بعد إعادة تشغيل الجهاز. إعادة التشغيل مزعجة بما يكفي لتمنعك من الاستسلام."), 13, wrap: true);
            case LockKind.Timer:
            {
                var until = l.Until ?? DateTime.Now.AddHours(1);
                l.Until ??= until;
                var date = new CalendarDatePicker { SelectedDate = until.Date, DisplayDateStart = _locked ? (o.Until ?? DateTime.Today).Date : DateTime.Today, SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
                var time = new TimePicker { SelectedTime = until.TimeOfDay, ClockIdentifier = "24HourClock" };
                date.SelectedDateChanged += (_, _) => { if (date.SelectedDate is DateTime x) l.Until = x.Date + (l.Until ?? until).TimeOfDay; };
                time.SelectedTimeChanged += (_, _) => { if (time.SelectedTime is TimeSpan t) l.Until = (l.Until ?? until).Date + t; };
                return Ui.H(8, Ui.T(L.T("مقفل حتى")), date, time,
                    Ui.Btn(L.T("أضف ساعة"), () => { var b = l.Until ?? DateTime.Now; l.Until = (b > DateTime.Now ? b : DateTime.Now).AddHours(1); Render(); }, small: true));
            }
            case LockKind.RandomText:
                return Ui.Stepper(() => L.T("%lld حرف", l.TextLength), l.TextLength, _locked ? o.TextLength : 10, 999, 10, n => l.TextLength = n);
            case LockKind.Range:
            {
                var ra = new TimePicker { SelectedTime = TimeSpan.FromMinutes(l.RangeStart), ClockIdentifier = "24HourClock", IsEnabled = !_locked };
                var rb = new TimePicker { SelectedTime = TimeSpan.FromMinutes(l.RangeEnd), ClockIdentifier = "24HourClock", IsEnabled = !_locked };
                ra.SelectedTimeChanged += (_, _) => { if (ra.SelectedTime is TimeSpan t) l.RangeStart = (int)t.TotalMinutes; };
                rb.SelectedTimeChanged += (_, _) => { if (rb.SelectedTime is TimeSpan t) l.RangeEnd = (int)t.TotalMinutes; };
                return Ui.H(8, Ui.Sec(L.T("من")), ra, Ui.Sec(L.T("إلى")), rb);
            }
            case LockKind.Delay:
                return Ui.Stepper(() => L.T("%lld دقيقة", l.DelayMinutes), l.DelayMinutes, _locked ? o.DelayMinutes : 1, 1440, 5, n => l.DelayMinutes = n);
            case LockKind.Math:
            {
                var levels = Ui.Segmented(new[] { BlockLock.MathTitle(MathLevel.Easy), BlockLock.MathTitle(MathLevel.Medium), BlockLock.MathTitle(MathLevel.Hard) }, (int)l.Math,
                    i => { if (!_locked || i >= (int)o.Math) { l.MathLevel = (MathLevel)i; Render(); } }, 320);
                var example = l.Math switch { MathLevel.Easy => "47 + 38", MathLevel.Medium => "47 × 38", _ => "(47 × 38) − 129" };
                var ex = Ui.Sec(example);
                ex.FlowDirection = FlowDirection.LeftToRight;   // keeps "(47 × 38) − 129" in reading order
                return Ui.V(8, levels, Ui.H(6, Ui.Sec(L.T("مثال: %@", "").Trim()), ex),
                    Ui.Stepper(() => L.T("%lld مسائل", l.MathProblems), l.MathProblems, _locked ? o.MathProblems : 1, 30, 1, n => l.MathCount = n),
                    Ui.Sec(L.T("أي خطأ يعيدك إلى البداية بمسائل جديدة، والنسخ واللصق ممنوعان."), 13, wrap: true));
            }
            case LockKind.OtherPassword:
            {
                if (!string.IsNullOrEmpty(l.PasswordHash) && (_locked || _pwSaved))
                    return Ui.H(6, Ui.Glyph("checkmark.circle", 14, Ui.Green), Ui.T(_pwSaved ? L.T("تم حفظ بصمة كلمة السر.") : L.T("كلمة السر محفوظة. لا تتغير ما دام الحظر مقفلًا."), 13, FontWeight.Normal, Ui.Green));
                var p1 = new TextBox { PasswordChar = '•', Watermark = L.T("كلمة السر"), Width = 200, Text = _pw1 };
                var p2 = new TextBox { PasswordChar = '•', Watermark = L.T("أعد كتابتها"), Width = 200, Text = _pw2 };
                var note = Ui.Caption("");
                var save = Ui.Btn(L.T("احفظ كلمة السر"), () =>
                {
                    if (!LockPassword.Acceptable(_pw1, _pw2)) return;
                    LockPassword.Set(_pw1, l);
                    _pw1 = _pw2 = ""; _pwSaved = true; Render();
                }, small: true);
                void Check()
                {
                    _pw1 = p1.Text ?? ""; _pw2 = p2.Text ?? "";
                    save.IsEnabled = LockPassword.Acceptable(_pw1, _pw2);
                    note.Text = _pw2.Length > 0 && _pw1 != _pw2 ? L.T("الكلمتان مختلفتان.") : L.T("4 أحرف على الأقل.");
                    note.Foreground = _pw2.Length > 0 && _pw1 != _pw2 ? Ui.Orange : Ui.Secondary;
                }
                p1.TextChanged += (_, _) => Check(); p2.TextChanged += (_, _) => Check();
                Check();
                return Ui.V(8, Ui.Sec(L.T("أعطِ الجهاز لصديق أو لأحد من أهلك ليكتب كلمة سرّ لا تعرفها، مرتين. لا يحفظ وقتي الكلمة نفسها، بل بصمتها المشفّرة فقط."), 13, wrap: true),
                    Ui.H(8, p1, p2, save), note);
            }
            case LockKind.UsbKey:
            {
                if (!string.IsNullOrEmpty(l.UsbSerial))
                {
                    var v1 = Ui.V(6, Ui.H(6, Ui.Glyph("checkmark.circle", 14, Ui.Green), Ui.T(L.T("المفتاح: %@", l.UsbName ?? "USB"), 13, FontWeight.Normal, Ui.Green)));
                    if (_locked) v1.Children.Add(Ui.Sec(L.T("لا يتغير المفتاح ما دام الحظر مقفلًا.")));
                    else v1.Children.Add(Ui.Link(L.T("اختر جهازًا آخر"), () => { l.UsbSerial = null; l.UsbName = null; _usb = UsbKeys.Connected(); Render(); }));
                    return v1;
                }
                _usb ??= UsbKeys.Connected();
                var v = Ui.V(6, Ui.Sec(L.T("وصّل جوالك (أو أي فلاشة USB) بالكيبل، ثم اختره. بعدها لا يُفتح القفل إلا وهو موصول، فضعه بعيدًا عن الغرفة."), 13, wrap: true));
                if (_usb.Count == 0) v.Children.Add(Ui.T(L.T("لا يوجد جهاز USB برقم تسلسلي موصول الآن."), 13, FontWeight.Normal, Ui.Orange));
                foreach (var d in _usb)
                    v.Children.Add(Ui.Plain(Ui.H(8, Ui.Glyph("usb", 14, Ui.Secondary), Ui.T(d.Name, 13), Ui.Caption(d.Serial.Length > 8 ? "…" + d.Serial[^6..] : d.Serial)),
                        () => { l.UsbSerial = d.Serial; l.UsbName = d.Name; Render(); }));
                v.Children.Add(Ui.Btn(L.T("تحديث القائمة"), () => { _usb = UsbKeys.Connected(); Render(); }, small: true));
                return v;
            }
            case LockKind.QrCode:
                return Ui.Sec(L.T("يحتاج المزامنة مع الآيفون عبر Wi-Fi، وهي غير متاحة في نسخة ويندوز بعد."), 13, wrap: true);
            case LockKind.Reason:
            {
                var v = Ui.V(8, Ui.Stepper(() => L.T("%lld كلمة", l.MinWords), l.MinWords, _locked ? o.MinWords : 5, 200, 5, n => l.ReasonWords = n),
                    Ui.Sec(L.T("تكتب السبب بيدك، بلا نسخ ولصق. ترى أعذارك السابقة أمامك، فتعرف هل هي حاجة حقيقية."), 13, wrap: true),
                    Ui.Link(L.T("أسبابك السابقة"), () => { _showReasons = !_showReasons; Render(); }));
                if (_showReasons) v.Children.Add(ReasonsList.Build());
                return v;
            }
            default:
            {
                var next = S.Prayers.Occurrences().FirstOrDefault(p => p.Date > DateTime.Now);
                return next.City != null
                    ? Ui.Sec(L.T("إن شغّلته الآن، يُفتح بعد أن تسجّل صلاة %@ (%@) في سجل الصلاة.", next.Prayer.LocalizedName(), BlockStatusText.When(next.Date, DateTime.Now)), 13, wrap: true)
                    : Ui.H(6, Ui.Glyph("warning", 14, Ui.Orange), Ui.T(L.T("لا توجد مواقيت صلاة قادمة: أضفها أولًا، وإلا لن يُفتح هذا القفل."), 13, FontWeight.Normal, Ui.Orange, wrap: true));
            }
        }
    }

    /// <summary>What must be filled in before this lock can be saved (the Mac's LockStep.problem).</summary>
    private string? Problem(BlockLock l) => l.Kind switch
    {
        LockKind.OtherPassword when string.IsNullOrEmpty(l.PasswordHash) => L.T("اطلب من الشخص الآخر أن يكتب كلمة السر ويحفظها أولًا."),
        LockKind.UsbKey when string.IsNullOrEmpty(l.UsbSerial) => L.T("اختر الجوال أو الفلاشة التي تكون مفتاح القفل."),
        LockKind.QrCode when string.IsNullOrEmpty(l.QrToken) => L.T("أنشئ رمز QR أولًا."),
        LockKind.Prayer when !S.Prayers.Occurrences().Any(p => p.Date > DateTime.Now) => L.T("لا توجد مواقيت صلاة قادمة: أضفها أولًا."),
        _ => null,
    };

    // MARK: Save

    private void Save()
    {
        int i = Engine.Blocks.FindIndex(b => b.Id == _id);
        if (i < 0) { MainWindow.Current.ClosePopup(); return; }
        var n = _draft.Clone();
        if (n.Name.Trim().Length == 0) n.Name = L.T("حظر");
        n.Name = n.Name.Trim();
        n.Schedule.Slots = BlockSchedule.Merged(_cells);
        if (n.Lock.Kind == LockKind.Timer && n.Lock.Until == null) n.Lock.Until = DateTime.Now.AddHours(1);
        if (Problem(n.Lock) is string p) { _problem = p; _step = 3; Render(); return; }
        _problem = null;
        if (!SameLock(n.Lock, _original.Lock))
        {
            n.Lock.LockedAt = TrustedClock.Now;
            n.Lock.LockedBoot = LockCheck.BootSession() is { Length: > 0 } boot ? boot : null;
            n.Lock.UnlockRequestedAt = null;
        }
        if (_locked)
        {
            var why = LockGuard.Loosenings(_original, n);
            if (why.Count > 0) { _refusal = why; Render(); return; }
        }
        n.Enabled = Engine.Blocks[i].Enabled;
        Engine.Blocks[i] = n;
        Engine.Save();
        if (Engine.LastRefusal is string r) { _refusal = new() { r }; Render(); return; }
        MainWindow.Current.ClosePopup();
        _onSaved();
    }

    private static bool SameLock(BlockLock a, BlockLock b) =>
        System.Text.Json.JsonSerializer.Serialize(a, AppleJson.Options) == System.Text.Json.JsonSerializer.Serialize(b, AppleJson.Options);
}
