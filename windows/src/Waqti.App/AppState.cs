using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Avalonia.Threading;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Calendar;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tasks;
using Waqti.Core.Tracking;

namespace Waqti.App;

/// <summary>Every store and service of the app (the Mac app's environment objects), plus the timers that drive them.</summary>
public sealed class AppState
{
    public static AppState Shared { get; private set; } = null!;

    public Settings Settings { get; }
    public PrayerStore Prayers { get; }
    public PrayerLogStore PrayerLog { get; }
    public ActivityTracker Tracker { get; }
    public BlockEngine Engine { get; }
    public BlockerService Service { get; } = new();
    public TaskStore Tasks { get; }
    public FocusStore Focus { get; }
    public CalendarStore Calendar { get; }
    /// <summary>The prayer reminder that keeps coming back until «صلّيت».</summary>
    public PrayerNag Nag { get; }

    /// <summary>Selected project in the sidebar (null = all activities).</summary>
    public string? ProjectFilter { get; set; }
    /// <summary>Raised every 2 seconds on the UI thread.</summary>
    public event Action? Pulse;
    /// <summary>Raised when you come back after being away (the «ماذا فعلت؟» popup).</summary>
    public event Action<AwayPeriod>? AwayEnded;
    /// <summary>A focus session ended: show its review.</summary>
    public event Action<FocusSession>? ReviewSession;
    /// <summary>Open the "start a focus session" popup (from the tray or a task).</summary>
    public event Action<string, Guid?>? StartSessionRequested;
    public event Action? LanguageChanged;
    public bool ServiceInstalled { get; private set; }

    private DispatcherTimer? _timer;
    private int _ticks;
    private readonly HashSet<string> _alerted = new();
    private DateTime? _frozenPrayer;

    public AppState()
    {
        Shared = this;
        Settings = Settings.Load();
        L.Load(Settings.Language);
        Prayers = new PrayerStore();
        PrayerLog = new PrayerLogStore();
        Tracker = new ActivityTracker(Settings);
        Engine = new BlockEngine(Settings);
        Tasks = new TaskStore();
        Focus = new FocusStore();
        Calendar = new CalendarStore(Settings);
        Nag = new PrayerNag(this);

        Engine.Prayers = () => Prayers.Occurrences();
        Engine.Activity = (from, to) => Events(from, to);
        Engine.CalendarEvents = () => Calendar.Events(DateTime.Now.AddDays(-1), DateTime.Now.AddDays(1), includeHidden: true)
            .Where(e => !e.AllDay).Select(e => (e.FeedId, e.Start, e.End)).ToList();
        Tracker.CameBack += p => Dispatcher.UIThread.Post(() => AwayEnded?.Invoke(p));
        Focus.ReviewRequested += s => Dispatcher.UIThread.Post(() => ReviewSession?.Invoke(s));
    }

    public List<ActivityEvent> Events(DateTime from, DateTime to)
    {
        try { return Tracker.Db?.Events(from, to) ?? new(); } catch { return new(); }
    }

    public void Start()
    {
        Tracker.Start();
        _timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        _timer.Tick += (_, _) => Tick();
        _timer.Start();
        Task.Run(RefreshServiceState);
        Tick();
        _ = AutoRefreshPrayers();
        _ = Calendar.RefreshAsync().ContinueWith(_ => Dispatcher.UIThread.Post(() => Pulse?.Invoke()));
        if (Settings.FreezeUntil is DateTime f && f > DateTime.Now) FreezeOverlay.Show(f, L.T("الجهاز مجمّد"));
    }

    public void RefreshServiceState() => ServiceInstalled = Service.Installed;

    public void SetLanguage(string choice)
    {
        Settings.Language = choice;
        Settings.Save();
        L.Load(choice);
        LanguageChanged?.Invoke();
    }

    public void RequestStartSession(string title = "", Guid? taskId = null) => StartSessionRequested?.Invoke(title, taskId);

