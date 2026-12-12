using System;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using Avalonia.Threading;
using Waqti.Core;
using Waqti.Core.Assistant;
using Waqti.Core.Blocking;

namespace Waqti.App.Platform;

/// <summary>Wires the assistant into the running app: the live tool layer on the app's stores, the chat store, and
/// the local bridge that `Waqti.exe --mcp` talks to (127.0.0.1, never in snapshot runs).</summary>
public static class AssistantHost
{
    public static AssistantStore Store { get; private set; } = null!;
    private static AssistantBridge? _bridge;

    public static void Attach(AppState s)
    {
        Store = new AssistantStore(s.Settings);
        WaqtToolbox.ServiceInstalled = () => s.ServiceInstalled;
        WaqtToolbox.Live = new WaqtToolbox(true, s.Tasks, s.Focus, s.Prayers, s.PrayerLog, s.Settings, Paths.Folder)
        {
            Engine = s.Engine,
            Calendar = s.Calendar,
            GetBlocks = () => s.Engine.Blocks,
            SetBlocks = list =>
            {
                s.Engine.Blocks.Clear();
                s.Engine.Blocks.AddRange(list);
                s.Engine.Save();
                s.Engine.Tick(TrustedClock.Now);
                return s.Engine.LastRefusal;
            },
            LockState = b => s.Engine.EditCheck(b),
            BlockStatus = b => !b.Enabled ? L.T("متوقف") : s.Engine.Active.Any(a => a.Id == b.Id) ? L.T("يعمل الآن") : L.T("في انتظار وقته"),
            Events = (a, b) => s.Events(a, b),
            ResolveApp = name => ResolveApp(s, name),
        };
    }

    /// <summary>«telegram.exe» as is; «Telegram» → a program seen in the last 30 days with that name.</summary>
    private static BlockedApp? ResolveApp(AppState s, string name)
    {
        if (BlockEdits.ExeOnly(name) is BlockedApp exe) return exe;
        var n = name.Trim();
        var seen = s.Events(DateTime.Now.AddDays(-30), DateTime.Now)
            .Where(e => e.BundleId.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
            .FirstOrDefault(e => string.Equals(e.AppName, n, StringComparison.CurrentCultureIgnoreCase)
                                 || string.Equals(Path.GetFileNameWithoutExtension(e.BundleId), n.Replace(" ", ""), StringComparison.OrdinalIgnoreCase));
        return seen == null ? null : new BlockedApp { BundleId = seen.BundleId.ToLowerInvariant(), Name = seen.AppName.Length > 0 ? seen.AppName : n };
    }

    public static void StartBridge()
    {
        if (_bridge != null) return;
        _bridge = new AssistantBridge(async (name, args) =>
            await Dispatcher.UIThread.InvokeAsync(() =>
            {
                var r = WaqtToolbox.Live?.Call(name, args) ?? ToolResult.Error("Waqti is still starting. Try again in a few seconds.");
                Store.RecordMcp(name, r);
                return r;
            }));
        _bridge.Start();
        AppDomain.CurrentDomain.ProcessExit += (_, _) => _bridge?.Dispose();
    }

    /// <summary>This program's path, for the MCP entry (Waqti.exe).</summary>
    public static string ExePath => Environment.ProcessPath ?? Path.Combine(AppContext.BaseDirectory, "Waqti.exe");
}
