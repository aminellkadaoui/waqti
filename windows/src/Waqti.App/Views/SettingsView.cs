using System;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Layout;
using Avalonia.Threading;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

public static class LanguagePicker
{
    public static readonly string[] Codes = { "system", "ar", "en", "fr", "es" };

    /// <summary>Each language in its own name, so anyone can find theirs. Applies at once (the window is rebuilt).</summary>
    public static ComboBox Create(double width = 260)
    {
        var titles = new[] { L.T("تلقائي (لغة النظام)"), "العربية", "English", "Français", "Español" };
        int sel = Math.Max(0, Array.IndexOf(Codes, AppState.Shared.Settings.Language));
        return Ui.Combo(titles, sel, i =>
        {
            var code = Codes[i];
            if (code == AppState.Shared.Settings.Language) return;
            // Let the combo box close before the window is rebuilt around it.
            Dispatcher.UIThread.Post(() => AppState.Shared.SetLanguage(code));
        }, width);
    }
}

public sealed class SettingsView : Screen
{
    private static Control StartSwitch()
    {
        var sw = Ui.Switch(Startup.Enabled, on => Startup.Set(on));
        sw.IsEnabled = Startup.Supported;
        if (!Startup.Supported) sw.Opacity = 0.45;
        return sw;
    }

    protected override Control Build()
    {
        var st = S.Settings;
        var idle = new[] { 2, 5, 10, 15 };
        var v = Ui.V(18,
            Ui.ScreenTitle(L.T("الإعدادات")),
            Ui.Section(L.T("اللغة"), Ui.FormRow(L.T("اللغة"), LanguagePicker.Create())),
            Ui.Section(L.T("المساعد الذكي"), new AssistantSettings()),
            Ui.Section(L.T("التتبع"),
                Ui.FormRow(L.T("تسجيل النشاط"), Ui.Switch(S.Tracker.IsTracking, on => S.Tracker.IsTracking = on)),
                Ui.FormRow(L.T("اعتبرني بعيدًا عن الجهاز إذا مرّت"),
                    Ui.Combo(idle.Select(m => L.T("%lld دقائق بدون حركة", m)).ToList(), Math.Max(0, Array.IndexOf(idle, st.IdleMinutes)), i => { st.IdleMinutes = idle[i]; st.Save(); }, 220)),
                Ui.FormRow(L.T("اسألني عمّا فعلته عند عودتي"), Ui.Switch(st.AskWhenBack, on => { st.AskWhenBack = on; st.Save(); })),
                Ui.FormRow(L.T("سجّل عنوان الصفحة في المتصفح (Chrome، Edge، Brave، Firefox)"), Ui.Switch(st.TrackBrowserUrls, on => { st.TrackBrowserUrls = on; st.Save(); }))),
            Ui.Section(L.T("يومك والتقارير"), DayReportSettings.Rows(st, Render)),
            Ui.Section(L.T("الأصوات"), new SoundSettings()),
            Ui.Section(L.T("التشغيل مع Windows"),
                Ui.FormRow(L.T("شغّل وقتي مع بدء Windows"), StartSwitch()),
                Ui.Caption(L.T("عند إغلاق النافذة يبقى وقتي يعمل بجانب الساعة، فتستمر التذكيرات والتتبع والحظر. للخروج: أيقونة وقتي › خروج."), wrap: true)),
            UpdateViews.SettingsSection(Render),
            Ui.Section(L.T("الإعداد"),
                Ui.Btn(L.T("عرض خطوات الإعداد من جديد"), () => Main.ShowPopup(new OnboardingView(), 620))),
            Ui.Section(L.T("الخصوصية"),
                Ui.Sec(L.T("كل بياناتك محفوظة على جهازك فقط في %@. لا يوجد خادم ولا حساب.", Paths.Folder), 13, wrap: true)));
        v.Margin = new Thickness(24);
        v.MaxWidth = 720;
        v.HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center;
        return Ui.Scroll(v);
    }
}

