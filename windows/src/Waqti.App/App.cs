using System;
using System.Linq;
using System.Threading;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.Controls.Primitives;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App;

/// <summary>The application: dark Fluent theme (close to macOS dark), the main window, and the tray icon that shows
/// the next prayer countdown (the Mac menu bar item).</summary>
public sealed class App : Application
{
    private MainWindow? _main;
    private TrayIcon? _tray;
    private NativeMenuItem? _trayTitle;
    private NativeMenuItem? _traySession;
    public static bool Quitting { get; private set; }
    private DateTime _totalAt = DateTime.MinValue;
    private double _todayTotal;

    public override void Initialize()
    {
        // Light or dark follows Windows, like the Mac app follows macOS. Controls use Waqti's blue, not the system accent.
        var fluent = new FluentTheme();
        fluent.Palettes[ThemeVariant.Dark] = new ColorPaletteResources { Accent = Avalonia.Media.Color.Parse("#0A84FF") };
        fluent.Palettes[ThemeVariant.Light] = new ColorPaletteResources { Accent = Avalonia.Media.Color.Parse("#007AFF") };
        Styles.Add(fluent);
        // Avalonia draws a one-line right-to-left label off its box when the text aligns to "Start" (blank buttons,
        // clipped titles). Labels inside buttons size to their text, so aligning them physically is the same look.
        foreach (var sel in new Func<Selector?, Selector>[]
                 {
                     x => x.OfType<Button>().Descendant().OfType<TextBlock>(),
                     x => x.OfType<ToggleButton>().Descendant().OfType<TextBlock>(),
                     x => x.OfType<MenuItem>().Descendant().OfType<TextBlock>(),
                 })
            Styles.Add(new Style(sel) { Setters = { new Setter(TextBlock.TextAlignmentProperty, Avalonia.Media.TextAlignment.Left) } });
        RequestedThemeVariant = ThemeVariant.Default;
        Name = "Waqti";
    }

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            if (Snapshot.Requested(desktop.Args)) { Snapshot.Run(desktop.Args!); base.OnFrameworkInitializationCompleted(); return; }
            var state = new AppState();
            Ui.ApplyTheme(ActualThemeVariant == ThemeVariant.Dark);
            _main = new MainWindow(state);
            ActualThemeVariantChanged += (_, _) =>
            {
                Ui.ApplyTheme(ActualThemeVariant == ThemeVariant.Dark);
                _main.Rebuild();
            };
            desktop.MainWindow = _main;
            // Started with Windows (Run key): stay in the tray only; reminders, tracking and blocking go on.
            if (desktop.Args?.Contains(Startup.BackgroundArg) != true) _main.Show();
            Startup.EnsureAtLaunch(state.Settings);
            state.Start();
            Updater.Shared.Start();
            SetupTray(state);
            state.Pulse += () => UpdateTray(state);
            state.LanguageChanged += () => { SetupTray(state); };
            // A second launch of Waqti.exe asks this one to come to the front.
            if (Program.ShowSignal is EventWaitHandle sig)
                new Thread(() => { while (sig.WaitOne()) Dispatcher.UIThread.Post(ShowMain); }) { IsBackground = true }.Start();
        }
        base.OnFrameworkInitializationCompleted();
    }

    public void ShowMain()
    {
        if (_main == null) return;
        _main.Show();
        if (_main.WindowState == WindowState.Minimized) _main.WindowState = WindowState.Normal;
        _main.Activate();
    }

    public static void Quit()
    {
        Quitting = true;
        Sounds.Stop();
        TasksHost.OnQuit();
        AppState.Shared?.Tracker.Dispose();
        if (Current?.ApplicationLifetime is IClassicDesktopStyleApplicationLifetime d) d.Shutdown();
    }

    private static WindowIcon TrayIconImage()
    {
        using var s = typeof(App).Assembly.GetManifestResourceStream("Waqti.Assets.tray.png")!;
        return new WindowIcon(new Bitmap(s));
    }

    // MARK: Tray (the Mac app's menu bar item)

    private string _traySignature = "";

    /// <summary>What the tray menu shows besides the countdown: rebuilt when it changes.</summary>
    private static string TraySignature(AppState state)
    {
        var r = state.Focus.Running;
        return $"{r?.Id}|{r?.IsPaused}|{r?.BlockDistractions}|{state.Tracker.IsTracking}|{L.Code}|" + string.Join(",", state.Engine.Active.Select(b => b.Id));
    }

    private void SetupTray(AppState state)
    {
        _traySignature = TraySignature(state);
        _trayTitle = new NativeMenuItem { Header = "", IsEnabled = false };
        var menu = new NativeMenu();
        menu.Items.Add(_trayTitle);
        // Today on the PC, with the tracking switch (the Mac menu bar card's header).
        var tracking = new NativeMenuItem { Header = L.T("تسجيل النشاط"), ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = state.Tracker.IsTracking };
        tracking.Click += (_, _) => { state.Tracker.IsTracking = !state.Tracker.IsTracking; SetupTray(state); };
        menu.Items.Add(tracking);
        menu.Items.Add(new NativeMenuItemSeparator());

        // Blocks on now.
        var active = state.Engine.Active.Where(b => state.Engine.Blocks.Any(x => x.Id == b.Id)).ToList();
        if (active.Count == 0) menu.Items.Add(new NativeMenuItem { Header = L.T("لا يوجد حظر يعمل الآن."), IsEnabled = false });
        foreach (var b in active.Take(6))
        {
            var line = L.T("«%@» يعمل", b.Name);
            if (state.Engine.NextChange(b, DateTime.Now) is DateTime c) line += " · " + L.T("استراحة %@", Format.Clock(c));
            menu.Items.Add(new NativeMenuItem { Header = line, IsEnabled = false });
        }
        menu.Items.Add(new NativeMenuItemSeparator());

        _traySession = null;
        if (state.Focus.Running is { } s)
        {
            var id = s.Id;
            var title = new NativeMenuItem { Header = s.IsPaused ? $"{s.Title} · {L.T("متوقفة للصلاة")}" : s.Title, IsEnabled = false };
            menu.Items.Add(title);
            var block = new NativeMenuItem { Header = L.T("احجب المشتتات"), ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = s.BlockDistractions };
            block.Click += (_, _) =>
            {
                if (state.Focus.Running is { } x && x.Id == id) { x.BlockDistractions = !x.BlockDistractions; x.UpdatedAt = DateTime.Now; state.Focus.Save(); }
                SetupTray(state);
            };
            menu.Items.Add(block);
            var warn = new NativeMenuItem { Header = L.T("تنبيهات التشتت"), ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = state.Settings.DistractionWarnings };
            warn.Click += (_, _) => { state.Settings.DistractionWarnings = !state.Settings.DistractionWarnings; state.Settings.Save(); SetupTray(state); };
            menu.Items.Add(warn);
            if (s.IsPaused)
            {
                var resume = new NativeMenuItem { Header = L.T("استئناف") };
                resume.Click += (_, _) => { state.Focus.Resume(id); SetupTray(state); };
                menu.Items.Add(resume);
            }
            var more = new NativeMenuItem { Header = L.T("+10 د") };
            more.Click += (_, _) =>
            {
                if (state.Focus.Running is { } x && x.Id == id) { x.PlannedEnd = x.PlannedEnd.AddMinutes(10); x.UpdatedAt = DateTime.Now; state.Focus.Save(); }
            };
            menu.Items.Add(more);
            var end = new NativeMenuItem { Header = L.T("إنهاء ومراجعة") };
            end.Click += (_, _) => { ShowMain(); state.Focus.Finish(id); };
            menu.Items.Add(end);
        }
        else
        {
            _traySession = new NativeMenuItem { Header = L.T("ابدأ جلسة تركيز…") };
            _traySession.Click += (_, _) => { ShowMain(); state.RequestStartSession(); };
            menu.Items.Add(_traySession);
        }
        var quick = new NativeMenuItem { Header = L.T("حظر سريع") };
        var quickMenu = new NativeMenu();
        foreach (var m in new[] { 15, 25, 45, 60, 90 })
        {
            var item = new NativeMenuItem { Header = L.T("%lld د", m) };
            item.Click += (_, _) => state.Engine.StartQuickFocus(m);
            quickMenu.Items.Add(item);
        }
        quick.Menu = quickMenu;
        menu.Items.Add(quick);
        menu.Items.Add(new NativeMenuItemSeparator());
        var open = new NativeMenuItem { Header = L.T("فتح وقتي") };
        open.Click += (_, _) => ShowMain();
        var quit = new NativeMenuItem { Header = L.T("خروج") };
        quit.Click += (_, _) => Quit();
        menu.Items.Add(open);
        menu.Items.Add(quit);

        if (_tray == null)
        {
            _tray = new TrayIcon { Icon = TrayIconImage(), IsVisible = true };
            _tray.Clicked += (_, _) => ShowMain();
            TrayIcon.SetIcons(this, new TrayIcons { _tray });
        }
        _tray.Menu = menu;
        UpdateTray(state);
    }

    /// <summary>Tooltip and first menu line: "العصر 0:42" (or the running focus session), like the Mac menu bar text.</summary>
    private void UpdateTray(AppState state)
    {
        if (_tray == null) return;
        if (TraySignature(state) != _traySignature) { SetupTray(state); return; }
        var now = DateTime.Now;
        string title;
        if (state.Focus.Running is { } s)
        {
            var t = s.Title.Length > 14 ? s.Title[..14] : s.Title;
            title = $"◉ {t} {Format.Countdown(now, s.PlannedEnd)}";
        }
        else if (state.Prayers.Next(now) is PrayerOccurrence next)
            title = $"{next.Prayer.LocalizedName()} {Format.Countdown(now, next.Date)}";
        else title = L.T("وقتي");
        if ((now - _totalAt).TotalSeconds > 30)
        {
            _todayTotal = ActivitySummary.Total(state.Events(WorkDay.Boundary(WorkDay.Today), now).Where(e => e.BundleId != ActivityLabels.ManualBundle));
            _totalAt = now;
        }
        _tray.ToolTipText = $"{title}\n{L.T("على الجهاز اليوم: %@", Format.Duration(_todayTotal))}";
        if (_trayTitle != null) _trayTitle.Header = title;
    }
}
