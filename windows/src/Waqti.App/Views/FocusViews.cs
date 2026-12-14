using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>«جلسات التركيز»: history of focus sessions with their focus % and the person's own rating.</summary>
public sealed class SessionsView : Screen
{
    private string _title = "";

    /// <summary>The Mac's top row: «ماذا ستنجز؟» with the timer ring, and today's sessions beside it.</summary>
    private Control StartRow(FocusSession? running)
    {
        var now = DateTime.Now;
        string clock; string state;
        if (running != null)
        {
            var left = Math.Max(0, (int)running.Remaining(now).TotalSeconds);
            clock = $"{left / 60}:{left % 60:00}"; state = running.IsPaused ? L.T("متوقفة للصلاة") : running.Title;
        }
        else { clock = "50:00"; state = L.T("جاهز"); }
        var ring = new Panel
        {
            Width = 136, Height = 136, HorizontalAlignment = HorizontalAlignment.Center,
            Children =
            {
                new Avalonia.Controls.Shapes.Ellipse { Stroke = running == null ? Ui.FillStrong : running.IsPaused ? Ui.Orange : Ui.Green, StrokeThickness = 8 },
                Ui.V(0, Ui.T(clock, 32, FontWeight.Bold), Ui.Caption(state)),
            },
        };
        var inner = (StackPanel)ring.Children[1];
        inner.HorizontalAlignment = HorizontalAlignment.Center; inner.VerticalAlignment = VerticalAlignment.Center;
        foreach (var c in inner.Children) c.HorizontalAlignment = HorizontalAlignment.Center;
        var startCol = Ui.V(12, Ui.Caption(L.T("ماذا ستنجز؟")));
        if (running == null)
        {
            var field = Ui.Field(_title, L.T("على ماذا ستعمل؟"), t => _title = t);
            Ui.OnEnter(field, () => S.RequestStartSession(_title));
            startCol.Children.Add(field);
        }
        startCol.Children.Add(ring);
        Control go = running == null
            ? Ui.Btn(L.T("ابدأ الجلسة"), () => S.RequestStartSession(_title), prominent: true)
            : running.IsPaused
                ? Ui.H(8, Ui.Btn(L.T("استئناف"), () => { S.Focus.Resume(running.Id); S.Nag.CloseResume(); Render(); }, prominent: true), Ui.Btn(L.T("تعديل"), () => S.RequestEditSession(running)), Ui.Btn(L.T("إنهاء الجلسة"), () => { S.Focus.Finish(running.Id); S.Nag.CloseResume(); Render(); }))
                : Ui.H(8, Ui.Btn(L.T("تعديل الجلسة"), () => S.RequestEditSession(running)), Ui.Btn(L.T("إنهاء الجلسة"), () => { S.Focus.Finish(running.Id); Render(); }));
        go.HorizontalAlignment = HorizontalAlignment.Center;
        startCol.Children.Add(go);
        var startCard = Ui.Card(startCol, 16, 12);

        var todayCol = Ui.V(8, Ui.Caption(L.T("جلسات اليوم")));
        var today = S.Focus.Sessions.Where(x => x.Start.Date == DateTime.Today).ToList();
        if (today.Count == 0) todayCol.Children.Add(Ui.Sec(L.T("لا توجد جلسات بعد")));
        foreach (var x in today)
        {
            var bar = new Border { Width = 3, Background = Ui.Purple, CornerRadius = new CornerRadius(2), Margin = new Thickness(0, 0, 8, 0) };
            var row = new DockPanel();
            DockPanel.SetDock(bar, Dock.Left);
            row.Children.Add(bar);
            var time = Ui.T($"{Format.Clock(x.Start)}–{Format.Clock(x.End)}", 13, FontWeight.Normal, Ui.Secondary);
            DockPanel.SetDock(time, Dock.Right);
            row.Children.Add(time);
            row.Children.Add(Ui.T(x.Title, 13));
            todayCol.Children.Add(row);
        }
        var todayCard = Ui.Card(todayCol, 16, 12);
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("*,16,*"), Margin = new Thickness(20, 4, 20, 12) };
        g.Children.Add(startCard);
        Grid.SetColumn(todayCard, 2);
        g.Children.Add(todayCard);
        return g;
    }

    public override void OnPulse(int tick) { if (tick % 15 == 0) Render(); }

    protected override Control Build()
    {
        var running = S.Focus.Running;
        var trailing = running is { IsPaused: true }
            ? new Control[] { Ui.T(L.T("متوقفة للصلاة: %@ · بقي %@", running.Title, Format.Duration(running.Remaining())), 13, FontWeight.Normal, Ui.Orange),
                Ui.Btn(L.T("استئناف"), () => { S.Focus.Resume(running.Id); S.Nag.CloseResume(); Render(); }, prominent: true) }
            : running != null
            ? new Control[] { Ui.T(L.T("جارية: %@ · تنتهي %@", running.Title, Format.Clock(running.PlannedEnd)), 13, FontWeight.Normal, Ui.Green), Ui.Btn(L.T("تعديل"), () => S.RequestEditSession(running)), Ui.Btn(L.T("إنهاء الجلسة"), () => { S.Focus.Finish(running.Id); Render(); }) }
            : new Control[] { Ui.Btn(L.T("ابدأ جلسة"), () => S.RequestStartSession(_title), prominent: true) };
        var header = Ui.Bar(new Control[] { Ui.ScreenTitle(L.T("جلسات التركيز")) }, trailing);
        header.Margin = new Thickness(20, 20, 20, 8);
        var intro = Ui.Sec(L.T("في كل جلسة تحدد بنفسك ما يُعدّ عملًا وما يُعدّ تشتتًا، فيُقاس تركيزك على ما يجب أن تعمل عليه، لا على التطبيق المفتوح فقط."), 13, wrap: true);
        intro.Margin = new Thickness(20, 0, 20, 10);
        var top = Ui.V(0, header, StartRow(running), intro, Ui.Separator());
        var root = new DockPanel();
        DockPanel.SetDock(top, Dock.Top);
        root.Children.Add(top);
        if (S.Focus.Sessions.Count == 0)
        {
            root.Children.Add(Ui.Empty(L.T("لا توجد جلسات بعد"), L.T("ابدأ جلسة من هنا، أو من شريط القائمة، أو من أي مهمة."), "◎"));
            return root;
        }
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("2*,140,80,80,90,100"), Margin = new Thickness(16, 8) };
        void Cell(Control c, int r, int col) { c.Margin = new Thickness(6, 5); Grid.SetRow(c, r); Grid.SetColumn(c, col); g.Children.Add(c); }
        g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
        var heads = new[] { L.T("الجلسة"), L.T("اليوم"), L.T("المدة"), L.T("التركيز"), L.T("تقييمك"), "" };
        for (int i = 0; i < heads.Length; i++) Cell(Ui.Caption(heads[i]), 0, i);
        int row = 1;
        foreach (var s in Enumerable.Reverse(S.Focus.Sessions).Take(300))
        {
            g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
            if (row % 2 == 0) { var bg = new Border { Background = Ui.Stripe }; Grid.SetRow(bg, row); Grid.SetColumnSpan(bg, 6); g.Children.Add(bg); }
            int p = FocusRules.Report(s, S.Events(s.Start, s.End)).FocusPercent;
            Cell(Ui.T(s.Title), row, 0);
            Cell(Ui.T(Format.RelativeDay(s.Start, true)), row, 1);
            Cell(Ui.T(Format.Duration(s.ActiveTime().TotalSeconds)), row, 2);
            Cell(Ui.T($"{p}%", 13, FontWeight.Normal, p >= 70 ? Ui.Green : Ui.Orange), row, 3);
            Cell(Ui.T(s.Rating is int r ? Ui.Stars(r) : "—", 13, FontWeight.Normal, Ui.Yellow), row, 4);
            var session = s;
            Cell(Ui.Btn(L.T("مراجعة"), () => Main.ShowPopup(new SessionReviewSheet(session), 640), small: true), row, 5);
            row++;
        }
        root.Children.Add(Ui.Scroll(g));
        return root;
    }
}

