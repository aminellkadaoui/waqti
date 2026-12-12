using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Waqti.Core;
using Waqti.Core.Focus;
using Waqti.Core.Tasks;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>The task opened in a side peek, like a Notion page: big title, properties, then the body (notes and
/// checklist). Changes save as you type.</summary>
public sealed class TaskDetailView : UserControl
{
    private readonly Guid _id;
    private readonly Action _close;
    private readonly Action _changed;
    private readonly Action<Guid>? _open;
    private string _newSubtask = "";
    private readonly DispatcherTimer _saveTimer = new() { Interval = TimeSpan.FromMilliseconds(600) };
    private readonly Dictionary<Guid, TextBox> _fields = new();
    private Guid? _focusNext;
    private static AppState S => AppState.Shared;
    private TaskStore Store => S.Tasks;

    public TaskDetailView(Guid id, Action close, Action changed, Action<Guid>? open = null)
    {
        _id = id; _close = close; _changed = changed; _open = open;
        _saveTimer.Tick += (_, _) => { _saveTimer.Stop(); Store.Save(); };
        DetachedFromVisualTree += (_, _) => { if (_saveTimer.IsEnabled) { _saveTimer.Stop(); Store.Save(); } };
        Background = Ui.Window;
        Render();
    }

    private void Render()
    {
        var t = Store.Get(_id);
        if (t == null) { Content = null; return; }
        _fields.Clear();
        var v = Ui.V(16);
        v.Margin = new Thickness(20);

        var parentId = t.ParentId;
        var menu = Ui.MenuButton(Ui.Glyph("⋯", 16, Ui.Primary), m =>
        {
            if (parentId != null) m.Items.Add(Ui.Item(L.T("فصلها عن المهمة الرئيسية"), () => { Store.SetParent(_id, null); _changed(); Render(); }));
            m.Items.Add(Ui.Item(L.T("حذف المهمة"), () => TasksView.ConfirmDelete(_id, () =>
            {
                _changed();
                if (parentId is Guid p && _open != null) _open(p); else _close();
            })));
        });
        Control? crumb = null;
        if (parentId is Guid pid && Store.Get(pid) is { } parent)
        {
            var c = Ui.Link("↰ " + (parent.Title.Length == 0 ? L.T("بدون عنوان") : parent.Title), () => _open?.Invoke(pid));
            ((TextBlock)c.Content!).FontSize = 12;
            ((TextBlock)c.Content!).MaxWidth = 260;
            crumb = c;
        }
        v.Children.Add(Ui.Bar(new Control?[] { Ui.IconBtn("⇥", _close, L.T("إغلاق")), crumb }, new Control[] { menu }));

        var title = new TextBox
        {
            Text = t.Title, Watermark = L.T("بدون عنوان"), FontSize = 28, FontWeight = FontWeight.Bold, TextWrapping = TextWrapping.Wrap,
            BorderThickness = new Thickness(0), Background = Brushes.Transparent, Padding = new Thickness(0),
        };
        title.TextChanged += (_, _) => Edit(x => x.Title = title.Text ?? "", relist: true);
        v.Children.Add(title);
        v.Children.Add(Properties(t));
        v.Children.Add(Ui.H(8, Ui.Btn("◎ " + L.T("ابدأ جلسة تركيز على هذه المهمة"), () =>
        {
            Store.Update(_id, x => x.Status = TaskItemStatus.InProgress);
            _changed();
            S.RequestStartSession(t.Title, t.Id);
        })));
        v.Children.Add(Ui.Separator());
        v.Children.Add(Subtasks(t));
        v.Children.Add(Ui.Separator());
        v.Children.Add(Blocks(t));
        v.Children.Add(Ui.Separator());
        v.Children.Add(Activity());
        Content = Ui.Scroll(v);

        if (_focusSubtaskField && _subtaskField is { } sf)
        {
            _focusSubtaskField = false;
            Dispatcher.UIThread.Post(() => sf.Focus(), DispatcherPriority.Background);
        }
        if (_focusNext is Guid f && _fields.TryGetValue(f, out var tb))
        {
            _focusNext = null;
            Dispatcher.UIThread.Post(() => tb.Focus(), DispatcherPriority.Background);
        }
    }

    /// <summary>Text edits: change now, write the file a moment later.</summary>
    private void Edit(Action<TaskItem> change, bool relist = false)
    {
        Store.Update(_id, change, save: false);
        _saveTimer.Stop(); _saveTimer.Start();
        if (relist) { _relistTimer.Stop(); _relistTimer.Start(); }
    }

    private DispatcherTimer? _relist;
    private DispatcherTimer _relistTimer
    {
        get
        {
            if (_relist == null)
            {
                _relist = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(800) };
                _relist.Tick += (_, _) => { _relist.Stop(); _changed(); };
            }
            return _relist;
        }
    }

    private void Change(Action<TaskItem> change) { Store.Update(_id, change); _changed(); Render(); }

    // MARK: Properties

    private Control Properties(TaskItem t)
    {
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("Auto,*"), RowDefinitions = new RowDefinitions("Auto,Auto,Auto,Auto,Auto") };
        int row = 0;
        void Add(string glyph, string label, Control value)
        {
            var l = Ui.H(6, Ui.Glyph(glyph, 12), Ui.Sec(label));
            l.Margin = new Thickness(0, 4, 14, 4);
            Grid.SetRow(l, row); Grid.SetColumn(l, 0);
            value.Margin = new Thickness(0, 2);
            value.HorizontalAlignment = HorizontalAlignment.Left;
            Grid.SetRow(value, row); Grid.SetColumn(value, 1);
            g.Children.Add(l); g.Children.Add(value);
            row++;
        }

        // In the calendar: link to an event of the iCal feeds (they are read-only here, so no «create event»).
        Add("calendar", L.T("في التقويم"), EventLink(t));

        // Due date
        Control due;
        if (t.Due is DateTime d)
        {
            var picker = new CalendarDatePicker { SelectedDate = d.Date, Width = 150, SelectedDateFormat = CalendarDatePickerFormat.Custom, CustomDateFormatString = "yyyy-MM-dd", FlowDirection = FlowDirection.LeftToRight };
            picker.SelectedDateChanged += (_, _) =>
            {
                if (picker.SelectedDate is DateTime nd && nd.Date != Store.Get(_id)?.Due?.Date) Change(x => x.Due = nd.Date + (x.Due?.TimeOfDay ?? TimeSpan.Zero));
            };
            var hasTime = Ui.Check(L.T("وقت"), t.DueHasTime, on => Change(x => { x.DueHasTime = on; if (!on && x.Due is DateTime dd) x.Due = dd.Date; }));
            Control? time = null;
            if (t.DueHasTime)
            {
                var tp = new TimePicker { SelectedTime = d.TimeOfDay, ClockIdentifier = "24HourClock", MinuteIncrement = 5 };
                tp.SelectedTimeChanged += (_, _) => { if (tp.SelectedTime is TimeSpan ts && ts != Store.Get(_id)?.Due?.TimeOfDay) Change(x => x.Due = (x.Due ?? DateTime.Today).Date + ts); };
                time = tp;
            }
            due = Ui.H(8, picker, time, hasTime, Ui.IconBtn("✕", () => Change(x => x.Due = null)));
        }
        else due = Ui.Plain(Ui.Sec(L.T("فارغ")), () => Change(x => x.Due = DateTime.Today));
        Add("▦", "Due date", due);

        // Status
        Add("◌", "Status", Ui.MenuButton(TasksView.StatusPill(t.Status), m =>
        {
            foreach (var s in TaskStatuses.All) m.Items.Add(Ui.Item(s.Title(), () => Change(x => x.Status = s)));
        }));

        // Project
        Add("▱", L.T("المشروع"), Ui.MenuButton(Ui.T(t.Project ?? L.T("فارغ"), 13, FontWeight.Normal, t.Project == null ? Ui.Secondary : Ui.Primary), m =>
        {
            m.Items.Add(Ui.Item(L.T("بدون"), () => Change(x => x.Project = null)));
            foreach (var p in Store.Projects) m.Items.Add(Ui.Item(p, () => Change(x => x.Project = p)));
        }));

        if (t.CompletedAt is DateTime c) Add("✓", L.T("أُنجزت"), Ui.Sec(Format.RelativeDay(c, true)));
        return g;
    }

    private Control EventLink(TaskItem t)
    {
        var cal = S.Calendar;
        if (!cal.HasFeeds)
            return Ui.Link(L.T("فتح التقويم"), () => MainWindow.Current.Select(AppSection.Schedule));
        if (t.EventId is string uid)
        {
            var evs = cal.Events(DateTime.Today.AddDays(-30), DateTime.Today.AddDays(60), includeHidden: true).Where(e => e.Uid == uid).ToList();
            var e = evs.FirstOrDefault(x => x.End >= DateTime.Now) ?? evs.LastOrDefault();
            if (e != null)
            {
                var color = cal.Feed(e.FeedId) is { } f ? Ui.Hex(f.Color) : Ui.Accent;
                return Ui.H(6, Ui.Dot(color),
                    Ui.T($"{e.Title} · {Format.RelativeDay(e.Start, true)}–{Format.Clock(e.End)}", 13),
                    Ui.IconBtn("✕", () => Change(x => x.EventId = null), L.T("إلغاء الربط"), 11));
            }
        }
        return Ui.MenuButton(Ui.T(L.T("ربط بحدث…"), 13, FontWeight.Normal, Ui.Accent), m =>
        {
            var now = DateTime.Now;
            var up = cal.Events(now, now.AddDays(7)).Where(e => !e.AllDay && e.End > now).GroupBy(e => e.Uid).Select(gr => gr.First()).Take(20).ToList();
            foreach (var e in up)
            {
                var ev = e;
                m.Items.Add(Ui.Item($"{ev.Title} · {Format.RelativeDay(ev.Start, true)}", () => Change(x => x.EventId = ev.Uid)));
            }
            if (m.Items.Count == 0) m.Items.Add(Ui.Item(L.T("لا يوجد بعد"), () => { }, false));
        });
    }

    // MARK: Body blocks

    private Control Blocks(TaskItem t)
    {
        var v = Ui.V(6);
        foreach (var b in t.Blocks)
        {
            var id = b.Id;
            Control lead;
            if (b.Kind == BlockKindT.Check)
            {
                var cb = new CheckBox { IsChecked = b.Checked, VerticalAlignment = VerticalAlignment.Top, MinWidth = 0 };
                cb.Click += (_, _) => Change(x => { var bb = x.Blocks.FirstOrDefault(y => y.Id == id); if (bb != null) bb.Checked = cb.IsChecked == true; });
                lead = cb;
            }
            else lead = Ui.Glyph("¶", 12, Ui.Tertiary);
            var field = new TextBox
            {
                Text = b.Text, Watermark = b.Kind == BlockKindT.Check ? L.T("بند") : L.T("اكتب ملاحظة…"),
                BorderThickness = new Thickness(0), Background = Brushes.Transparent, TextWrapping = TextWrapping.Wrap,
                AcceptsReturn = b.Kind == BlockKindT.Text, Padding = new Thickness(2),
                Foreground = b.Kind == BlockKindT.Check && b.Checked ? Ui.Secondary : Ui.Primary,
            };
            field.TextChanged += (_, _) => Edit(x => { var bb = x.Blocks.FirstOrDefault(y => y.Id == id); if (bb != null) bb.Text = field.Text ?? ""; });
            // Return in a checklist line adds the next line, like Notion.
            if (b.Kind == BlockKindT.Check) Ui.OnEnter(field, () => InsertAfter(id));
            _fields[id] = field;
            var del = Ui.IconBtn("⊖", () => Change(x => x.Blocks.RemoveAll(y => y.Id == id)), L.T("حذف السطر"), 12);
            del.Foreground = Ui.Tertiary;
            var line = new DockPanel();
            var lineMenu = new ContextMenu();
            if (b.Kind == BlockKindT.Check)
                lineMenu.Items.Add(Ui.Item(L.T("تحويل إلى مهمة فرعية"), () => { Store.ConvertBlockToSubtask(_id, id); _changed(); Render(); }));
            lineMenu.Items.Add(Ui.Item(L.T("حذف السطر"), () => Change(x => x.Blocks.RemoveAll(y => y.Id == id))));
            line.ContextMenu = lineMenu;
            DockPanel.SetDock(lead, Dock.Left); DockPanel.SetDock(del, Dock.Right);
            line.Children.Add(lead); line.Children.Add(del); line.Children.Add(field);
            v.Children.Add(line);
        }
        v.Children.Add(Ui.H(14,
            Ui.Plain(Ui.H(4, Ui.Glyph("☑", 12), Ui.Sec(L.T("بند"))), () => Add(BlockKindT.Check)),
            Ui.Plain(Ui.H(4, Ui.Glyph("¶", 12), Ui.Sec(L.T("ملاحظة"))), () => Add(BlockKindT.Text))));
        return v;
    }

    // MARK: Sub-tasks (like Notion's Sub-items)

    private Control Subtasks(TaskItem t)
    {
        var kids = Store.Subtasks(_id);
        var v = Ui.V(6, Ui.H(8, Ui.Glyph("list", 13, Ui.Secondary), Ui.T(L.T("المهام الفرعية"), 13, FontWeight.SemiBold),
            kids.Count > 0 ? TasksView.SubtaskCount(kids.Count(k => k.Status == TaskItemStatus.Done), kids.Count) : null));
        if (Store.AllSubtasksDone(_id))
            v.Children.Add(new Border
            {
                Background = Ui.Tint(Ui.Green, 0.12), CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 6),
                Child = Ui.Bar(new Control[] { Ui.Glyph("✓", 13, Ui.Green), Ui.T(L.T("كل المهام الفرعية أُنجزت · أنجز المهمة الرئيسية؟"), 12, wrap: true) },
                    new Control[] { Ui.Btn(L.T("إنجاز"), () => Change(x => x.Status = TaskItemStatus.Done), small: true) }),
            });
        for (int i = 0; i < kids.Count; i++)
        {
            var k = kids[i];
            var kid = k.Id;
            int index = i;
            var dot = Ui.Plain(Ui.Glyph(k.Status == TaskItemStatus.Done ? "✔" : "○", 14, k.Status == TaskItemStatus.Done ? Ui.Green : Ui.Hex(k.Status.Color())), () =>
            {
                Store.Update(kid, x => x.Status = x.Status == TaskItemStatus.Done ? TaskItemStatus.NotStarted : TaskItemStatus.Done);
                _changed(); Render();
            });
            var title = new TextBlock
            {
                Text = k.Title.Length == 0 ? L.T("بدون عنوان") : k.Title, VerticalAlignment = VerticalAlignment.Center,
                Foreground = k.Status == TaskItemStatus.Done || k.Title.Length == 0 ? Ui.Secondary : Ui.Primary,
                TextDecorations = k.Status == TaskItemStatus.Done ? TextDecorations.Strikethrough : null, TextTrimming = TextTrimming.CharacterEllipsis,
            };
            var openBtn = Ui.Plain(title, () => _open?.Invoke(kid));
            var row = Ui.Bar(new Control?[] { dot, openBtn, Store.SubtaskProgress(kid) is { } p ? TasksView.SubtaskCount(p.done, p.total) : null },
                new Control?[]
                {
                    k.Due is DateTime d ? TasksView.DueLabel(d, k.DueHasTime, k.Status.IsOpen()) : null,
                    index > 0 ? Ui.IconBtn("chevron.up", () => { Store.MoveSubtask(kid, index - 1); _changed(); Render(); }, L.T("نقل لأعلى"), 10) : null,
                    index < kids.Count - 1 ? Ui.IconBtn("chevron.down", () => { Store.MoveSubtask(kid, index + 1); _changed(); Render(); }, L.T("نقل لأسفل"), 10) : null,
                }, 4);
            var menu = new ContextMenu();
            menu.Items.Add(Ui.Item(L.T("فتح"), () => _open?.Invoke(kid)));
            menu.Items.Add(Ui.Item(L.T("فصلها عن المهمة الرئيسية"), () => { Store.SetParent(kid, null); _changed(); Render(); }));
            menu.Items.Add(new Separator());
            menu.Items.Add(Ui.Item(L.T("حذف المهمة"), () => TasksView.ConfirmDelete(kid, () => { _changed(); Render(); })));
            row.ContextMenu = menu;
            v.Children.Add(row);
        }
        var field = Ui.Field(_newSubtask, L.T("مهمة فرعية"), s => _newSubtask = s);
        field.BorderThickness = new Thickness(0); field.Background = Brushes.Transparent;
        Ui.OnEnter(field, () =>
        {
            var title = _newSubtask.Trim();
            if (title.Length == 0) return;
            Store.AddSubtask(_id, title);
            _newSubtask = "";
            _focusSubtaskField = true;
            _changed(); Render();
        });
        _subtaskField = field;
        v.Children.Add(Ui.H(6, Ui.Glyph("+", 13, Ui.Secondary), field));
        return v;
    }

    private TextBox? _subtaskField;
    private bool _focusSubtaskField;

    private void Add(BlockKindT kind)
    {
        var b = new TaskBlock { Kind = kind };
        Store.Update(_id, x => x.Blocks.Add(b));
        _focusNext = b.Id;
        _changed();
        Render();
    }

    private void InsertAfter(Guid id)
    {
        var n = new TaskBlock { Kind = BlockKindT.Check };
        Store.Update(_id, x =>
        {
            int i = x.Blocks.FindIndex(y => y.Id == id);
            if (i >= 0) x.Blocks.Insert(i + 1, n); else x.Blocks.Add(n);
        });
        _focusNext = n.Id;
        _changed();
        Render();
    }

    // MARK: Activity during this task (from its focus sessions)

    private Control Activity()
    {
        var v = Ui.V(10, Ui.Headline(L.T("النشاط أثناء هذه المهمة")));
        var sessions = S.Focus.Sessions.Where(s => s.TaskId == _id).ToList();
        if (sessions.Count == 0)
        {
            v.Children.Add(Ui.Sec(L.T("لم تبدأ جلسة تركيز لهذه المهمة بعد. ابدأ جلسة من الزر بالأعلى، وسيظهر هنا ما استخدمته وكيف مرّ الوقت."), 12, wrap: true));
            return v;
        }
        var all = sessions.Select(s => (s, r: FocusRules.Report(s, S.Events(s.Start, s.End)))).ToList();
        double on = all.Sum(x => x.r.OnTask), off = all.Sum(x => x.r.OffTask), away = all.Sum(x => x.r.Away);
        v.Children.Add(Ui.Row(8,
            Ui.Stat(L.T("وقت العمل"), Format.Duration(on), Ui.Green, 15),
            Ui.Stat(L.T("التشتت"), Format.Duration(off), Ui.Red, 15),
            Ui.Stat(L.T("بعيد عن الجهاز"), Format.Duration(away), Ui.Secondary, 15),
            Ui.Stat(L.T("التركيز"), on + off > 0 ? $"{(int)(on / (on + off) * 100)}%" : "—", Ui.Primary, 15)));
        v.Children.Add(Ui.T(L.T("ما استخدمته"), 12, FontWeight.SemiBold));
        var merged = all.SelectMany(x => x.r.Items).GroupBy(i => i.Id)
            .Select(g => new ReportItem { Id = g.Key, Title = g.First().Title, BundleId = g.First().BundleId, Domain = g.First().Domain, OnTask = g.First().OnTask, Seconds = g.Sum(i => i.Seconds) })
            .OrderByDescending(i => i.Seconds).Take(10);
        foreach (var it in merged)
            v.Children.Add(Ui.Bar(
                new Control[] { it.Domain != null ? Ui.SiteIcon(it.Domain, 15) : Ui.AppIcon(it.BundleId, 15), Ui.T(it.Title, 12) },
                new Control[] { Ui.Pill(it.OnTask ? L.T("عمل") : L.T("تشتت"), it.OnTask ? Ui.Green : Ui.Red), Ui.Sec(Format.Duration(it.Seconds), 12) }));
        v.Children.Add(Ui.T(L.T("الجلسات"), 12, FontWeight.SemiBold));
        foreach (var (s, r) in all)
        {
            var line = Ui.Bar(
                new Control[] { Ui.T(Format.RelativeDay(s.Start, true), 12), Ui.Sec(L.T("· %@ · تركيز %lld%%", Format.Duration((s.End - s.Start).TotalSeconds), r.FocusPercent), 12) },
                new Control?[] { s.Rating is int rt ? Ui.T(Ui.Stars(rt), 12, FontWeight.Normal, Ui.Yellow) : null, Ui.Btn(L.T("مراجعة"), () => MainWindow.Current.ShowPopup(new SessionReviewSheet(s), 640), small: true) });
            v.Children.Add(s.Note.Length > 0 ? Ui.V(2, line, Ui.Caption(s.Note, wrap: true)) : line);
        }
        return v;
    }

}
