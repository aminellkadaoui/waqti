using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Labelling a stretch of time by hand (distraction / work / remove / note): menu items for right-click menus
/// and the tag button, the note popup, the «تصنيفات يدوية» list and the small tag. Port of ActivityLabelViews.swift.</summary>
public static class LabelViews
{
    private static ActivityLabels Labels => ActivityLabels.Shared;

    /// <summary>Adds the label choices to a menu. `names`: target → what the person sees (for the «… only» submenus).
    /// `wholeTime`: calendar events, the label covers everything used in that time.</summary>
    public static void Fill(ItemCollection items, IReadOnlyList<LabelSpan> spans, IReadOnlyDictionary<string, string>? names = null, bool wholeTime = false)
    {
        if (spans.Count == 0) return;
        if (wholeTime)
        {
            items.Add(Ui.Item(L.T("كل ما استُخدم في هذا الوقت تشتت"), () => Labels.Set(LabelKind.Distraction, spans)));
            items.Add(Ui.Item(L.T("كل ما استُخدم في هذا الوقت عمل"), () => Labels.Set(LabelKind.Work, spans)));
        }
        else
        {
            items.Add(Ui.Item(L.T("تشتت في هذه الفترة"), () => Labels.Set(LabelKind.Distraction, spans)));
            items.Add(Ui.Item(L.T("عمل في هذه الفترة"), () => Labels.Set(LabelKind.Work, spans)));
        }
        items.Add(Ui.Item(L.T("إزالة التصنيف"), () => Labels.Clear(spans)));
        items.Add(Ui.Item(L.T("إضافة ملاحظة…"), () => MainWindow.Current.ShowPopup(new LabelNoteEditor(spans), 380)));
        var targets = spans.Select(s => s.Target).Where(t => t != null).Select(t => t!).Distinct()
            .OrderBy(t => names != null && names.TryGetValue(t, out var n) ? n : t, StringComparer.CurrentCulture).ToList();
        if (targets.Count > 1)
        {
            items.Add(new Separator());
            foreach (var t in targets.Take(12))
            {
                var part = spans.Where(s => s.Target == t).ToList();
                var sub = new MenuItem { Header = names != null && names.TryGetValue(t, out var n) ? n : t };
                sub.Items.Add(Ui.Item(L.T("تشتت في هذه الفترة"), () => Labels.Set(LabelKind.Distraction, part)));
                sub.Items.Add(Ui.Item(L.T("عمل في هذه الفترة"), () => Labels.Set(LabelKind.Work, part)));
                sub.Items.Add(Ui.Item(L.T("إزالة التصنيف"), () => Labels.Clear(part)));
                items.Add(sub);
            }
        }
    }

    public static ContextMenu Menu(IReadOnlyList<LabelSpan> spans, IReadOnlyDictionary<string, string>? names = null, bool wholeTime = false)
    {
        var m = new ContextMenu();
        Fill(m.Items, spans, names, wholeTime);
        return m;
    }

    /// <summary>The «tag» button next to a row: the same choices as the right-click menu.</summary>
    public static Control TagButton(IReadOnlyList<LabelSpan> spans) =>
        Ui.MenuButton(Ui.Glyph("tag", 13, Ui.Secondary), m => Fill(m.Items, spans), L.T("صنّف هذا الوقت: تشتت أو عمل، في هذه الفترة فقط"));

    /// <summary>Small tag: «تشتت» in red or «عمل» in green.</summary>
    public static Control Tag(LabelKind kind)
    {
        var c = kind == LabelKind.Distraction ? Ui.Red : Ui.Green;
        return new Border
        {
            Background = Ui.Tint(c, 0.15), CornerRadius = new CornerRadius(10), Padding = new Thickness(5, 1), VerticalAlignment = VerticalAlignment.Center,
            Child = Ui.T(kind == LabelKind.Distraction ? L.T("تشتت") : L.T("عمل"), 10, FontWeight.SemiBold, c),
        };
    }