/// <summary>Start a focus session: what is work in THIS session, project keywords, duration.</summary>
public sealed class StartSessionSheet : UserControl
{
    private static AppState S => AppState.Shared;
    private string _title;
    private readonly Guid? _taskId;
    private int _minutes = 50;
    private string _keywords = "";
    private bool _block = true;
    private readonly List<BlockedApp> _apps = new();
    private readonly List<string> _sites = new();
    private List<ActivityRow> _recentApps = new(), _recentSites = new();
    private string _extra = "";
    private Guid? _preset;
    private bool _presetTouched;
    private bool _endBeforePrayer;
    /// <summary>Set when this sheet edits the running session instead of starting a new one.</summary>
    private readonly FocusSession? _editing;

    /// <summary>Edits the running session: starts from what it has now; the length counts from now.</summary>
    public StartSessionSheet(FocusSession editing)
    {
        _editing = editing; _title = editing.Title; _taskId = editing.TaskId;
        _minutes = Math.Max(5, (int)Math.Round((editing.PlannedEnd - DateTime.Now).TotalMinutes));
        _apps.AddRange(editing.WorkApps); _sites.AddRange(editing.WorkSites);
        _keywords = string.Join(L.T("، "), editing.Keywords);
        _block = editing.BlockDistractions; _preset = editing.PresetId; _presetTouched = true;
        var evs = S.Events(DateTime.Now.AddDays(-7), DateTime.Now);
        _recentApps = ActivitySummary.Applications(evs).Take(14).ToList();
        _recentSites = ActivitySummary.Websites(evs).Take(14).ToList();
        Render();
    }

