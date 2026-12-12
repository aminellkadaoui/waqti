using System;
using System.Globalization;
using System.Linq;
using System.Threading;
using Avalonia;
using Waqti.App.Platform;

namespace Waqti.App;

/// <summary>One program, several roles: the app, (elevated / as SYSTEM) the blocking service and its installer, or the
/// PC freeze cover that the service starts in the user's session.</summary>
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

        // `Waqti.exe --mcp`: the MCP server for Claude Desktop / Claude Code (stdio, no window).
        if (args.Contains("--mcp"))
        {
            Waqti.Core.L.Load(Waqti.Core.Settings.Load().Language);
            return Waqti.Core.Assistant.McpServer.RunStdio(Platform.Updater.CurrentVersion);
        }
        if (args.Contains("--blocker-daemon")) return BlockerDaemon.Run(args);
        if (args.Contains("--blocker-clean")) return BlockerDaemon.Clean(args);
        if (args.Contains("--blocker-install")) return BlockerService.InstallElevated(args);
        if (args.Contains("--blocker-uninstall")) return BlockerService.UninstallElevated(args);
        if (args.Contains("--freeze-overlay"))
        {
            // The PC freeze cover, started by the blocking service in the signed-in user's session.
            FreezeApp.Args = args;
            return AppBuilder.Configure<FreezeApp>().UsePlatformDetect().LogToTrace().StartWithClassicDesktopLifetime(args);
        }

        // A second copy only asks the first one to show its window.
        if (OperatingSystem.IsWindows())
        {
            _single = new Mutex(true, "Local\\Waqti.App", out bool first);
            ShowSignal = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\Waqti.App.Show");
            if (!first && args.Contains(Platform.Updater.AfterUpdateArg))
            {
                // Started by the updater: wait for the old copy to quit, then take over.
                try { first = _single.WaitOne(TimeSpan.FromSeconds(20)); }
                catch (AbandonedMutexException) { first = true; }
            }
            if (!first)
            {
                ShowSignal.Set();
                return 0;
            }
        }

        var builder = BuildAvaloniaApp();
        // Snapshot runs (previews on a Mac) never show a Dock icon.
        if (Snapshot.Requested(args)) builder = builder.With(new MacOSPlatformOptions { ShowInDock = false });
        return builder.StartWithClassicDesktopLifetime(args);
    }

    /// <summary>Used by the Avalonia previewer too.</summary>
    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            .LogToTrace();
}
