using System;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.App.Platform;
using Waqti.Core;

namespace Waqti.App.Views;

/// <summary>Updates, as on the Mac: a section in Settings, a small «تحديث جديد متاح» card in the sidebar, and a
/// popup with the categorized notes and «تحديث الآن».</summary>
public static class UpdateViews
{
    private static Updater U => Updater.Shared;

    private static IBrush Color(NoteKind k) => k switch
    {
        NoteKind.New => Ui.Accent, NoteKind.Fixes => Ui.Green, NoteKind.Improvements => Ui.Purple, NoteKind.Changes => Ui.Orange, _ => Ui.Secondary,
    };

    /// <summary>The notes of every newer release, grouped like the Mac (coloured headings, bullets).</summary>
    public static Control Notes(double maxHeight = 260, System.Collections.Generic.List<NotesEntry>? entries = null)
    {
        var list = entries ?? U.Notes;
        var v = Ui.V(10);
        bool several = list.Count > 1;
        foreach (var e in list)
        {
            if (several) v.Children.Add(Ui.T(L.T("وقتي %@", e.Version), 12, FontWeight.Bold, Ui.Secondary));
            foreach (var s in e.Sections)
            {
                v.Children.Add(Ui.T($"{ReleaseNotes.Emoji(s.Kind)}  {ReleaseNotes.Title(s.Kind)}", 13, FontWeight.SemiBold, Color(s.Kind)));
                foreach (var item in s.Items)
                {
                    var row = new DockPanel();
                    var dot = Ui.Dot(Color(s.Kind), 5);
                    dot.VerticalAlignment = VerticalAlignment.Top;
                    dot.Margin = new Thickness(4, 7, 8, 0);
                    DockPanel.SetDock(dot, Dock.Left);
                    row.Children.Add(dot);
                    row.Children.Add(Ui.T(item, 13, wrap: true));
                    v.Children.Add(row);
                }
            }
        }
        if (list.Count == 0) v.Children.Add(Ui.Caption(L.T("لا توجد ملاحظات لهذا الإصدار على GitHub.")));
        return new Border
        {
            Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8),
            Padding = new Thickness(12, 10), MaxHeight = maxHeight, Child = Ui.Scroll(v),
        };
    }

    private static Control Progress()
    {
        if (U.State == Updater.Phase.Downloading)
            return Ui.V(4, new ProgressBar { Minimum = 0, Maximum = 1, Value = U.Progress, Height = 4 },
                Ui.Caption(L.T("جارٍ التنزيل… %lld٪", (long)Math.Round(U.Progress * 100))));
        return Ui.H(8, new ProgressBar { IsIndeterminate = true, Width = 80, Height = 4 }, Ui.Caption(L.T("جارٍ التثبيت…")));
    }

    private static bool Busy => U.State is Updater.Phase.Downloading or Updater.Phase.Installing;

    /// <summary>Settings › «التحديثات».</summary>
    public static Control SettingsSection(Action refresh)
    {
        var st = AppState.Shared.Settings;
        var check = Ui.Btn(L.T("تحقّق الآن"), () => _ = U.Check(manual: true), small: true);
        check.IsEnabled = U.State != Updater.Phase.Checking && !Busy;
        Control status = U.State switch
        {
            Updater.Phase.Checking => Ui.H(6, new ProgressBar { IsIndeterminate = true, Width = 60, Height = 4 }, Ui.Caption(L.T("جارٍ التحقق…"))),
            Updater.Phase.UpToDate => Ui.Caption(L.T("لديك أحدث إصدار.")),
            Updater.Phase.Failed => Ui.T(U.Error ?? "", 12, FontWeight.Normal, Ui.Orange, wrap: true),
            _ => new Border(),
        };
        var rows = new System.Collections.Generic.List<Control?>
        {
            Ui.FormRow(L.T("الإصدار الحالي"), Ui.T(Updater.CurrentVersion, 13, FontWeight.Normal, Ui.Secondary)),
            Ui.FormRow(L.T("التحقق من التحديثات تلقائيًا"), Ui.Switch(st.UpdatesAutoCheck, on => { st.UpdatesAutoCheck = on; st.Save(); })),
            Ui.Bar(new Control[] { check, status }, new Control[] { WhatsNewButton() }),
        };
        if (U.WhatsNewError is string we) rows.Add(Ui.T(we, 12, FontWeight.Normal, Ui.Orange, wrap: true));
        if (U.Available is Release r)
        {
            var now = Ui.Btn(L.T("تحديث الآن"), () => _ = U.Install(), prominent: true);
            now.IsEnabled = !Busy;
            rows.Add(Ui.V(10,
                Ui.H(8, Ui.Glyph("arrow.down.circle", 18, Ui.Accent), Ui.T(L.T("تحديث جديد متاح: وقتي %@", r.Version), 14, FontWeight.SemiBold)),
                Notes(),
                Busy ? Progress() : Ui.Bar(U.Critical ? Array.Empty<Control>() : new Control[] { Ui.Link(L.T("تخطَّ هذه النسخة"), () => { U.Skip(); refresh(); }) }, new Control[] { now })));
        }
        if (Updater.ServiceOutdated())
            rows.Add(Ui.Bar(new Control[] { Ui.T(L.T("خدمة الحظر أقدم من التطبيق. حدّثها لتعمل بآخر إصلاحات الحظر."), 13, wrap: true) },
                new Control[] { Ui.Btn(L.T("حدّث خدمة الحظر"), async () =>
                {
                    await AppState.Shared.Service.InstallAsync();
                    await Task.Run(AppState.Shared.RefreshServiceState);
                    refresh();
                }, small: true) }));
        rows.Add(Ui.Caption(L.T("يسأل وقتي GitHub عن آخر إصدار عند التشغيل ثم كل 6 ساعات، دون إرسال أي بيانات عنك."), wrap: true));
        return Ui.Section(L.T("التحديثات"), rows.ToArray());
    }

    private static Control WhatsNewButton()
    {
        var b = Ui.Btn(L.T("ما الجديد"), () => _ = U.OpenWhatsNew(), small: true);
        b.IsEnabled = !U.LoadingWhatsNew;
        return b;
    }

    /// <summary>The sidebar card above the prayer countdown (Mac: UpdateBanner).</summary>
    public static Control? SidebarBanner()
    {
        if (U.Available is not Release r) return null;
        var b = Ui.Plain(Ui.H(8, Ui.Glyph("arrow.down.circle", 16, Ui.Accent),
            Ui.V(1, Ui.T(L.T("تحديث جديد متاح: وقتي %@", r.Version), 12, FontWeight.SemiBold, wrap: true),
                Ui.T(L.T("ليس إلزاميًا، لكنه يمنحك تجربة أفضل."), 11, FontWeight.Normal, Ui.Secondary, wrap: true))),
            () => MainWindow.Current.ShowPopup(new UpdatePopup(), 520));
        b.Background = Ui.Tint(Ui.Accent, Ui.IsDark ? 0.14 : 0.08);
        b.CornerRadius = new CornerRadius(10);
        b.Padding = new Thickness(10, 8);
        b.Margin = new Thickness(10, 0, 10, 8);
        b.HorizontalAlignment = HorizontalAlignment.Stretch;
        return b;
    }
}

