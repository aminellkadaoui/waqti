using System;
using System.Globalization;
using System.Linq;
using System.Threading;
using Avalonia;
using Waqti.App.Platform;

namespace Waqti.App;

/// <summary>One program, several roles: the app, or (elevated / as SYSTEM) the website-blocking service.</summary>
public static class Program
{
    private static Mutex? _single;
    public static EventWaitHandle? ShowSignal { get; private set; }

    [STAThread]
    public static int Main(string[] args)
    {
        // Dates in files and logs never depend on the PC's region (an ar-SA region would format dates in Hijri).
        // The interface uses L.Culture explicitly.
        CultureInfo.DefaultThreadCurrentCulture = CultureInfo.InvariantCulture;
        CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;

        if (args.Contains("--blocker-daemon")) return BlockerDaemon.Run(args);
        if (args.Contains("--blocker-clean")) return BlockerDaemon.Clean(args);
        if (args.Contains("--blocker-install")) return BlockerService.InstallElevated(args);
        if (args.Contains("--blocker-uninstall")) return BlockerService.UninstallElevated(args);

        // A second copy only asks the first one to show its window.
        if (OperatingSystem.IsWindows())
        {
            _single = new Mutex(true, "Local\\Waqti.App", out bool first);
            ShowSignal = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\Waqti.App.Show");
            if (!first)
            {
                ShowSignal.Set();
                return 0;
            }
        }

        return BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }

    /// <summary>Used by the Avalonia previewer too.</summary>
    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            .LogToTrace();
}
