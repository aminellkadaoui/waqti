using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.Core;
using Waqti.Core.Tasks;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>«المهام»: a Notion-like database page. Title, view tabs, Filter / Sort / Search / New, then the rows as
/// List, Table or Board. A click opens the task in a side peek.</summary>
public sealed class TasksView : Screen
{
    private Guid? _viewId;
    private string _search = "";
    private bool _searching;
    private Guid? _opened;

    private TaskStore Store => S.Tasks;
    private TaskViewConfig Config => Store.Views.FirstOrDefault(v => v.Id == _viewId) ?? Store.Views.FirstOrDefault() ?? new TaskViewConfig { Name = L.T("الكل") };
    private List<TaskItem> Rows => Config.Apply(Store.Tasks, _search);

    protected override Control Build()
    {
        _viewId ??= Store.Views.FirstOrDefault()?.Id;
        var left = new DockPanel();
        var top = Ui.V(0, Header(), ViewTabs(), Ui.Separator());
        DockPanel.SetDock(top, Dock.Top);
        left.Children.Add(top);
        left.Children.Add(ContentArea());

        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,Auto") };
        grid.Children.Add(left);
        if (_opened is Guid id && Store.Get(id) != null)
        {
            var sep = Ui.Separator(vertical: true); Grid.SetColumn(sep, 1);
            var peek = new TaskDetailView(id, () => { _opened = null; Render(); }, RefreshContent) { Width = 420 };
            Grid.SetColumn(peek, 2);
            grid.Children.Add(sep);
            grid.Children.Add(peek);
        }
        return grid;
    }

    // MARK: Header (page title like a Notion page)

    private Control Header()
    {
        var open = Store.Tasks.Count(t => t.Status.IsOpen());
        var done = Store.Tasks.Count(t => t.Status == TaskItemStatus.Done);
        var bar = Ui.Bar(new Control[] { Ui.Glyph("☑", 26, Ui.Accent), Ui.ScreenTitle(L.T("المهام")) },
                         new Control[] { Ui.Sec(L.T("%lld مفتوحة · %lld منجزة", open, done), 12) }, 10);
        bar.Margin = new Thickness(20, 16, 20, 8);
        return bar;
    }

    // MARK: View tabs + toolbar

    private static string LayoutName(TaskLayout l) => l switch { TaskLayout.List => L.T("قائمة"), TaskLayout.Table => L.T("جدول"), _ => L.T("لوحة") };
    private static string LayoutGlyph(TaskLayout l) => l switch { TaskLayout.List => "☰", TaskLayout.Table => "▦", _ => "▥" };

    private Control ViewTabs()
    {
        var tabs = Ui.H(2);
        foreach (var v in Store.Views)
        {
            bool on = v.Id == Config.Id;
            var b = Ui.Plain(Ui.H(5, Ui.Glyph(LayoutGlyph(v.Layout), 12), Ui.T(v.Name, 13, on ? FontWeight.SemiBold : FontWeight.Normal)), () => { _viewId = v.Id; Render(); });
            b.Background = on ? Ui.Alpha("#FFFFFF", 0.08) : Brushes.Transparent;
            b.Padding = new Thickness(9, 4);
            b.CornerRadius = new CornerRadius(6);
            var menu = new ContextMenu();
            foreach (var l in Enum.GetValues<TaskLayout>())
            {
                var mi = new MenuItem { Header = L.T("اعرضه كـ%@", LayoutName(l)) };
                mi.Click += (_, _) => { v.Layout = l; Store.Save(); Render(); };
                menu.Items.Add(mi);
            }
            menu.Items.Add(new Separator());
            var del = new MenuItem { Header = L.T("حذف العرض") };
            del.Click += (_, _) =>
            {
                if (Store.Views.Count <= 1) return;
                Store.Views.RemoveAll(x => x.Id == v.Id); Store.Save(); _viewId = Store.Views.FirstOrDefault()?.Id; Render();
            };
            menu.Items.Add(del);
            b.ContextMenu = menu;
            tabs.Children.Add(b);
        }
        // "+" new view
        var plus = Ui.MenuButton(Ui.Glyph("+", 14, Ui.Primary), m =>
        {
            foreach (var l in Enum.GetValues<TaskLayout>())
                m.Items.Add(Ui.Item(LayoutName(l), () => { var v = new TaskViewConfig { Name = LayoutName(l), Layout = l }; Store.Views.Add(v); Store.Save(); _viewId = v.Id; Render(); }));
        }, L.T("عرض جديد"));
        tabs.Children.Add(plus);

        var filter = Ui.Plain(Ui.H(4, Ui.Glyph("⏷", 12, Config.FilterActive ? Ui.Accent : Ui.Secondary), Ui.T(L.T("تصفية"), 13, FontWeight.Normal, Config.FilterActive ? Ui.Accent : Ui.Secondary)), () => { });
        filter.Flyout = new Flyout { Content = FilterPopover(Config) };
        var sort = Ui.Plain(Ui.H(4, Ui.Glyph("⇅", 12), Ui.Sec(L.T("ترتيب"))), () => { });
        sort.Flyout = new Flyout { Content = SortPopover(Config) };
        Control search;
        if (_searching)
        {
            var tb = Ui.Field(_search, L.T("بحث"), s => { _search = s; RefreshContent(); }, 160);
            tb.AttachedToVisualTree += (_, _) => tb.Focus();
            tb.KeyDown += (_, e) => { if (e.Key == Avalonia.Input.Key.Escape) { _search = ""; _searching = false; Render(); } };
            search = tb;
        }
        else search = Ui.IconBtn("🔍", () => { _searching = true; Render(); }, L.T("بحث"));

        var bar = Ui.Bar(new Control[] { new ScrollViewer { Content = tabs, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled } },
            new Control[] { filter, sort, search, NewButton() }, 4);
        bar.Margin = new Thickness(16, 6);
        return bar;
    }

