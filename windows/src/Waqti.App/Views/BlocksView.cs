using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.VisualTree;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Blocks screen, laid out like Cold Turkey Blocker: the blocks on one side (each with its switch and a
/// status line), the selected block's editor on the other with five tabs (sites, programs, schedule, break, lock),
/// a «تجميد الجهاز» page, and a strip with the blocking service and today's attempts at the bottom.
/// Every change is saved at once. While a block is locked it can only get stricter: anything that loosens it is
/// refused (LockGuard), adding sites or programs is always allowed.</summary>
public sealed class BlocksView : Screen
{
    public static int InitialPage;
    private int _page = InitialPage;         // 0 blocks, 1 freeze
    private Guid? _selected;
    /// <summary>Editor tab to open first (the hidden --tab of a snapshot run).</summary>
    public static int InitialTab;
    private int _tab = InitialTab;           // 0 sites, 1 programs, 2 schedule, 3 break, 4 lock
    private string? _alert;
    private string _siteInput = "", _exceptionInput = "", _keywordInput = "";
    private BlockLock? _lockDraft;           // lock being chosen, applied with «قفل»
    private Guid? _lockDraftFor;
    private BlockEngine Engine => S.Engine;

    public override void OnPulse(int tick)
    {
        // Don't rebuild while typing in a field.
        if (tick % 5 == 0 && FocusManager()?.GetFocusedElement() is not TextBox) Render();
    }

    private IFocusManager? FocusManager() => TopLevel.GetTopLevel(this)?.FocusManager;

    private BlockList? Selected
    {
        get
        {
            var b = Engine.Blocks.FirstOrDefault(x => x.Id == _selected) ?? Ordered.FirstOrDefault();
            _selected = b?.Id;
            return b;
        }
    }

    // Blocks that are on go to the top, like Cold Turkey.
    private IEnumerable<BlockList> Ordered =>
        Engine.Blocks.OrderBy(b => b.Enabled ? 0 : 1).ThenBy(b => b.Name, StringComparer.CurrentCulture);

    protected override Control Build()
    {
        var root = new DockPanel();
        var header = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("الحظر")) },
            new Control[] { Ui.Segmented(new[] { L.T("المواقع والتطبيقات"), L.T("تجميد الجهاز") }, _page, i => { _page = i; Render(); }, 300) });
        header.Margin = new Thickness(24, 18, 24, 12);
        var top = Ui.V(0, header);
        if (_alert != null) top.Children.Add(Notice(_alert, Ui.Accent, "info", Ui.Btn(L.T("حسنًا"), () => { _alert = null; Render(); }, small: true)));
        DockPanel.SetDock(top, Dock.Top);
        root.Children.Add(top);
        var footer = Footer();
        DockPanel.SetDock(footer, Dock.Bottom);
        root.Children.Add(footer);
        root.Children.Add(_page == 0 ? BlocksPage() : FreezePage());
        return root;
    }

    /// <summary>A calm note: tinted card with an icon, text and an optional action (no full-width yellow bar).</summary>
    private static Control Notice(string text, IBrush color, string icon, Control? action = null)
    {
        var row = new DockPanel();
        var ic = Ui.Glyph(icon, 16, color);
        ic.Margin = new Thickness(0, 0, 10, 0);
        DockPanel.SetDock(ic, Dock.Left);
        row.Children.Add(ic);
        if (action != null) { DockPanel.SetDock(action, Dock.Right); action.Margin = new Thickness(10, 0, 0, 0); row.Children.Add(action); }
        row.Children.Add(Ui.T(text, 13, wrap: true));
        return new Border
        {
            Background = Ui.Tint(color, Ui.IsDark ? 0.12 : 0.08), BorderBrush = Ui.Tint(color, 0.25), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 9), Margin = new Thickness(24, 0, 24, 12), Child = row,
        };
    }

    // MARK: Blocks page: list | editor

    private Control BlocksPage()
    {
        if (Engine.Blocks.Count == 0)
        {
            var empty = Ui.V(16, Ui.Empty(L.T("لا يوجد لديك أي حظر"), L.T("أنشئ أول حظر: ضع فيه المواقع والتطبيقات التي تشتّتك، وحدّد متى يعمل."), "hand",
                Ui.Btn(L.T("حظر جديد"), AddBlock, prominent: true)));
            if (S.ServiceHealth != ServiceHealth.Working) empty.Children.Insert(0, ServiceNotice());
            return Ui.Scroll(empty);
        }
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("280,*"), Margin = new Thickness(24, 0, 24, 16) };
        var list = ListPane();
        grid.Children.Add(list);
        var editor = Selected is BlockList b ? Editor(b) : new Border();
        editor.Margin = new Thickness(16, 0, 0, 0);
        Grid.SetColumn(editor, 1);
        grid.Children.Add(editor);
        if (S.ServiceHealth == ServiceHealth.Working) return grid;
        var d = new DockPanel();
        var n = ServiceNotice();
        DockPanel.SetDock(n, Dock.Top);
        d.Children.Add(n); d.Children.Add(grid);
        return d;
    }

    private Control ServiceNotice()
    {
        var health = S.ServiceHealth;
        var install = Ui.Btn(health == ServiceHealth.NotInstalled ? L.T("تثبيت خدمة الحظر") : L.T("أعد تثبيت خدمة الحظر"), async () =>
        {
            await S.Service.InstallAsync();
            await Task.Run(S.RefreshServiceState);
            Render();
        }, prominent: true, small: true);
        install.IsEnabled = OperatingSystem.IsWindows();
        var text = health switch
        {
            ServiceHealth.NotInstalled => L.T("تُحظر البرامج الآن. أما المواقع فتحتاج إلى «خدمة الحظر»، ويطلب تثبيتها موافقة المسؤول (UAC) مرة واحدة."),
            _ => S.Service.HealthLabel + ". " + L.T("أعد تثبيتها ليبقى الحظر ثابتًا حتى لو أُغلق وقتي (موافقة المسؤول مرة واحدة)."),
        };
        return Notice(text, health == ServiceHealth.NotInstalled ? Ui.Orange : Ui.Red, "shield", install);
    }

    private Control ListPane()
    {
        var v = Ui.V(6);
        foreach (var b in Ordered) v.Children.Add(BlockRow(b));
        var add = Ui.ToolBtn("plus.circle", L.T("حظر جديد"), AddBlock, Ui.Accent);
        add.Margin = new Thickness(4, 6, 0, 0);
        v.Children.Add(add);
        v.Children.Add(new Border { Height = 8 });
        v.Children.Add(Ui.Caption(L.T("كل قائمة تصلح أيضًا «قائمة حظر» لجلسة تركيز: اخترها عند بدء الجلسة، فتعمل طوال الجلسة فقط، حتى لو كانت مطفأة هنا."), wrap: true));
        return Ui.Scroll(v);
    }

    private (string text, IBrush color) Status(BlockList b)
    {
        var now = DateTime.Now;
        if (!b.Enabled) return (L.T("متوقف"), Ui.Secondary);
        var lockNote = IsLocked(b) ? LockShort(b) : null;
        string With(string s) => lockNote == null ? s : s + " · " + lockNote;
        if (Engine.Active.Any(a => a.Id == b.Id))
        {
            var next = Engine.NextChange(b, now);
            return (With(next is DateTime n && b.Schedule.Mode != ScheduleMode.Always ? L.T("يعمل حتى %@", Format.Clock(n)) : L.T("يعمل الآن")), Ui.Green);
        }
        if (Engine.InSchedule(b, now) && Engine.InBreak(b, now))
        {
            var next = Engine.NextChange(b, now);
            return (With(next is DateTime n ? L.T("في استراحة حتى %@", Format.Clock(n)) : L.T("في استراحة")), Ui.Accent);
        }
        var start = Engine.NextChange(b, now);
        return (With(start is DateTime s ? L.T("يبدأ %@", BlockLock.Short(s)) : L.T("في انتظار وقته")), Ui.Secondary);
    }

    private string? LockShort(BlockList b) => b.Lock.Kind switch
    {
        LockKind.Timer when b.Lock.Until is DateTime u => L.T("مقفل حتى %@", Format.Clock(u)),
        LockKind.None => null,
        _ => L.T("مقفل"),
    };

    private Control BlockRow(BlockList b)
    {
        bool on = b.Id == _selected;
        var (status, color) = Status(b);
        var sw = Ui.Switch(b.Enabled, v => SetEnabled(b, v));
        var name = Ui.T(b.Name, 14, FontWeight.SemiBold);
        var line = Ui.H(5, Ui.Dot(color, 7), Ui.T(status, 12, FontWeight.Normal, color == Ui.Secondary ? Ui.Secondary : color));
        var text = Ui.V(3, Ui.H(6, name, IsLocked(b) ? Ui.Glyph("lock", 12, Ui.Secondary) : null), line);
        var row = new DockPanel();
        DockPanel.SetDock(sw, Dock.Right);
        row.Children.Add(sw);
        row.Children.Add(text);
        var card = new Border
        {
            Child = row, Padding = new Thickness(12, 10), CornerRadius = new CornerRadius(10),
            Background = on ? Ui.Selection : Ui.Fill, BorderBrush = on ? Ui.Tint(Ui.Accent, 0.6) : Brushes.Transparent, BorderThickness = new Thickness(1),
            Cursor = new Cursor(StandardCursorType.Hand),
        };
        card.PointerReleased += (_, e) => { if (e.Source is Visual v && IsInside(v, sw)) return; _selected = b.Id; _lockDraft = null; Render(); };
        card.ContextMenu = RowMenu(b);
        return card;
    }

    private static bool IsInside(Visual v, Visual container)
    {
        for (Visual? x = v; x != null; x = x.GetVisualParent()) if (x == container) return true;
        return false;
    }

    private ContextMenu RowMenu(BlockList b)
    {
        var menu = new ContextMenu();
        menu.Items.Add(Ui.Item(L.T("نسخ"), () => Duplicate(b)));
        menu.Items.Add(new Separator());
        menu.Items.Add(Ui.Item(L.T("حذف"), () => Delete(b)));
        return menu;
    }

    private void Duplicate(BlockList b)
    {
        var c = b.Clone(); c.Id = Guid.NewGuid(); c.Name += L.T(" (نسخة)"); c.Enabled = false; c.Lock = new BlockLock();
        Engine.Blocks.Add(c); Engine.Save(); _selected = c.Id; Render();
    }

    private void Delete(BlockList b)
    {
        if (!EnsureEditable(b)) return;
        Main.ShowPopup(Confirm(L.T("حذف «%@»؟", b.Name), L.T("يُحذف هذا الحظر وكل ما فيه."), L.T("حذف"), () =>
        {
            var r = Engine.TryDelete(b.Id);
            if (r.State != LockState.Free) _alert = L.T("«%@» مقفل. %@", b.Name, r.Reason);
            else { Engine.Tick(DateTime.Now); _selected = null; }
            Render();
        }), 420);
    }

    // MARK: Editor

    private Control Editor(BlockList b)
    {
        var name = Ui.Field(b.Name, L.T("اسم الحظر"), _ => { });
        name.FontSize = 18; name.FontWeight = FontWeight.SemiBold;
        name.MinWidth = 240;
        name.BorderThickness = new Thickness(0); name.Background = Brushes.Transparent;
        void Rename() { var n = (name.Text ?? "").Trim(); if (n.Length > 0 && n != b.Name) { Engine.Update(b.Id, x => x.Name = n); Render(); } }
        name.LostFocus += (_, _) => Rename();
        Ui.OnEnter(name, Rename);
        var more = Ui.MenuButton(Ui.Glyph("ellipsis", 16, Ui.Secondary), m =>
        {
            m.Items.Add(Ui.Item(L.T("نسخ"), () => Duplicate(b)));
            m.Items.Add(Ui.Item(L.T("حذف"), () => Delete(b)));
        }, L.T("المزيد"));
        var head = Ui.Bar(new Control[] { name }, new Control[] { more });

        var tabs = Ui.Segmented(new[] { L.T("المواقع"), L.T("التطبيقات"), L.T("الجدول"), L.T("الاستراحة"), L.T("القفل") }, _tab, i => { _tab = i; Render(); });
        tabs.HorizontalAlignment = HorizontalAlignment.Stretch;
        var top = Ui.V(10, head, tabs);
        if (IsLocked(b)) top.Children.Add(LockBanner(b));
        Control body = _tab switch
        {
            0 => SitesTab(b),
            1 => AppsTab(b),
            2 => ScheduleTab(b),
            3 => BreakTab(b),
            _ => LockTab(b),
        };
        var d = new DockPanel();
        DockPanel.SetDock(top, Dock.Top);
        top.Margin = new Thickness(0, 0, 0, 12);
        d.Children.Add(top);
        d.Children.Add(Ui.Scroll(body));
        var card = Ui.Card(d, 16, 12);
        card.BorderBrush = Ui.Line; card.BorderThickness = new Thickness(Ui.IsDark ? 0 : 1);
        return card;
    }

    private Control LockBanner(BlockList b)
    {
        var st = Engine.LockStateOf(b);
        Control? action = null;
        string text;
        switch (b.Lock.Kind)
        {
            case LockKind.RandomText:
                text = L.T("مقفل: لتخفيفه أو إيقافه اكتب %lld حرفًا عشوائيًا.", b.Lock.TextLength);
                action = Ui.Btn(L.T("فتح القفل…"), () => EnsureEditable(b), small: true);
                break;
            case LockKind.Delay when b.Lock.UnlockRequestedAt is DateTime r:
                text = L.T("طلبت فتح القفل. يُفتح عند %@.", Format.Clock(r.AddMinutes(b.Lock.DelayMinutes)));
                break;
            case LockKind.Delay:
                text = L.T("مقفل بمهلة %lld دقيقة: اطلب الفتح، فيُفتح بعد المهلة.", b.Lock.DelayMinutes);
                action = Ui.Btn(L.T("اطلب فتح القفل"), () => { Engine.RequestDelayUnlock(b.Id); Render(); }, small: true);
                break;
            case LockKind.Restart:
                text = L.T("مقفل حتى إعادة تشغيل الجهاز.");
                break;
            default:
                text = st.Reason.Length > 0 ? st.Reason : L.T("مقفل");
                break;
        }
        var v = Ui.V(2, Ui.T(text, 13, FontWeight.SemiBold, wrap: true), Ui.Caption(L.T("يمكنك إضافة المزيد فقط: لا حذف ولا تخفيف حتى يُفتح القفل."), wrap: true));
        var row = new DockPanel();
        var ic = Ui.Glyph("lock", 16, Ui.Orange);
        ic.Margin = new Thickness(0, 0, 10, 0);
        DockPanel.SetDock(ic, Dock.Left);
        row.Children.Add(ic);
        if (action != null) { DockPanel.SetDock(action, Dock.Right); row.Children.Add(action); }
        row.Children.Add(v);
        return new Border { Background = Ui.Tint(Ui.Orange, Ui.IsDark ? 0.12 : 0.08), CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 8), Child = row };
    }

    // MARK: Sites tab

    private Control SitesTab(BlockList b)
    {
        bool all = b.BlockInternet == true;
        var internet = Ui.Bar(new Control[] { Ui.V(2, Ui.T(L.T("احظر الإنترنت كله إلا الاستثناءات"), 13, FontWeight.SemiBold),
                Ui.Caption(L.T("لا يبقى مفتوحًا إلا ما في قائمة الاستثناءات."), wrap: true)) },
            new Control[] { Ui.Switch(all, v => Apply(b, x => x.BlockInternet = v ? true : null)) });

        var blockCol = SiteColumn(b, L.T("قائمة الحظر"), b.Sites, _siteInput, s => _siteInput = s,
            L.T("مثل instagram.com أو youtube.com/shorts"), (x, s) => x.Sites.Add(s), (x, s) => x.Sites.Remove(s),
            Ui.MenuButton(Ui.H(4, Ui.T(L.T("فئات جاهزة"), 12, FontWeight.Normal, Ui.Accent), Ui.Glyph("chevron.down", 10, Ui.Accent)), m =>
            {
                foreach (var (cat, sites) in SiteCategories.All)
                    m.Items.Add(Ui.Item(cat, () => Apply(b, x => { foreach (var s in sites) if (!x.Sites.Contains(s)) x.Sites.Add(s); })));
            }));
        if (all) blockCol.Opacity = 0.45;
        var excCol = SiteColumn(b, L.T("الاستثناءات"), b.Exceptions, _exceptionInput, s => _exceptionInput = s,
            L.T("موقع يبقى مفتوحًا، مثل youtube.com/@channel"), (x, s) => x.Exceptions.Add(s), (x, s) => x.Exceptions.Remove(s), null);
        var cols = new Grid { ColumnDefinitions = new ColumnDefinitions("*,12,*") };
        cols.Children.Add(blockCol);
        Grid.SetColumn(excCol, 2);
        cols.Children.Add(excCol);

        return Ui.V(14,
            Ui.Card(internet, 12, 8),
            cols,
            KeywordsBox(b),
            Ui.Caption(L.T("يُحظر الموقع مع كل صفحاته. استخدم * لأي جزء: *.reddit.com لكل نطاقاته. الرابط الذي فيه مسار (مثل /shorts) والاستثناءات والكلمات تحتاج إلى إضافة المتصفح."), wrap: true));
    }

    private Control SiteColumn(BlockList b, string title, List<string> items, string input, Action<string> setInput, string hint,
        Action<BlockList, string> add, Action<BlockList, string> remove, Control? extra)
    {
        var field = Ui.Field(input, hint, setInput);
        field.FlowDirection = FlowDirection.LeftToRight;
        void Add()
        {
            var parts = (field.Text ?? "").Split(new[] { ',', ' ', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            Apply(b, x => { foreach (var p in parts) if (Sites.Normalize(p) is string s && !items.Contains(s)) add(x, s); });
            setInput("");
            Render();
        }
        Ui.OnEnter(field, Add);
        var addBtn = Ui.Btn(L.T("إضافة"), Add, small: true);
        var inputRow = new DockPanel();
        DockPanel.SetDock(addBtn, Dock.Right);
        addBtn.Margin = new Thickness(6, 0, 0, 0);
        inputRow.Children.Add(addBtn); inputRow.Children.Add(field);

        var list = Ui.V(0);
        bool locked = IsLocked(b);
        foreach (var s in items)
        {
            var site = s;
            var row = new DockPanel { Margin = new Thickness(8, 5) };
            if (!locked)
            {
                var x = Ui.IconBtn("xmark", () => Apply(b, bl => remove(bl, site)), L.T("حذف"), 11);
                DockPanel.SetDock(x, Dock.Right);
                row.Children.Add(x);
            }
            var label = Ui.H(8, s.Contains('/') || s.Contains('*') ? Ui.Glyph("globe", 14, Ui.Secondary) : Ui.SiteIcon(s, 16), Ui.T(s, 13));
            label.FlowDirection = FlowDirection.LeftToRight;
            label.HorizontalAlignment = L.IsRightToLeft ? HorizontalAlignment.Right : HorizontalAlignment.Left;
            row.Children.Add(label);
            list.Children.Add(row);
        }
        if (items.Count == 0) list.Children.Add(Ui.Pad(Ui.Caption(L.T("لا شيء بعد")), 10, 10));
        var box = new Border
        {
            Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8),
            Height = 220, Child = Ui.Scroll(list), Padding = new Thickness(2),
        };
        var head = Ui.Bar(new Control[] { Ui.T(title, 13, FontWeight.SemiBold), Ui.Caption(items.Count.ToString()) }, new Control?[] { extra });
        return Ui.V(8, head, inputRow, box);
    }

    private Control KeywordsBox(BlockList b)
    {
        var words = b.Keywords ?? new List<string>();
        var field = Ui.Field(_keywordInput, L.T("كلمة، مثل shorts أو reels"), s => _keywordInput = s, 220);
        void Add()
        {
            var w = (field.Text ?? "").Trim();
            if (w.Length == 0) return;
            Apply(b, x => { x.Keywords ??= new(); if (!x.Keywords.Contains(w, StringComparer.OrdinalIgnoreCase)) x.Keywords.Add(w); });
            _keywordInput = "";
            Render();
        }
        Ui.OnEnter(field, Add);
        var chips = new WrapPanel();
        foreach (var w in words)
        {
            var word = w;
            var chip = new Border
            {
                Background = Ui.FillStrong, CornerRadius = new CornerRadius(12), Padding = new Thickness(10, 3, 4, 3), Margin = new Thickness(0, 0, 6, 6),
                Child = Ui.H(4, Ui.T(w, 12), IsLocked(b) ? null : Ui.IconBtn("xmark", () => Apply(b, x => x.Keywords?.Remove(word)), L.T("حذف"), 9)),
            };
            chips.Children.Add(chip);
        }
        return Ui.V(8,
            Ui.T(L.T("كلمات تحظر الصفحة أو النافذة"), 13, FontWeight.SemiBold),
            Ui.Caption(L.T("تُحظر كل صفحة أو نافذة يحتوي عنوانها على إحدى هذه الكلمات."), wrap: true),
            Ui.H(6, field, Ui.Btn(L.T("إضافة"), Add, small: true)),
            chips);
    }

    // MARK: Programs tab

    private Control AppsTab(BlockList b)
    {
        var pick = Ui.Btn(L.T("إضافة برنامج…"), () => _ = PickApps(b));
        var recent = Ui.MenuButton(Ui.H(4, Ui.T(L.T("من البرامج المستخدمة مؤخرًا"), 13, FontWeight.Normal, Ui.Accent), Ui.Glyph("chevron.down", 10, Ui.Accent)), m =>
        {
            foreach (var r in ActivitySummary.Applications(S.Events(DateTime.Now.AddDays(-14), DateTime.Now)).Take(30))
            {
                var row = r;
                if (row.BundleId == null || row.BundleId == "waqt.manual" || b.Apps.Any(a => a.BundleId == row.BundleId)) continue;
                m.Items.Add(Ui.Item(row.Title, () => Apply(b, x => x.Apps.Add(new BlockedApp { BundleId = row.BundleId, Name = row.Title }))));
            }
            if (m.Items.Count == 0) m.Items.Add(Ui.Item(L.T("لا يوجد بعد"), () => { }, false));
        });
        bool locked = IsLocked(b);
        var list = Ui.V(0);
        foreach (var a in b.Apps)
        {
            var id = a.BundleId;
            var row = new DockPanel { Margin = new Thickness(10, 6) };
            if (!locked)
            {
                var x = Ui.IconBtn("xmark", () => Apply(b, bl => bl.Apps.RemoveAll(p => p.BundleId == id)), L.T("حذف"), 11);
                DockPanel.SetDock(x, Dock.Right);
                row.Children.Add(x);
            }
            row.Children.Add(Ui.H(10, Ui.AppIcon(a.BundleId, 22), Ui.V(0, Ui.T(a.Name, 13), Ui.Caption(a.BundleId))));
            list.Children.Add(row);
        }
        if (b.Apps.Count == 0) list.Children.Add(Ui.Pad(Ui.Caption(L.T("لا شيء بعد")), 10, 10));
        var box = new Border
        {
            Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8),
            MinHeight = 200, Child = list, Padding = new Thickness(2),
        };
        return Ui.V(10, Ui.H(10, pick, recent), box, Ui.Caption(L.T("يُغلق البرنامج المحظور بمجرد فتحه، ويُحسب ذلك محاولة."), wrap: true));
    }

    private async Task PickApps(BlockList b)
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            AllowMultiple = true,
            FileTypeFilter = new[] { new FilePickerFileType(L.T("البرامج")) { Patterns = new[] { "*.exe", "*.lnk" } } },
        });
        var added = new List<BlockedApp>();
        foreach (var f in files)
        {
            var path = f.TryGetLocalPath() ?? f.Name;
            var exe = Path.GetFileName(path).ToLowerInvariant();
            if (exe.EndsWith(".lnk")) exe = Path.GetFileNameWithoutExtension(exe) + ".exe";   // best effort for shortcuts
            if (b.Apps.Any(a => a.BundleId == exe) || added.Any(a => a.BundleId == exe)) continue;
            string name;
            try { name = FileVersionInfo.GetVersionInfo(path).FileDescription ?? ""; } catch { name = ""; }
            if (string.IsNullOrWhiteSpace(name)) name = Path.GetFileNameWithoutExtension(path);
            if (File.Exists(path) && path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) Icons.RememberExe(exe, path);
            added.Add(new BlockedApp { BundleId = exe, Name = name });
        }
        if (added.Count > 0) Apply(b, x => x.Apps.AddRange(added));
    }

    // MARK: Schedule tab

    private Control ScheduleTab(BlockList b)
    {
        var modes = Ui.Segmented(new[] { L.T("دائم"), L.T("جدول أسبوعي"), L.T("من التقويم") }, (int)b.Schedule.Mode,
            i => Apply(b, x => x.Schedule = new BlockSchedule { Mode = (ScheduleMode)i, Slots = x.Schedule.Slots, CalendarIds = x.Schedule.CalendarIds }), 360);
        Control body = b.Schedule.Mode switch
        {
            ScheduleMode.Always => Ui.Sec(L.T("يعمل طوال مدة تفعيله: من لحظة تشغيله حتى تُوقفه (إن سمح القفل بذلك)."), 13, wrap: true),
            ScheduleMode.Weekly => Weekly(b),
            _ => CalendarPicker(b),
        };
        return Ui.V(12, modes, body);
    }

    private Control Weekly(BlockList b)
    {
        var cells = b.Schedule.Cells;
        var ghosts = Engine.Blocks.Where(x => x.Id != b.Id && x.Enabled && x.Schedule.Mode == ScheduleMode.Weekly)
            .Select(x => (x.Schedule.Cells, Ui.Secondary)).ToList();
        var lines = S.Prayers.Occurrences().Where(o => o.Date.Date == DateTime.Today).Select(o => (o.Prayer.LocalizedName(), o.Date.Hour * 60 + o.Date.Minute)).ToList();
        var grid = new WeekGrid(cells) { Ghosts = ghosts, PrayerLines = lines, Editable = true, HourH = 16 };
        void Save(HashSet<WeekCell> c) => Apply(b, x => x.Schedule = new BlockSchedule { Mode = ScheduleMode.Weekly, Slots = BlockSchedule.Merged(c), CalendarIds = x.Schedule.CalendarIds }, render: false);
        grid.CellsChanged += () => Save(grid.Cells);
        var copyAll = Ui.Btn(L.T("نسخ الأحد إلى كل الأيام"), () => { CopySunday(grid.Cells, Enumerable.Range(1, 7), false); Save(grid.Cells); Render(); }, small: true);
        var copyWeek = Ui.Btn(L.T("نسخ الأحد إلى أيام الأسبوع (دون الجمعة والسبت)"), () => { CopySunday(grid.Cells, Enumerable.Range(1, 5), true); Save(grid.Cells); Render(); }, small: true);
        var clear = Ui.Btn(L.T("مسح الكل"), () => { grid.Cells.Clear(); Save(grid.Cells); Render(); }, small: true);
        return Ui.V(10,
            Ui.Caption(L.T("اسحب على الشبكة لتلوين أوقات الحظر، واسحب على الملوّن لمسحه. الخانات الباهتة حظر آخر، والخط البرتقالي وقت الصلاة."), wrap: true),
            new Border { Child = grid, Height = 22 + 24 * 16 + 6, Background = Ui.ListBg, CornerRadius = new CornerRadius(8), ClipToBounds = true },
            Ui.Bar(new Control[] { copyAll, copyWeek }, new Control[] { clear }));
    }

    private static void CopySunday(HashSet<WeekCell> cells, IEnumerable<int> days, bool keepWeekend)
    {
        var sunday = cells.Where(c => c.Weekday == 1).Select(c => c.Minute).ToList();
        var keep = keepWeekend ? cells.Where(c => c.Weekday == 6 || c.Weekday == 7).ToList() : new List<WeekCell>();
        cells.Clear();
        foreach (var c in keep) cells.Add(c);
        foreach (var d in days) foreach (var m in sunday) cells.Add(new WeekCell(d, m));
    }

    private Control CalendarPicker(BlockList b)
    {
        if (!S.Calendar.HasFeeds)
            return Ui.V(10, Ui.Sec(L.T("أضف تقويمك برابط iCal من شاشة «التقويم» أولًا."), 13, wrap: true),
                Ui.Btn(L.T("فتح التقويم"), () => MainWindow.Current.Select(AppSection.Schedule)));
        var v = Ui.V(8, Ui.Caption(L.T("يعمل الحظر ما دام هناك حدث جارٍ في التقاويم التي تختارها، وينتهي بانتهاء الحدث. وإذا أجّلت الحدث، يتأجل الحظر معه."), wrap: true));
        foreach (var f in S.Calendar.Feeds)
        {
            var id = f.Id;
            var c = new CheckBox { IsChecked = b.Schedule.CalendarIds.Contains(id), Content = Ui.H(6, Ui.Dot(Ui.Hex(f.Color), 10), Ui.T(f.Name)) };
            c.Click += (_, _) => Apply(b, x =>
            {
                var ids = x.Schedule.CalendarIds.ToList();
                if (c.IsChecked == true) { if (!ids.Contains(id)) ids.Add(id); } else ids.Remove(id);
                x.Schedule = new BlockSchedule { Mode = ScheduleMode.Calendar, Slots = x.Schedule.Slots, CalendarIds = ids };
            });
            v.Children.Add(c);
        }
        return v;
    }

    // MARK: Break tab

    /// <summary>One choice in a list of options: radio dot, title, what it means, and its settings when chosen.</summary>
    private static Control Option(bool on, string icon, string title, string meaning, Action choose, Control? settings = null)
    {
        var dot = new Border
        {
            Width = 16, Height = 16, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(on ? 5 : 1.5),
            BorderBrush = on ? Ui.Accent : Ui.Tertiary, Background = on ? Brushes.White : Brushes.Transparent, VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(0, 2, 0, 0),
        };
        var text = Ui.V(3, Ui.H(6, Ui.Glyph(icon, 14, on ? Ui.Accent : Ui.Secondary), Ui.T(title, 14, FontWeight.SemiBold)), Ui.Sec(meaning, 12, wrap: true));
        if (on && settings != null) { settings.Margin = new Thickness(0, 6, 0, 0); text.Children.Add(settings); }
        var row = new DockPanel();
        DockPanel.SetDock(dot, Dock.Left);
        text.Margin = new Thickness(12, 0, 0, 0);
        row.Children.Add(dot); row.Children.Add(text);
        var card = new Border
        {
            Child = row, Padding = new Thickness(14, 12), CornerRadius = new CornerRadius(10),
            Background = on ? Ui.Tint(Ui.Accent, Ui.IsDark ? 0.12 : 0.07) : Ui.Fill,
            BorderBrush = on ? Ui.Tint(Ui.Accent, 0.55) : Ui.Line, BorderThickness = new Thickness(1),
            Cursor = new Cursor(StandardCursorType.Hand),
        };
        card.PointerReleased += (_, e) =>
        {
            // Clicks on the option's own settings don't re-choose it.
            if (settings != null && e.Source is Visual v && IsInside(v, settings)) return;
            if (!on) choose();
        };
        return card;
    }

    private Control BreakTab(BlockList b)
    {
        var r = b.BreakRule;
        BreakRule With(BreakKind k) => new() { Kind = k, WorkMinutes = r.WorkMinutes, RestMinutes = r.RestMinutes, AllowanceMinutes = r.AllowanceMinutes };
        var pomodoro = Ui.H(16,
            Ui.Stepper(() => L.T("عمل %lld دقيقة", b.BreakRule.WorkMinutes), r.WorkMinutes, 5, 180, 5, n => Apply(b, x => x.BreakRule.WorkMinutes = n, render: false)),
            Ui.Stepper(() => L.T("استراحة %lld دقيقة", b.BreakRule.RestMinutes), r.RestMinutes, 1, 60, 1, n => Apply(b, x => x.BreakRule.RestMinutes = n, render: false)));
        var allowance = Ui.Stepper(() => L.T("مسموح %lld دقيقة في اليوم", b.BreakRule.AllowanceMinutes), r.AllowanceMinutes, 5, 240, 5,
            n => Apply(b, x => x.BreakRule.AllowanceMinutes = n, render: false));
        var pauses = new[] { 0, 5, 10, 15, 20, 30 };
        var prayer = Ui.Section(L.T("وقت الصلاة"), Ui.FormRow(L.T("عند الأذان"),
            Ui.Combo(pauses.Select(p => p == 0 ? L.T("يستمر الحظر") : L.T("يتوقف %lld دقائق", p)).ToList(), Math.Max(0, Array.IndexOf(pauses, b.PrayerPauseMinutes)),
                i => Apply(b, x => x.PrayerPauseMinutes = pauses[i]), 180)));
        return Ui.V(10,
            Option(r.Kind == BreakKind.None, "lock", L.T("بدون استراحة"), L.T("يعمل الحظر دون توقف طوال وقته."), () => Apply(b, x => x.BreakRule = With(BreakKind.None))),
            Option(r.Kind == BreakKind.Pomodoro, "clock", L.T("بومودورو"), L.T("يبدأ بالعمل. يتوقف الحظر أثناء الاستراحة، ثم يعود تلقائيًا."), () => Apply(b, x => x.BreakRule = With(BreakKind.Pomodoro)), pomodoro),
            Option(r.Kind == BreakKind.Allowance, "hourglass", L.T("وقت مسموح"), L.T("يمكنك استخدام المحظور حتى تنتهي الدقائق، ثم يُحظر حتى نهاية اليوم."), () => Apply(b, x => x.BreakRule = With(BreakKind.Allowance)), allowance),
            new Border { Height = 4 },
            prayer);
    }

    // MARK: Lock tab

    private Control LockTab(BlockList b)
    {
        if (_lockDraftFor != b.Id || _lockDraft == null)
        {
            var l = b.Lock;
            _lockDraft = new BlockLock { Kind = l.Kind, Until = l.Until, TextLength = l.TextLength, RangeStart = l.RangeStart, RangeEnd = l.RangeEnd, DelayMinutes = l.DelayMinutes };
            _lockDraftFor = b.Id;
        }
        var d = _lockDraft;
        void Choose(LockKind k) { d.Kind = k; Render(); }

        var until = d.Until ?? DateTime.Now.AddHours(1);
        d.Until ??= until;
        var date = new CalendarDatePicker { SelectedDate = until.Date, DisplayDateStart = DateTime.Today, SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
        var time = new TimePicker { SelectedTime = until.TimeOfDay, ClockIdentifier = "24HourClock" };
        date.SelectedDateChanged += (_, _) => { if (date.SelectedDate is DateTime x) d.Until = x.Date + (d.Until ?? until).TimeOfDay; };
        time.SelectedTimeChanged += (_, _) => { if (time.SelectedTime is TimeSpan t) d.Until = (d.Until ?? until).Date + t; };
        var timer = Ui.H(8, Ui.Sec(L.T("مقفل حتى")), date, time);

        var text = Ui.Stepper(() => L.T("%lld حرف", d.TextLength), d.TextLength, 10, 999, 10, n => d.TextLength = n);

        var ra = new TimePicker { SelectedTime = TimeSpan.FromMinutes(d.RangeStart), ClockIdentifier = "24HourClock" };
        var rb = new TimePicker { SelectedTime = TimeSpan.FromMinutes(d.RangeEnd), ClockIdentifier = "24HourClock" };
        ra.SelectedTimeChanged += (_, _) => { if (ra.SelectedTime is TimeSpan t) d.RangeStart = (int)t.TotalMinutes; };
        rb.SelectedTimeChanged += (_, _) => { if (rb.SelectedTime is TimeSpan t) d.RangeEnd = (int)t.TotalMinutes; };
        var range = Ui.H(8, Ui.Sec(L.T("من")), ra, Ui.Sec(L.T("إلى")), rb);

        var delay = Ui.Stepper(() => L.T("%lld دقيقة", d.DelayMinutes), d.DelayMinutes, 1, 1440, 5, n => d.DelayMinutes = n);

        bool changed = d.Kind != b.Lock.Kind || (d.Kind == LockKind.Timer && d.Until != b.Lock.Until) || (d.Kind == LockKind.RandomText && d.TextLength != b.Lock.TextLength)
            || (d.Kind == LockKind.Range && (d.RangeStart != b.Lock.RangeStart || d.RangeEnd != b.Lock.RangeEnd)) || (d.Kind == LockKind.Delay && d.DelayMinutes != b.Lock.DelayMinutes);
        var apply = Ui.Btn(d.Kind == LockKind.None ? L.T("حفظ") : L.T("قفل"), () =>
        {
            var next = new BlockLock { Kind = d.Kind, Until = d.Kind == LockKind.Timer ? d.Until ?? DateTime.Now.AddHours(1) : d.Until, TextLength = d.TextLength,
                RangeStart = d.RangeStart, RangeEnd = d.RangeEnd, DelayMinutes = d.DelayMinutes, LockedAt = DateTime.Now };
            if (Apply(b, x => x.Lock = next)) { _lockDraft = null; _alert = next.Kind == LockKind.None ? null : L.T("تم قفل «%@»: %@.", b.Name, next.Label); Render(); }
        }, prominent: true);
        apply.IsEnabled = changed;

        return Ui.V(10,
            Option(d.Kind == LockKind.None, "lock.open", L.T("بدون قفل"), L.T("يمكنك إيقاف الحظر أو تعديله في أي وقت."), () => Choose(LockKind.None)),
            Option(d.Kind == LockKind.Timer, "clock", L.T("مؤقت"), L.T("لا يمكنك إيقافه أو تخفيفه قبل الوقت الذي تختاره. ولا يفتحه تغيير ساعة الجهاز."), () => Choose(LockKind.Timer), timer),
            Option(d.Kind == LockKind.RandomText, "text", L.T("نص عشوائي"), L.T("لإيقافه أو تخفيفه تكتب نصًا عشوائيًا بطوله دون خطأ، ولا يمكن لصقه."), () => Choose(LockKind.RandomText), text),
            Option(d.Kind == LockKind.Range, "calendar", L.T("فترة"), L.T("التعديل مسموح فقط بين ساعتين تختارهما، ومقفل باقي اليوم."), () => Choose(LockKind.Range), range),
            Option(d.Kind == LockKind.Delay, "hourglass", L.T("مهلة"), L.T("تطلب فتح القفل، فيُفتح بعد المهلة. وغالبًا تزول الرغبة قبلها."), () => Choose(LockKind.Delay), delay),
            Option(d.Kind == LockKind.Restart, "power", L.T("حتى إعادة التشغيل"), L.T("لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز."), () => Choose(LockKind.Restart)),
            Ui.Bar(new Control[] { Ui.Caption(L.T("يبدأ القفل عند تشغيل الحظر، ويُطبَّق على الإيقاف والحذف وكل تخفيف."), wrap: true) }, new Control[] { apply }));
    }

    // MARK: Changes and locks

    private bool IsLocked(BlockList b) => Engine.EditCheck(b).State != LockState.Free;

    /// <summary>Applies a change and saves. A locked block refuses anything that makes it looser.</summary>
    private bool Apply(BlockList b, Action<BlockList> change, bool render = true)
    {
        var next = b.Clone();
        change(next);
        if (IsLocked(b) && LockGuard.IsLoosening(b, next))
        {
            _alert = L.T("«%@» مقفل: يمكنك إضافة المزيد فقط، لا الحذف أو التخفيف.", b.Name);
            Render();
            return false;
        }
        Engine.Update(b.Id, change);
        Engine.Tick(DateTime.Now);
        if (Engine.LastRefusal is string why) { _alert = why; Render(); return false; }
        if (render) Render();
        return true;
    }

    private bool EnsureEditable(BlockList b)
    {
        var st = Engine.EditCheck(b);
        switch (st.State)
        {
            case LockState.Free: return true;
            case LockState.NeedsText:
                Main.ShowPopup(new UnlockSheet(b.Id, () => { Engine.MarkUnlocked(b.Id); Render(); }), 620);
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

    private void SetEnabled(BlockList b, bool on)
    {
        if (on || EnsureEditable(b))
        {
            var r = Engine.TrySetEnabled(b.Id, on);
            if (r.State != LockState.Free) _alert = L.T("«%@» مقفل. %@", b.Name, r.Reason);
        }
        Render();
    }

    private void AddBlock()
    {
        string name = L.T("حظر جديد"); int n = 2;
        while (Engine.Blocks.Any(x => x.Name == name)) { name = L.T("حظر جديد %lld", n); n++; }
        var b = BlockList.New(name);
        Engine.Blocks.Add(b);
        Engine.Save();
        _selected = b.Id;
        _tab = 0;
        _page = 0;
        Render();
    }

    // MARK: Footer: service · lock · attempts

    private Control Footer()
    {
        var health = S.ServiceHealth;
        bool inst = health == ServiceHealth.Working;
        var hc = inst ? Ui.Green : health == ServiceHealth.NotInstalled ? Ui.Orange : Ui.Red;
        var service = Ui.H(6, Ui.Glyph(inst ? "shield.check" : "shield", 14, hc), Ui.T(S.Service.HealthLabel, 12, FontWeight.Normal, hc));
        bool anyLock = Engine.AnyLockActive;
        var lead = new List<Control?>
        {
            service,
            Ui.H(5, Ui.Glyph(anyLock ? "lock" : "lock.open", 13, Ui.Secondary), Ui.Caption(anyLock ? L.T("يوجد قفل فعّال") : L.T("لا يوجد قفل"))),
        };
        if (inst && !anyLock)
            lead.Add(Ui.Link(L.T("إزالة الخدمة"), async () => { await S.Service.UninstallAsync(); await Task.Run(S.RefreshServiceState); Render(); }));
        else if (!inst && OperatingSystem.IsWindows())
            lead.Add(Ui.Link(L.T("تثبيت خدمة الحظر"), async () => { await S.Service.InstallAsync(); await Task.Run(S.RefreshServiceState); Render(); }));
        var attempts = Ui.H(5, Ui.Glyph("hand", 13, Engine.AttemptsToday > 0 ? Ui.Red : Ui.Secondary),
            Ui.Caption(L.T("محاولات فتح المحظور اليوم: %lld", Engine.AttemptsToday)));
        var trail = new List<Control?> { attempts };
        if (S.Service.Message != null) trail.Insert(0, Ui.Caption(S.Service.Message));
        var bar = Ui.Bar(lead, trail, 16);
        bar.Margin = new Thickness(24, 8);
        return Ui.V(0, Ui.Separator(), bar);
    }

    // MARK: Freeze (Frozen Turkey)

    private int _freezeMinutes = 30;

    private Control FreezePage()
    {
        var st = S.Settings;
        var frozenUntil = S.Freeze?.Until;
        var frozen = frozenUntil != null;
        var chips = new WrapPanel();
        foreach (var m in new[] { 5, 15, 30, 45, 60, 90, 120 })
        {
            var mins = m;
            bool on = m == _freezeMinutes;
            var c = Ui.Plain(Ui.T(m < 60 ? L.T("%lld د", m) : L.T("%lld س", m / 60) + (m % 60 > 0 ? " " + L.T("%lld د", m % 60) : ""), 13, on ? FontWeight.SemiBold : FontWeight.Normal, on ? Brushes.White : Ui.Primary),
                () => { _freezeMinutes = mins; Render(); });
            c.Background = on ? Ui.Accent : Ui.FillStrong;
            c.CornerRadius = new CornerRadius(14);
            c.Padding = new Thickness(14, 5);
            c.Margin = new Thickness(0, 0, 8, 8);
            chips.Children.Add(c);
        }
        var custom = Ui.Stepper(() => L.T("%lld دقيقة", _freezeMinutes), _freezeMinutes, 1, 24 * 60, 5, n => _freezeMinutes = n);
        var go = Ui.Btn(L.T("جمّد الجهاز %lld دقيقة", _freezeMinutes), () => Main.ShowPopup(Confirm(
            L.T("تجميد الجهاز %lld دقيقة؟", _freezeMinutes), L.T("تُغطّى الشاشة كلها بعدّ تنازلي، ولا يمكنك إيقافه قبل انتهاء الوقت."), L.T("جمّد"),
            () => { S.FreezeFor(_freezeMinutes); Render(); }), 440), prominent: true);
        go.IsEnabled = !frozen;
        var hero = Ui.V(12,
            Ui.H(10, Ui.Glyph("snowflake", 26, Ui.Accent), Ui.Heading(L.T("جمّد الجهاز الآن"), 20)),
            Ui.Sec(L.T("يغطي الشاشة كلها بعدّ تنازلي، ولا يمكنك استخدام الجهاز حتى ينتهي الوقت. مفيد عندما تريد إجبار نفسك على الابتعاد عن المكتب."), 13, wrap: true),
            chips, custom, go,
            frozen ? Ui.T(L.T("مجمّد حتى %@", Format.Clock(frozenUntil!.Value)), 13, FontWeight.SemiBold, Ui.Accent) : null);
        var heroCard = Ui.Card(hero, 20, 12);
        var pf = new[] { 0, 5, 10, 15, 20 };
        var v = Ui.V(18,
            heroCard,
            FreezeAllowed(),
            FreezeSchedule(),
            Ui.Section(L.T("عند الأذان"),
                Ui.FormRow(L.T("جمّد الشاشة عند كل أذان"), Ui.Combo(pf.Select(m => m == 0 ? L.T("لا") : L.T("%lld دقائق", m)).ToList(), Math.Max(0, Array.IndexOf(pf, st.PrayerFreezeMinutes)),
                    i => { st.PrayerFreezeMinutes = pf[i]; st.Save(); }, 160)),
                Ui.Caption(L.T("تُغطّى الشاشة عند وقت كل صلاة من ملف الأوقاف، لتقوم إلى الصلاة."), wrap: true)));
        v.Margin = new Thickness(24, 0, 24, 16);
        v.MaxWidth = 720;
        v.HorizontalAlignment = HorizontalAlignment.Center;
        return Ui.Scroll(v);
    }

    /// <summary>Programs that stay usable while the PC is frozen (Frozen Turkey's allowed list).</summary>
    private Control FreezeAllowed()
    {
        var plan = Engine.FreezePlan;
        var chips = new WrapPanel();
        foreach (var a in plan.AllowedApps)
        {
            var id = a.BundleId;
            chips.Children.Add(new Border
            {
                Background = Ui.FillStrong, CornerRadius = new CornerRadius(14), Padding = new Thickness(8, 3, 4, 3), Margin = new Thickness(0, 0, 6, 6),
                Child = Ui.H(6, Ui.AppIcon(id, 16), Ui.T(a.Name, 12),
                    Ui.IconBtn("xmark", () => { plan.AllowedApps.RemoveAll(x => x.BundleId == id); Engine.SaveFreezePlan(plan); Render(); }, L.T("حذف"), 9)),
            });
        }
        if (plan.AllowedApps.Count == 0) chips.Children.Add(Ui.Caption(L.T("لا شيء بعد")));
        var add = Ui.MenuButton(Ui.H(4, Ui.T(L.T("من البرامج المستخدمة مؤخرًا"), 13, FontWeight.Normal, Ui.Accent), Ui.Glyph("chevron.down", 10, Ui.Accent)), m =>
        {
            foreach (var r in ActivitySummary.Applications(S.Events(DateTime.Now.AddDays(-14), DateTime.Now)).Take(30))
            {
                var row = r;
                if (row.BundleId == null || row.BundleId == "waqt.manual" || plan.AllowedApps.Any(a => a.BundleId == row.BundleId)) continue;
                m.Items.Add(Ui.Item(row.Title, () => { plan.AllowedApps.Add(new BlockedApp { BundleId = row.BundleId, Name = row.Title }); Engine.SaveFreezePlan(plan); Render(); }));
            }
            if (m.Items.Count == 0) m.Items.Add(Ui.Item(L.T("لا يوجد بعد"), () => { }, false));
        });
        return Ui.Section(L.T("البرامج المسموحة أثناء التجميد"),
            Ui.Caption(L.T("تبقى هذه البرامج قابلة للاستخدام، وكل ما عداها مغطّى."), wrap: true), chips, add);
    }

    /// <summary>Freeze on a weekly schedule (e.g. every night 23:00–06:00).</summary>
    private Control FreezeSchedule()
    {
        var plan = Engine.FreezePlan;
        var on = Ui.FormRow(L.T("جمّد الجهاز في أوقات ثابتة كل أسبوع"), Ui.Switch(plan.ScheduleOn, v => { plan.ScheduleOn = v; Engine.SaveFreezePlan(plan); Render(); }));
        if (!plan.ScheduleOn) return Ui.Section(L.T("جدول التجميد"), on);
        var grid = new WeekGrid(plan.Cells) { Editable = true, HourH = 14 };
        grid.CellsChanged += () => { plan.Slots = BlockSchedule.Merged(grid.Cells); Engine.SaveFreezePlan(plan); };
        return Ui.Section(L.T("جدول التجميد"), on,
            Ui.Caption(L.T("اسحب على الشبكة لتلوين أوقات التجميد."), wrap: true),
            new Border { Child = grid, Height = 22 + 24 * 14 + 6, Background = Ui.ListBg, CornerRadius = new CornerRadius(8), ClipToBounds = true });
    }

    public static Control Confirm(string title, string message, string action, Action yes)
    {
        var v = Ui.V(14, Ui.Heading(title, 18), Ui.Sec(message, 13, wrap: true),
            Ui.Bar(new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()) },
                   new Control[] { Ui.Btn(action, () => { MainWindow.Current.ClosePopup(); yes(); }, prominent: true) }));
        v.Margin = new Thickness(22);
        return v;
    }
}

