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
using Avalonia.VisualTree;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

public sealed class PrayerView : Screen
{
    private int _tab;
    private string? _message;
    private string? _monthId;
    private DateTime _logDay = DateTime.Today;
    private PrayerSourceSetup? _setup;
    private int _reminderOffset;
    private bool _reminderCopied;
    private static int? _launches;

    public PrayerView()
    {
        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DropEvent, OnDrop);
    }

    public override void OnPulse(int tick) { if (tick % 15 == 0) Render(); }

    protected override Control Build()
    {
        var main = Ui.V(16, Header(), Ui.Segmented(new[] { L.T("المواقيت"), L.T("سجل الصلاة") }, _tab, i => { _tab = i; Render(); }, 260));
        if (_tab == 1) main.Children.Add(LogView());
        else if (S.Prayers.Months.Count == 0) main.Children.Add(EmptyState());
        else { main.Children.Add(TodayAndNext()); main.Children.Add(MonthTable()); }
        main.Margin = new Thickness(24);

        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,1,300") };
        var scroll = Ui.Scroll(main);
        grid.Children.Add(scroll);
        var sep = Ui.Separator(vertical: true); Grid.SetColumn(sep, 1); grid.Children.Add(sep);
        var side = SidePanel(); Grid.SetColumn(side, 2); grid.Children.Add(side);
        return grid;
    }

    // MARK: Header

    private Control Header()
    {
        var lead = Ui.V(4, Ui.ScreenTitle(L.T("الصلاة")));
        if (S.Prayers.Months.LastOrDefault() is PrayerMonth last)
            lead.Children.Add(Ui.Sec($"{last.City} · {(S.Settings.CurrentPrayerSource ?? PrayerSource.Manual).Label}", 13, wrap: true));
        if (_message != null) lead.Children.Add(Ui.Sec(_message, 12, wrap: true));
        var source = S.Settings.CurrentPrayerSource;
        var menu = Ui.MenuButton(Ui.H(4, Ui.T(L.T("المصدر")), Ui.Glyph("chevron.down", 10, Ui.Secondary)), m =>
        {
            m.Items.Add(Ui.Item(L.T("تحديث الآن"), () =>
            {
                _message = L.T("جارٍ تحديث المواقيت…");
                Render();
                _ = S.AutoRefreshPrayers(force: true).ContinueWith(_ => Avalonia.Threading.Dispatcher.UIThread.Post(() =>
                {
                    _message = S.Prayers.RefreshFailed ? L.T("تعذّر جلب المواقيت: %@", S.Prayers.RefreshError ?? "") : null;
                    Render();
                }));
            }, source?.IsAutomatic == true && !S.Prayers.Refreshing));
            m.Items.Add(Ui.Item(L.T("تغيير البلد أو المدينة…"), () => Main.OpenPrayerSetup()));
            m.Items.Add(Ui.Item(L.T("استيراد يدوي (CSV)…"), () => _ = PickFiles()));
        });
        return Ui.Bar(new Control[] { lead }, new Control?[] { menu }, 16);
    }

    // MARK: Today + next prayer (the Mac's top row)

    private Control TodayAndNext()
    {
        var now = DateTime.Now;
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,16,*") };
        if (S.Prayers.Next(now) is PrayerOccurrence next)
        {
            var prev = S.Prayers.Occurrences().Where(o => o.Date <= now).Select(o => (PrayerOccurrence?)o).LastOrDefault();
            var secs = Math.Max(0, (int)(next.Date - now).TotalSeconds);
            var prep = S.Settings.PrayerPrepMinutes;
            double frac = prev is PrayerOccurrence p0 ? Math.Clamp((now - p0.Date).TotalSeconds / Math.Max(1, (next.Date - p0.Date).TotalSeconds), 0, 1) : 0;
            var progress = new Grid { ColumnDefinitions = new ColumnDefinitions($"{frac:0.###}*,{1 - frac:0.###}*"), Height = 6 };
            var track = new Border { Background = Ui.Tint(Ui.Orange, 0.22), CornerRadius = new CornerRadius(3) };
            Grid.SetColumnSpan(track, 2);
            var fill = new Border { Background = Ui.Orange, CornerRadius = new CornerRadius(3) };
            progress.Children.Add(track); progress.Children.Add(fill);
            var card = new Border
            {
                Background = Ui.Tint(Ui.Orange, Ui.IsDark ? 0.16 : 0.12), CornerRadius = new CornerRadius(14), Padding = new Thickness(18, 16), VerticalAlignment = VerticalAlignment.Top,
                Child = Ui.V(6,
                    Ui.T(L.T("الصلاة القادمة"), 13, FontWeight.Normal, Ui.Orange),
                    Ui.T($"{next.Prayer.LocalizedName()} · {Format.Clock(next.Date)}", 18, FontWeight.Bold),
                    Ui.T($"{secs / 3600}:{secs % 3600 / 60:00}:{secs % 60:00}", 44, FontWeight.Bold),
                    prep > 0 ? Ui.T(L.T("الاستعداد يبدأ %@", Format.Clock(next.Date.AddMinutes(-prep))), 13, FontWeight.Normal, Ui.Orange) : null,
                    progress),
            };
            grid.Children.Add(Ui.V(12, card, ReminderCard()));
        }
        else grid.Children.Add(Ui.V(12, Ui.Sec(L.T("لا توجد مواقيت قادمة.")), ReminderCard()));
        var today = DateTime.Today;
        var evs = S.Events(today.AddHours(-1), DateTime.Now);
        var list = Ui.V(3);
        var label = new Border { Background = Ui.FillStrong, CornerRadius = new CornerRadius(10), Padding = new Thickness(10, 2), HorizontalAlignment = HorizontalAlignment.Left, Child = Ui.Caption(Format.RelativeDay(today, false)), Margin = new Thickness(0, 0, 0, 4) };
        list.Children.Add(label);
        var nextOcc = S.Prayers.Next(now);
        foreach (var o in S.Prayers.Occurrences(includeSunrise: true).Where(o => o.Date.Date == today))
        {
            bool sunrise = !o.Prayer.IsPrayer();
            bool isNext = nextOcc is PrayerOccurrence nx && nx.Id == o.Id;
            var c = sunrise ? null : S.PrayerLog.Check(o, evs, S.Settings.PrayerGrace);
            var shown = o.Date <= now ? c?.Shown : null;
            Control mark = sunrise ? new Border { Width = 18 }
                : o.Date <= now ? StatusMenu(o, c!)
                : new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), BorderBrush = Ui.Tertiary, BorderThickness = new Thickness(1.5) };
            var fg = sunrise ? Ui.Secondary : Ui.Primary;
            Control? trail = isNext
                ? Ui.T(L.T("بعد %@", Format.Countdown(now, o.Date)), 13, FontWeight.Medium, Ui.Orange)
                : !sunrise && shown is PrayerMark sm ? Ui.T(MarkLabel(sm), 13, FontWeight.Normal, MarkColor(sm)) : null;
            var row = Ui.Bar(new Control[] { mark, Ui.T(o.Prayer.LocalizedName(), 15, sunrise ? FontWeight.Normal : FontWeight.Medium, fg), Ui.T(Format.Clock(o.Date), 15, FontWeight.Normal, fg) },
                new Control?[] { trail }, 10);
            list.Children.Add(new Border
            {
                Child = row, Height = 36, Padding = new Thickness(10, 0), CornerRadius = new CornerRadius(8),
                Background = isNext ? Ui.Tint(Ui.Orange, 0.15) : Brushes.Transparent,
            });
        }
        Grid.SetColumn(list, 2);
        grid.Children.Add(list);
        return grid;
    }

    /// <summary>The status circle of a past prayer: click to say how it went (the tracker's guess until then).</summary>
    private Control StatusMenu(PrayerOccurrence o, PrayerCheck c)
    {
        var icon = c.Shown switch
        {
            PrayerMark.OnTime => Ui.Glyph("checkmark.circle", 18, Ui.Green),
            PrayerMark.Late => Ui.Glyph("clock", 18, Ui.Orange),
            PrayerMark.Missed => Ui.Glyph("xmark", 16, Ui.Red),
            _ => (Control)new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), BorderBrush = Ui.Tertiary, BorderThickness = new Thickness(1.5) },
        };
        void Set(PrayerMark? m) { S.PrayerLog.Set(o, m); Render(); }
        var b = Ui.MenuButton(icon, m =>
        {
            m.Items.Add(Ui.Item(L.T("صلّيتها في وقتها"), () => Set(PrayerMark.OnTime)));
            m.Items.Add(Ui.Item(L.T("صلّيتها متأخرًا"), () => Set(PrayerMark.Late)));
            m.Items.Add(Ui.Item(L.T("لم أصلِّها"), () => Set(PrayerMark.Missed)));
            if (c.Manual != null)
            {
                m.Items.Add(new Separator());
                m.Items.Add(Ui.Item(L.T("الرجوع إلى التسجيل التلقائي"), () => Set(null)));
            }
        }, L.T("كيف صلّيتها؟"));
        b.Padding = new Thickness(0);
        b.Width = 22;
        return b;
    }

    public static string MarkLabel(PrayerMark m) => m switch
    {
        PrayerMark.OnTime => L.T("في وقتها"), PrayerMark.Late => L.T("متأخّرة"), _ => L.T("لم تُصلَّ"),
    };

    public static IBrush MarkColor(PrayerMark m) => m switch { PrayerMark.OnTime => Ui.Green, PrayerMark.Late => Ui.Orange, _ => Ui.Red };

    /// <summary>«تذكير»: a verse or hadith that changes every hour and on every app open; ‹ › browse, a click copies it.</summary>
    private Control ReminderCard()
    {
        var order = Reminder.Order;
        if (order.Count == 0) return new Border();
        if (_launches == null)
        {
            S.Settings.ReminderLaunches++;
            if (!Snapshot.Running) S.Settings.Save();
            _launches = S.Settings.ReminderLaunches;
        }
        var r = order[Reminder.Index(DateTime.Now, _launches.Value, _reminderOffset, order.Count)];
        var text = new TextBlock
        {
            Text = r.Display, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, FontSize = r.IsArabic ? 20 : 15,
            LineHeight = r.IsArabic ? 34 : 22, Foreground = Ui.Primary, HorizontalAlignment = HorizontalAlignment.Stretch,
            FlowDirection = r.IsArabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight,
        };
        var ornament = Ui.H(8, new Border { Width = 36, Height = 1, Background = Ui.Tertiary }, Ui.T("◆", 6, FontWeight.Normal, Ui.Tertiary), new Border { Width = 36, Height = 1, Background = Ui.Tertiary });
        ornament.HorizontalAlignment = HorizontalAlignment.Center;
        var reference = Ui.T(_reminderCopied ? L.T("تم النسخ") : r.Reference, 12, FontWeight.Normal, Ui.Secondary);
        reference.FlowDirection = r.Reference == r.RefAr ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        var nav = Ui.H(10,
            Ui.IconBtn("chevron.back", () => { _reminderOffset--; Render(); }),
            reference,
            Ui.IconBtn("chevron.forward", () => { _reminderOffset++; Render(); }));
        nav.HorizontalAlignment = HorizontalAlignment.Center;
        var card = new Border
        {
            Background = Ui.Fill, CornerRadius = new CornerRadius(12), Padding = new Thickness(18, 14), Cursor = new Cursor(StandardCursorType.Hand),
            Child = Ui.V(10, text, ornament, nav),
        };
        ToolTip.SetTip(card, L.T("انقر للنسخ"));
        card.PointerReleased += async (_, e) =>
        {
            if (e.Source is Avalonia.Visual v && v.FindAncestorOfType<Button>() != null) return;
            if (TopLevel.GetTopLevel(this)?.Clipboard is { } clip)
            {
                await clip.SetTextAsync($"{r.Text}\n{r.Reference}");
                _reminderCopied = true; Render();
                Avalonia.Threading.DispatcherTimer.RunOnce(() => { _reminderCopied = false; Render(); }, TimeSpan.FromSeconds(1.5));
            }
        };
        return card;
    }

    // MARK: Empty state: the setup (country first), then Morocco's manual routine

    private Control EmptyState()
    {
        if (_setup == null)
        {
            _setup = new PrayerSourceSetup(() => { _monthId = null; Render(); });
            _setup.CountryChanged += _ => Render();
        }
        if (_setup.Parent is Panel old) old.Children.Remove(_setup);
        var v = Ui.V(18, Ui.T(L.T("مواقيت مدينتك كل شهر"), 20, FontWeight.SemiBold), _setup);
        if (_setup.Country == "MA")
        {
            v.Children.Add(Ui.Sec(L.T("أو بالطريقة اليدوية:")));
            v.Children.Add(Step(2, L.T("نزّل جدول مدينتك من موقع وزارة الأوقاف"), L.T("habous.gov.ma › مواقيت الصلاة › اختر مدينتك والشهر."),
                Ui.Link(L.T("فتح موقع الوزارة"), () => OpenUrl("https://www.habous.gov.ma"))));
            v.Children.Add(Step(3, L.T("أعطه لـClaude مع هذا الطلب"), L.T("يحوّل الجدول إلى ملف CSV بالأوقات نفسها بالضبط، دون أي حساب."),
                Ui.Btn(L.T("نسخ الطلب"), () => _ = CopyPrompt())));
            v.Children.Add(Step(4, L.T("استورد الملف هنا"), L.T("أو اسحبه وأفلته على هذه النافذة."),
                Ui.Btn(L.T("استيراد…"), () => _ = PickFiles(), prominent: true)));
        }
        var card = Ui.Card(v, 24, 14);
        card.MaxWidth = 620;
        card.HorizontalAlignment = HorizontalAlignment.Left;
        return card;
    }

    private static Control Step(int n, string title, string detail, Control action)
    {
        var num = new Border { Width = 28, Height = 28, CornerRadius = new CornerRadius(14), Background = Ui.Tint(Ui.Accent, 0.18), Child = new TextBlock { Text = n.ToString(), FontWeight = FontWeight.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
        num.VerticalAlignment = VerticalAlignment.Top;
        action.HorizontalAlignment = HorizontalAlignment.Left;
        action.Margin = new Thickness(0, 4, 0, 0);
        var d = new DockPanel();
        DockPanel.SetDock(num, Dock.Left);
        var body = Ui.V(4, Ui.Headline(title), Ui.Sec(detail, 13, wrap: true), action);
        body.Margin = new Thickness(14, 0, 0, 0);
        d.Children.Add(num); d.Children.Add(body);
        return d;
    }

    // MARK: Month table

    private PrayerMonth? SelectedMonth
    {
        get
        {
            var today = DateTime.Today.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
            return S.Prayers.Months.FirstOrDefault(m => m.Id == _monthId)
                ?? S.Prayers.Months.FirstOrDefault(m => m.Days.Any(d => d.Id == today))
                ?? S.Prayers.Months.LastOrDefault();
        }
    }

    private Control MonthTable()
    {
        var m = SelectedMonth!;
        var months = S.Prayers.Months;
        var picker = Ui.Combo(months.Select(x => x.Title).ToList(), months.IndexOf(m), i => { _monthId = months[i].Id; Render(); }, 260);
        int left = S.Prayers.DaysCovered();
        Control coverage = left <= 5
            ? Ui.T("⚠ " + (left == 0 ? L.T("انتهت المواقيت: استورد الشهر القادم") : L.T("بقي %lld أيام: جهّز ملف الشهر القادم", left)), 12, FontWeight.Normal, Ui.Orange)
            : Ui.Sec(L.T("المواقيت تكفي %lld يومًا", left), 12);
        var del = Ui.IconBtn("🗑", () => { S.Prayers.Remove(m); _monthId = null; Render(); }, L.T("حذف هذا الشهر من التطبيق"));
        var top = Ui.Bar(new Control[] { picker }, new Control[] { coverage, del });

        bool hasSunrise = m.Days.Any(d => d.Times.ContainsKey(PrayerName.Sunrise));
        var cols = PrayerNames.All.Where(p => p != PrayerName.Sunrise || hasSunrise).ToList();
        var g = new Grid { Margin = new Thickness(0, 6) };
        g.ColumnDefinitions.Add(new ColumnDefinition(130, GridUnitType.Pixel));
        foreach (var _ in cols) g.ColumnDefinitions.Add(new ColumnDefinition(1, GridUnitType.Star));
        var todayId = DateTime.Today.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
        void Cell(Control c, int r, int col) { c.Margin = new Thickness(6, 4); Grid.SetRow(c, r); Grid.SetColumn(c, col); g.Children.Add(c); }
        g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
        Cell(Ui.Caption(L.T("اليوم")), 0, 0);
        for (int i = 0; i < cols.Count; i++) Cell(Ui.Caption(cols[i].LocalizedName()), 0, i + 1);
        int row = 1;
        foreach (var d in m.Days)
        {
            g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
            bool today = d.Id == todayId;
            var bg = new Border { Background = today ? Ui.Tint(Ui.Accent, 0.16) : row % 2 == 0 ? Ui.Stripe : Brushes.Transparent, CornerRadius = new CornerRadius(4) };
            Grid.SetRow(bg, row); Grid.SetColumnSpan(bg, cols.Count + 1); g.Children.Add(bg);
            var w = today ? FontWeight.Bold : FontWeight.Normal;
            Cell(Ui.T($"{Format.Weekday(d.Date)} {d.Day}", 13, w), row, 0);
            for (int i = 0; i < cols.Count; i++)
                Cell(new TextBlock { Text = d.Time(cols[i])?.Text ?? "—", FontWeight = w, Foreground = cols[i] == PrayerName.Sunrise ? Ui.Secondary : Ui.Primary, FlowDirection = FlowDirection.LeftToRight, HorizontalAlignment = HorizontalAlignment.Left }, row, i + 1);
            row++;
        }
        return Ui.V(10, top, g);
    }

    // MARK: Prayer log («سجل الصلاة»)

    private Control LogView()
    {
        var grace = S.Settings.PrayerGrace;
        var end = _logDay.AddDays(1);
        var evs = S.Events(_logDay.AddHours(-1), end.AddHours(4));
        var checks = S.Prayers.Occurrences().Where(o => o.Date >= _logDay && o.Date < end).Select(o => S.PrayerLog.Check(o, evs, grace)).ToList();
        var graces = new[] { 15, 30, 45, 60, 90 };
        var v = Ui.V(16,
            Ui.Bar(new Control?[]
            {
                Ui.IconBtn("‹", () => { _logDay = _logDay.AddDays(-1); Render(); }),
                new TextBlock { Text = Format.RelativeDay(_logDay, false), FontWeight = FontWeight.SemiBold, MinWidth = 110, TextAlignment = TextAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
                _logDay < DateTime.Today ? Ui.IconBtn("›", () => { _logDay = _logDay.AddDays(1); Render(); }) : null,
            }, new Control[]
            {
                Ui.Sec(L.T("مهلة الذهاب للصلاة")),
                Ui.Combo(graces.Select(x => L.T("%lld دقيقة", x)).ToList(), Math.Max(0, Array.IndexOf(graces, grace)), i => { S.Settings.PrayerGrace = graces[i]; S.Settings.Save(); Render(); }, 140),
            }));
        if (checks.Count == 0) v.Children.Add(Ui.Sec(L.T("لا توجد مواقيت لهذا اليوم. استورد مواقيت مدينتك أولًا.")));
        foreach (var c in checks) v.Children.Add(CheckRow(c));

        // This week, per prayer
        v.Children.Add(Ui.Headline(L.T("هذا الأسبوع")));
        var wStart = DateTime.Today.AddDays(-6);
        var wEvs = S.Events(wStart, DateTime.Now);
        var occ = S.Prayers.Occurrences().Where(o => o.Date >= wStart && o.Date <= DateTime.Now).ToList();
        var bars = new Grid { Height = 170, ColumnDefinitions = new ColumnDefinitions("*,*,*,*,*") };
        var notes = new Grid { ColumnDefinitions = new ColumnDefinitions("*,*,*,*,*") };
        int col = 0;
        foreach (var p in PrayerNames.All.Where(p => p.IsPrayer()))
        {
            var cs = occ.Where(o => o.Prayer == p).Select(o => S.PrayerLog.Check(o, wEvs, grace)).ToList();
            int done = cs.Count(c => c.Manual == true || (c.Manual == null && c.Status == CheckStatus.OnTime));
            var delays = cs.Where(c => c.Status == CheckStatus.OnTime).Select(c => c.Delay).ToList();
            int total = cs.Count(c => c.Prayed != null);
            double pct = total > 0 ? (double)done / total : 0;
            var bar = Ui.V(4,
                Ui.Caption($"{done}/{total}"),
                new Border { Height = Math.Max(2, 120 * pct), Width = 36, Background = Ui.Green, CornerRadius = new CornerRadius(4, 4, 0, 0) },
                Ui.Caption(p.LocalizedName()));
            foreach (var k in bar.Children) k.HorizontalAlignment = HorizontalAlignment.Center;
            bar.VerticalAlignment = VerticalAlignment.Bottom;
            Grid.SetColumn(bar, col); bars.Children.Add(bar);
            var note = Ui.V(1, Ui.Caption(p.LocalizedName()), Ui.T(total > 0 ? L.T("متوسط القيام بعد %lld د", delays.Count > 0 ? (int)(delays.Average() / 60) : 0) : "—", 12));
            Grid.SetColumn(note, col); notes.Children.Add(note);
            col++;
        }
        v.Children.Add(Ui.Card(Ui.V(10, Ui.Caption(L.T("% في وقتها")), bars, notes), 14));
        v.Children.Add(Ui.Caption(L.T("كيف يعمل: عندما تقوم عن الجهاز %lld دقائق أو أكثر بعد الأذان وداخل المهلة، تُحسب الصلاة «في وقتها». يمكنك دائمًا التأكيد أو التصحيح بنفسك.", S.PrayerLog.MinAwayMinutes), wrap: true));
        return v;
    }

    private Control CheckRow(PrayerCheck c)
    {
        var (text, color) = c.Manual switch
        {
            true => (L.T("صلّيت (أكّدتَ ذلك)"), Ui.Green),
            false => (L.T("لم تصلِّ (أكّدتَ ذلك)"), Ui.Red),
            _ => c.Status switch
            {
                CheckStatus.OnTime => (L.T("في وقتها · قمت بعد %lld د · غبت %lld د", (int)(c.Delay / 60), (int)(c.Away / 60)), Ui.Green),
                CheckStatus.Late => (L.T("قمت متأخرًا · بعد %lld د", (int)(c.Delay / 60)), Ui.Orange),
                CheckStatus.Stayed => (L.T("لم تقم عن الجهاز في المهلة"), Ui.Red),
                CheckStatus.DeviceOff => (L.T("الجهاز مطفأ · أكّد بنفسك"), Ui.Gray),
                CheckStatus.InWindow => (L.T("المهلة جارية"), Ui.Accent),
                _ => (L.T("لم يحن بعد"), Ui.Gray),
            },
        };
        var occ = c.Occurrence;
        var trailing = new List<Control?>();
        if (occ.Date <= DateTime.Now)
        {
            var yes = Ui.Plain(Ui.T((c.Prayed == true ? "✔ " : "○ ") + L.T("صلّيت"), 13, FontWeight.Normal, c.Prayed == true ? Ui.Green : Ui.Secondary),
                () => { S.PrayerLog.Set(occ, c.Manual == true ? null : true); Render(); });
            var no = Ui.Plain(Ui.T((c.Manual == false ? "✖ " : "○ ") + L.T("لم أصلِّ"), 13, FontWeight.Normal, c.Manual == false ? Ui.Red : Ui.Secondary),
                () => { S.PrayerLog.Set(occ, c.Manual == false ? null : false); Render(); });
            trailing.Add(yes); trailing.Add(no);
        }
        var row = Ui.Bar(new Control[]
        {
            new TextBlock { Text = occ.Prayer.LocalizedName(), FontWeight = FontWeight.SemiBold, Width = 70, VerticalAlignment = VerticalAlignment.Center },
            Ui.Sec(Format.Clock(occ.Date)),
            Ui.Pill(text, color),
        }, trailing, 12);
        return Ui.Card(row, 12, 10);
    }

    // MARK: Side panel (the Mac app's calendar panel; writing to a calendar comes later on Windows)

    private Control SidePanel()
    {
        var st = S.Settings;
        var v = Ui.V(16,
            Ui.Section(L.T("التنبيهات"),
                Ui.Stepper(() => L.T("الاستعداد قبل الأذان: %lld دقائق", st.PrayerPrepMinutes), st.PrayerPrepMinutes, 0, 30, 1, n => { st.PrayerPrepMinutes = n; st.Save(); }),
                Ui.Caption(L.T("يصلك تنبيه قبل الأذان بهذه المدة، للوضوء والاستعداد، ثم تنبيه عند الأذان."), wrap: true)),
            Ui.Section(L.T("التقويم"),
                Ui.Caption(L.T("كتابة المواقيت في Google Calendar ستأتي في نسخة قادمة. تظهر المواقيت الآن فوق أسبوعك في شاشة «التقويم»."), wrap: true)));
        v.Margin = new Thickness(16);
        return Ui.Scroll(v);
    }

    // MARK: Import

    private async Task PickFiles()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            AllowMultiple = true,
            FileTypeFilter = new[] { new FilePickerFileType("CSV") { Patterns = new[] { "*.csv", "*.txt" } } },
        });
        var paths = new List<(string name, Func<Task<string>> read)>();
        foreach (var f in files)
            paths.Add((f.Name, async () => { await using var s = await f.OpenReadAsync(); using var r = new StreamReader(s); return await r.ReadToEndAsync(); }));
        await ImportTexts(paths);
    }

    private async void OnDrop(object? sender, DragEventArgs e)
    {
        var files = e.Data.GetFiles();
        if (files == null) return;
        var list = new List<(string, Func<Task<string>>)>();
        foreach (var item in files)
            if (item is IStorageFile f)
                list.Add((f.Name, async () => { await using var s = await f.OpenReadAsync(); using var r = new StreamReader(s); return await r.ReadToEndAsync(); }));
        await ImportTexts(list);
    }

    private async Task ImportTexts(List<(string name, Func<Task<string>> read)> files)
    {
        if (files.Count == 0) return;
        var done = new List<string>();
        foreach (var (name, read) in files)
        {
            try
            {
                var m = PrayerFile.Parse(await read());
                S.Prayers.Add(m);
                done.Add(m.Title);
            }
            catch (Exception ex) { _message = $"{name}: {ex.Message}"; Render(); return; }
        }
        _monthId = null;
        if (S.Settings.CurrentPrayerSource == null) { S.Settings.CurrentPrayerSource = PrayerSource.Manual; S.Settings.Save(); }
        _message = L.T("تم استيراد %@.", string.Join(L.T("، "), done));
        Render();
    }

    private async Task CopyPrompt()
    {
        var clip = TopLevel.GetTopLevel(this)?.Clipboard;
        if (clip != null) await clip.SetTextAsync(PrayerFile.AssistantPrompt);
        _message = L.T("تم نسخ الطلب. الصقه في Claude مع صورة الجدول.");
        Render();
    }

    public static void OpenUrl(string url)
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }
}
