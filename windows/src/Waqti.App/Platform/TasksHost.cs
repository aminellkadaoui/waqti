using System;
using System.Linq;
using System.Threading.Tasks;
using Avalonia.Threading;
using Waqti.Core;
using Waqti.Core.Focus;
using Waqti.Core.Sync;

namespace Waqti.App.Platform;

/// <summary>Work presets, work per calendar event (sessions started by events) and the iPhone sync folder: the
/// stores and the timers, wired to AppState with two calls (Attach, Tick).</summary>
public static class TasksHost
{
    private static WorkPresetStore? _presets;
    private static EventWorkStore? _eventWork;
    public static WorkPresetStore WorkPresets => _presets ??= new WorkPresetStore();
    public static EventWorkStore EventWork => _eventWork ??= new EventWorkStore();
    public static SyncFolder? Sync { get; private set; }
    public static event Action? SyncChanged;

    private static AppState? _s;
    private static bool _snapshot;
    private static DateTime _nextSync = DateTime.MaxValue;
    private static DateTime _lastEventScan = DateTime.MinValue;

    public static void Attach(AppState s, bool snapshot = false)
    {
        _s = s;
        _snapshot = snapshot;
        Sync = new SyncFolder(s.Settings, s.Tasks, s.Focus, (a, b) => s.Events(a, b));
        s.Tasks.LocalChange += () =>
        {
            if (Sync?.Applying == true) return;
            s.Settings.TasksLastLocalChange = DateTime.Now;
            SyncSoon(10);
        };
        s.Tasks.Deleted += ids =>
        {
            foreach (var id in ids)
            {
                var k = id.ToString("D").ToUpperInvariant();
                if (!s.Settings.TasksDeletedIds.Contains(k)) s.Settings.TasksDeletedIds.Add(k);
            }
            s.Settings.Save();
        };
        s.Focus.Changed += () =>
        {
            if (Sync?.Applying == true) return;
            s.Settings.SessionsLastLocalChange = DateTime.Now;
            SyncSoon(10);
        };
        if (!snapshot && !string.IsNullOrEmpty(s.Settings.SyncFolderPath)) SyncSoon(3);
    }

    public static void SyncSoon(double seconds)
    {
        if (_snapshot || string.IsNullOrEmpty(_s?.Settings.SyncFolderPath)) return;
        var at = DateTime.Now.AddSeconds(seconds);
        if (at < _nextSync) _nextSync = at;
    }

    /// <summary>Runs the sync on the UI thread (the stores are UI-thread objects; the file work is small).</summary>
    public static void SyncNow()
    {
        if (Sync == null || _snapshot) return;
        _nextSync = DateTime.Now.AddMinutes(2);
        // The stores are UI-thread objects: the file work is small, so it runs here, on the UI thread.
        Dispatcher.UIThread.Post(() =>
        {
            try { Sync.Sync(); } catch { }
            SyncChanged?.Invoke();
        });
    }

    /// <summary>Every 2 seconds from AppState.Tick (UI thread).</summary>
    public static void Tick(DateTime now)
    {
        if (_s == null || _snapshot) return;
        if (!string.IsNullOrEmpty(_s.Settings.SyncFolderPath) && now >= _nextSync) SyncNow();
        if (string.IsNullOrEmpty(_s.Settings.SyncFolderPath)) _nextSync = DateTime.MaxValue;
        else if (_nextSync == DateTime.MaxValue) _nextSync = now.AddMinutes(2);
        // A calendar event with a work definition becomes a focus session while it happens.
        if ((now - _lastEventScan).TotalSeconds >= 10)
        {
            _lastEventScan = now;
            try
            {
                var evs = _s.Calendar.Events(now.AddMinutes(-1), now.AddMinutes(1), includeHidden: true);
                if (EventWork.SessionToStart(evs, _s.Focus.Running != null, now) is FocusSession session)
                {
                    session.PresetId = _s.Settings.RememberedPreset(session.Title);
                    _s.Focus.Start(session);
                    Notifier.Show(L.T("بدأت جلسة: %@", session.Title), L.T("حسب ما حددته لهذا الحدث في التقويم."), NotifyKind.Session);
                }
            }
            catch { }
        }
    }

    /// <summary>Sync once more when Waqti quits.</summary>
    public static void OnQuit()
    {
        if (Sync == null || _snapshot || string.IsNullOrEmpty(_s?.Settings.SyncFolderPath)) return;
        try { Sync.Sync(); } catch { }
    }
}
