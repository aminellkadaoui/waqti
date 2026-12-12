using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.Core;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>«تقرير مخصص»: Timing-style report preview (outline) + an inspector with template, grouping, options and
/// export to CSV or HTML. Opened from Reports. Port of ReportsView.swift.</summary>
public sealed class CustomReportView : UserControl
{
    private enum Preset { Timesheet, PerApp, PerSite, Raw }
    private static AppState S => AppState.Shared;
    private (DateTime start, DateTime end) _range = DateRange.Range(RangePreset.Last7);
    private Preset _preset = Preset.Timesheet;
    private ReportGroup _group = ReportGroup.Day;
    private ReportGroup? _then = ReportGroup.App;
    private bool _timespans, _includeShort, _html;
    private List<ActivityEvent> _events = new();
    private string? _message;
    private readonly HashSet<string> _open = new();

    public CustomReportView()
    {
        Reload();
        Render();
    }

    private static string PresetTitle(Preset p) => p switch
    {
        Preset.Timesheet => L.T("جدول الوقت حسب اليوم"), Preset.PerApp => L.T("الوقت لكل تطبيق"),
        Preset.PerSite => L.T("الوقت لكل موقع"), _ => L.T("كل النشاطات الخام"),
    };

    private void Reload()
    {
        var end = _range.end < DateTime.Now ? _range.end : DateTime.Now;
        _events = end > _range.start ? S.Events(_range.start, end) : new();
    }

    private List<ReportNode> Nodes() => _preset switch
    {
        Preset.Raw => Report.Raw(_events, _includeShort),
        Preset.PerSite => Report.Build(_events.Where(e => e.Domain != null).ToList(), _group, _then, _includeShort),
        _ => Report.Build(_events, _group, _then, _includeShort),
    };

    private void Apply(Preset p)
    {
        _preset = p;
        switch (p)
        {
            case Preset.Timesheet: _group = ReportGroup.Day; _then = ReportGroup.App; _timespans = false; break;
            case Preset.PerApp: _group = ReportGroup.App; _then = ReportGroup.Item; _timespans = false; break;
            case Preset.PerSite: _group = ReportGroup.Item; _then = null; _timespans = false; break;
            default: _timespans = true; break;
        }
    }

    private string Title => L.T("تقرير: %@", DateRange.Title(_range));

    private void Render()
    {
        var nodes = Nodes();
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,1,250"), Height = 600 };
        var preview = Preview(nodes);
        grid.Children.Add(preview);
        var sep = Ui.Separator(vertical: true); Grid.SetColumn(sep, 1); grid.Children.Add(sep);
        var insp = Inspector(nodes); Grid.SetColumn(insp, 2); grid.Children.Add(insp);
        var top = Ui.Bar(new Control[] { DateRange.Picker(_range, r => { _range = r; Reload(); Render(); }) },
            new Control[] { Ui.Btn(L.T("إغلاق"), () => MainWindow.Current.ClosePopup()) });
        top.Margin = new Thickness(12, 10);
        Content = Ui.V(0, top, Ui.Separator(), grid);
    }

