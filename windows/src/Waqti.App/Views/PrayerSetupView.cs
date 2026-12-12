using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Prayer;

namespace Waqti.App.Views;

/// <summary>Country first (the Mac's PrayerSourceSetup). A country with an official source the app can read (Morocco,
/// Singapore, Malaysia) is set up once and refreshed every month. Any other country gets the guided monthly file
/// (search the ministry table → AI → upload) and, off by default, a temporary approximate calculation.
/// Used in onboarding, on the Prayer screen and in the «إضافة المواقيت» popup.</summary>
public sealed class PrayerSourceSetup : UserControl
{
    private static AppState S => AppState.Shared;
    private readonly Action? _onDone;
    private string _country;
    private string _link;
    private string _city;
    private string _zone = JakimZones.DefaultZone;
    private int? _method;
    private bool _approximate;
    private string? _message;
    private bool _busy;
    // Guided file
    private int _step;
    private bool _copied;
    private bool _showPrompt;
    private PrayerMonth? _okMonth;
    private (string why, string? file)? _failed;

    /// <summary>The saved source's country, else the last country chosen, else the PC's region.</summary>
    public static string InitialCountry() =>
        S.Settings.CurrentPrayerSource?.CountryCode ?? S.Settings.PrayerCountry ?? PrayerCountries.RegionDefault;

