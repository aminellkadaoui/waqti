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
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Blocks screen, like the Mac's: three tabs (sites and apps · templates · freeze the PC). The first shows a
/// stats strip and one card per block (big switch, live status, chips that open the 4-step editor). While a block is
/// locked it can only get stricter; opening a lock goes through its challenge.</summary>
public sealed class BlocksView : Screen
{
    /// <summary>Hidden snapshot flags: --page (0 blocks, 1 freeze, 2 templates), --tab N (open the editor at step N),
    /// --demo-preset (sample lists, never saved).</summary>
    public static int InitialPage;
    public static int InitialTab = -1;
    public static bool DemoPreset;
    private int _page = InitialPage;         // 0 blocks, 1 freeze, 2 templates
    private string? _alert;
    private BlockEngine Engine => S.Engine;

    public BlocksView()
    {
        if (DemoPreset) { AddDemoPresets(); DemoPreset = false; }
        if (InitialTab >= 0 && Engine.Presets.FirstOrDefault() is BlockList first)
        {
            var step = InitialTab; InitialTab = -1;
            Avalonia.Threading.Dispatcher.UIThread.Post(() => OpenEditor(first.Id, step, false));
        }
    }

    public override void OnPulse(int tick)
    {
        // Live statuses every 10 s; never while typing.
        if (tick % 5 == 0 && TopLevel.GetTopLevel(this)?.FocusManager?.GetFocusedElement() is not TextBox) Render();
    }