    public StartSessionSheet(string title, Guid? taskId)
    {
        _title = title; _taskId = taskId;
        _preset = S.Settings.RememberedPreset(title);
        var evs = S.Events(DateTime.Now.AddDays(-7), DateTime.Now);
        _recentApps = ActivitySummary.Applications(evs).Take(14).ToList();
        _recentSites = ActivitySummary.Websites(evs).Take(14).ToList();
        // Last session's choices as a starting point.
        if (S.Focus.Sessions.LastOrDefault() is FocusSession last)
        {
            _apps.AddRange(last.WorkApps); _sites.AddRange(last.WorkSites);
            _keywords = string.Join(L.T("، "), last.Keywords);
        }
        Render();
    }

    private void Render()
    {
        var titleBox = Ui.Field(_title, L.T("مثال: مذاكرة الفصل الثالث"), s =>
        {
            _title = s; _start.IsEnabled = _title.Trim().Length > 0;
            // The list used last for this title, unless one was picked by hand.
            if (!_presetTouched) _preset = S.Settings.RememberedPreset(s);
        });
        var mins = new[] { 25, 50, 90, 120, 180 }.Append(_minutes).Distinct().OrderBy(m => m).ToArray();
        var dur = Ui.Combo(mins.Select(m => L.T("%lld دقيقة", m)).ToList(), Array.IndexOf(mins, _minutes), i => { _minutes = mins[i]; Render(); }, 160);
        var kw = Ui.Field(_keywords, L.T("مثال: اسم المشروع، التقرير"), s => _keywords = s);
        _start = _editing == null ? Ui.Btn(L.T("ابدأ الجلسة"), Start, prominent: true) : Ui.Btn(L.T("حفظ التعديلات"), SaveEdit, prominent: true);
        _start.IsEnabled = _title.Trim().Length > 0;

        var chipsApps = new WrapPanel();
        foreach (var r in _recentApps)
        {
            var key = r.BundleId ?? r.Id;
            bool on = _apps.Any(a => a.BundleId == key);
            chipsApps.Children.Add(Chip(Ui.AppIcon(key, 14), r.Title, on, () =>
            {
                if (on) _apps.RemoveAll(a => a.BundleId == key); else _apps.Add(new BlockedApp { BundleId = key, Name = r.Title });
                Render();
            }));
        }
        var chipsSites = new WrapPanel();
        foreach (var r in _recentSites.Concat(_sites.Where(s => _recentSites.All(x => x.Title != s)).Select(s => new ActivityRow { Id = "w|" + s, Title = s, Kind = RowKind.Site })))
        {
            bool on = _sites.Contains(r.Title);
            chipsSites.Children.Add(Chip(Ui.SiteIcon(r.Title, 14), r.Title, on, () =>
            {
                if (on) _sites.Remove(r.Title); else _sites.Add(r.Title);
                Render();
            }));
        }
        var add = Ui.OnEnter(Ui.Field(_extra, "instagram.com · youtube.com/@channel", s => _extra = s, 260), AddSite);
        add.FlowDirection = FlowDirection.LeftToRight;

        Content = Ui.V(14,
            Ui.Heading(_editing == null ? L.T("جلسة تركيز جديدة") : L.T("تعديل الجلسة"), 22),
            Ui.Section(null,
                Ui.FormRow(L.T("على ماذا ستعمل؟"), Sized(titleBox, 300)),
                Ui.FormRow(L.T("المدة"), dur)),
            PrayerWarning(DateTime.Now.AddMinutes(_minutes), _endBeforePrayer, v => { _endBeforePrayer = v; Render(); }),
            Ui.Section(L.T("ما المشروع؟"),
                Ui.FormRow(L.T("كلمات المشروع"), Sized(kw, 300)),
                Ui.Caption(L.T("اكتب كلمات تظهر في اسم الملف أو المجلد أو عنوان الصفحة. هكذا يُحسب وقتك في التطبيق على هذا المشروع فقط، لا على أي مشروع آخر."), wrap: true)),
            Ui.Section(L.T("ما الذي يُعدّ عملًا في هذه الجلسة؟"),
                new WorkPresetBar(_apps, _sites, () => _keywords, k => _keywords = k, Render),
                Ui.Caption(L.T("التطبيقات")), chipsApps,
                Ui.Caption(L.T("المواقع")), chipsSites,
                Ui.H(8, add, Ui.Btn(L.T("إضافة"), AddSite, small: true)),
                Ui.Caption(L.T("كل شيء آخر يُحسب تشتتًا. مثلًا: إن كنت تكتب تقريرًا وتحتاج Instagram للبحث، اختره هنا."), wrap: true)),
            LockedEdit ? Ui.T(L.T("قائمة الحظر مقفلة: تقدر تزيد الحظر أو تمدّد الجلسة، لكن ما تقدر تخففه. ما يفتح محظورًا لن يُضاف كعمل."), 13, FontWeight.Normal, Ui.Orange) : null,
            Disabled(Ui.Check(L.T("احجب المشتتات طوال الجلسة (من قوائم الحظر، ما عدا ما اخترته كعمل)"), _block, v => { _block = v; Render(); }), LockedEdit),
            _block ? Ui.FormRow(L.T("قائمة الحظر"), Disabled(PresetPicker.Build(_preset, id => { _preset = id; _presetTouched = true; }, 240), LockedEdit)) : null,
            Ui.Bar(new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()) }, new Control[] { _start }));
        Padding = new Thickness(20);
    }

    private Button _start = new();

    /// <summary>«أنت في وقت صلاة…» / «ستقاطعها صلاة… بعد N د» with the two choices (the Mac's PrayerStartWarning).</summary>
    public static Control? PrayerWarning(DateTime end, bool endBefore, Action<bool> pick)
    {
        var now = DateTime.Now;
        var occs = S.Prayers.Occurrences();
        int prep = S.Settings.PrayerPrepMinutes;
        var inside = PrayerPause.Current(now, occs, S.Settings.PrayerGrace, prep);
        if (inside is PrayerOccurrence io && S.PrayerLog.Manual.TryGetValue(io.Id, out var done) && done) inside = null;
        var cross = PrayerPause.Crossing(now, end, occs, prep);
        if (inside == null && cross == null) return null;
        var v = Ui.V(6);
        if (inside is PrayerOccurrence i)
            v.Children.Add(Ui.H(6, Ui.Glyph("moon", 14, Ui.Orange), Ui.T(L.T("أنت في وقت صلاة %@ الآن", i.Prayer.LocalizedName()), 13, FontWeight.SemiBold, Ui.Orange)));
        if (cross is PrayerOccurrence c)
        {
            int m = PrayerPause.MinutesBefore(c, now, prep);
            v.Children.Add(Ui.H(6, Ui.Glyph("warning", 14, Ui.Orange), Ui.T(L.T("ستقاطعها صلاة %@ بعد %lld د", c.Prayer.LocalizedName(), m), 13, FontWeight.SemiBold, Ui.Orange)));
            Control Choice(string text, bool on, bool value)
            {
                var dot = new Border { Width = 14, Height = 14, CornerRadius = new CornerRadius(7), BorderThickness = new Thickness(on ? 4 : 1.5), BorderBrush = on ? Ui.Accent : Ui.Tertiary, Background = on ? Brushes.White : Brushes.Transparent };
                return Ui.Plain(Ui.H(6, dot, Ui.T(text, 13, wrap: true)), () => pick(value));
            }
            v.Children.Add(Choice(L.T("ابدأ، وتتوقف الجلسة للصلاة ثم أكملها"), !endBefore, false));
            v.Children.Add(Choice(L.T("اجعلها تنتهي قبل الصلاة (%lld د)", m), endBefore, true));
        }
        return new Border { Background = Ui.Tint(Ui.Orange, 0.10), BorderBrush = Ui.Tint(Ui.Orange, 0.35), BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Padding = new Thickness(10), Child = v };
    }

    private static Control Sized(Control c, double w) { c.Width = w; return c; }

    private static Control Chip(Control icon, string title, bool on, Action toggle)
    {
        var b = Ui.Plain(Ui.H(5, icon, Ui.Tip(Ui.T(ShortLink.Chip(title), 12), title), on ? Ui.Glyph("✓", 11, Ui.Primary) : null), toggle);
        b.Background = on ? Ui.Tint(Ui.Green, 0.22) : Ui.Fill;
        b.CornerRadius = new CornerRadius(20);
        b.Padding = new Thickness(8, 4);
        b.Margin = new Thickness(0, 0, 6, 6);
        return b;
    }

    private void AddSite()
    {
        if (Sites.Normalize(_extra) is string s && !_sites.Contains(s)) _sites.Add(s);
        _extra = "";
        Render();
    }

    /// <summary>Editing a session whose block list is locked: the edit may only make it stricter (like the list itself).</summary>
    private bool LockedEdit => _editing is FocusSession e && e.BlockDistractions && S.Engine.PresetLocked(e.PresetId);

    private static T Disabled<T>(T c, bool off) where T : Control { if (off) c.IsEnabled = false; return c; }

    private void SaveEdit()
    {
        if (_editing is not FocusSession e) return;
        var kw = _keywords.Split(new[] { '،', ',' }, StringSplitOptions.RemoveEmptyEntries).Select(k => k.Trim()).Where(k => k.Length > 0).ToList();
        var end = DateTime.Now.AddMinutes(_minutes);
        if (_endBeforePrayer && PrayerPause.Crossing(DateTime.Now, end, S.Prayers.Occurrences(), S.Settings.PrayerPrepMinutes) is PrayerOccurrence o)
        {
            var prep = PrayerPause.PrepTime(o, S.Settings.PrayerPrepMinutes);
            end = prep > DateTime.Now.AddMinutes(1) ? prep : DateTime.Now.AddMinutes(1);
        }
        if (_block) S.Settings.RememberPreset(_preset, _title);
        var apps = _apps.ToList(); var sites = _sites.ToList();
        bool block = _block; var list = _block ? _preset : null;
        if (LockedEdit)
        {
            // A locked list may only get stricter: same list, blocking stays on, no earlier end, and nothing new
            // counted as work may open what the list blocks.
            var blocked = S.Engine.Contents(e.PresetId);
            bool Opens(string w) => blocked.Sites.Any(x => x == w || x.StartsWith(w + "/") || w.StartsWith(x));
            sites = sites.Where(w => e.WorkSites.Contains(w) || !Opens(w)).ToList();
            apps = apps.Where(a => e.WorkApps.Any(o => o.BundleId == a.BundleId) || !blocked.Apps.Any(o => o.BundleId == a.BundleId)).ToList();
            block = true; list = e.PresetId;
            if (end < e.PlannedEnd) end = e.PlannedEnd;
        }
        e.Title = _title.Trim(); e.PlannedEnd = end;
        e.WorkApps = apps; e.WorkSites = sites; e.Keywords = kw;
        e.BlockDistractions = block; e.PresetId = list;
        S.Focus.Edit(e);
        MainWindow.Current.ClosePopup();
        MainWindow.Current.Select(AppSection.Sessions, force: true);
    }

    private void Start()
    {
        var kw = _keywords.Split(new[] { '،', ',' }, StringSplitOptions.RemoveEmptyEntries).Select(k => k.Trim()).Where(k => k.Length > 0).ToList();
        var end = DateTime.Now.AddMinutes(_minutes);
        // «اجعلها تنتهي قبل الصلاة»: the session ends at the get-ready time.
        if (_endBeforePrayer && PrayerPause.Crossing(DateTime.Now, end, S.Prayers.Occurrences(), S.Settings.PrayerPrepMinutes) is PrayerOccurrence o)
        {
            var prep = PrayerPause.PrepTime(o, S.Settings.PrayerPrepMinutes);
            end = prep > DateTime.Now.AddMinutes(1) ? prep : DateTime.Now.AddMinutes(1);
        }
        if (_block) S.Settings.RememberPreset(_preset, _title);
        S.Focus.Start(new FocusSession
        {
            Title = _title.Trim(), TaskId = _taskId, Start = DateTime.Now, PlannedEnd = end,
            WorkApps = _apps.ToList(), WorkSites = _sites.ToList(), Keywords = kw, ExcludedSites = new(), BlockDistractions = _block,
            PresetId = _block ? _preset : null,
        });
        MainWindow.Current.ClosePopup();
        MainWindow.Current.Select(AppSection.Sessions, force: true);
    }
}