    private Control NewButton()
    {
        var b = Ui.Btn(L.T("جديد"), () => { _opened = Store.Add(); Render(); }, prominent: true, small: true);
        var more = Ui.MenuButton(Ui.Glyph("▾", 12, Ui.Primary), m =>
        {
            m.Items.Add(Ui.Item(L.T("القوالب"), () => { }, enabled: false));
            foreach (var t in TaskTemplate.All) m.Items.Add(Ui.Item(t.Name, () => { _opened = Store.Add(template: t); Render(); }));
            m.Items.Add(new Separator());
            m.Items.Add(Ui.Item(L.T("استيراد من Notion (CSV)…"), () => _ = ImportCsv()));
        });
        return Ui.H(0, b, more);
    }

    private async Task ImportCsv()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            AllowMultiple = false,
            FileTypeFilter = new[] { new FilePickerFileType("CSV") { Patterns = new[] { "*.csv" } } },
        });
        if (files.Count == 0) return;
        await using var s = await files[0].OpenReadAsync();
        using var r = new StreamReader(s);
        Store.ImportNotionCsv(await r.ReadToEndAsync());
        Render();
    }

    private Control FilterPopover(TaskViewConfig v)
    {
        var statuses = Ui.V(6);
        foreach (var st in TaskStatuses.All)
        {
            var c = new CheckBox { IsChecked = v.Statuses.Contains(st), Content = StatusPill(st) };
            c.Click += (_, _) => { if (c.IsChecked == true) v.Statuses.Add(st); else v.Statuses.Remove(st); Store.Save(); RefreshContent(); };
            statuses.Children.Add(c);
        }
        var dues = new[] { L.T("أي وقت"), L.T("اليوم"), L.T("هذا الأسبوع"), L.T("متأخرة"), L.T("بدون موعد") };
        var due = Ui.Combo(dues, (int)v.Due, i => { v.Due = (DueFilter)i; Store.Save(); RefreshContent(); }, 220);
        var projects = new List<string> { L.T("كل المشاريع") }.Concat(Store.Projects).ToList();
        var proj = Ui.Combo(projects, v.Project == null ? 0 : Math.Max(0, Store.Projects.IndexOf(v.Project) + 1), i =>
        {
            v.Project = i == 0 ? null : Store.Projects[i - 1]; Store.Save(); RefreshContent();
        }, 220);
        var clear = Ui.Btn(L.T("مسح التصفية"), () =>
        {
            v.Statuses = new HashSet<TaskItemStatus>(TaskStatuses.All); v.Due = DueFilter.Any; v.Project = null; Store.Save(); Render();
        });
        return Ui.V(12, Ui.Section(L.T("الحالة"), statuses), Ui.Section(L.T("الموعد"), due), Ui.Section(L.T("المشروع"), proj), clear);
    }

    private Control SortPopover(TaskViewConfig v)
    {
        var keys = new[] { L.T("تاريخ الإضافة"), L.T("الموعد"), L.T("الاسم"), L.T("الحالة") };
        var k = Ui.Combo(keys, (int)v.Sort, i => { v.Sort = (SortKey)i; Store.Save(); RefreshContent(); }, 180);
        Border? dir = null;
        dir = Ui.Segmented(new[] { L.T("تصاعدي"), L.T("تنازلي") }, v.Ascending ? 0 : 1, i => { v.Ascending = i == 0; Store.Save(); RefreshContent(); });
        return Ui.V(10, Ui.FormRow(L.T("الترتيب حسب"), k), Ui.FormRow(L.T("الاتجاه"), dir));
    }

    // MARK: Content

    private ContentControl? _contentHost;

    private Control ContentArea()
    {
        _contentHost = new ContentControl { Content = BuildRows() };
        return _contentHost;
    }

    /// <summary>Refreshes only the rows (keeps the search field focused while typing).</summary>
    private void RefreshContent() { if (_contentHost != null) _contentHost.Content = BuildRows(); }

    private Control BuildRows()
    {
        var rows = Rows;
        if (rows.Count == 0)
            return Ui.Empty(_search.Length == 0 ? L.T("لا توجد مهام هنا") : L.T("لا توجد نتائج"),
                _search.Length == 0 ? L.T("اضغط «جديد» لإضافة مهمة، أو غيّر التصفية.") : L.T("جرّب كلمة أخرى."), "☑");
        return Config.Layout switch
        {
            TaskLayout.List => ListLayout(rows),
            TaskLayout.Table => TableLayout(rows),
            _ => BoardLayout(rows),
        };
    }

    private Control ListLayout(List<TaskItem> rows)
    {
        var list = Ui.V(0);
        foreach (var t in rows)
        {
            var lead = Ui.H(10, StatusDot(t),
                new TextBlock
                {
                    Text = t.Title.Length == 0 ? L.T("بدون عنوان") : t.Title, VerticalAlignment = VerticalAlignment.Center,
                    Foreground = t.Title.Length == 0 ? Ui.Secondary : Ui.Primary, TextTrimming = TextTrimming.CharacterEllipsis,
                    TextDecorations = t.Status == TaskItemStatus.Done ? TextDecorations.Strikethrough : null,
                },
                t.ChecklistProgress is { } p ? Ui.Caption($"{p.done}/{p.total}") : null);
            var trail = Ui.H(8,
                t.Project != null ? Ui.Caption(t.Project) : null,
                t.Due is DateTime d ? DueLabel(d, t.DueHasTime, t.Status.IsOpen()) : null,
                StatusPill(t.Status));
            var row = Ui.Bar(new Control[] { lead }, new Control[] { trail });
            var b = Ui.Plain(row, () => { _opened = t.Id; Render(); });
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            b.Padding = new Thickness(16, 6);
            if (_opened == t.Id) b.Background = Ui.Tint(Ui.Accent, 0.12);
            list.Children.Add(b);
            list.Children.Add(new Border { Height = 1, Background = Ui.Alpha("#FFFFFF", 0.05), Margin = new Thickness(16, 0) });
        }
        return Ui.Scroll(list);
    }

    private Control TableLayout(List<TaskItem> rows)
    {
        var g = new Grid { ColumnDefinitions = new ColumnDefinitions("2*,120,130,130"), Margin = new Thickness(16, 6) };
        void Cell(Control c, int row, int col) { c.Margin = new Thickness(6, 5); Grid.SetRow(c, row); Grid.SetColumn(c, col); g.Children.Add(c); }
        g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
        Cell(Ui.Caption(L.T("اسم المهمة")), 0, 0);
        Cell(Ui.Caption("Due date"), 0, 1);
        Cell(Ui.Caption("Status"), 0, 2);
        Cell(Ui.Caption(L.T("المشروع")), 0, 3);
        int r = 1;
        foreach (var t in rows)
        {
            g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
            var bg = new Border { Background = _opened == t.Id ? Ui.Tint(Ui.Accent, 0.12) : (r % 2 == 0 ? Ui.Alpha("#FFFFFF", 0.03) : Brushes.Transparent), CornerRadius = new CornerRadius(4) };
            Grid.SetRow(bg, r); Grid.SetColumnSpan(bg, 4); g.Children.Add(bg);
            var id = t.Id;
            bg.PointerPressed += (_, _) => { _opened = id; Render(); };
            var title = Ui.Plain(Ui.T(t.Title.Length == 0 ? L.T("بدون عنوان") : t.Title), () => { _opened = id; Render(); });
            title.HorizontalAlignment = HorizontalAlignment.Left;
            Cell(title, r, 0);
            if (t.Due is DateTime d) Cell(DueLabel(d, t.DueHasTime, t.Status.IsOpen()), r, 1);
            Cell(StatusPill(t.Status), r, 2);
            Cell(Ui.Sec(t.Project ?? ""), r, 3);
            r++;
        }
        return Ui.Scroll(g);
    }

    private Control BoardLayout(List<TaskItem> rows)
    {
        var cols = Ui.H(12);
        cols.Margin = new Thickness(16);
        foreach (var s in TaskStatuses.All.Where(Config.Statuses.Contains))
        {
            var items = rows.Where(t => t.Status == s).ToList();
            var col = Ui.V(8, Ui.H(6, StatusPill(s), Ui.Sec(items.Count.ToString())));
            foreach (var t in items)
            {
                var inner = Ui.V(4, Ui.T(t.Title.Length == 0 ? L.T("بدون عنوان") : t.Title, 13, FontWeight.Medium, wrap: true),
                    Ui.H(6, t.Due is DateTime d ? DueLabel(d, t.DueHasTime, t.Status.IsOpen()) : null,
                        t.ChecklistProgress is { } p ? Ui.Caption($"☑ {p.done}/{p.total}") : null));
                var card = new Border
                {
                    Child = inner, Padding = new Thickness(10), CornerRadius = new CornerRadius(8), Background = Ui.Hex("#2A2A2C"),
                    BorderBrush = _opened == t.Id ? Ui.Accent : Ui.Alpha("#FFFFFF", 0.08), BorderThickness = new Thickness(1),
                };
                var id = t.Id;
                card.PointerPressed += (_, e) => { if (e.GetCurrentPoint(card).Properties.IsLeftButtonPressed) { _opened = id; Render(); } };
                // Moving between columns: right-click › status (the Mac app drags; this is the keyboard-friendly version).
                var menu = new ContextMenu();
                foreach (var target in TaskStatuses.All.Where(x => x != s))
                {
                    var mi = new MenuItem { Header = target.Title() };
                    mi.Click += (_, _) => { Store.Update(id, x => x.Status = target); Render(); };
                    menu.Items.Add(mi);
                }
                card.ContextMenu = menu;
                col.Children.Add(card);
            }
            var status = s;
            col.Children.Add(Ui.Plain(Ui.H(4, Ui.Glyph("+", 13), Ui.Sec(L.T("جديد"))), () => { _opened = Store.Add(status: status); Render(); }));
            var colBorder = new Border
            {
                Child = col, Padding = new Thickness(10), Width = 250, CornerRadius = new CornerRadius(10),
                Background = Ui.Tint(Ui.Hex(s.Color()), 0.06), VerticalAlignment = VerticalAlignment.Top,
            };
            cols.Children.Add(colBorder);
        }
        return new ScrollViewer { Content = cols, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    // MARK: Small pieces

    public static Border StatusPill(TaskItemStatus s) => Ui.Pill(s.Title(), Ui.Hex(s.Color()), dot: true);

    /// <summary>Click to mark done / not done.</summary>
    private Control StatusDot(TaskItem t)
    {
        var glyph = t.Status == TaskItemStatus.Done ? "✔" : t.Status == TaskItemStatus.InProgress ? "◐" : "○";
        var color = t.Status == TaskItemStatus.Done ? Ui.Green : Ui.Hex(t.Status.Color());
        var id = t.Id;
        return Ui.Plain(Ui.Glyph(glyph, 15, color), () =>
        {
            Store.Update(id, x => x.Status = x.Status == TaskItemStatus.Done ? TaskItemStatus.NotStarted : TaskItemStatus.Done);
            Render();
        }, t.Status == TaskItemStatus.Done ? L.T("إعادة فتح المهمة") : L.T("تم الإنجاز"));
    }

    public static TextBlock DueLabel(DateTime date, bool time, bool open)
    {
        bool overdue = open && date < DateTime.Today;
        return Ui.T(Format.RelativeDay(date, time), 11, FontWeight.Normal, overdue ? Ui.Red : Ui.Secondary);
    }
}