    protected override Control Build()
    {
        var root = new DockPanel();
        var tabs = Ui.Segmented(new[] { L.T("المواقع والتطبيقات"), L.T("القوالب"), L.T("تجميد الجهاز") },
            _page switch { 1 => 2, 2 => 1, _ => 0 }, i => { _page = i switch { 1 => 2, 2 => 1, _ => 0 }; Render(); }, 420);
        var ai = Ui.ToolBtn("sparkles", L.T("أنشئ قائمة بمساعدة الذكاء الاصطناعي"), () => Main.ShowPopup(new BlockListWizard(id => OpenEditor(id, 0, false)), 640), Ui.Accent);
        var add = Ui.ToolBtn("plus", L.T("حظر جديد"), AddBlock, Ui.Accent);
        var header = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("الحظر")) }, new Control[] { ai, add });
        header.Margin = new Thickness(24, 18, 24, 8);
        tabs.Margin = new Thickness(24, 0, 24, 12);
        var top = Ui.V(0, header, tabs);
        if (_alert != null) top.Children.Add(Notice(_alert, Ui.Accent, "info", Ui.Btn(L.T("حسنًا"), () => { _alert = null; Render(); }, small: true)));
        if (S.ServiceHealth != ServiceHealth.Working && _page == 0) top.Children.Add(ServiceNotice());
        if (_page == 0 && NeedsExtension && !ShowStartSteps)
            top.Children.Add(Notice(L.T("في قوائمك قواعد صفحات (مثل Reels)، وهي تحتاج إلى إضافة «وقتي» في المتصفح. بدونها لا تُحظر هذه الأقسام."),
                Ui.Orange, "puzzle", Ui.Btn(L.T("طريقة التثبيت"), () => Main.ShowPopup(new ExtensionHelp(), 600), small: true)));
        DockPanel.SetDock(top, Dock.Top);
        root.Children.Add(top);
        var footer = Footer();
        DockPanel.SetDock(footer, Dock.Bottom);
        root.Children.Add(footer);
        root.Children.Add(_page switch
        {
            1 => FreezePage(),
            2 => new TemplatesPane(id => OpenEditor(id, 0, false), msg => { _alert = msg; _page = 0; Render(); }),
            _ => BlocksPage(),
        });
        return root;
    }

    /// <summary>Any list with page rules, and the extension never talked to the app: say how to install it.</summary>
    private bool NeedsExtension => !ExtensionBridge.Installed(S.Settings) && Engine.Presets.Any(b => WebRules.Of(b).NeedsExtension);

    /// <summary>A calm note: tinted card with an icon, text and an optional action.</summary>
    public static Control Notice(string text, IBrush color, string icon, Control? action = null)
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

    // MARK: Cards

    private Control BlocksPage()
    {
        var v = Ui.V(10);
        if (ShowStartSteps) v.Children.Add(StartSteps());
        v.Children.Add(StatsStrip());
        if (Engine.Blocks.Count > 0)
            v.Children.Add(Ui.Sec(L.T("كل قائمة تصلح أيضًا «قائمة حظر» لجلسة تركيز: اخترها عند بدء الجلسة، فتعمل طوال الجلسة فقط، حتى لو كانت مطفأة هنا."), 13, wrap: true));
        foreach (var b in Engine.Blocks.OrderBy(b => b.Enabled ? 0 : 1).ThenBy(b => b.Name, StringComparer.CurrentCulture)) v.Children.Add(Card(b));
        if (Engine.Blocks.Count > 0)
        {
            var add = Ui.ToolBtn("plus.circle", L.T("إضافة حظر جديد"), AddBlock, Ui.Accent);
            add.HorizontalAlignment = HorizontalAlignment.Left;
            v.Children.Add(add);
        }
        v.Margin = new Thickness(24, 0, 24, 16);
        return Ui.Scroll(v);
    }

    /// <summary>First the browser extension (from the Chrome Web Store), then the first block. Shown until both are done.</summary>
    private bool ShowStartSteps => !ExtensionBridge.Installed(S.Settings) || Engine.Blocks.Count == 0;

    private Control StartSteps()
    {
        bool extOn = ExtensionBridge.Installed(S.Settings), hasBlock = Engine.Blocks.Count > 0;
        Control Step(int n, bool done, string title, string detail, Control actions)
        {
            var num = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(13), Background = Ui.Tint(done ? Ui.Green : Ui.Accent, 0.2),
                VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 0, 12, 0),
                Child = done ? Ui.Glyph("checkmark", 13, Ui.Green)
                    : new TextBlock { Text = n.ToString(), FontSize = 13, FontWeight = FontWeight.Bold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Foreground = Ui.Primary } };
            var row = new DockPanel();
            DockPanel.SetDock(num, Dock.Left);
            row.Children.Add(num);
            row.Children.Add(done ? Ui.T(title, 14, FontWeight.SemiBold, Ui.Secondary)
                : Ui.V(6, Ui.T(title, 14, FontWeight.SemiBold), Ui.Sec(detail, 13, wrap: true), actions));
            return row;
        }
        var ext = Ui.H(8);
        if (Waqti.Core.Blocking.ExtensionBridgeProtocol.StoreUrl is string store)
            ext.Children.Add(Ui.Btn(L.T("تثبيت الإضافة من متجر Chrome"), () => PrayerView.OpenUrl(store), prominent: true, small: true));
        ext.Children.Add(Ui.Btn(L.T("طريقة التثبيت"), () => Main.ShowPopup(new ExtensionHelp(), 600), small: true));
        var block = Ui.H(8,
            Ui.Btn(L.T("حظر جديد"), AddBlock, prominent: true, small: true),
            Ui.Btn(L.T("أنشئ قائمة بمساعدة الذكاء الاصطناعي"), () => Main.ShowPopup(new BlockListWizard(id => OpenEditor(id, 0, false)), 640), small: true));
        return new Border
        {
            Background = Ui.Tint(Ui.Accent, Ui.IsDark ? 0.10 : 0.07), BorderBrush = Ui.Tint(Ui.Accent, 0.22), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12), Padding = new Thickness(16),
            Child = Ui.V(12,
                Ui.Heading(L.T("ابدأ الحظر في خطوتين"), 18),
                Step(1, extOn, L.T("ثبّت إضافة «وقتي» في المتصفح"),
                    L.T("مجانية من متجر Chrome، وتعمل في Chrome وBrave وEdge. بها يُحظر المحتوى داخل المواقع (مثل Reels وShorts)، وتعمل على هذا الجهاز فقط."), ext),
                Step(2, hasBlock, L.T("أنشئ حظرًا جديدًا"), L.T("ضع فيه المواقع والتطبيقات التي تشتّتك، وحدّد متى يعمل."), block)),
        };
    }

    private Control StatsStrip()
    {
        int week = Enumerable.Range(0, 7).Sum(d => S.Settings.AttemptsFor(DateTime.Today.AddDays(-d)));
        int live = Engine.Blocks.Count(b => Engine.Active.Any(a => a.Id == b.Id));
        int locked = Engine.Blocks.Count(b => Engine.LockStateOf(b).State != LockState.Free);
        Control Stat(string icon, int value, string label)
        {
            var row = Ui.H(10, Ui.Glyph(icon, 18, Ui.Secondary), Ui.V(1, Ui.T(value.ToString(), 20, FontWeight.SemiBold), Ui.Caption(label)));
            return Ui.Card(row, 10, 10);
        }
        return Ui.Row(10, Stat("hand", Engine.AttemptsToday, L.T("محاولات محظورة اليوم")), Stat("calendar", Math.Max(week, Engine.AttemptsToday), L.T("آخر 7 أيام")),
            Stat("bolt", live, L.T("يعمل الآن")), Stat("lock", locked, L.T("مقفل")));
    }

    /// <summary>Live status of a block for its card (the Mac's BlockStatus).</summary>
    private (string text, IBrush color, bool live) Status(BlockList b)
    {
        var now = TrustedClock.Now;
        if (!b.Enabled) return (L.T("متوقف"), Ui.Secondary, false);
        bool locked = Engine.LockStateOf(b).State != LockState.Free;
        if (Engine.Active.Any(a => a.Id == b.Id))
        {
            if (b.Lock.Kind == LockKind.Timer && b.Lock.Until is DateTime u && u > now) return (L.T("مقفل حتى %@", BlockStatusText.When(u, now)), Ui.Green, true);
            DateTime? until = b.Schedule.Mode == ScheduleMode.Weekly ? BlockSchedule.RunEnd(b.Schedule.Cells, now) : null;
            if (until is DateTime e) return (locked ? L.T("مقفل · يعمل حتى %@", BlockStatusText.When(e, now)) : L.T("يعمل حتى %@", BlockStatusText.When(e, now)), Ui.Green, true);
            return (locked ? L.T("يعمل الآن · مقفل") : L.T("يعمل الآن"), Ui.Green, true);
        }
        if (Engine.InSchedule(b, now) && Engine.InBreak(b, now))
        {
            var next = Engine.NextChange(b, now);
            if (b.BreakRule.Kind == BreakKind.Allowance) return (L.T("مسموح الآن"), Ui.Accent, false);
            return (L.T("في استراحة %lld د", next is DateTime n ? BlockStatusText.Minutes(n - now) : 1), Ui.Accent, false);
        }
        if (Engine.InSchedule(b, now) && b.PrayerPauseMinutes > 0)
        {
            var last = S.Prayers.Occurrences().Where(o => o.Date <= now).Select(o => (DateTime?)o.Date).LastOrDefault();
            if (last is DateTime p && now < p.AddMinutes(b.PrayerPauseMinutes))
                return (L.T("متوقف للصلاة حتى %@", BlockStatusText.When(p.AddMinutes(b.PrayerPauseMinutes), now)), Ui.Accent, false);
        }
        switch (b.Schedule.Mode)
        {
            case ScheduleMode.Always when b.Schedule.StartAt is DateTime sa: return (L.T("يبدأ %@", BlockStatusText.When(sa, now)), Ui.Secondary, false);
            case ScheduleMode.Weekly when BlockSchedule.NextStart(b.Schedule.Cells, now) is DateTime ns: return (L.T("يبدأ %@", BlockStatusText.When(ns, now)), Ui.Secondary, false);
            case ScheduleMode.Calendar: return (L.T("ينتظر حدثًا في التقويم"), Ui.Secondary, false);
        }
        return (L.T("متوقف"), Ui.Secondary, false);
    }

    private Control Card(BlockList b)
    {
        var (status, color, live) = Status(b);
        bool lockedNow = Engine.LockStateOf(b).State != LockState.Free;
        var sw = Ui.Switch(b.Enabled, v => SetEnabled(b, v));
        ToolTip.SetTip(sw, b.Enabled ? L.T("أوقف الحظر") : L.T("شغّل الحظر"));
        var name = Ui.T(b.Name, 16, FontWeight.SemiBold);
        var line = Ui.H(6, Ui.Dot(color, 7), Ui.T(status, 13, FontWeight.Normal, live ? Ui.Primary : Ui.Secondary));
        var trail = Ui.H(10, lockedNow ? Ui.Glyph("lock", 15, Ui.Orange) : null, sw);
        if (lockedNow) ToolTip.SetTip(trail.Children[0], b.Lock.Label);
        var head = Ui.Bar(new Control[] { Ui.V(4, name, line) }, new Control[] { trail });
        var chips = new WrapPanel();
        void Chip(string icon, string text, int step)
        {
            var c = Ui.Plain(Ui.H(5, Ui.Glyph(icon, 12, Ui.Secondary), Ui.T(text, 12)), () => OpenEditor(b.Id, step, false));
            c.Background = Ui.FillStrong; c.CornerRadius = new CornerRadius(6); c.Padding = new Thickness(8, 3); c.Margin = new Thickness(0, 0, 6, 6);
            chips.Children.Add(c);
        }
        Chip("globe", WhatLabel(b), 0);
        Chip("app", b.Apps.Count == 0 ? L.T("بدون تطبيقات") : L.T("%lld تطبيقات", b.Apps.Count), 0);
        Chip(b.Schedule.Mode == ScheduleMode.Calendar ? "calendar" : "clock", BlockSummary.When(b.Schedule), 1);
        Chip("cup", b.BreakRule.Label, 2);
        Chip(b.Lock.Kind == LockKind.None ? "lock.open" : BlockLock.Glyph(b.Lock.Kind), b.Lock.Label, 3);
        if (b.PrayerPauseMinutes > 0) Chip("moon", L.T("يتوقف %lld د عند الأذان", b.PrayerPauseMinutes), 2);
        var inner = Ui.V(10, head, chips);
        var card = new Border
        {
            Child = inner, Padding = new Thickness(14), CornerRadius = new CornerRadius(12), Background = Ui.Fill,
            BorderBrush = b.Enabled ? Ui.Tint(color, 0.7) : Brushes.Transparent, BorderThickness = new Thickness(b.Enabled ? 3 : 0, 0, 0, 0),
        };
        var menu = new ContextMenu();
        menu.Items.Add(Ui.Item(L.T("تعديل…"), () => OpenEditor(b.Id, 0, false)));
        menu.Items.Add(Ui.Item(L.T("تصدير ملف…"), () => _ = Export(b)));
        menu.Items.Add(Ui.Item(L.T("نسخ"), () => Duplicate(b)));
        menu.Items.Add(new Separator());
        menu.Items.Add(Ui.Item(L.T("حذف"), () => Delete(b)));
        card.ContextMenu = menu;
        return card;
    }

    private static string WhatLabel(BlockList b)
    {
        var parts = new List<string>();
        if (b.BlocksAllWeb) parts.Add(L.T("الإنترنت كله"));
        var sites = b.Sites.Count(s => s != "*");
        if (sites > 0) parts.Add(L.T("%lld مواقع", sites));
        int allows = b.Exceptions.Count + (b.AllowFromOutside ?? new()).Count;
        if (allows > 0) parts.Add(L.T("%lld مسموح", allows));
        if (b.Keywords is { Count: > 0 } k) parts.Add(L.T("%lld كلمات", k.Count));
        return parts.Count == 0 ? L.T("بدون مواقع") : string.Join(" · ", parts);
    }

    // MARK: Actions

    public void OpenEditor(Guid id, int step, bool isNew)
    {
        if (Engine.Blocks.FirstOrDefault(x => x.Id == id) is not BlockList b) return;
        Main.ShowPopup(new BlockEditor(b, step, isNew, Engine.IsUnlocked(id),
            onSaved: () => { Engine.Tick(TrustedClock.Now); Render(); },
            onRequestUnlock: () => EnsureEditable(b, () => OpenEditor(id, step, false))), 860);
    }

    private void AddBlock()
    {
        string name = L.T("حظر جديد"); int n = 2;
        while (Engine.Blocks.Any(x => x.Name == name)) { name = L.T("حظر جديد %lld", n); n++; }
        var b = BlockList.New(name);
        Engine.Blocks.Add(b);
        Engine.Save();
        _page = 0;
        Render();
        OpenEditor(b.Id, 0, true);
    }

    private void Duplicate(BlockList b)
    {
        var c = b.Clone(); c.Id = Guid.NewGuid(); c.Enabled = false; c.Lock = new BlockLock();
        var name = b.Name + L.T(" (نسخة)"); int n = 2;
        while (Engine.Blocks.Any(x => x.Name == name)) { name = b.Name + L.T(" (نسخة %lld)", n); n++; }
        c.Name = name;
        Engine.Blocks.Add(c); Engine.Save(); Render();
    }

    private void Delete(BlockList b) => EnsureEditable(b, () =>
        Main.ShowPopup(Confirm(L.T("حذف «%@»؟", b.Name), L.T("يُحذف هذا الحظر وكل ما فيه."), L.T("حذف"), () =>
        {
            var r = Engine.TryDelete(b.Id);
            if (r.State != LockState.Free) _alert = L.T("«%@» مقفل. %@", b.Name, r.Reason);
            else Engine.Tick(TrustedClock.Now);
            Render();
        }), 420));

    private async Task Export(BlockList b)
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        try
        {
            var f = await top.StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                SuggestedFileName = b.Name + ".json", DefaultExtension = "json",
                FileTypeChoices = new[] { new FilePickerFileType("JSON") { Patterns = new[] { "*.json" } } },
            });
            if (f == null) return;
            await using var s = await f.OpenWriteAsync();
            await using var w = new StreamWriter(s, new System.Text.UTF8Encoding(false));
            await w.WriteAsync(BlockListFile.Export(b));
        }
        catch (Exception e) { _alert = e.Message; Render(); }
    }

    private void SetEnabled(BlockList b, bool on)
    {
        if (on)
        {
            var r = Engine.TrySetEnabled(b.Id, true);
            if (b.Lock.Kind != LockKind.None) Engine.Update(b.Id, x => x.Lock.LockedBoot = LockCheck.BootSession());
            Render();
            return;
        }
        EnsureEditable(b, () =>
        {
            var r = Engine.TrySetEnabled(b.Id, false);
            if (r.State != LockState.Free) _alert = L.T("«%@» مقفل. %@", b.Name, r.Reason);
            Render();
        });
        Render();
    }

    /// <summary>Runs `then` if the block may be loosened now; otherwise opens its lock (challenge, request, or a note).</summary>
    public void EnsureEditable(BlockList b, Action then)
    {
        if (Engine.IsUnlocked(b.Id)) { then(); return; }
        var st = Engine.LockStateOf(b);
        switch (st.State)
        {
            case LockState.Free: then(); return;
            case LockState.NeedsText:
                Main.ShowPopup(new UnlockSheet(b.Id, () => { Engine.MarkUnlocked(b.Id); then(); }), 620);
                return;
            case LockState.NeedsChallenge when st.Challenge == LockKind.UsbKey:
                if (UsbKeys.IsConnected(b.Lock.UsbSerial)) { Engine.MarkUnlocked(b.Id); then(); return; }
                _alert = L.T("«%@» مقفل. وصّل «%@» بالكمبيوتر بكيبل USB، ثم حاول مرة أخرى.", b.Name, b.Lock.UsbName ?? "USB");
                break;
            case LockState.NeedsChallenge when st.Challenge == LockKind.QrCode:
                _alert = L.T("«%@» مقفل برمز QR، ولا يُفتح إلا بمسحه بتطبيق وقتي في الآيفون عبر المزامنة بشبكة Wi-Fi، وهي غير متاحة في نسخة ويندوز بعد.", b.Name);
                break;
            case LockState.NeedsChallenge:
                Main.ShowPopup(new UnlockSheet(b.Id, () => { Engine.MarkUnlocked(b.Id); then(); }), 620);
                return;
            default:
                if (b.Lock.Kind == LockKind.Delay && b.Lock.UnlockRequestedAt == null)
                {
                    Engine.RequestDelayUnlock(b.Id);
                    _alert = L.T("طلبت فتح القفل. يمكنك تعديل «%@» بعد %lld دقيقة.", b.Name, b.Lock.DelayMinutes);
                }
                else if (b.Lock.Kind == LockKind.Prayer && Engine.PrayerTarget(b.Lock) is PrayerOccurrence t)
                    _alert = L.T("«%@» مقفل حتى تسجّل أنك صلّيت %@ (%@) في سجل الصلاة.", b.Name, t.Prayer.LocalizedName(), BlockStatusText.When(t.Date, DateTime.Now));
                else _alert = L.T("«%@» مقفل. %@", b.Name, st.Reason);
                break;
        }
        Main.ClosePopup();
        Render();
    }

    /// <summary>--demo-preset (snapshot runs only, never saved): generic sample lists for screenshots.</summary>
    private void AddDemoPresets()
    {
        if (Engine.Blocks.Any(b => b.Name == L.T("الكتابة"))) return;
        var now = DateTime.Now;
        var w = BlockTemplates.All[0].List.Clone(); w.Id = Guid.NewGuid(); w.Keywords = new() { "games" };
        w.Lock = new BlockLock { Kind = LockKind.Math, MathLevel = MathLevel.Hard, LockedAt = now };
        var deep = BlockList.New(L.T("العمل العميق")); deep.Sites = SiteCategories.All[0].sites.ToList(); deep.Enabled = true;
        deep.Lock = new BlockLock { Kind = LockKind.Timer, Until = now.AddHours(3), LockedAt = now };
        var evening = BlockList.New(L.T("المساء")); evening.Sites = SiteCategories.All[1].sites.ToList(); evening.Enabled = true;
        int m = (now.AddHours(3).Hour * 60) / 15 * 15;
        evening.Schedule = new BlockSchedule { Mode = ScheduleMode.Weekly, Slots = Enumerable.Range(1, 7).Select(d => new WeeklySlot { Weekday = d, Start = m, End = Math.Min(1440, m + 120) }).ToList() };
        var study = BlockTemplates.All[3].List.Clone(); study.Id = Guid.NewGuid(); study.Enabled = true;
        study.BreakRule = new BreakRule { Kind = BreakKind.Pomodoro, WorkMinutes = 5, RestMinutes = 55 };
        study.Lock = new BlockLock { Kind = LockKind.Reason, ReasonWords = 20, LockedAt = now };
        Engine.Blocks.InsertRange(0, new[] { w, deep, evening, study });
        Engine.Tick(now);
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