/// <summary>End-of-session review: the numbers, what took the time, and the person's own rating.</summary>
public sealed class SessionReviewSheet : UserControl
{
    private static AppState S => AppState.Shared;
    private readonly FocusSession _s;
    private SessionReport _report = new();

    public SessionReviewSheet(FocusSession s)
    {
        // Edit a copy; "حفظ" writes it back.
        _s = new FocusSession
        {
            Id = s.Id, Title = s.Title, TaskId = s.TaskId, Start = s.Start, PlannedEnd = s.PlannedEnd, EndedAt = s.EndedAt,
            WorkApps = s.WorkApps.ToList(), WorkSites = s.WorkSites.ToList(), Keywords = s.Keywords.ToList(),
            ExcludedSites = s.ExcludedSites?.ToList(), BlockDistractions = s.BlockDistractions, Rating = s.Rating, Distraction = s.Distraction, Note = s.Note,
        };
        Padding = new Thickness(20);
        Refresh();
    }

    private void Refresh()
    {
        if (S.Focus.Sessions.FirstOrDefault(x => x.Id == _s.Id) is FocusSession saved) { _s.WorkApps = saved.WorkApps.ToList(); _s.WorkSites = saved.WorkSites.ToList(); }
        _report = FocusRules.Report(_s, S.Events(_s.Start, _s.End));
        Render();
    }