    private Control Preview(List<ReportNode> nodes)
    {
        var head = Ui.T($"{Title}: {Format.Duration(Report.Total(nodes))}", 20, FontWeight.Bold);
        head.Margin = new Thickness(16, 12);
        if (nodes.Count == 0)
        {
            var empty = Ui.Empty(L.T("لا يوجد شيء في هذا التقرير"),
                _preset == Preset.PerSite && _events.Count > 0 ? L.T("لا توجد مواقع مسجّلة في هذه الفترة. يمكنك تشغيل تتبع المواقع من الإعدادات.") : L.T("اختر فترة أخرى من الأعلى."), "note");
            var d0 = new DockPanel();
            DockPanel.SetDock(head, Dock.Top);
            d0.Children.Add(head); d0.Children.Add(empty);
            return d0;
        }
        var list = Ui.V(0);
        void Add(ReportNode n, int depth)
        {
            bool kids = n.Children is { Count: > 0 };
            bool open = _open.Contains(n.Id);
            var g = new Grid { ColumnDefinitions = new ColumnDefinitions($"{depth * 20},16,70,*,Auto"), Margin = new Thickness(8, 4) };
            if (kids) { var ch = Ui.Glyph(open ? "chevron.down" : "chevron.forward", 10); Grid.SetColumn(ch, 1); g.Children.Add(ch); }
            var dur = new TextBlock { Text = Format.Duration(n.Seconds), Foreground = Ui.Secondary, FontSize = 13, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(dur, 2); g.Children.Add(dur);
            var name = Ui.H(6, Ui.T(n.Title, 13, kids ? FontWeight.Medium : FontWeight.Normal, n.Title == L.T("(أقل من 5 د لكل عنصر)") ? Ui.Secondary : Ui.Primary),
                string.IsNullOrEmpty(n.Detail) ? null : Ui.Sec(n.Detail!, 12));
            Grid.SetColumn(name, 3); g.Children.Add(name);
            if (_timespans)
            {
                var ts = new TextBlock { Text = Report.Timespan(n), Foreground = Ui.Secondary, FontSize = 12, FlowDirection = FlowDirection.LeftToRight, VerticalAlignment = VerticalAlignment.Center };
                Grid.SetColumn(ts, 4); g.Children.Add(ts);
            }
            var b = Ui.Plain(g, () => { if (!kids) return; if (!_open.Remove(n.Id)) _open.Add(n.Id); Render(); });
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            list.Children.Add(b);
            if (kids && open) foreach (var c in n.Children!) Add(c, depth + 1);
        }
        foreach (var n in nodes.Take(500)) Add(n, 0);
        var d = new DockPanel();
        DockPanel.SetDock(head, Dock.Top);
        d.Children.Add(head);
        d.Children.Add(new Border { Background = Ui.ListBg, Child = Ui.Scroll(list) });
        return d;
    }

    private Control Inspector(List<ReportNode> nodes)
    {
        Control Section(string title, Control body) => Ui.V(6, Ui.T(title, 12, FontWeight.SemiBold, Ui.Secondary), body);
        var presets = Enum.GetValues<Preset>();
        var groups = Enum.GetValues<ReportGroup>();
        var v = Ui.V(14, Section(L.T("القالب"), Ui.Combo(presets.Select(PresetTitle).ToList(), (int)_preset, i => { Apply(presets[i]); Render(); }, 220)));
        if (_preset != Preset.Raw)
        {
            v.Children.Add(Section(L.T("التجميع حسب"), Ui.Combo(groups.Select(Report.GroupTitle).ToList(), (int)_group, i =>
            {
                _group = groups[i];
                if (_then == _group) _then = null;
                Render();
            }, 220)));
            var thens = new List<ReportGroup?> { null };
            thens.AddRange(groups.Where(g => g != _group).Select(g => (ReportGroup?)g));
            v.Children.Add(Section(L.T("ثم حسب"), Ui.Combo(thens.Select(t => t is ReportGroup g ? Report.GroupTitle(g) : L.T("بدون")).ToList(),
                Math.Max(0, thens.IndexOf(_then)), i => { _then = thens[i]; Render(); }, 220)));
        }
        v.Children.Add(Section(L.T("يشمل"), Ui.V(4,
            Ui.Check(L.T("اعرض الأوقات من–إلى"), _timespans, x => { _timespans = x; Render(); }),
            Ui.Check(L.T("اعرض العناصر الأقل من 5 د"), _includeShort, x => { _includeShort = x; Render(); }))));
        v.Children.Add(Section(L.T("صيغة الملف"), Ui.Segmented(new[] { "CSV", "HTML" }, _html ? 1 : 0, i => { _html = i == 1; Render(); }, 200)));
        var export = Ui.Btn(L.T("تصدير…"), () => _ = Export(nodes), prominent: true);
        export.HorizontalAlignment = HorizontalAlignment.Stretch;
        export.IsEnabled = nodes.Count > 0;
        v.Children.Add(export);
        if (_message != null) v.Children.Add(Ui.Caption(_message, wrap: true));
        v.Margin = new Thickness(14);
        return new Border { Background = Ui.Fill, Child = Ui.Scroll(v) };
    }

    private async Task Export(List<ReportNode> nodes)
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var title = $"{Title}: {Format.Duration(Report.Total(nodes))}";
        var text = _html ? Report.Html(nodes, title, _timespans) : Report.Csv(nodes, _timespans);
        try
        {
            var file = await top.StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                SuggestedFileName = (L.T("تقرير وقتي - %@", DateRange.Title(_range)) + (_html ? ".html" : ".csv")).Replace("/", "-"),
                DefaultExtension = _html ? "html" : "csv",
            });
            if (file == null) return;
            await using var s = await file.OpenWriteAsync();
            await using var w = new StreamWriter(s, new System.Text.UTF8Encoding(false));
            await w.WriteAsync(text);
            _message = file.Name;
        }
        catch (Exception e) { _message = L.T("تعذّر حفظ الملف") + ": " + e.Message; }
        Render();
    }
}