/// <summary>Settings › «الأصوات» (Mac: SoundSettings): a sound for each kind of reminder, presets, preview/stop, and the
/// adhan file that plays in full.</summary>
public sealed class SoundSettings : UserControl
{
    private static Settings St => AppState.Shared.Settings;
    private string? _message;

    public SoundSettings() => Render();

    private void Render()
    {
        var presets = Ui.H(6, Ui.Sec(L.T("مجموعة جاهزة")));
        var current = SoundPrefs.Matching(St);
        foreach (var p in SoundPrefs.Presets)
        {
            var preset = p;
            presets.Children.Add(Ui.Btn(p.Title, () => { SoundPrefs.Apply(St, preset); Render(); }, prominent: current?.Id == p.Id, small: true));
        }
        presets.Children.Add(Ui.Btn(L.T("استعادة الافتراضي"), () => { SoundPrefs.Apply(St, SoundPrefs.Presets[0]); Render(); }, small: true));
        var v = Ui.V(10, Wrap(presets));
        foreach (var slot in SoundPrefs.Slots)
        {
            var sl = slot;
            var values = new System.Collections.Generic.List<string> { SoundPrefs.None };
            if (slot == SoundSlot.Adhan) values.Add(SoundPrefs.AdhanFileValue);
            values.AddRange(SoundPrefs.SystemSounds.Where(n => !OperatingSystem.IsWindows() || Sounds.SystemSoundPath(n) != null));
            var cur = SoundPrefs.Value(St, slot);
            if (!values.Contains(cur)) values.Add(cur);
            var titles = values.Select(x => x == SoundPrefs.None ? L.T("بلا صوت") : x == SoundPrefs.AdhanFileValue ? L.T("أذان كامل (ملفك)") : x).ToList();
            var combo = Ui.Combo(titles, values.IndexOf(cur), i =>
            {
                if (values[i] == SoundPrefs.Value(St, sl)) return;
                SoundPrefs.Set(St, sl, values[i]);
                Sounds.Play(values[i]);
                Dispatcher.UIThread.Post(Render);
            }, 240);
            var label = Ui.T(SoundPrefs.Title(slot));
            label.Width = 190;
            v.Children.Add(Ui.H(8, label, combo,
                Ui.Btn("▶", () => Sounds.Play(sl), small: true, tip: L.T("استمع")),
                Ui.Btn("■", Sounds.Stop, small: true, tip: L.T("أوقف الصوت"))));
        }
        var file = SoundPrefs.AdhanFile();
        v.Children.Add(Ui.H(10,
            Ui.Btn(L.T("اختر ملف الأذان…"), () => _ = PickAdhan()),
            Ui.Caption(file != null ? System.IO.Path.GetFileName(file) : L.T("لم تختر ملفًا بعد"))));
        if (_message != null) v.Children.Add(Ui.T(_message, 12, FontWeight.Normal, Ui.Orange, wrap: true));
        v.Children.Add(Ui.Caption(L.T("صوت الأذان يعمل حتى إن كانت نافذة وقتي مغلقة. يتوقف عند الضغط على «صلّيت»."), wrap: true));
        Content = v;
    }

    private static Control Wrap(StackPanel row)
    {
        var w = new WrapPanel { Orientation = Orientation.Horizontal };
        foreach (var c in row.Children.ToList()) { row.Children.Remove(c); c.Margin = new Thickness(0, 2, 6, 2); w.Children.Add(c); }
        return w;
    }

    private async Task PickAdhan()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = L.T("اختر ملف صوت الأذان (mp3 أو m4a أو wav)"),
            AllowMultiple = false,
            FileTypeFilter = new[] { new FilePickerFileType("Audio") { Patterns = new[] { "*.mp3", "*.m4a", "*.wav", "*.aac", "*.wma" } } },
        });
        if (files.Count == 0) return;
        try
        {
            var path = files[0].TryGetLocalPath();
            if (path == null) return;
            SoundPrefs.ImportAdhan(path);
            SoundPrefs.Set(St, SoundSlot.Adhan, SoundPrefs.AdhanFileValue);
            _message = null;
        }
        catch (Exception e) { _message = e.Message; }
        Render();
    }
}