    private void Render()
    {
        var items = Ui.V(4);
        foreach (var it in _report.Items.Take(12))
        {
            var lead = new Control?[]
            {
                new TextBlock { Text = Format.Duration(it.Seconds), Foreground = Ui.Secondary, Width = 60, TextAlignment = TextAlignment.End, VerticalAlignment = VerticalAlignment.Center },
                it.Domain != null ? Ui.SiteIcon(it.Domain, 15) : Ui.AppIcon(it.BundleId, 15),
                Ui.T(it.Title), Ui.Pill(it.OnTask ? L.T("عمل") : L.T("تشتت"), it.OnTask ? Ui.Green : Ui.Red),
            };
            var item = it;
            items.Children.Add(Ui.Bar(lead, new Control?[]
            {
                it.OnTask ? null : Ui.Btn(L.T("كان عملًا"), () => { S.Focus.MarkAsWork(_s.Id, item); Refresh(); }, small: true, tip: L.T("أضفه إلى ما يُعدّ عملًا في هذه الجلسة وأعد الحساب")),
            }));
        }
        var ratings = new List<string> { "—" };
        for (int i = 1; i <= 5; i++) ratings.Add(Ui.Stars(i));
        var dist = Enum.GetValues<Distraction>();
        var note = Ui.Field(_s.Note, L.T("ما الذي ساعدك أو شتّتك؟"), v => _s.Note = v, multiline: true);
        note.MinHeight = 60;
        Content = Ui.V(14,
            Ui.Heading(L.T("كيف كانت الجلسة؟"), 22),
            Ui.Sec($"{_s.Title} · {Format.Clock(_s.Start)}–{Format.Clock(_s.End)}"),
            Ui.Row(12,
                Ui.Stat(L.T("التركيز"), $"{_report.FocusPercent}%", _report.FocusPercent >= 70 ? Ui.Green : Ui.Orange),
                Ui.Stat(L.T("وقت العمل"), Format.Duration(_report.OnTask)),
                Ui.Stat(L.T("التشتت"), Format.Duration(_report.OffTask), Ui.Red),
                Ui.Stat(L.T("أطول تركيز متواصل"), Format.Duration(_report.LongestStreak))),
            Ui.Section(L.T("أين ذهب الوقت"), new ScrollViewer { Content = items, MaxHeight = 200 }),
            Ui.Section(null,
                Ui.FormRow(L.T("تقييمك للجلسة"), Ui.Combo(ratings, _s.Rating ?? 0, i => _s.Rating = i == 0 ? null : i, 140)),
                Ui.FormRow(L.T("هل تشتّتّ؟"), Ui.Segmented(dist.Select(FocusSession.DistractionTitle).ToList(), (int)(_s.Distraction ?? Distraction.None), i => { _s.Distraction = dist[i]; Render(); })),
                Ui.V(4, Ui.T(L.T("ملاحظة لنفسك")), note)),
            Ui.Bar(Array.Empty<Control>(), new Control[] { Ui.Btn(L.T("حفظ"), () => { S.Focus.SaveReview(_s); MainWindow.Current.ClosePopup(); }, prominent: true) }));
    }
}