    public PrayerSourceSetup(Action? onDone = null)
    {
        _onDone = onDone;
        _country = InitialCountry();
        _link = S.Settings.YabiladiLink ?? "";
        _city = S.Settings.PrayerCity ?? "";
        switch (S.Settings.CurrentPrayerSource)
        {
            case { Kind: PrayerSourceKind.Yabiladi } y: _link = y.Link; break;
            case { Kind: PrayerSourceKind.Jakim } j: _zone = j.Zone; break;
            case { Kind: PrayerSourceKind.Aladhan } a:
                _city = a.City;
                if (a.Method != PrayerMethods.Official(a.Country)) _method = a.Method;
                _approximate = !PrayerOfficial.IsSupported(a.Country);
                break;
        }
        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DropEvent, OnDrop);
        Render();
    }

    /// <summary>The country picked now (the Prayer screen shows Morocco's manual steps under it).</summary>
    public string Country => _country;
    public event Action<string>? CountryChanged;

    private int Method => _method ?? PrayerMethods.Official(_country);

    /// <summary>What will be used if the user presses the button now.</summary>
    private PrayerSource Planned => _country switch
    {
        "MA" => PrayerSource.Yabiladi(_link),
        "SG" => PrayerSource.Muis,
        "MY" => PrayerSource.Jakim(_zone),
        _ => PrayerSource.Aladhan(_city, _country, Method, PrayerMethods.School(_country)),
    };

    private void Render()
    {
        var v = Ui.V(12, Ui.FormRow(L.T("البلد"), CountryPicker.Create(_country, SetCountry)));
        if (PrayerOfficial.IsSupported(_country)) foreach (var c in OfficialSetup()) v.Children.Add(c);
        else
        {
            v.Children.Add(Wizard());
            v.Children.Add(Ui.Separator());
            foreach (var c in ApproximateSetup()) v.Children.Add(c);
        }
        Content = v;
    }

    private void SetCountry(string code)
    {
        _country = code;
        _method = null; _message = null;
        S.Settings.PrayerCountry = code;
        S.Settings.Save();
        Render();
        CountryChanged?.Invoke(code);
    }

    private static TextBox Ltr(TextBox t) { t.FlowDirection = FlowDirection.LeftToRight; return t; }

    // MARK: Countries with an official source

    private IEnumerable<Control> OfficialSetup()
    {
        var fetch = FetchButton();
        switch (_country)
        {
            case "MA":
                yield return Ui.Sec(L.T("افتح ar.yabiladi.com/prieres، واختر مدينتك، ثم الصق الرابط هنا."), 13, wrap: true);
                var field = Ltr(Ui.OnEnter(Ui.Field(_link, "https://ar.yabiladi.com/prieres/details/…/city.html", s => _link = s), () => _ = Fetch()));
                var row = new DockPanel();
                DockPanel.SetDock(fetch, Dock.Right);
                fetch.Margin = new Thickness(8, 0, 0, 0);
                row.Children.Add(fetch); row.Children.Add(field);
                yield return row;
                break;
            case "SG":
                yield return Ui.Bar(new Control[] { Ui.Sec(L.T("تُجلب مواقيت سنغافورة الرسمية كما هي.")) }, new Control[] { fetch });
                break;
            default:
                yield return Ui.Sec(L.T("تُجلب مواقيت ماليزيا الرسمية من JAKIM كما هي. اختر منطقتك."), 13, wrap: true);
                var zones = JakimZones.All.Select(z => $"{z.code} · {z.places}").ToList();
                var combo = Ui.Combo(zones, Math.Max(0, Array.FindIndex(JakimZones.All, z => z.code == _zone)), i => _zone = JakimZones.All[i].code, 380);
                combo.FlowDirection = FlowDirection.LeftToRight;
                yield return Ui.Bar(new Control[] { combo }, new Control[] { fetch });
                break;
        }
        yield return Ui.Sec(Planned.Label, 12, wrap: true);
        yield return Ui.Sec(L.T("تُحدَّث المواقيت تلقائيًا كل شهر، دون أي خطوة منك."), 12, wrap: true);
        if (_message != null) yield return Ui.Sec(_message, 12, wrap: true);
        yield return Ui.Link(L.T("استيراد يدوي (CSV)"), () => _ = PickCsv(wizard: false));
    }

    private Button FetchButton()
    {
        var b = Ui.Btn(_busy ? L.T("جارٍ الجلب…") : L.T("جلب المواقيت"), () => _ = Fetch(), prominent: true);
        b.IsEnabled = !_busy;
        return b;
    }

    private async Task Fetch()
    {
        var source = Planned;
        if (source.Kind == PrayerSourceKind.Yabiladi && !YabiladiImport.IsSupported(source.Link))
        { _message = L.T("يجب أن يكون الرابط صفحة مدينة من ar.yabiladi.com/prieres"); Render(); return; }
        if (source.Kind == PrayerSourceKind.Aladhan && source.City.Length == 0) return;
        _busy = true; _message = null; Render();
        try
        {
            var months = await Task.Run(() => PrayerFetch.MonthsAsync(source));
            foreach (var m in months) S.Prayers.Add(m);
            S.Settings.CurrentPrayerSource = source;
            S.Settings.PrayerLastFetch = DateTime.Today;
            if (source.Kind == PrayerSourceKind.Aladhan) S.Settings.PrayerCity = source.City;
            S.Settings.Save();
            S.Prayers.RefreshFailed = false;
            var count = months.Sum(m => m.Days.Count);
            _message = L.T("تم: %lld يومًا لمدينة %@.", count, months.FirstOrDefault()?.City ?? "");
            _busy = false;
            Render();
            _onDone?.Invoke();
        }
        catch (Exception e)
        {
            _message = L.T("تعذّر جلب المواقيت: %@", e.Message);
            _busy = false;
            Render();
        }
    }

    // MARK: Temporary calculation (off by default)

    private IEnumerable<Control> ApproximateSetup()
    {
        var text = Ui.V(2, Ui.T(L.T("استخدم حسابًا تقريبيًا مؤقتًا (Aladhan)"), 13, FontWeight.SemiBold, wrap: true),
            Ui.Caption(L.T("حساب فلكي وليس جدول الوزارة، وقد يختلف عنه ببضع دقائق. يتوقف عندما ترفع ملف الجدول الرسمي."), wrap: true));
        yield return Ui.Bar(new Control[] { text }, new Control[] { Ui.Switch(_approximate, on =>
        {
            _approximate = on;
            _message = null;
            // Turning the calculation off stops its monthly refresh; the days already added stay.
            if (!on && S.Settings.CurrentPrayerSource is { Kind: PrayerSourceKind.Aladhan }) { S.Settings.CurrentPrayerSource = PrayerSource.Manual; S.Settings.Save(); }
            Render();
        }) });
        text.MaxWidth = 460;
        if (!_approximate) yield break;
        yield return Ui.FormRow(L.T("المدينة"), Ui.Field(_city, L.T("اسم المدينة"), s => { _city = s; S.Settings.PrayerCity = s; }, 260));
        var official = PrayerMethods.Official(_country);
        var names = PrayerMethods.All.Select(id => id == official ? L.T("%@ (المعتمدة في هذا البلد)", PrayerMethods.Name(id)) : PrayerMethods.Name(id)).ToList();
        yield return Ui.FormRow(L.T("طريقة الحساب"), Ui.Combo(names, Array.IndexOf(PrayerMethods.All, Method), i =>
        {
            var id = PrayerMethods.All[i];
            _method = id == official ? null : id;
        }, 320));
        var fetch = FetchButton();
        yield return Ui.Bar(new Control[] { Ui.Sec(Planned.Label, 12, wrap: true) }, new Control[] { fetch });
        if (_message != null) yield return Ui.Sec(_message, 12, wrap: true);
    }

    // MARK: Guided monthly file (countries without an official source)

    private string CountryName => PrayerCountries.Name(_country);
    private string Query => PrayerWizard.SearchQuery(_city, CountryName);
    private string[] Titles => new[] { L.T("ابحث عن جدول بلدك"), L.T("حوّله إلى ملف بالذكاء الاصطناعي"), L.T("ارفع الملف") };

    private Control Wizard()
    {
        var sorry = new Border
        {
            Background = Ui.Tint(Ui.Orange, 0.12), CornerRadius = new CornerRadius(10), Padding = new Thickness(12),
            Child = Ui.H(10, Ui.Glyph("warning", 16, Ui.Orange),
                Ui.T(L.T("عذرًا، لم نجد بعدُ مصدرًا رسميًا دقيقًا لمواقيت الصلاة في بلدك يمكن ربطه تلقائيًا."), 13, FontWeight.SemiBold, wrap: true)),
        };
        ((StackPanel)sorry.Child).Children[1].MaxWidth = 520;
        var v = Ui.V(14, sorry);
        if (_step == 0)
        {
            v.Children.Add(Ui.Sec(L.T("يمكنك أن تضيف جدول وزارة الأوقاف في بلدك بنفسك: ثلاث خطوات قصيرة، مرة في بداية كل شهر."), 13, wrap: true));
            for (int i = 0; i < Titles.Length; i++)
                v.Children.Add(Ui.H(10, Number(i + 1), Ui.T(Titles[i])));
            v.Children.Add(Ui.Bar(Array.Empty<Control>(), new Control[] { Ui.Btn(L.T("ابدأ"), () => { _step = 1; Render(); }, prominent: true) }));
            return v;
        }
        var stepper = new WrapPanel();
        for (int i = 0; i < Titles.Length; i++)
        {
            bool on = i + 1 == _step;
            stepper.Children.Add(new Border
            {
                Padding = new Thickness(10, 4), CornerRadius = new CornerRadius(20), Margin = new Thickness(0, 0, 6, 4),
                Background = on ? Ui.Tint(Ui.Accent, 0.18) : Brushes.Transparent,
                Child = Ui.T($"{i + 1} · {Titles[i]}", 12, on ? FontWeight.SemiBold : FontWeight.Normal, i + 1 <= _step ? Ui.Primary : Ui.Secondary),
            });
        }
        v.Children.Add(stepper);
        v.Children.Add(_step switch { 1 => SearchStep(), 2 => PromptStep(), _ => UploadStep() });
        var nav = new List<Control?> { Ui.Btn(L.T("رجوع"), () => { _step--; Render(); }) };
        if (_step == 1) nav.Add(Ui.Btn(L.T("انتهيت من البحث، التالي"), () => { _step = 2; Render(); }, prominent: true));
        else if (_step == 2) nav.Add(Ui.Btn(L.T("التالي"), () => { _step = 3; Render(); }, prominent: true));
        v.Children.Add(Ui.Bar(Array.Empty<Control>(), nav));
        return v;
    }

    private static Control Number(int n) => new Border
    {
        Width = 24, Height = 24, CornerRadius = new CornerRadius(12), Background = Ui.Tint(Ui.Accent, 0.18),
        Child = new TextBlock { Text = n.ToString(), FontWeight = FontWeight.SemiBold, FontSize = 12, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
    };

    private static Control Tip(string text) => Ui.H(6, Ui.Caption("•"), Ui.T(text, 12, FontWeight.Normal, Ui.Secondary, wrap: true));

    private Control SearchStep()
    {
        var queryText = Ui.Caption(Query);
        var city = Ui.Field(_city, L.T("اسم المدينة"), s => { _city = s; S.Settings.PrayerCity = s; queryText.Text = Query; }, 260);
        city.LostFocus += (_, _) => S.Settings.Save();
        return Ui.V(10,
            Ui.FormRow(L.T("المدينة"), city),
            Ui.H(10, Ui.Btn(L.T("ابحث في Google"), () => PrayerView.OpenUrl(PrayerWizard.SearchUrl(Query)), prominent: true), queryText),
            Tip(L.T("اختر موقع وزارة الأوقاف أو الشؤون الدينية في بلدك، لا المواقع التي تحسب المواقيت.")),
            Tip(L.T("ابحث عن جدول الشهر كاملًا لمدينتك: صفحة أو ملف PDF.")),
            Tip(L.T("خذ صورة للجدول (Win+Shift+S) أو انسخ رابطه، لتعطيه للذكاء الاصطناعي في الخطوة التالية.")));
    }

    private Control PromptStep()
    {
        var prompt = PrayerWizard.AiPrompt(_city, CountryName);
        var v = Ui.V(10,
            Ui.Sec(L.T("افتح Claude أو ChatGPT، الصق البرومبت، وأرفق صورة الجدول أو رابطه، ثم احفظ الرد كملف .csv"), 13, wrap: true),
            Ui.H(10,
                Ui.Btn(_copied ? L.T("تم نسخ البرومبت") : L.T("نسخ البرومبت"), async () =>
                {
                    if (TopLevel.GetTopLevel(this)?.Clipboard is { } clip) { await clip.SetTextAsync(prompt); _copied = true; Render(); }
                }, prominent: true),
                Ui.Btn(L.T("فتح Claude"), () => PrayerView.OpenUrl(PrayerWizard.ClaudeUrl)),
                Ui.Btn(L.T("فتح ChatGPT"), () => PrayerView.OpenUrl(PrayerWizard.ChatGptUrl))),
            Ui.Link(L.T("عرض البرومبت"), () => { _showPrompt = !_showPrompt; Render(); }));
        if (_showPrompt)
            v.Children.Add(new Border
            {
                Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Height = 140,
                Child = new ScrollViewer { Content = new SelectableTextBlock { Text = prompt, FontSize = 11, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(8), FontFamily = new FontFamily("Cascadia Mono, Consolas, Menlo, monospace") } },
            });
        v.Children.Add(Tip(L.T("لحفظ الرد: استعمل زر التنزيل فوق الملف في Claude أو ChatGPT، أو انسخ الرد والصقه مباشرة في الخطوة التالية.")));
        return v;
    }

    private Control UploadStep()
    {
        var drop = new Border
        {
            MinHeight = 110, CornerRadius = new CornerRadius(10), BorderBrush = Ui.Tertiary, BorderThickness = new Thickness(1.5),
            Background = Ui.Fill, Padding = new Thickness(12),
            Child = Ui.V(8, Ui.Glyph("download", 22, Ui.Secondary), Ui.Sec(L.T("اسحب ملف .csv وأفلته هنا")),
                Ui.H(8, Ui.Btn(L.T("اختر الملف…"), () => _ = PickCsv(wizard: true), prominent: true), Ui.Btn(L.T("لصق الرد من الحافظة"), () => _ = ImportPasted()))),
        };
        foreach (var c in ((StackPanel)drop.Child).Children) c.HorizontalAlignment = HorizontalAlignment.Center;
        var v = Ui.V(10, drop);
        if (_okMonth is PrayerMonth m) v.Children.Add(Preview(m));
        else if (_failed is var (why, file))
        {
            v.Children.Add(Ui.H(6, Ui.Glyph("xmark", 14, Ui.Red), Ui.T(L.T("لم يُقبل الملف"), 13, FontWeight.SemiBold, Ui.Red)));
            if (file != null) { var f = Ui.Caption(file); f.FlowDirection = FlowDirection.LeftToRight; v.Children.Add(f); }
            v.Children.Add(new SelectableTextBlock { Text = why, TextWrapping = TextWrapping.Wrap, FontSize = 13, Foreground = Ui.Primary });
            v.Children.Add(Ui.Caption(L.T("انسخ هذه الرسالة إلى الذكاء الاصطناعي واطلب منه تصحيح الملف، ثم ارفعه مرة أخرى."), wrap: true));
        }
        return v;
    }

    private static Control Preview(PrayerMonth m)
    {
        var g = new Grid();
        var cols = PrayerFile.Columns;
        g.ColumnDefinitions.Add(new ColumnDefinition(GridLength.Auto));
        foreach (var _ in cols) g.ColumnDefinitions.Add(new ColumnDefinition(GridLength.Auto));
        void Cell(string t, int r, int c, bool head)
        {
            var tb = head ? Ui.Caption(t) : Ui.T(t, 12);
            tb.FlowDirection = head ? tb.FlowDirection : FlowDirection.LeftToRight;
            tb.Margin = new Thickness(0, 2, 14, 2);
            Grid.SetRow(tb, r); Grid.SetColumn(tb, c); g.Children.Add(tb);
        }
        g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
        Cell(L.T("التاريخ"), 0, 0, true);
        for (int i = 0; i < cols.Length; i++) Cell(cols[i].LocalizedName(), 0, i + 1, true);
        int row = 1;
        foreach (var d in m.Days.Take(4))
        {
            g.RowDefinitions.Add(new RowDefinition(GridLength.Auto));
            Cell(d.Id, row, 0, false);
            for (int i = 0; i < cols.Length; i++) Cell(d.Time(cols[i])?.Text ?? "–", row, i + 1, false);
            row++;
        }
        return Ui.V(8,
            Ui.H(6, Ui.Glyph("checkmark.circle", 14, Ui.Green), Ui.T(L.T("تم: %lld يومًا · %@", m.Days.Count, m.Title), 13, FontWeight.SemiBold, Ui.Green)),
            Ui.Card(Ui.Scroll(g, horizontal: true), 10, 8),
            Ui.Caption(L.T("المواقيت مفعّلة الآن. كرّر هذه الخطوات في بداية كل شهر لجدول الشهر الجديد؛ وسيظهر شريط أحمر عندما تقترب المواقيت من نهايتها."), wrap: true));
    }

    // MARK: Import

    private async Task PickCsv(bool wizard)
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        IReadOnlyList<IStorageFile> files;
        try
        {
            files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                AllowMultiple = !wizard,
                FileTypeFilter = new[] { new FilePickerFileType("CSV") { Patterns = new[] { "*.csv", "*.txt" } } },
            });
        }
        catch { return; }
        foreach (var f in files)
        {
            string text;
            try { await using var s = await f.OpenReadAsync(); using var r = new StreamReader(s); text = await r.ReadToEndAsync(); }
            catch (Exception e) { Fail(e.Message, f.Name, wizard); return; }
            if (!ImportText(text, f.Name, wizard)) return;
        }
        if (!wizard && files.Count > 0 && S.Prayers.Covers()) _onDone?.Invoke();
    }

    private async void OnDrop(object? sender, DragEventArgs e)
    {
        var files = e.Data.GetFiles();
        if (files == null) return;
        foreach (var item in files)
        {
            if (item is not IStorageFile f) continue;
            try
            {
                await using var s = await f.OpenReadAsync();
                using var r = new StreamReader(s);
                if (!ImportText(await r.ReadToEndAsync(), f.Name, !PrayerOfficial.IsSupported(_country))) return;
            }
            catch (Exception ex) { Fail(ex.Message, f.Name, true); return; }
        }
        e.Handled = true;
    }

    private async Task ImportPasted()
    {
        string text = "";
        try { if (TopLevel.GetTopLevel(this)?.Clipboard is { } clip) text = await clip.GetTextAsync() ?? ""; } catch { }
        ImportText(text, null, true);
    }

    /// <summary>Parses and adds a month. The official file wins: a temporary calculation stops so it doesn't overwrite
    /// these days.</summary>
    private bool ImportText(string text, string? file, bool wizard)
    {
        try
        {
            var m = PrayerFile.Parse(text);
            S.Prayers.Add(m);
            if (wizard || S.Settings.CurrentPrayerSource == null) S.Settings.CurrentPrayerSource = PrayerSource.Manual;
            S.Settings.PrayerCountry = _country;
            S.Settings.Save();
            S.Prayers.RefreshFailed = false;
            if (wizard) { _okMonth = m; _failed = null; _approximate = false; }
            else _message = L.T("تم استيراد %@.", m.Title);
            Render();
            if (wizard) _onDone?.Invoke();
            return true;
        }
        catch (Exception e) { Fail(e.Message, file, wizard); return false; }
    }

    private void Fail(string why, string? file, bool wizard)
    {
        if (wizard) { _failed = (why, file); _okMonth = null; }
        else _message = file != null ? $"{file}: {why}" : why;
        Render();
    }
}