/// <summary>First run: short steps, each with one clear action. Can be skipped and reopened from Settings.</summary>
public sealed class OnboardingView : UserControl
{
    private static AppState S => AppState.Shared;
    private int _step;
    private string _link;
    private string? _message;
    private string _icsUrl = "";
    private string? _icsMessage;
    private string[] Titles => new[] { L.T("مرحبًا"), L.T("التقويم"), L.T("الصلاة"), L.T("الحظر") };

    public OnboardingView()
    {
        _link = S.Settings.YabiladiLink ?? "";
        Padding = new Thickness(24);
        Render();
    }

    private void Finish()
    {
        S.Settings.Onboarded = true;
        S.Settings.Save();
        MainWindow.Current.ClosePopup();
    }

    private void Render()
    {
        var steps = Ui.H(6);
        var close = Ui.Plain(new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(11), Background = Ui.Red, Child = Ui.T("✕", 11, FontWeight.Bold, Brushes.White) }, Finish, L.T("إغلاق"));
        ((TextBlock)((Border)close.Content!).Child!).HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center;
        steps.Children.Add(close);
        for (int i = 0; i < Titles.Length; i++)
            steps.Children.Add(new Border
            {
                Padding = new Thickness(10, 4), CornerRadius = new CornerRadius(20),
                Background = i == _step ? Ui.Tint(Ui.Accent, 0.18) : Brushes.Transparent,
                Child = Ui.T($"{i + 1} · {Titles[i]}", 12, i == _step ? FontWeight.SemiBold : FontWeight.Normal, i <= _step ? Ui.Primary : Ui.Secondary),
            });
        Control page = _step switch
        {
            0 => Page(L.T("مرحبًا بك في وقتي"), L.T("تطبيق واحد لوقتك: مهامك، وتقويمك، وأين يذهب وقتك، وحظر المشتتات، ومواقيت الصلاة. تبقى كل بياناتك على جهازك، بدون حساب وبدون خادم."),
                Ui.V(8, LanguagePicker.Create(320),
                    Ui.T("☑  " + L.T("المهام: قائمتك على طريقة Notion")),
                    Ui.T("▦  " + L.T("التقويم: تقويمك من Google برابط iCal (للقراءة الآن)")),
                    Ui.T("▤  " + L.T("النشاطات: أين يذهب وقتك بالضبط")),
                    Ui.T("✋  " + L.T("الحظر: المواقع والتطبيقات التي تشتّتك")),
                    Ui.T("☾  " + L.T("الصلاة: مواقيت وزارة الأوقاف لمدينتك")))),
            1 => Page(L.T("اربط تقويمك"), L.T("في Google Calendar: الإعدادات › تقويمك › «العنوان السري بتنسيق iCal». انسخه والصقه هنا. يظهر تقويمك في «التقويم» ويصبح كل تقويم مشروعًا في النشاطات."),
                Ui.V(10,
                    Ui.H(8, LtrField(_icsUrl, "https://calendar.google.com/calendar/ical/…/basic.ics", s => _icsUrl = s, 380),
                        Ui.Btn(L.T("إضافة"), () => _ = AddIcs(), prominent: true)),
                    S.Calendar.HasFeeds ? Ui.T("✓ " + string.Join(L.T("، "), S.Calendar.Feeds.Select(f => f.Name)), 13, FontWeight.Normal, Ui.Green) : null,
                    _icsMessage != null ? Ui.Sec(_icsMessage, 12, wrap: true) : null)),
            2 => Page(L.T("مواقيت الصلاة لمدينتك"), L.T("مواقيت وزارة الأوقاف كما هي، بدون حساب. افتح ar.yabiladi.com/prieres، واختر مدينتك، ثم الصق الرابط هنا. وفي كل شهر يكفي أن تضغط «استيراد»."),
                Ui.V(10,
                    Ui.H(8, LtrField(_link, "https://ar.yabiladi.com/prieres/details/…/city.html", s => _link = s, 380),
                        Ui.Btn(L.T("استيراد"), () => _ = ImportPrayers(), prominent: true)),
                    S.Prayers.Next() is PrayerOccurrence n ? Ui.T("✓ " + L.T("القادمة: %@ %@ · %@", n.Prayer.LocalizedName(), Format.Clock(n.Date), n.City), 13, FontWeight.Normal, Ui.Green) : null,
                    _message != null ? Ui.Sec(_message, 12, wrap: true) : null)),
            _ => Page(L.T("الحظر"), L.T("تُغلق البرامج المحظورة دون أي إعداد. أما المواقع فتحتاج إلى «خدمة الحظر»، ويطلب تثبيتها موافقة المسؤول (UAC) مرة واحدة. يمكنك تأجيلها وتثبيتها لاحقًا من شاشة «الحظر»."),
                Ui.H(10,
                    S.ServiceInstalled ? (Control)Ui.T("✓ " + L.T("خدمة الحظر مثبتة"), 13, FontWeight.Normal, Ui.Green)
                                       : Ui.Btn(L.T("تثبيت خدمة الحظر"), () => _ = Install()),
                    S.Service.Message != null ? Ui.Sec(S.Service.Message, 12, wrap: true) : null)),
        };
        var back = _step > 0 ? Ui.Btn(L.T("رجوع"), () => { _step--; Render(); }) : null;
        var next = Ui.Btn(_step == Titles.Length - 1 ? L.T("ابدأ") : L.T("التالي"), () => { if (_step == Titles.Length - 1) Finish(); else { _step++; Render(); } }, prominent: true);
        page.MinHeight = 260;
        Content = Ui.V(18, steps, Ui.Separator(), page, Ui.Separator(), Ui.Bar(Array.Empty<Control>(), new Control?[] { back, next }));
    }

    private static TextBox LtrField(string text, string watermark, Action<string> change, double width)
    {
        var f = Ui.Field(text, watermark, change, width);
        f.FlowDirection = FlowDirection.LeftToRight;
        return f;
    }

    private static Control Page(string title, string text, Control content) =>
        Ui.V(12, Ui.Heading(title, 24), Ui.Sec(text, 13, wrap: true), content);

    private async Task ImportPrayers()
    {
        if (!YabiladiImport.IsSupported(_link)) { _message = L.T("يجب أن يكون الرابط صفحة مدينة من ar.yabiladi.com/prieres"); Render(); return; }
        S.Settings.YabiladiLink = _link.Trim(); S.Settings.Save();
        _message = L.T("جارٍ الجلب…"); Render();
        try
        {
            var m = await YabiladiImport.FetchAsync(_link);
            S.Prayers.Add(m);
            S.Settings.YabiladiLastFetch = DateTime.Today; S.Settings.Save();
            _message = L.T("تم: %lld يومًا لمدينة %@.", m.Days.Count, m.City);
        }
        catch (Exception e) { _message = L.T("تعذّر جلب المواقيت: %@", e.Message); }
        Render();
    }

    private async Task AddIcs()
    {
        if (_icsUrl.Trim().Length == 0) return;
        _icsMessage = L.T("جارٍ الجلب…"); Render();
        try
        {
            var f = await S.Calendar.AddAsync(_icsUrl, null);
            _icsMessage = L.T("تمت إضافة «%@».", f.Name);
            _icsUrl = "";
            MainWindow.Current.RefreshSidebar();
        }
        catch (Exception e) { _icsMessage = L.T("تعذّر جلب التقويم: %@", e.Message); }
        Render();
    }

    private async Task Install()
    {
        await S.Service.InstallAsync();
        await Task.Run(S.RefreshServiceState);
        Render();
    }
}
