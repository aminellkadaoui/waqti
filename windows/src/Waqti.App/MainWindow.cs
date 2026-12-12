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

namespace Waqti.App;

public enum AppSection { Tasks, Activities, Sessions, Stats, Reports, Blocks, Schedule, Prayer, Settings }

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
    private readonly Border _overlay = new() { IsVisible = false, Background = Ui.Alpha("#000000", 0.35) };
    private readonly Border _popupFrame = new()
    {
        Background = Ui.Hex("#2A2A2C"), CornerRadius = new CornerRadius(14), BorderBrush = Ui.Alpha("#FFFFFF", 0.08),
        BorderThickness = new Thickness(1), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        BoxShadow = BoxShadows.Parse("0 12 30 0 #59000000"), ClipToBounds = true,
    };
    private Screen? _screen;
    private int _pulse;
    private Dictionary<string, double> _totals = new();

    public MainWindow(AppState state)
    {
        Current = this;
        _s = state;
        Title = "وقتي";
        Width = 1180; Height = 760; MinWidth = 960; MinHeight = 600;
        Background = Ui.Window;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        using (var ico = typeof(MainWindow).Assembly.GetManifestResourceStream("Waqti.Assets.waqti.ico"))
            if (ico != null) Icon = new WindowIcon(ico);

        _overlay.Child = _popupFrame;
        _overlay.PointerPressed += (_, e) => { if (e.Source == _overlay) ClosePopup(); };
        KeyDown += (_, e) => { if (e.Key == Key.Escape && _overlay.IsVisible) { ClosePopup(); e.Handled = true; } };
        _popupFrame.Transitions = new Avalonia.Animation.Transitions
        {
            new Avalonia.Animation.DoubleTransition { Property = OpacityProperty, Duration = TimeSpan.FromMilliseconds(180) },
            new Avalonia.Animation.TransformOperationsTransition { Property = RenderTransformProperty, Duration = TimeSpan.FromMilliseconds(220) },
        };

        state.Pulse += OnPulse;
        state.LanguageChanged += Rebuild;
        state.AwayEnded += p => ShowPopup(new AwaySheet(p), 480);
        state.ReviewSession += s => ShowPopup(new SessionReviewSheet(s), 640);
        state.StartSessionRequested += (title, task) => ShowPopup(new StartSessionSheet(title, task), 620);
        Closing += (_, e) =>
        {
            // Closing the window keeps Waqti running in the tray (tracking, blocking and prayer alerts go on).
            if (!App.Quitting) { e.Cancel = true; Hide(); }
        };
        Rebuild();
        if (!state.Settings.Onboarded) Avalonia.Threading.Dispatcher.UIThread.Post(() => ShowPopup(new OnboardingView(), 620));
    }

    /// <summary>Builds the whole window again (after a language change, the direction flips too).</summary>
    public void Rebuild()
    {
        FlowDirection = L.IsRightToLeft ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        Title = L.T("وقتي");
        _content = new ContentControl();
        _sidebar = new StackPanel { Spacing = 1, Margin = new Thickness(8, 10) };
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("232,1,*") };
        var side = new Border { Background = Ui.SidebarBg, Child = new ScrollViewer { Content = _sidebar } };
        Grid.SetColumn(side, 0);
        var sep = Ui.Separator(vertical: true);
        Grid.SetColumn(sep, 1);
        Grid.SetColumn(_content, 2);
        grid.Children.Add(side);
        grid.Children.Add(sep);
        grid.Children.Add(_content);
        if (_overlay.Parent is Panel old) old.Children.Remove(_overlay);
        Content = new Panel { Children = { grid, _overlay } };
        ComputeTotals();
        BuildSidebar();
        Select(_section, force: true);
    }

    // MARK: Sidebar

    private static string Glyph(AppSection s) => s switch
    {
        AppSection.Tasks => "☑", AppSection.Activities => "▤", AppSection.Sessions => "◎", AppSection.Stats => "▥",
        AppSection.Reports => "◔", AppSection.Blocks => "✋", AppSection.Schedule => "▦", AppSection.Prayer => "☾", _ => "⚙",
    };

    public static string SectionTitle(AppSection s) => s switch
    {
        AppSection.Tasks => L.T("المهام"), AppSection.Activities => L.T("النشاطات"), AppSection.Sessions => L.T("جلسات التركيز"),
        AppSection.Stats => L.T("الإحصائيات"), AppSection.Reports => L.T("التقارير"), AppSection.Blocks => L.T("الحظر"),
        AppSection.Schedule => L.T("التقويم"), AppSection.Prayer => L.T("الصلاة"), _ => L.T("الإعدادات"),
    };

    private void BuildSidebar()
    {
        _sidebar.Children.Clear();
        Row(AppSection.Tasks);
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
        _sidebar.Children.Add(new TextBlock { Text = text, FontSize = 11, FontWeight = FontWeight.SemiBold, Foreground = Ui.Tertiary, Margin = new Thickness(10, 14, 10, 4) });

    private void Row(AppSection s)
    {
        bool on = s == _section;
        var content = Ui.H(10, Ui.Glyph(Glyph(s), 14, on ? Ui.Accent : Ui.Secondary), Ui.T(SectionTitle(s), 13, on ? FontWeight.SemiBold : FontWeight.Normal));
        var b = new Button
        {
            Content = content, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Background = on ? Ui.Alpha("#FFFFFF", 0.10) : Brushes.Transparent, BorderThickness = new Thickness(0),
            Padding = new Thickness(10, 6), CornerRadius = new CornerRadius(6),
        };
        b.Click += (_, _) => Select(s);
        _sidebar.Children.Add(b);
    }

    /// <summary>A project row: clicking it opens Activities filtered to that project (like Timing's sidebar).</summary>
    private void ProjectRow(string? id, string title, IBrush color)
    {
        bool on = _s.ProjectFilter == id && _section == AppSection.Activities;
        var badge = _totals.TryGetValue(id ?? "__all__", out var t) && t >= 60
            ? new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(10), Padding = new Thickness(6, 1), Child = Ui.Caption(Format.Duration(t)) }
            : null;
        var row = Ui.Bar(new Control[] { Ui.Dot(color), Ui.T(title, 13, on ? FontWeight.SemiBold : FontWeight.Normal) }, new Control?[] { badge });
        var b = Ui.Plain(row, () =>
        {
            _s.ProjectFilter = id;
            Select(AppSection.Activities, force: true);
        });
        b.Padding = new Thickness(10, 4);
        b.HorizontalAlignment = HorizontalAlignment.Stretch;
        _sidebar.Children.Add(b);
    }

    /// <summary>Today's time per project for the sidebar badges.</summary>
    private void ComputeTotals()
    {
        var day = DateTime.Today;
        var all = _s.Events(day, DateTime.Now);
        var spans = _s.Calendar.Spans(day, day.AddDays(1));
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
        if (_pulse % 15 == 0) RefreshSidebar();
    }

    // MARK: Popups

    public void ShowPopup(Control content, double width)
    {
        if (!IsVisible) { Show(); Activate(); }
        _popupFrame.Child = new ScrollViewer { Content = content, MaxHeight = Math.Max(300, Bounds.Height - 60) };
        _popupFrame.Width = width;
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
        _overlay.IsVisible = false;
        _popupFrame.Child = null;
    }
}
