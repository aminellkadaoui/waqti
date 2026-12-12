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
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

public sealed class PrayerView : Screen
{
    private int _tab;
    private string? _message;
    private string? _monthId;
    private string _link = AppState.Shared.Settings.YabiladiLink ?? "";
    private bool _fetching;
    private DateTime _logDay = DateTime.Today;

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
        if (S.Prayers.Months.LastOrDefault() is PrayerMonth last) lead.Children.Add(Ui.Sec(L.T("%@ · مواقيت وزارة الأوقاف", last.City)));
        if (_message != null) lead.Children.Add(Ui.Sec(_message, 12, wrap: true));
        var trailing = new List<Control?>();
        trailing.Add(Ui.MenuButton(Ui.H(4, Ui.T(L.T("استيراد")), Ui.Glyph("▾", 11)), m =>
        {
            m.Items.Add(Ui.Item(L.T("من رابط yabiladi (المدينة المحفوظة)"), () => _ = ImportLink(), _link.Length > 0));
            m.Items.Add(Ui.Item(L.T("من ملف CSV…"), () => _ = PickFiles()));
        }));
        return Ui.Bar(new Control[] { lead }, trailing, 16);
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
            grid.Children.Add(card);
        }
        var today = DateTime.Today;
        var evs = S.Events(today.AddHours(-1), DateTime.Now);
        var list = Ui.V(2);
        var label = new Border { Background = Ui.FillStrong, CornerRadius = new CornerRadius(10), Padding = new Thickness(10, 2), HorizontalAlignment = HorizontalAlignment.Left, Child = Ui.Caption(L.T("اليوم")) };
        list.Children.Add(label);
        foreach (var o in S.Prayers.Occurrences().Where(o => o.Date.Date == today && o.Prayer.IsPrayer()))
        {
            var c = S.PrayerLog.Check(o, evs, S.Settings.PrayerGrace);
            var (st, color) = c.Prayed switch
            {
                true => (L.T("في وقتها"), Ui.Green),
                false => (L.T("فاتت"), Ui.Red),
                _ => o.Date > now ? ("", Ui.Secondary) : (L.T("المهلة جارية"), Ui.Accent),
            };
            var mark = c.Prayed == true ? Ui.Glyph("checkmark.circle", 18, Ui.Green) : new Border { Width = 18, Height = 18, CornerRadius = new CornerRadius(9), BorderBrush = Ui.Tertiary, BorderThickness = new Thickness(1.5) };
            var row = Ui.Bar(new Control[] { mark, Ui.T(o.Prayer.LocalizedName(), 15, FontWeight.Medium), Ui.T(Format.Clock(o.Date), 15) },
                new Control[] { Ui.T(st, 13, FontWeight.Normal, color) }, 10);
            row.Margin = new Thickness(4, 9);
            list.Children.Add(row);
        }
        Grid.SetColumn(list, 2);
        grid.Children.Add(list);
        return grid;
    }

    // MARK: Empty state: the monthly routine in steps

    private Control EmptyState()
    {
        var link = Ui.OnEnter(Ui.Field(_link, "https://ar.yabiladi.com/prieres/details/…/city.html", s => _link = s, 360), () => _ = ImportLink());
        link.FlowDirection = FlowDirection.LeftToRight;
        var v = Ui.V(18,
            Ui.T(L.T("مواقيت مدينتك كل شهر"), 20, FontWeight.SemiBold),
            Step(1, L.T("الأسهل: الصق رابط مدينتك من yabiladi"), L.T("ينقل مواقيت وزارة الأوقاف لمدينتك. افتح ar.yabiladi.com/prieres، واختر مدينتك، وانسخ الرابط. يحفظه التطبيق ويجلب مواقيت كل شهر بضغطة واحدة."),
                Ui.H(8, link, Ui.Btn(_fetching ? L.T("جارٍ الجلب…") : L.T("استيراد"), () => _ = ImportLink(), prominent: true))),
            Ui.Sec(L.T("أو بالطريقة اليدوية:")),
            Step(2, L.T("نزّل جدول مدينتك من موقع وزارة الأوقاف"), L.T("habous.gov.ma › مواقيت الصلاة › اختر مدينتك والشهر."),
                Ui.Link(L.T("فتح موقع الوزارة"), () => OpenUrl("https://www.habous.gov.ma"))),
            Step(3, L.T("أعطه لـClaude مع هذا الطلب"), L.T("يحوّل الجدول إلى ملف CSV بالأوقات نفسها بالضبط، دون أي حساب."),
                Ui.Btn(L.T("نسخ الطلب"), () => _ = CopyPrompt())),
            Step(4, L.T("استورد الملف هنا"), L.T("أو اسحبه وأفلته على هذه النافذة."),
                Ui.Btn(L.T("استيراد…"), () => _ = PickFiles(), prominent: true)));
        var card = Ui.Card(v, 24, 14);
        card.MaxWidth = 560;
        card.HorizontalAlignment = HorizontalAlignment.Center;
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
        var link = Ui.OnEnter(Ui.Field(_link, "https://ar.yabiladi.com/prieres/details/…/city.html", s => _link = s), () => _ = ImportLink());
        link.FlowDirection = FlowDirection.LeftToRight;
        var v = Ui.V(16,
            Ui.Section(L.T("رابط مدينتك"),
                link,
                Ui.Btn(_fetching ? L.T("جارٍ الجلب…") : L.T("استيراد"), () => _ = ImportLink(), prominent: true),
                Ui.Caption(L.T("يجلب وقتي مواقيت الشهر الجديد تلقائيًا من هذا الرابط."), wrap: true)),
            Ui.Section(L.T("التنبيهات"),
                Ui.Stepper(() => L.T("الاستعداد قبل الأذان: %lld دقائق", st.PrayerPrepMinutes), st.PrayerPrepMinutes, 0, 30, 1, n => { st.PrayerPrepMinutes = n; st.Save(); }),
                Ui.Caption(L.T("يصلك تنبيه قبل الأذان بهذه المدة، للوضوء والاستعداد، ثم تنبيه عند الأذان."), wrap: true)),
            Ui.Section(L.T("التقويم"),
                Ui.Caption(L.T("كتابة المواقيت في Google Calendar ستأتي في نسخة قادمة. تظهر المواقيت الآن فوق أسبوعك في شاشة «التقويم»."), wrap: true)));
        v.Margin = new Thickness(16);
        return Ui.Scroll(v);
    }

    // MARK: Import

    private async Task ImportLink()
    {
        if (!YabiladiImport.IsSupported(_link)) { _message = L.T("يجب أن يكون الرابط صفحة مدينة من ar.yabiladi.com/prieres"); Render(); return; }
        S.Settings.YabiladiLink = _link.Trim(); S.Settings.Save();
        _fetching = true; Render();
        try
        {
            var m = await YabiladiImport.FetchAsync(_link);
            S.Prayers.Add(m);
            S.Settings.YabiladiLastFetch = DateTime.Today; S.Settings.Save();
            _monthId = null;
            _message = L.T("تم: %lld يومًا لمدينة %@.", m.Days.Count, m.City);
        }
        catch (Exception e) { _message = L.T("تعذّر جلب المواقيت: %@", e.Message); }
        _fetching = false;
        Render();
    }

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