    private void Tick()
    {
        _ticks++;
        var now = DateTime.Now;
        // Focus session: review at the end, block distractions while it runs.
        Engine.SessionBlock = Focus.Tick(Engine);
        Engine.Tick(now);
        // Close blocked programs (off the UI thread: listing processes takes a moment).
        var apps = Engine.Active.SelectMany(b => b.Apps.Select(a => a.BundleId)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        if (apps.Count > 0)
            Task.Run(() =>
            {
                foreach (var exe in AppEnforcer.Enforce(apps))
                    Dispatcher.UIThread.Post(() =>
                    {
                        var block = Engine.BlockFor(exe);
                        Engine.CountAttempt();
                        Notifier.Show(L.T("%@ محظور", exe), L.T("بواسطة «%@». ركّز، وعُد إليه لاحقًا.", block?.Name ?? ""), NotifyKind.Blocked);
                    });
            });
        if (Settings.FreezeUntil is DateTime fu && now >= fu) { Settings.FreezeUntil = null; Settings.Save(); }
        PrayerFreeze(now);
        PrayerAlerts(now);
        Nag.Tick();
        if (_ticks % 450 == 0) { _ = Calendar.RefreshAsync(); }          // every 15 minutes
        if (_ticks % 5400 == 0) { _ = AutoRefreshPrayers(); }            // every 3 hours
        if (_ticks % 15 == 0) Task.Run(RefreshServiceState);
        Pulse?.Invoke();
    }

    // MARK: Prayer alerts (getting ready, then the adhan) and the prayer freeze

    private void PrayerAlerts(DateTime now)
    {
        foreach (var o in Prayers.Occurrences().Where(o => (o.Date - now).TotalSeconds > -3 * 3600 && (o.Date - now).TotalSeconds < 3600))
        {
            var prep = o.Date.AddMinutes(-Settings.PrayerPrepMinutes);
            if (Settings.PrayerPrepMinutes > 0 && now >= prep && now < o.Date && _alerted.Add("prep-" + o.Id))
                Notifier.Show(L.T("استعد لصلاة %@", o.Prayer.LocalizedName()),
                    L.T("الأذان بعد %lld دقائق: وقت الوضوء والاستعداد.", Settings.PrayerPrepMinutes), NotifyKind.PrayerPrep);
            if (now >= o.Date && now < o.Date.AddMinutes(2) && _alerted.Add("adhan-" + o.Id))
                Notifier.Show(L.T("حان وقت صلاة %@", o.Prayer.LocalizedName()), Format.Clock(o.Date), NotifyKind.Adhan);
            // Keep reminding during the prayer's window, also after the app was restarted.
            if (o.Prayer.IsPrayer() && now >= o.Date) Nag.Start(o);
        }
    }

    private void PrayerFreeze(DateTime now)
    {
        if (Settings.PrayerFreezeMinutes <= 0) return;
        var p = Prayers.Occurrences().Where(o => o.Date <= now).Select(o => (PrayerOccurrence?)o).LastOrDefault();
        if (p == null) return;
        var end = p.Value.Date.AddMinutes(Settings.PrayerFreezeMinutes);
        if (now < end && _frozenPrayer != p.Value.Date && Settings.FreezeUntil == null)
        {
            _frozenPrayer = p.Value.Date;
            FreezeOverlay.Show(end, L.T("حان وقت صلاة %@", p.Value.Prayer.LocalizedName()));
        }
    }

    public void FreezeFor(int minutes)
    {
        Settings.FreezeUntil = DateTime.Now.AddMinutes(minutes);
        Settings.Save();
        FreezeOverlay.Show(Settings.FreezeUntil.Value, L.T("الجهاز مجمّد"));
    }

    /// <summary>Keeps the times up to date without any button: if a city link is saved and the imported times end
    /// within a week (or the month changed), fetch the page again, at most once a day.</summary>
    public async Task AutoRefreshPrayers()
    {
        var link = Settings.YabiladiLink;
        if (string.IsNullOrWhiteSpace(link) || !YabiladiImport.IsSupported(link)) return;
        var today = DateTime.Today;
        if (Settings.YabiladiLastFetch?.Date == today && Prayers.DaysCovered() > 0) return;
        if (!(Prayers.DaysCovered() < 7 || Prayers.Next() == null || today.Day <= 2)) return;
        try
        {
            var m = await YabiladiImport.FetchAsync(link);
            Dispatcher.UIThread.Post(() =>
            {
                Prayers.Add(m);
                Settings.YabiladiLastFetch = today;
                Settings.Save();
            });
        }
        catch { }
    }
}