/// <summary>Random-text challenge before a locked block can be loosened. The text is shown in large, spaced
/// monospace groups so it can be read; a copy never matches (LockText adds invisible breakers) and pasting is off.</summary>
public sealed class UnlockSheet : UserControl
{
    public UnlockSheet(Guid id, Action onUnlock)
    {
        var n = AppState.Shared.Engine.Blocks.FirstOrDefault(b => b.Id == id)?.Lock.TextLength ?? 100;
        var target = LockCheck.RandomText(n);
        var mono = new FontFamily("Cascadia Mono, Consolas, Menlo, monospace");
        var count = Ui.Caption($"0 / {target.Length}");
        var open = Ui.Btn(L.T("فتح القفل"), () => { onUnlock(); MainWindow.Current.ClosePopup(); }, prominent: true);
        open.IsEnabled = false;
        var typed = new TextBox
        {
            AcceptsReturn = false, TextWrapping = TextWrapping.Wrap, Height = 110, FontFamily = mono, FontSize = 16,
            FlowDirection = FlowDirection.LeftToRight, Watermark = L.T("اكتب هنا"),
        };
        var previous = "";
        typed.TextChanged += (_, _) =>
        {
            var t = typed.Text ?? "";
            // Only typing counts: a change bigger than one key press (paste, drop) is undone.
            if (!LockText.IsTypedEdit(previous, t)) { typed.Text = previous; return; }
            previous = t;
            int ok = 0;
            while (ok < t.Length && ok < target.Length && t[ok] == target[ok]) ok++;
            count.Text = ok < t.Length ? L.T("خطأ عند الحرف %lld", ok + 1) : $"{t.Length} / {target.Length}";
            count.Foreground = ok < t.Length ? Ui.Red : Ui.Secondary;
            open.IsEnabled = LockText.Matches(t, target);
        };
        typed.ContextFlyout = null;
        typed.AddHandler(KeyDownEvent, (object? _, KeyEventArgs e) =>
        {
            if (e.Key == Key.V && (e.KeyModifiers & (KeyModifiers.Control | KeyModifiers.Meta)) != 0) e.Handled = true;
            if (e.Key == Key.Insert && (e.KeyModifiers & KeyModifiers.Shift) != 0) e.Handled = true;
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        // Groups of 5 with spaces so the eye can keep its place; the spaces are not part of the answer.
        var groups = string.Join("  ", Enumerable.Range(0, (target.Length + 4) / 5).Select(i => target.Substring(i * 5, Math.Min(5, target.Length - i * 5))));
        var shown = new TextBlock
        {
            Text = LockText.Display(groups), FontFamily = mono, FontSize = 17, LineHeight = 28, TextWrapping = TextWrapping.Wrap,
            FlowDirection = FlowDirection.LeftToRight, Foreground = Ui.Primary,
        };
        var card = new Border { Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Padding = new Thickness(14, 10), Child = shown };
        Padding = new Thickness(22);
        Content = Ui.V(12,
            Ui.H(8, Ui.Glyph("lock", 18, Ui.Orange), Ui.Heading(L.T("اكتب النص لفتح القفل"), 18)),
            Ui.Sec(L.T("اكتب الحروف كما هي تمامًا، بدون المسافات. اللصق لا يعمل."), 13, wrap: true),
            card, typed, count,
            Ui.Bar(new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()) }, new Control[] { open }));
    }
}
