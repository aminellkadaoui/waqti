using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.App.Platform;
using Waqti.App.Views;
using Waqti.Core;
using Waqti.Core.Calendar;
using Waqti.Core.Tracking;
using Waqti.Core.Prayer;

namespace Waqti.App;

public enum AppSection { Tasks, Assistant, Activities, Sessions, Stats, Reports, Blocks, Schedule, Prayer, Settings }

/// <summary>Base for every main screen: rebuilds itself with Render(), refreshes on the app's pulse.</summary>
public abstract class Screen : UserControl
{
    protected static AppState S => AppState.Shared;
    protected static MainWindow Main => MainWindow.Current;
    public void Render() => Content = Build();
    protected abstract Control Build();
    /// <summary>Every 2 seconds; `tick` counts pulses.</summary>
    public virtual void OnPulse(int tick) { }
}

/// <summary>The main window: sidebar (on the right in Arabic), the selected screen, and an overlay layer for
/// popups that open with a scale animation like the Mac app's.</summary>
public sealed class MainWindow : Window
{
    public static MainWindow Current { get; private set; } = null!;
    private readonly AppState _s;
    private AppSection _section = AppSection.Activities;
    private ContentControl _content = new();
    private StackPanel _sidebar = new() { Spacing = 1, Margin = new Thickness(8, 10) };
    private readonly Border _overlay = new() { IsVisible = false };
    private readonly Border _popupFrame = new()
    {
        CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1),
        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        BoxShadow = BoxShadows.Parse("0 12 30 0 #59000000"), ClipToBounds = true,
    };
    private TextBlock? _footerTitle, _footerSub;
    private ContentControl? _updateSlot;
    private readonly bool _noAnimations;
    private Screen? _screen;
    private int _pulse;
    private Dictionary<string, double> _totals = new();

    public MainWindow(AppState state, bool snapshot = false)
    {
        Current = this;
        _s = state;
        _noAnimations = snapshot;
        Title = "وقتي";
        Width = 1180; Height = 760; MinWidth = 960; MinHeight = 600;
        Background = Ui.Window;
        FontFamily = Ui.Font;
        // Windows 11: Mica behind the window (falls back to the plain colour elsewhere).
        if (!snapshot) TransparencyLevelHint = new[] { WindowTransparencyLevel.Mica, WindowTransparencyLevel.None };
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        using (var ico = typeof(MainWindow).Assembly.GetManifestResourceStream("Waqti.Assets.waqti.ico"))
            if (ico != null) Icon = new WindowIcon(ico);

        _overlay.Child = _popupFrame;
        _overlay.PointerPressed += (_, e) => { if (e.Source == _overlay && _popupDismissable) ClosePopup(); };
        KeyDown += (_, e) => { if (e.Key == Key.Escape && _overlay.IsVisible) { if (_popupDismissable) ClosePopup(); e.Handled = true; } };
        _popupFrame.Transitions = new Avalonia.Animation.Transitions
        {
            new Avalonia.Animation.DoubleTransition { Property = OpacityProperty, Duration = TimeSpan.FromMilliseconds(180) },
            new Avalonia.Animation.TransformOperationsTransition { Property = RenderTransformProperty, Duration = TimeSpan.FromMilliseconds(220) },
        };

        state.Pulse += OnPulse;
        state.LanguageChanged += Rebuild;
        Updater.Shared.Changed += () =>
        {
            if (_updateSlot != null) _updateSlot.Content = UpdateViews.SidebarBanner();
            if (_screen is SettingsView) _screen.Render();
        };
        Updater.Shared.ShowWhatsNew += () => ShowPopup(new WhatsNewPopup(), 520);
        // «تحديث جديد متاح» at launch (after the onboarding or another open popup closes); a critical update can't be
        // closed by clicking outside or Esc.
        Updater.Shared.ShowUpdate += () => ShowWhenFree(() => Updater.Shared.Available == null ? null : new UpdatePopup(), 520, () => !Updater.Shared.Critical);
        state.AwayEnded += p => ShowPopup(new AwaySheet(p), 480);
        state.ReviewSession += s => ShowPopup(new SessionReviewSheet(s), 640);
        state.StartSessionRequested += (title, task) => ShowPopup(new StartSessionSheet(title, task), 620);
        state.EditSessionRequested += s => ShowPopup(new StartSessionSheet(s), 620);
        Closing += (_, e) =>
        {
            // Closing the window keeps Waqti running in the tray (tracking, blocking and prayer alerts go on).
            if (!App.Quitting) { e.Cancel = true; Hide(); }
        };
        Rebuild();
        if (!snapshot && !state.Settings.Onboarded) Avalonia.Threading.Dispatcher.UIThread.Post(() => ShowPopup(new OnboardingView(), 620));
        else if (!snapshot) { CheckPrayersAtLaunch(); CheckServiceAtLaunch(); }
        PrayerRefresh.Changed += UpdatePrayerBanner;
        state.Prayers.Changed += UpdatePrayerBanner;
    }

    /// <summary>Builds the whole window again (after a language change, the direction flips too).</summary>
    public void Rebuild()
    {
        FlowDirection = L.IsRightToLeft ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        Title = L.T("وقتي");
        Background = Ui.Window;
        _overlay.Background = Ui.Alpha("#000000", Ui.IsDark ? 0.35 : 0.18);
        _popupFrame.Background = Ui.Surface;
        _popupFrame.BorderBrush = Ui.Line;
        _content = new ContentControl();
        _sidebar = new StackPanel { Spacing = 1, Margin = new Thickness(10, 12, 10, 10) };
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("236,1,*") };
        var sideDock = new DockPanel();
        var footer = SidebarFooter();
        DockPanel.SetDock(footer, Dock.Bottom);
        sideDock.Children.Add(footer);
        _updateSlot = new ContentControl { Content = UpdateViews.SidebarBanner() };
        DockPanel.SetDock(_updateSlot, Dock.Bottom);
        sideDock.Children.Add(_updateSlot);
        sideDock.Children.Add(new ScrollViewer { Content = _sidebar });
        var side = new Border { Background = Ui.SidebarBg, Child = sideDock };
        Grid.SetColumn(side, 0);
        var sep = Ui.Separator(vertical: true);
        Grid.SetColumn(sep, 1);
        _prayerBanner = new ContentControl();
        var detail = new DockPanel();
        DockPanel.SetDock(_prayerBanner, Dock.Top);
        detail.Children.Add(_prayerBanner);
        detail.Children.Add(_content);
        Grid.SetColumn(detail, 2);
        grid.Children.Add(side);
        grid.Children.Add(sep);
        grid.Children.Add(detail);
        if (_overlay.Parent is Panel old) old.Children.Remove(_overlay);
        Content = new Panel { Children = { grid, _overlay } };
        ComputeTotals();
        BuildSidebar();
        Select(_section, force: true);
        UpdatePrayerBanner();
    }

    // MARK: Prayer times warning (the Mac's PrayerAlertBanner and PrayerMissingPopup)

    private ContentControl? _prayerBanner;

    public void OpenPrayerSetup() => ShowPopup(new PrayerSetupSheet(), 640);

    private void UpdatePrayerBanner()
    {
        if (_prayerBanner != null) _prayerBanner.Content = PrayerBanners.Banner(OpenPrayerSetup);
    }

    /// <summary>At every launch while there are no times for today (after giving the launch refresh a moment).</summary>
    public void CheckPrayersAtLaunch()
    {
        Avalonia.Threading.DispatcherTimer.RunOnce(async () =>
        {
            for (int i = 0; i < 20 && _s.Prayers.Refreshing; i++) await System.Threading.Tasks.Task.Delay(1000);
            if (PrayerBanners.Current() == Waqti.Core.Prayer.PrayerAlert.Missing && !_overlay.IsVisible)
                ShowPopup(PrayerBanners.MissingPopup(OpenPrayerSetup), 420);
        }, TimeSpan.FromSeconds(3));
    }

    // MARK: Sidebar

    private static string Glyph(AppSection s) => s switch
    {
        AppSection.Tasks => "tasks", AppSection.Assistant => "bubble", AppSection.Activities => "timeline", AppSection.Sessions => "target", AppSection.Stats => "chart",
        AppSection.Reports => "pie", AppSection.Blocks => "hand", AppSection.Schedule => "calendar", AppSection.Prayer => "moon", _ => "gear",
    };

    /// <summary>Next prayer countdown at the bottom of the sidebar (the Mac's SidebarPrayerFooter).</summary>
    private Control SidebarFooter()
    {
        _footerTitle = Ui.T("", 13, FontWeight.SemiBold);
        _footerSub = Ui.T("", 11, FontWeight.Normal, Ui.Secondary);
        var box = new Border
        {
            BorderBrush = Ui.Line, BorderThickness = new Thickness(0, 1, 0, 0), Padding = new Thickness(18, 10),
            Child = Ui.V(2, _footerTitle, _footerSub),
        };
        UpdateFooter();
        return box;
    }

    private void UpdateFooter()
    {
        if (_footerTitle == null || _footerSub == null) return;
        var now = DateTime.Now;
        if (_s.Prayers.Next(now) is PrayerOccurrence next)
        {
            var secs = Math.Max(0, (int)(next.Date - now).TotalSeconds);
            _footerTitle.Text = L.T("%@ بعد %@", next.Prayer.LocalizedName(), $"{secs / 3600}:{secs % 3600 / 60:00}:{secs % 60:00}");
            var prep = _s.Settings.PrayerPrepMinutes;
            _footerSub.Text = prep > 0 ? L.T("الاستعداد عند %@", Format.Clock(next.Date.AddMinutes(-prep))) : Format.Clock(next.Date);
            ((Control)_footerTitle.Parent!).IsVisible = true;
        }
        else if (_footerTitle.Parent is Control fp) fp.IsVisible = false;
    }

    public static string SectionTitle(AppSection s) => s switch
    {
        AppSection.Tasks => L.T("المهام"), AppSection.Assistant => L.T("المساعد"), AppSection.Activities => L.T("النشاطات"), AppSection.Sessions => L.T("جلسات التركيز"),
        AppSection.Stats => L.T("الإحصائيات"), AppSection.Reports => L.T("التقارير"), AppSection.Blocks => L.T("الحظر"),
        AppSection.Schedule => L.T("التقويم"), AppSection.Prayer => L.T("الصلاة"), _ => L.T("الإعدادات"),
    };

    private void BuildSidebar()
    {
        _sidebar.Children.Clear();
        Row(AppSection.Tasks);
        Row(AppSection.Assistant);
        Header(L.T("التتبع"));
        foreach (var s in new[] { AppSection.Activities, AppSection.Sessions, AppSection.Stats, AppSection.Reports }) Row(s);
        Header(L.T("التحكم"));
        foreach (var s in new[] { AppSection.Blocks, AppSection.Schedule, AppSection.Prayer }) Row(s);
        Header(L.T("المشاريع (من تقاويمك)"));
        ProjectRow(null, L.T("كل النشاطات"), Ui.Secondary);
        foreach (var f in _s.Calendar.Feeds) ProjectRow(f.Id, f.Name, Ui.Hex(f.Color));
        ProjectRow(CalendarStore.Unassigned, L.T("غير مصنّف"), Ui.Gray);
        if (!_s.Calendar.HasFeeds)
        {
            var link = Ui.Link(L.T("أضف تقويمك برابط iCal لتظهر مشاريعك"), () => Select(AppSection.Schedule));
            ((TextBlock)link.Content!).TextWrapping = TextWrapping.Wrap;
            ((TextBlock)link.Content!).FontSize = 12;
            _sidebar.Children.Add(link);
        }
        _sidebar.Children.Add(new Border { Height = 12 });
        Row(AppSection.Settings);
    }

    private void Header(string text) =>
        _sidebar.Children.Add(new TextBlock { Text = text, FontSize = 11, FontWeight = FontWeight.Bold, Foreground = Ui.Secondary, Margin = new Thickness(10, 16, 10, 5) });

    private void Row(AppSection s)
    {
        bool on = s == _section;
        var content = Ui.H(9, Ui.Glyph(Glyph(s), 16, on ? Ui.Accent : Ui.Secondary), Ui.T(SectionTitle(s), 14, FontWeight.Normal, on ? Ui.Primary : Ui.Primary));
        var b = new Button
        {
            Content = content, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Background = on ? Ui.Selection : Brushes.Transparent, BorderThickness = new Thickness(0),
            Padding = new Thickness(10, 6), CornerRadius = new CornerRadius(8), MinHeight = 30,
        };
        b.Click += (_, _) => Select(s);
        _sidebar.Children.Add(b);
    }

    /// <summary>A project row: clicking it opens Activities filtered to that project (like Timing's sidebar).</summary>
    private void ProjectRow(string? id, string title, IBrush color)
    {
        bool on = _s.ProjectFilter == id && _section == AppSection.Activities;
        var badge = _totals.TryGetValue(id ?? "__all__", out var t) && t >= 60
            ? new Border { Background = Ui.FillStrong, CornerRadius = new CornerRadius(10), Padding = new Thickness(7, 1), Child = Ui.T(Format.Duration(t), 11, FontWeight.Medium, Ui.Secondary) }
            : null;
        var row = Ui.Bar(new Control[] { Ui.Dot(color), Ui.T(title, 14) }, new Control?[] { badge });
        var b = Ui.Plain(row, () =>
        {
            _s.ProjectFilter = id;
            Select(AppSection.Activities, force: true);
        });
        b.Padding = new Thickness(10, 5);
        b.CornerRadius = new CornerRadius(8);
        if (on) b.Background = Ui.Selection;
        b.HorizontalAlignment = HorizontalAlignment.Stretch;
        _sidebar.Children.Add(b);
    }

    /// <summary>Today's time per project for the sidebar badges.</summary>
    private void ComputeTotals()
    {
        var today = WorkDay.Interval(WorkDay.Today);   // the day begins after Fajr
        var day = today.start;
        var all = _s.Events(day, DateTime.Now);
        var spans = _s.Calendar.Spans(day, today.end);
        var t = new Dictionary<string, double> { ["__all__"] = ActivitySummary.Total(all) };
        foreach (var f in _s.Calendar.Feeds) t[f.Id] = ActivitySummary.Total(CalendarStore.Pieces(all, spans, f.Id));
        t[CalendarStore.Unassigned] = ActivitySummary.Total(CalendarStore.Pieces(all, spans, CalendarStore.Unassigned));
        _totals = t;
    }

    public void Select(AppSection s, bool force = false)
    {
        if (s == _section && !force && _screen != null) return;
        _section = s;
        _screen = s switch
        {
            AppSection.Tasks => new TasksView(),
            AppSection.Assistant => new AssistantView(),
            AppSection.Activities => new ActivitiesView(),
            AppSection.Sessions => new SessionsView(),
            AppSection.Stats => new StatsView(),
            AppSection.Reports => new PeriodReportView(),
            AppSection.Blocks => new BlocksView(),
            AppSection.Schedule => new CalendarView(),
            AppSection.Prayer => new PrayerView(),
            _ => new SettingsView(),
        };
        _screen.Render();
        _content.Content = _screen;
        BuildSidebar();
    }

    public void RefreshSidebar() { ComputeTotals(); BuildSidebar(); }

    private void OnPulse()
    {
        _pulse++;
        _screen?.OnPulse(_pulse);
        UpdateFooter();
        if (_pulse % 15 == 0) RefreshSidebar();
        if (_pulse % 300 == 0) UpdatePrayerBanner();
    }

    // MARK: Popups

    private bool _popupDismissable = true;

    /// <summary>Shows a popup once no other popup is open (checks every 2 s, up to 10 minutes). `make` may return null
    /// when it is no longer needed.</summary>
    public void ShowWhenFree(Func<Control?> make, double width, Func<bool>? dismissable = null, int tries = 300)
    {
        if (_overlay.IsVisible && tries > 0)
        {
            Avalonia.Threading.DispatcherTimer.RunOnce(() => ShowWhenFree(make, width, dismissable, tries - 1), TimeSpan.FromSeconds(2));
            return;
        }
        if (make() is Control c) ShowPopup(c, width, dismissable?.Invoke() ?? true);
    }

    // MARK: «فعّل الحظر في كل المتصفحات»

    /// <summary>Once per launch (and after the onboarding): the service card when the service is missing, or older than
    /// this app (after an update the install then starts by itself: one UAC prompt).</summary>
    public void CheckServiceAtLaunch()
    {
        Avalonia.Threading.DispatcherTimer.RunOnce(async () =>
        {
            if (!OperatingSystem.IsWindows()) return;
            await System.Threading.Tasks.Task.Run(_s.RefreshServiceState);
            var health = _s.Service.Health;
            bool installed = health != Waqti.Core.Blocking.ServiceHealth.NotInstalled;
            // Only a change in the service's protocol asks for UAC again; a plain app update keeps the installed service.
            bool outdated = health == Waqti.Core.Blocking.ServiceHealth.Outdated;
            if (Waqti.Core.Blocking.ServiceCardLogic.Card(installed, outdated, _s.Settings.Onboarded, _s.Settings.ServiceCardNever) is { } kind)
                ShowWhenFree(() => new ServiceCard(kind), 500);
        }, TimeSpan.FromSeconds(4));
    }

    public void ShowPopup(Control content, double width) => ShowPopup(content, width, true);

    public void ShowPopup(Control content, double width, bool dismissable)
    {
        _popupDismissable = dismissable;
        if (!IsVisible) { Show(); Activate(); }
        _popupFrame.Child = new ScrollViewer { Content = content, MaxHeight = Math.Max(300, Bounds.Height - 60) };
        _popupFrame.Width = width;
        if (_noAnimations)
        {
            _popupFrame.Transitions = null;
            _popupFrame.BoxShadow = default;
            _popupFrame.ClipToBounds = false;
            _popupFrame.Opacity = 1;
            _popupFrame.RenderTransform = null;
            _overlay.IsVisible = true;
            return;
        }
        _popupFrame.Opacity = 0;
        _popupFrame.RenderTransform = Avalonia.Media.Transformation.TransformOperations.Parse("scale(0.9)");
        _overlay.IsVisible = true;
        Avalonia.Threading.Dispatcher.UIThread.Post(() =>
        {
            _popupFrame.Opacity = 1;
            _popupFrame.RenderTransform = Avalonia.Media.Transformation.TransformOperations.Parse("scale(1)");
        }, Avalonia.Threading.DispatcherPriority.Background);
    }

    public void ClosePopup()
    {
        _popupDismissable = true;
        _overlay.IsVisible = false;
        _popupFrame.Child = null;
    }
}
