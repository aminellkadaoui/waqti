using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Waqti.Core;

namespace Waqti.App.Platform;

public enum NotifyKind { Adhan, PrayerPrep, Blocked, Session, Distraction, Reminder, Report, Info }

/// <summary>Small notices in the bottom corner of the screen, above other windows, that close by themselves.
/// (Windows toast notifications need an installed app identity; these work from a plain .exe.)</summary>
public static class Notifier
{
    private static readonly List<Window> Open = new();

    public static void Show(string title, string body, NotifyKind kind = NotifyKind.Info)
    {
        Dispatcher.UIThread.Post(() =>
        {
            // The adhan sound is played by the prayer reminder itself (PrayerNag).
            if (kind == NotifyKind.PrayerPrep) Sounds.Play(SoundSlot.Prep);
            else if (kind != NotifyKind.Adhan) Sounds.Play(SoundSlot.Other);
            try { ShowNow(title, body, kind); } catch { }
        });
    }

    private static void ShowNow(string title, string body, NotifyKind kind)
    {
        var content = new Border
        {
            Background = Ui.Hex("#2C2C2E"), CornerRadius = new CornerRadius(12), BorderBrush = Ui.Line, BorderThickness = new Thickness(1),
            Padding = new Thickness(14, 12),
            Child = new DockPanel
            {
                Children =
                {
                    new Image { Source = Icon(kind), Width = 36, Height = 36, Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center, [DockPanel.DockProperty] = Dock.Left },
                    Ui.V(2, Ui.T(title, 14, FontWeight.SemiBold), body.Length > 0 ? Ui.T(body, 12, FontWeight.Normal, Ui.Secondary, wrap: true) : null),
                },
            },
        };
        var w = new Window
        {
            SystemDecorations = SystemDecorations.None, Topmost = true, ShowActivated = false, ShowInTaskbar = false,
            CanResize = false, Width = 360, SizeToContent = SizeToContent.Height, Background = Brushes.Transparent,
            TransparencyLevelHint = new[] { WindowTransparencyLevel.Transparent },
            FlowDirection = L.IsRightToLeft ? FlowDirection.RightToLeft : FlowDirection.LeftToRight,
            Content = content,
        };
        w.PointerPressed += (_, _) => w.Close();
        w.Closed += (_, _) => { Open.Remove(w); Restack(); };
        Open.Add(w);
        w.Show();
        Restack();
        DispatcherTimer.RunOnce(() => { if (Open.Contains(w)) w.Close(); }, TimeSpan.FromSeconds(kind == NotifyKind.Adhan ? 20 : 7));
    }

    private static readonly Dictionary<NotifyKind, Bitmap?> Icons = new();

    /// <summary>Each kind has its own icon in the app-icon style (Assets/notify-*.png, from Resources/NotificationIcons); Info = the app icon.</summary>
    public static Bitmap? Icon(NotifyKind kind)
    {
        if (Icons.TryGetValue(kind, out var b)) return b;
        var name = kind switch
        {
            NotifyKind.Adhan => "adhan.png",
            NotifyKind.PrayerPrep => "notify-prayerPrep.png",
            NotifyKind.Blocked => "notify-blocked.png",
            NotifyKind.Session => "notify-session.png",
            NotifyKind.Distraction => "notify-distraction.png",
            NotifyKind.Reminder => "notify-reminder.png",
            NotifyKind.Report => "notify-report.png",
            _ => "waqti-256.png",
        };
        using var s = typeof(Notifier).Assembly.GetManifestResourceStream("Waqti.Assets." + name);
        b = s != null ? new Bitmap(s) : null;
        Icons[kind] = b;
        return b;
    }

    /// <summary>Stacks the notices in the bottom corner, above the prayer reminder when it is on screen.</summary>
    public static void Restack()
    {
        var screen = Open.FirstOrDefault()?.Screens.Primary;
        if (screen == null) return;
        var area = screen.WorkingArea;
        double scale = screen.Scaling;
        int y = area.Bottom - (int)(12 * scale);
        double nag = PrayerNag.Shared?.CornerHeight ?? 0;
        if (nag > 0) y -= (int)((nag + 8) * scale);
        foreach (var w in Enumerable.Reverse(Open))
        {
            int h = (int)((w.Bounds.Height > 0 ? w.Bounds.Height : 80) * scale);
            int width = (int)(360 * scale);
            y -= h;
            w.Position = new PixelPoint(area.Right - width - (int)(12 * scale), y);
            y -= (int)(8 * scale);
        }
    }
}

/// <summary>Full-screen cover on every display, above other windows, with a countdown. Used by «تجميد الجهاز» and
/// the prayer freeze. It ends by itself.</summary>
public static class FreezeOverlay
{
    private static readonly List<Window> Windows = new();
    private static DispatcherTimer? _timer;
    private static bool _closing;

    public static void Show(DateTime until, string title)
    {
        Dispatcher.UIThread.Post(() =>
        {
            Close();
            if (until <= DateTime.Now) return;
            var probe = (Avalonia.Application.Current?.ApplicationLifetime as Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime)?.MainWindow;
            var screens = probe?.Screens.All ?? Array.Empty<Avalonia.Platform.Screen>();
            if (screens.Count == 0) return;
            foreach (var s in screens)
            {
                var remaining = Ui.T("", 72, FontWeight.Light, Ui.Alpha("#FFFFFF", 0.85));
                remaining.HorizontalAlignment = HorizontalAlignment.Center;
                var w = new Window
                {
                    SystemDecorations = SystemDecorations.None, Topmost = true, ShowInTaskbar = false, CanResize = false,
                    Background = Brushes.Black, WindowStartupLocation = WindowStartupLocation.Manual,
                    Position = s.Bounds.Position, Width = s.Bounds.Width / s.Scaling, Height = s.Bounds.Height / s.Scaling,
                    FlowDirection = L.IsRightToLeft ? FlowDirection.RightToLeft : FlowDirection.LeftToRight,
                    Content = new StackPanel
                    {
                        Spacing = 18, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                        Children =
                        {
                            new TextBlock { Text = title, FontSize = 44, FontWeight = FontWeight.Bold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center },
                            remaining,
                            new TextBlock { Text = L.T("يعود الجهاز إلى وضعه الطبيعي عند انتهاء الوقت."), Foreground = Ui.Alpha("#FFFFFF", 0.5), HorizontalAlignment = HorizontalAlignment.Center },
                        },
                    },
                    Tag = remaining,
                };
                // Closing early is not allowed: the cover ends with the time.
                w.Closing += (_, e) => { if (!_closing && DateTime.Now < until) e.Cancel = true; };
                Windows.Add(w);
                w.Show();
                w.WindowState = WindowState.FullScreen;
            }
            void Update()
            {
                int sec = Math.Max(0, (int)(until - DateTime.Now).TotalSeconds);
                foreach (var w in Windows) if (w.Tag is TextBlock t) t.Text = $"{sec / 60}:{sec % 60:00}";
                if (DateTime.Now >= until) { Close(); return; }
                foreach (var w in Windows) { w.Topmost = false; w.Topmost = true; w.Activate(); }
            }
            _timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            _timer.Tick += (_, _) => Update();
            _timer.Start();
            Update();
        });
    }

    public static void Close()
    {
        _timer?.Stop();
        _timer = null;
        var list = Windows.ToList();
        Windows.Clear();
        _closing = true;
        foreach (var w in list) { try { w.Close(); } catch { } }
        _closing = false;
    }
}
