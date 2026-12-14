using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Icon for time spent away from the PC (the Mac's AwayIcon): a tinted rounded square with a line icon in the
/// kind's colour — a moon for prayer, a walker for movement, a cup for rest, a bed for sleep, cutlery for food.</summary>
public static class AwayIcon
{
    // Lucide shapes (ISC), 24×24.
    private static string PathOf(AwayKind k) => k switch
    {
        AwayKind.Prayer => "M12 3A6 6 0 0 0 21 12A9 9 0 1 1 12 3Z",
        AwayKind.Movement => "M13 4A1 1 0 1 0 13 6A1 1 0 1 0 13 4Z M7 21L10 16 M13 21V17L10 14L11 8 M7 12L9 9L11 8L14 11H17",
        AwayKind.Rest => "M17 8H18A4 4 0 0 1 18 16H17 M3 8H17V17A4 4 0 0 1 13 21H7A4 4 0 0 1 3 17Z",
        AwayKind.Sleep => "M2 4V20 M2 8H18A4 4 0 0 1 22 12V20 M2 17H22 M6 8V17",
        AwayKind.Food => "M3 2V9C3 10.1 3.9 11 5 11H7C8.1 11 9 10.1 9 9V2 M6 2V22 M21 15V2A5 5 0 0 0 16 7V13C16 14.1 16.9 15 18 15H21ZM21 15V22",
        _ => "M5 12H5.01 M12 12H12.01 M19 12H19.01",
    };

    public static IBrush Color(AwayKind k) => Ui.Hex(AwayKinds.Hex(k));

    public static Control Create(string title, double size = 16)
    {
        var k = AwayKinds.Of(title);
        var c = Color(k);
        var path = new Path
        {
            Data = Geometry.Parse(PathOf(k)), Stroke = c, StrokeThickness = k == AwayKind.OtherAway ? 3.2 : 2.2,
            StrokeLineCap = PenLineCap.Round, StrokeJoin = PenLineJoin.Round,
        };
        var icon = new Viewbox { Width = size * 0.66, Height = size * 0.66, Child = new Canvas { Width = 24, Height = 24, Children = { path } }, FlowDirection = FlowDirection.LeftToRight };
        return new Border
        {
            Width = size, Height = size, CornerRadius = new CornerRadius(size * 0.24), Background = Ui.Tint(c, 0.22),
            Child = icon, VerticalAlignment = VerticalAlignment.Center,
        };
    }
}

/// <summary>Timing's "What did you do?": shown when you come back after being away. Pick one or more activities in the
/// order you did them (prayer, rest, food, walk, sport, calendar events, your own); each gets its own part of the away
/// time, which you can adjust. Port of AwaySheet.swift.</summary>
public sealed class AwaySheet : UserControl
{
    private static AppState S => AppState.Shared;
    private readonly Platform.AwayPeriod _p;
    private readonly AwayPlan _plan;
    private readonly List<(string name, string? prayerId)> _suggestions;
    private readonly List<string> _customs = new();
    private string _notes = "";
    private bool _addingOther;
    private string _otherName = "";
    /// <summary>Hidden `--fake-away-picks N` for snapshots: how many suggestions start selected (default 1).</summary>
    public static int InitialPicks = 1;

    public AwaySheet(Platform.AwayPeriod p)
    {
        _p = p;
        _plan = new AwayPlan(p.Start, p.End);
        _suggestions = Suggestions();
        // A long absence (3 h or more) is most likely sleep: pick «نوم», not the first prayer or calendar event.
        var sleep = _suggestions.FirstOrDefault(x => AwayKinds.Of(x.name) == AwayKind.Sleep);
        if (InitialPicks == 1 && (p.End - p.Start).TotalHours >= 3 && sleep.name != null) _plan.Add(sleep.name, sleep.prayerId);
        else foreach (var s in _suggestions.Take(Math.Max(0, InitialPicks))) _plan.Add(s.name, s.prayerId);
        Padding = new Thickness(22);
        Render();
    }

    private List<(string, string?)> Suggestions()
    {
        var s = new List<(string name, string? id)>();
        foreach (var o in S.Prayers.Occurrences().Where(o => o.Prayer.IsPrayer() && o.Date >= _p.Start.AddHours(-1) && o.Date <= _p.End))
            s.Add((L.T("صلاة %@", Core.Prayer.PrayerNames.LocalizedName(o.Prayer)), o.Id));
        foreach (var e in S.Calendar.Events(_p.Start, _p.End).Where(e => !e.AllDay && e.Title.Length > 0))
            if (!s.Any(x => x.name == e.Title)) s.Add((e.Title, null));
        s = s.Take(4).ToList();
        if ((_p.End - _p.Start).TotalHours >= 3) s.Insert(0, (L.T("نوم"), null));
        foreach (var x in new[] { L.T("نوم"), L.T("استراحة"), L.T("طعام"), L.T("مشي"), L.T("رياضة") })
            if (!s.Any(y => y.name == x)) s.Add((x, null));
        return s;
    }

    private void Render()
    {
        var v = Ui.V(14,
            Ui.Heading(L.T("ماذا فعلت أثناء غيابك؟"), 20),
            Ui.Sec(L.T("كنت بعيدًا %@ (من %@ إلى %@). اختر ما فعلته بالترتيب، ويمكنك اختيار أكثر من نشاط.",
                Format.Duration((_p.End - _p.Start).TotalSeconds), Format.Clock(_p.Start), Format.Clock(_p.End)), 13, wrap: true),
            Chips());
        if (_plan.Items.Count > 0)
        {
            v.Children.Add(SplitBar());
            var rows = Ui.V(6);
            for (int i = 0; i < _plan.Items.Count; i++) rows.Children.Add(Row(i, _plan.Items[i]));
            v.Children.Add(rows);
        }
        var notes = Ui.Field(_notes, L.T("مثلًا: زيارة الأهل، مكالمة"), s => _notes = s, multiline: true);
        notes.MinHeight = 34;
        v.Children.Add(Ui.V(4, Ui.T(L.T("ملاحظات (اختياري)"), 13, FontWeight.Medium), notes));
        v.Children.Add(Ui.Bar(new Control[] { Ui.Btn(L.T("تجاهل"), () => MainWindow.Current.ClosePopup()) },
            new Control[] { Ui.Btn(L.T("إضافة"), Save, prominent: true) }));
        Content = v;
    }

    private Control Chips()
    {
        var wrap = new WrapPanel();
        foreach (var (name, id) in _suggestions.Concat(_customs.Select(c => (c, (string?)null))))
        {
            var n = name; var pid = id;
            int order = _plan.Items.FindIndex(i => i.Name == n);
            var color = AwayIcon.Color(AwayKinds.Of(n));
            Control lead = order >= 0
                ? new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), Background = color,
                    Child = new TextBlock { Text = (order + 1).ToString(), FontSize = 10, FontWeight = FontWeight.Bold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } }
                : AwayIcon.Create(n, 16);
            var b = Ui.Plain(Ui.H(6, lead, Ui.T(n, 13)), () => { _plan.Toggle(n, pid); Render(); });
            b.Background = order >= 0 ? Ui.Tint(color, 0.2) : Ui.Fill;
            b.BorderBrush = order >= 0 ? Ui.Tint(color, 0.8) : Brushes.Transparent;
            b.BorderThickness = new Thickness(1);
            b.CornerRadius = new CornerRadius(14);
            b.Padding = new Thickness(10, 4);
            b.Margin = new Thickness(0, 0, 6, 6);
            wrap.Children.Add(b);
        }
        if (_addingOther)
        {
            var field = Ui.Field(_otherName, L.T("اسم النشاط"), s => _otherName = s, 140);
            Ui.OnEnter(field, AddOther);
            wrap.Children.Add(Ui.H(4, field, Ui.Btn(L.T("أضف"), AddOther, small: true)));
        }
        else
        {
            var other = Ui.Plain(Ui.H(4, Ui.Glyph("plus", 12, Ui.Secondary), Ui.T(L.T("أخرى…"), 13)), () => { _addingOther = true; Render(); });
            other.BorderBrush = Ui.Tertiary; other.BorderThickness = new Thickness(1); other.CornerRadius = new CornerRadius(14);
            other.Padding = new Thickness(10, 4); other.Margin = new Thickness(0, 0, 6, 6);
            wrap.Children.Add(other);
        }
        return wrap;
    }

    private void AddOther()
    {
        var n = _otherName.Trim();
        if (n.Length == 0) return;
        if (!_customs.Contains(n) && !_suggestions.Any(s => s.name == n)) _customs.Add(n);
        if (!_plan.Contains(n)) _plan.Add(n);
        _otherName = ""; _addingOther = false;
        Render();
    }

    /// <summary>The away time as one bar, each activity in its colour (grey: time not given to any activity).</summary>
    private Control SplitBar()
    {
        double total = Math.Max(1, (_p.End - _p.Start).TotalSeconds);
        var parts = new List<(double len, IBrush color)>();
        var items = _plan.Items;
        if (items[0].Start > _p.Start) parts.Add(((items[0].Start - _p.Start).TotalSeconds, Ui.Tint(Ui.Secondary, 0.25)));
        foreach (var it in items) parts.Add((it.Seconds, AwayIcon.Color(AwayKinds.Of(it.Name))));
        if (items[^1].End < _p.End) parts.Add(((_p.End - items[^1].End).TotalSeconds, Ui.Tint(Ui.Secondary, 0.25)));
        var g = new Grid { Height = 10, ColumnDefinitions = new ColumnDefinitions(string.Join(",", parts.Select(p => $"{Math.Max(0.002, p.len / total):0.####}*"))) };
        for (int i = 0; i < parts.Count; i++)
        {
            var r = new Border { Background = parts[i].color, CornerRadius = new CornerRadius(3), Margin = new Thickness(1, 0) };
            Grid.SetColumn(r, i);
            g.Children.Add(r);
        }
        g.FlowDirection = FlowDirection.LeftToRight;   // time runs left → right like the timeline
        var times = Ui.Bar(new Control[] { Ui.Caption(Format.Clock(_p.Start)) }, new Control[] { Ui.Caption(Format.Clock(_p.End)) });
        times.FlowDirection = FlowDirection.LeftToRight;
        return Ui.V(3, g, times);
    }

    private Control Row(int i, AwayPlan.Item item)
    {
        TimePicker Picker(DateTime value, Action<DateTime> set)
        {
            var tp = new TimePicker { SelectedTime = value.TimeOfDay, ClockIdentifier = "24HourClock", MinWidth = 0 };
            tp.SelectedTimeChanged += (_, _) =>
            {
                if (tp.SelectedTime is not TimeSpan ts) return;
                var d = value.Date + ts;
                if (d == value) return;
                set(d);
                Render();
            };
            return tp;
        }
        var top = Ui.Bar(
            new Control[] { AwayIcon.Create(item.Name, 18), Ui.T(item.Name, 13) },
            new Control[]
            {
                Picker(item.Start, d => _plan.SetStart(i, d)), Ui.Sec("–"), Picker(item.End, d => _plan.SetEnd(i, d)),
                new TextBlock { Text = Format.Duration(item.Seconds), Foreground = Ui.Secondary, Width = 52, VerticalAlignment = VerticalAlignment.Center },
                Ui.Btn(L.T("−5د"), () => { _plan.Adjust(i, -300); Render(); }, small: true),
                Ui.Btn(L.T("+5د"), () => { _plan.Adjust(i, 300); Render(); }, small: true),
            }, 6);
        var note = new TextBox
        {
            Text = item.Note, Watermark = L.T("ملاحظة لهذا النشاط (اختياري)"), FontSize = 12, BorderThickness = new Thickness(0),
            Background = Brushes.Transparent, Margin = new Thickness(24, 0, 0, 0),
        };
        note.TextChanged += (_, _) => item.Note = note.Text ?? "";
        return new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 7), Child = Ui.V(4, top, note) };
    }

    private void Save()
    {
        foreach (var e in _plan.Entries(_notes, L.T("بعيد عن الجهاز")))
            S.Tracker.AddManual(e.Name, e.Start, e.End, e.Note);
        // A prayer row inside that prayer's on-time window marks it as prayed (unless already marked).
        var occ = S.Prayers.Occurrences();
        foreach (var it in _plan.Items)
        {
            if (it.PrayerId is not string id || S.PrayerLog.Manual.ContainsKey(id)) continue;
            var o = occ.FirstOrDefault(x => x.Id == id);
            if (o.City == null) continue;
            if (it.End > o.Date && it.Start <= o.Date.AddMinutes(S.Settings.PrayerGrace)) S.PrayerLog.Set(o, true);
        }
        MainWindow.Current.ClosePopup();
    }
}