/// <summary>A button showing the country; opens a searchable list.</summary>
public static class CountryPicker
{
    public static Control Create(string selected, Action<string> onPick)
    {
        var b = Ui.Plain(Ui.H(6, Ui.T(PrayerCountries.Name(selected), 13), Ui.Glyph("chevron.down", 10, Ui.Secondary)), () => { });
        b.Background = Ui.ButtonBg; b.BorderBrush = Ui.ButtonBorder; b.BorderThickness = new Thickness(1);
        b.CornerRadius = new CornerRadius(6); b.Padding = new Thickness(10, 4);
        var list = new StackPanel { Spacing = 1 };
        var search = new TextBox { Watermark = L.T("ابحث عن بلد") };
        var flyout = new Flyout { Placement = PlacementMode.Bottom };
        var all = PrayerCountries.Sorted().Select(c => (code: c, name: PrayerCountries.Name(c))).ToList();
        void Fill()
        {
            list.Children.Clear();
            foreach (var (code, name) in all.Where(x => PrayerCountries.Matches(x.code, search.Text ?? "")))
            {
                var row = Ui.Bar(new Control[] { Ui.T(name, 13) }, new Control?[] { code == selected ? Ui.Glyph("check", 12, Ui.Accent) : null });
                var item = Ui.Plain(row, () => { flyout.Hide(); onPick(code); });
                item.HorizontalAlignment = HorizontalAlignment.Stretch;
                item.Padding = new Thickness(8, 4);
                list.Children.Add(item);
            }
        }
        search.TextChanged += (_, _) => Fill();
        flyout.Opened += (_, _) => { if (list.Children.Count == 0) Fill(); search.Focus(); };
        var panel = new DockPanel { Width = 300, Height = 360, FlowDirection = L.IsRightToLeft ? FlowDirection.RightToLeft : FlowDirection.LeftToRight };
        DockPanel.SetDock(search, Dock.Top);
        search.Margin = new Thickness(0, 0, 0, 8);
        panel.Children.Add(search);
        panel.Children.Add(new ScrollViewer { Content = list });
        flyout.Content = panel;
        b.Flyout = flyout;
        return b;
    }
}

