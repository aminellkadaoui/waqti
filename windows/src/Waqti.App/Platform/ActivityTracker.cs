using System;
using System.IO;
using System.Threading;
using Waqti.Core;
using Waqti.Core.Tracking;

namespace Waqti.App.Platform;

public readonly record struct AwayPeriod(DateTime Start, DateTime End);

/// <summary>Samples what you are doing every 2 seconds: the foreground program, its window title and, for browsers,
/// the page address. Consecutive identical samples are merged into one event ("heartbeat" merging, the
/// ActivityWatch approach), exactly like the Mac app. Runs on a background thread.</summary>
public sealed class ActivityTracker : IDisposable
{
    public const double Interval = 2;
    public ActivityDb? Db { get; }
    public string? LastError { get; private set; }
    public bool IsAway { get; private set; }
    /// <summary>Bumped when new data is written, so screens can refresh.</summary>
    public int Revision { get; private set; }
    /// <summary>Raised (on the tracker thread) when you come back after being away.</summary>
    public event Action<AwayPeriod>? CameBack;

    private readonly Settings _settings;
    private Timer? _timer;
    private int _busy;
    private (long id, string key, DateTime end)? _current;
    private DateTime? _awayStart;

    public ActivityTracker(Settings settings)
    {
        _settings = settings;
        try { Db = new ActivityDb(); } catch (Exception e) { LastError = e.Message; }
    }

    public bool IsTracking
    {
        get => !_settings.TrackingPaused;
        set { _settings.TrackingPaused = !value; _settings.Save(); if (!value) _current = null; }
    }

    public double IdleThreshold => Math.Max(1, _settings.IdleMinutes) * 60;

    public void Start()
    {
        if (_timer != null || !OperatingSystem.IsWindows()) return;
        _timer = new Timer(_ => Tick(), null, TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(Interval));
    }

    public void Dispose() { _timer?.Dispose(); Db?.Dispose(); }

    /// <summary>Saves what you did while away as a manual entry («ماذا فعلت؟»).</summary>
    /// The note goes in the title (empty = no note), like the Mac.
    public void AddManual(string title, DateTime start, DateTime end, string note = "")
    {
        if (end <= start || Db == null) return;
        try
        {
            Db.Insert(new ActivityEvent { Start = start, End = end, BundleId = "waqt.manual", AppName = title, Title = note.Trim() });
            Revision++;
        }
        catch (Exception e) { LastError = e.Message; }
    }

    private void Tick()
    {
        if (Interlocked.Exchange(ref _busy, 1) == 1) return;   // the previous sample is still running (slow UI Automation)
        try { Sample(); }
        catch (Exception e) { LastError = e.Message; }
        finally { Interlocked.Exchange(ref _busy, 0); }
    }

    private void Sample()
    {
        if (!IsTracking || Db == null) return;
        double idle = Win32.IdleSeconds();
        bool wasAway = IsAway;
        // Watching a video or a call keeps the display on: that is not "away".
        IsAway = idle >= IdleThreshold && !Win32.DisplayKeptAwake();
        if (IsAway)
        {
            if (!wasAway) _awayStart = DateTime.Now.AddSeconds(-idle);
            _current = null;
            return;
        }
        if (wasAway && _awayStart is DateTime s && _settings.AskWhenBack) CameBack?.Invoke(new AwayPeriod(s, DateTime.Now));
        _awayStart = null;

        var fg = Win32.Current();
        if (fg == null || fg.Value.ExePath.Length == 0) return;
        var f = fg.Value;
        var exe = Path.GetFileName(f.ExePath).ToLowerInvariant();
        if (exe == "lockapp.exe") return;   // the lock screen
        Icons.RememberExe(exe, f.ExePath);
        var name = Win32.AppName(f.ExePath);
        var url = _settings.TrackBrowserUrls ? BrowserUrl.Current(f.Hwnd, exe) : null;
        var key = string.Join("\u001F", exe, f.Title, url ?? "");
        var now = DateTime.Now;
        if (_current is { } c && c.key == key && (now - c.end).TotalSeconds <= Interval * 2.5)
        {
            Db.Extend(c.id, now);
            _current = (c.id, key, now);
        }
        else
        {
            // Start the new event where the previous one ended, so there are no 2-second gaps between switches.
            var start = _current is { } p && (now - p.end).TotalSeconds <= Interval * 2.5 ? p.end : now;
            var id = Db.Insert(new ActivityEvent { Start = start, End = now, BundleId = exe, AppName = name, Title = f.Title, Url = url });
            _current = (id, key, now);
        }
        Revision++;
    }
}