    /// <summary>A program id or a domain → what the person sees.</summary>
    public static string Name(string target, IEnumerable<ActivityEvent>? events = null)
    {
        var e = events?.FirstOrDefault(x => string.Equals(x.BundleId, target, StringComparison.OrdinalIgnoreCase));
        return e != null && e.AppName.Length > 0 ? e.AppName : target;
    }

    /// <summary>«تصنيفات يدوية (n)»: the labels set by hand in this period, with their note and a delete button.</summary>
    public static Control? ManualList(DateTime from, DateTime to, IReadOnlyList<ActivityEvent> events, Action changed)
    {
        var list = Labels.EntriesBetween(from, to);
        if (list.Count == 0) return null;
        var rows = Ui.V(3);
        foreach (var l in list)
        {
            var id = l.Id;
            var span = new TextBlock { Text = $"{Format.Clock(l.Start)}–{Format.Clock(l.End)}", Foreground = Ui.Secondary, FontSize = 12, Width = 96, FlowDirection = FlowDirection.LeftToRight, VerticalAlignment = VerticalAlignment.Center };
            Control? icon = null;
            string name;
            if (l.Target is string t)
            {
                bool isSite = t.Contains('.') && !t.EndsWith(".exe", StringComparison.OrdinalIgnoreCase);
                icon = isSite ? Ui.SiteIcon(t, 14) : Ui.AppIcon(t, 14);
                name = isSite ? t : Name(t, events);
            }
            else name = L.T("كل ما استُخدم");
            var del = Ui.IconBtn("trash", () => { Labels.Remove(id); changed(); }, L.T("حذف هذا التصنيف"), 12);
            rows.Children.Add(Ui.Bar(new Control?[] { span, icon, Ui.T(name, 12), Tag(l.Label), l.Note != null ? Ui.Sec(l.Note, 12) : null }, new Control[] { del }));
        }
        var head = Ui.H(6, Ui.Glyph("tag", 13, Ui.Secondary), Ui.T(L.T("تصنيفات يدوية (%lld)", list.Count), 13, FontWeight.SemiBold));
        var expander = new Expander
        {
            Header = head, IsExpanded = true, Content = new ScrollViewer { Content = rows, MaxHeight = 120 },
            HorizontalAlignment = HorizontalAlignment.Stretch, Margin = new Thickness(12, 4),
        };
        return expander;
    }
}

/// <summary>Popup: a short note kept with the label (and the label itself when there was none).</summary>
public sealed class LabelNoteEditor : UserControl
{
    public LabelNoteEditor(IReadOnlyList<LabelSpan> spans)
    {
        var labels = ActivityLabels.Shared;
        var kind = labels.Current(spans) ?? LabelKind.Distraction;
        var note = Ui.Field(labels.NoteFor(spans) ?? "", L.T("مثلًا: بحث للتقرير، أو تصفّح بلا هدف"), _ => { });
        void Save() { labels.SetNote(note.Text ?? "", spans, kind); MainWindow.Current.ClosePopup(); }
        Ui.OnEnter(note, Save);
        var picker = new ContentControl();
        void Seg() => picker.Content = Ui.Segmented(new[] { L.T("تشتت"), L.T("عمل") }, kind == LabelKind.Distraction ? 0 : 1, i => { kind = i == 0 ? LabelKind.Distraction : LabelKind.Work; Seg(); });
        Seg();
        var v = Ui.V(12, Ui.Heading(L.T("ملاحظة على هذا الوقت"), 18));
        if (spans.Count > 0)
            v.Children.Add(new TextBlock { Text = $"{Format.Clock(spans.Min(s => s.Start))}–{Format.Clock(spans.Max(s => s.End))}", Foreground = Ui.Secondary, FlowDirection = FlowDirection.LeftToRight, HorizontalAlignment = L.IsRightToLeft ? HorizontalAlignment.Right : HorizontalAlignment.Left });
        v.Children.Add(picker);
        v.Children.Add(note);
        v.Children.Add(Ui.Bar(Array.Empty<Control>(), new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()), Ui.Btn(L.T("حفظ"), Save, prominent: true) }));
        Padding = new Thickness(20);
        Content = v;
    }
}