/// <summary>The setup in its own popup (from the red banner, the launch popup or «تغيير البلد أو المدينة…»).</summary>
public sealed class PrayerSetupSheet : UserControl
{
    public PrayerSetupSheet()
    {
        Padding = new Thickness(24);
        var head = Ui.Bar(new Control[] { Ui.Heading(L.T("مواقيت الصلاة لمدينتك"), 22) }, new Control[] { PrayerBanners.CloseCircle(() => MainWindow.Current.ClosePopup()) });
        Content = Ui.V(14, head, new PrayerSourceSetup(() => MainWindow.Current.ClosePopup()));
    }
}

/// <summary>The loud warnings when there are no prayer times (the Mac's PrayerAlertBanner and PrayerMissingPopup).</summary>
public static class PrayerBanners
{
    public static Control CloseCircle(Action close)
    {
        var x = new Border
        {
            Width = 22, Height = 22, CornerRadius = new CornerRadius(11), Background = Ui.Red,
            Child = new TextBlock { Text = "✕", FontSize = 11, FontWeight = FontWeight.Bold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        };
        return Ui.Plain(x, close, L.T("إغلاق"));
    }

    public static PrayerAlert? Current()
    {
        var s = AppState.Shared;
        return s.Prayers.Alert(s.Settings.CurrentPrayerSource?.IsAutomatic == true);
    }

    /// <summary>Red, not closable, pinned at the top of the main window content (null when there's nothing to say).</summary>
    public static Control? Banner(Action onAdd)
    {
        if (Current() is not PrayerAlert alert) return null;
        var text = alert == PrayerAlert.Missing
            ? L.T("لم تُضف مواقيت الصلاة بعد — وقتي مبني عليها. أضفها الآن")
            : L.T("المواقيت تنتهي قريبًا — ولم ينجح التحديث التلقائي. أضف مواقيت الشهر القادم.");
        var add = Ui.Btn(L.T("إضافة المواقيت"), onAdd, prominent: true, small: true);
        add.Background = Ui.Red;
        var row = new DockPanel();
        DockPanel.SetDock(add, Dock.Right);
        row.Children.Add(add);
        var lead = Ui.H(8, Ui.Glyph("warning", 15, Ui.Red), Ui.T(text, 13, FontWeight.SemiBold, wrap: true));
        row.Children.Add(lead);
        return new Border { Background = Ui.Tint(Ui.Red, 0.2), Padding = new Thickness(12, 8), Child = row };
    }

    /// <summary>Shown at every launch while there are no times for today. After ✕ the red banner stays.</summary>
    public static Control MissingPopup(Action onAdd)
    {
        var v = Ui.V(16,
            Ui.Bar(Array.Empty<Control>(), new[] { CloseCircle(() => MainWindow.Current.ClosePopup()) }),
            Ui.Glyph("warning", 36, Ui.Red),
            new TextBlock { Text = L.T("لم تُضف مواقيت الصلاة بعد — وقتي مبني عليها. أضفها الآن"), FontSize = 20, FontWeight = FontWeight.Bold, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, Foreground = Ui.Primary },
            Ui.Btn(L.T("إضافة المواقيت"), () => { MainWindow.Current.ClosePopup(); onAdd(); }, prominent: true));
        foreach (var c in v.Children.Skip(1)) c.HorizontalAlignment = HorizontalAlignment.Center;
        ((Button)v.Children[^1]).Background = Ui.Red;
        v.Margin = new Thickness(24);
        return v;
    }
}