/// <summary>«تحديث جديد متاح»: version, the notes, and «تخطَّ هذه النسخة» / «لاحقًا» / «تحديث الآن» (default); a critical
/// release shows «هذا تحديث ضروري» and only «تحديث الآن».</summary>
public sealed class UpdatePopup : UserControl
{
    public UpdatePopup()
    {
        Padding = new Thickness(22);
        Render();
        Updater.Shared.Changed += Render;
        DetachedFromVisualTree += (_, _) => Updater.Shared.Changed -= Render;
    }

    private void Render()
    {
        var u = Updater.Shared;
        if (u.Available is not Release r) { Content = Ui.Caption(L.T("لديك أحدث إصدار.")); return; }
        bool busy = u.State is Updater.Phase.Downloading or Updater.Phase.Installing;
        var now = Ui.Btn(L.T("تحديث الآن"), () => _ = u.Install(), prominent: true);
        now.IsEnabled = !busy;
        Control footer = busy
            ? (u.State == Updater.Phase.Downloading
                ? Ui.V(4, new ProgressBar { Minimum = 0, Maximum = 1, Value = u.Progress, Height = 4 }, Ui.Caption(L.T("جارٍ التنزيل… %lld٪", (long)Math.Round(u.Progress * 100))))
                : Ui.H(8, new ProgressBar { IsIndeterminate = true, Width = 80, Height = 4 }, Ui.Caption(L.T("جارٍ التثبيت…"))))
            : u.Critical
                ? Ui.Bar(Array.Empty<Control>(), new Control[] { now })
                : Ui.Bar(new Control[] { Ui.Link(L.T("تخطَّ هذه النسخة"), () => { u.Skip(); MainWindow.Current.ClosePopup(); MainWindow.Current.RefreshSidebar(); }) },
                    new Control[] { Ui.Btn(L.T("لاحقًا"), () => MainWindow.Current.ClosePopup()), now });
        Control note = u.Critical
            ? Ui.H(8, Ui.Glyph("warning", 16, Ui.Orange), Ui.T(L.T("هذا تحديث ضروري. ثبّته الآن ليستمر وقتي في العمل كما يجب. بياناتك تبقى كما هي."), 13, FontWeight.SemiBold, Ui.Orange, wrap: true))
            : Ui.Sec(L.T("ليس إلزاميًا، لكنه يمنحك تجربة أفضل. بياناتك تبقى كما هي."), 13, wrap: true);
        var v = Ui.V(12,
            Ui.H(10, Ui.Glyph("arrow.down.circle", 28, Ui.Accent),
                Ui.V(2, Ui.Heading(L.T("تحديث جديد متاح"), 20), Ui.Caption(L.T("وقتي %@ · الإصدار الحالي: %@", r.Version, Updater.CurrentVersion)))),
            note,
            Ui.T(L.T("ما الجديد"), 13, FontWeight.SemiBold),
            UpdateViews.Notes(300),
            footer);
        if (u.State == Updater.Phase.Failed && u.Error != null)
            v.Children.Add(Ui.V(4, Ui.T(u.Error, 12, FontWeight.Normal, Ui.Orange, wrap: true), Ui.Link(L.T("افتح صفحة الإصدار"), u.OpenPage)));
        Content = v;
    }
}

/// <summary>«ما الجديد في وقتي X.Y.Z»: shown once after an update (and from Settings › التحديثات › «ما الجديد»).</summary>
public sealed class WhatsNewPopup : UserControl
{
    public WhatsNewPopup()
    {
        Padding = new Thickness(22);
        var u = Updater.Shared;
        var e = u.WhatsNew;
        Content = Ui.V(12,
            Ui.H(10, Ui.Glyph("info", 26, Ui.Accent), Ui.Heading(L.T("ما الجديد في وقتي %@", e?.Version ?? Updater.CurrentVersion), 20)),
            UpdateViews.Notes(340, e == null ? new() : new() { e }),
            Ui.Bar(new Control[] { Ui.Link(L.T("افتح صفحة الإصدار"), () =>
            {
                try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(u.CurrentReleasePage) { UseShellExecute = true }); } catch { }
            }) }, new Control[] { Ui.Btn(L.T("حسنًا"), () => MainWindow.Current.ClosePopup(), prominent: true) }));
    }
}
