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
        AppState.Shared?.Tracker.Dispose();
        if (Current?.ApplicationLifetime is IClassicDesktopStyleApplicationLifetime d) d.Shutdown();
    }

    private static WindowIcon TrayIconImage()
    {
        using var s = typeof(App).Assembly.GetManifestResourceStream("Waqti.Assets.tray.png")!;
        return new WindowIcon(new Bitmap(s));
    }

    // MARK: Tray (the Mac app's menu bar item)

    private void SetupTray(AppState state)
    {
        _trayTitle = new NativeMenuItem { Header = "", IsEnabled = false };
        _traySession = new NativeMenuItem { Header = L.T("ابدأ جلسة تركيز…") };
        _traySession.Click += (_, _) =>
        {
            if (state.Focus.Running is { } s) state.Focus.Finish(s.Id);
            else { ShowMain(); state.RequestStartSession(); }
        };
        var quick = new NativeMenuItem { Header = L.T("حظر سريع") };
        var quickMenu = new NativeMenu();
        foreach (var m in new[] { 15, 25, 45, 60, 90 })
        {
            var item = new NativeMenuItem { Header = L.T("%lld د", m) };
            item.Click += (_, _) => state.Engine.StartQuickFocus(m);
            quickMenu.Items.Add(item);
        }
        quick.Menu = quickMenu;
        var open = new NativeMenuItem { Header = L.T("فتح وقتي") };
        open.Click += (_, _) => ShowMain();
        var quit = new NativeMenuItem { Header = L.T("خروج") };
        quit.Click += (_, _) => Quit();

        var menu = new NativeMenu();
        menu.Items.Add(_trayTitle);
        menu.Items.Add(new NativeMenuItemSeparator());
        menu.Items.Add(_traySession);
        menu.Items.Add(quick);
        menu.Items.Add(new NativeMenuItemSeparator());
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
            _todayTotal = ActivitySummary.Total(state.Events(DateTime.Today, now));
            _totalAt = now;
        }
        _tray.ToolTipText = $"{title}\n{L.T("على الجهاز اليوم: %@", Format.Duration(_todayTotal))}";
        if (_trayTitle != null) _trayTitle.Header = title;
        if (_traySession != null) _traySession.Header = state.Focus.Running != null ? L.T("إنهاء الجلسة") : L.T("ابدأ جلسة تركيز…");
    }
}
