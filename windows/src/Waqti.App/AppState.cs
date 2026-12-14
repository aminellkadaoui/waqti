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
    /// <summary>The blocking service is installed and running. False also when it stopped or is outdated, so the
    /// Blocks screen shows its «install» banner again (re-prompt to reinstall).</summary>
    public bool ServiceInstalled { get; private set; }
    public ServiceHealth ServiceHealth => Service.Health;
    /// <summary>The freeze in force (manual or at the adhan), or null.</summary>
    public BlockerState.FreezeEntry? Freeze => Engine.Freeze is { Until: DateTime u } f && u > TrustedClock.Now ? f : null;

    private readonly ClockGuard _clock = new();
    private DateTime _killsSeen = DateTime.Now;
    private DateTime _serviceWarned = DateTime.MinValue;
    private DateTime? _prayerFreezeEnd;
    private string _prayerFreezeTitle = "";
    private DateTime _freezeStarted;
    private readonly Dictionary<string, DateTime> _noticed = new(StringComparer.OrdinalIgnoreCase);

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
        // Where a day begins for stats and the timeline: after Fajr by default (WorkDay).
        WorkDay.Mode = Settings.DayBeginsAt == "midnight" ? DayBegins.Midnight : DayBegins.Fajr;
        void FeedWorkDay() => WorkDay.SetFajr(Prayers.Occurrences().Where(o => o.Prayer == PrayerName.Fajr).Select(o => o.Date));
        FeedWorkDay();
        Prayers.Changed += FeedWorkDay;
        PrayerLog = new PrayerLogStore();
        Tracker = new ActivityTracker(Settings);
        Engine = new BlockEngine(Settings);
        LockCheck.BootSession = BlockerDaemon.BootId;
        Tasks = new TaskStore();
        Focus = new FocusStore();
        Calendar = new CalendarStore(Settings);
        Nag = new PrayerNag(this);
        Nag.Answered += () => Dispatcher.UIThread.Post(OfferResumeIfReady);

        Engine.Prayers = () => Prayers.Occurrences();
        Engine.PrayerMarks = () => PrayerLog.Manual;
        Focus.Prayers = () => Prayers.Occurrences();
        Focus.PausedForPrayer += (s, o) => Dispatcher.UIThread.Post(() =>
            Notifier.Show(L.T("توقفت الجلسة لصلاة %@", o.Prayer.LocalizedName()),
                L.T("«%@» متوقفة حتى تصلّي. بقي %@ تكملها بعد الصلاة.", s.Title, Format.Duration(s.Remaining())), NotifyKind.Session));
        Engine.Activity = (from, to) => Events(from, to);
        Engine.CalendarEvents = () => Calendar.Events(DateTime.Now.AddDays(-1), DateTime.Now.AddDays(1), includeHidden: true)
            .Where(e => !e.AllDay).Select(e => (e.FeedId, e.Start, e.End)).ToList();
        Tracker.CameBack += p => Dispatcher.UIThread.Post(() => AwayEnded?.Invoke(p));
        Focus.ReviewRequested += s => Dispatcher.UIThread.Post(() => ReviewSession?.Invoke(s));
        AssistantHost.Attach(this);
        TasksHost.Attach(this, Snapshot.Running);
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
        AssistantHost.StartBridge();
        ExtensionBridge.Start();
        Waqti.Core.Assistant.WaqtToolbox.ExtensionConnected = () => ExtensionBridge.Installed(Settings);
    }

    public void RefreshServiceState()
    {
        Service.Refresh();
        ServiceInstalled = Service.Installed;
    }

    public void SetLanguage(string choice)
    {
        Settings.Language = choice;
        Settings.Save();
        L.Load(choice);
        LanguageChanged?.Invoke();
    }

    public void RequestStartSession(string title = "", Guid? taskId = null) => StartSessionRequested?.Invoke(title, taskId);
    public event Action<FocusSession>? EditSessionRequested;
    /// <summary>Opens the start sheet on the running session to change its name, length, work apps/sites or block list.</summary>
    public void RequestEditSession(FocusSession s) => EditSessionRequested?.Invoke(s);

    private void Tick()
    {
        _ticks++;
        // Locks and schedules use the trusted clock: a clock change measured by the service (or by the app itself
        // while it runs) is taken out.
        _clock.Observe(DateTime.UtcNow, Environment.TickCount64);
        TrustedClock.Skew = ServiceInstalled && Service.Heartbeat is { } hb ? TimeSpan.FromSeconds(hb.SkewSeconds) : _clock.Skew;
        var now = TrustedClock.Now;
        // Focus session: pause at a prayer's get-ready time, review at the end, block distractions while it runs.
        Focus.PrepMinutes = Settings.PrayerPrepMinutes;
        Focus.GraceMinutes = Settings.PrayerGrace;
        Engine.PrepMinutes = Settings.PrayerPrepMinutes;
        Engine.SessionBlock = Focus.Tick(Engine);
        if (Settings.FreezeUntil is DateTime fu && now >= fu) { Settings.FreezeUntil = null; Settings.Save(); }
        PrayerFreeze(now);
        Engine.Freeze = CurrentFreeze(now);
        Engine.Tick(now);
        KeepFreezeOnScreen(now);
        // Close blocked programs (off the UI thread: listing processes takes a moment). The service closes them too,
        // also when Waqti is closed; here they are closed gently first, with a notice.
        var apps = Engine.Active.SelectMany(b => b.Apps.Select(a => a.BundleId)).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        if (apps.Count > 0)
            Task.Run(() =>
            {
                foreach (var exe in AppEnforcer.Enforce(apps))
                    Dispatcher.UIThread.Post(() => NoticeBlocked(exe));
            });
        if (TitleEnforcer.Check(Engine) is var (blockName, keyword))
        {
            Engine.CountAttempt();
            Notifier.Show(L.T("صفحة محظورة"), L.T("فيها الكلمة «%@» المحظورة في «%@».", keyword, blockName), NotifyKind.Blocked);
        }
        NoticeServiceKills();
        WarnIfServiceStopped();
        PrayerAlerts(now);
        Nag.Tick();
        PauseQuickFocusForPrayer(now);
        if (_ticks % 15 == 0) WarnIfDistracted();
        OfferResumeIfReady();
        ExtensionBridge.Update(this);
        TrackingHost.Tick(this);
        TasksHost.Tick(now);
        if (_ticks % 450 == 0) { _ = Calendar.RefreshAsync(); }          // every 15 minutes
        if (_ticks % 5400 == 0) { _ = AutoRefreshPrayers(); }            // every 3 hours
        if (_ticks % 5 == 0) Task.Run(RefreshServiceState);
        Pulse?.Invoke();
    }

    private DateTime _warnedAt = DateTime.MinValue;

    /// <summary>3 minutes in a row on something that is not this session's work → one gentle warning (every 10 min at most).</summary>
    private void WarnIfDistracted()
    {
        if (Snapshot.Running || !Settings.DistractionWarnings || Focus.Running is not { IsPaused: false } s) return;
        var now = DateTime.Now;
        var evs = Events(now.AddSeconds(-180), now);
        if (evs.Count == 0) return;
        var off = evs.Where(e => FocusRules.IsDistraction(e, s)).Sum(e => e.Seconds);
        if (off < 170 || (now - _warnedAt).TotalMinutes < 10) return;
        _warnedAt = now;
        var last = evs[^1];
        Notifier.Show(L.T("انتبه: أنت خارج «%@»", s.Title), L.T("%@ ليس من عمل هذه الجلسة. عُد إلى ما خطّطت له.", last.Domain ?? last.AppName), NotifyKind.Distraction);
    }

    // MARK: «الصلاة أولًا»: resume a session or quick focus after the prayer

    private readonly HashSet<string> _offeredResume = new();

    /// <summary>At a prayer's get-ready time a running quick focus stops and keeps the time it had left.</summary>
    private void PauseQuickFocusForPrayer(DateTime now)
    {
        if (Snapshot.Running) return;
        var q = Engine.Blocks.FirstOrDefault(BlockList.IsQuickFocus);
        if (q == null || !q.Enabled || q.Lock.LockedAt is not DateTime started) return;
        var key = q.Id.ToString("D").ToUpperInvariant();
        if (!Settings.OffAt.TryGetValue(key, out var off) || off <= now) return;
        var o = Prayers.Occurrences().Where(p => p.Prayer.IsPrayer()).Select(p => (PrayerOccurrence?)p).FirstOrDefault(p =>
        {
            var prep = Waqti.Core.Focus.PrayerPause.PrepTime(p!.Value, Settings.PrayerPrepMinutes);
            return prep > started && prep < off && prep <= now && now < p.Value.Date.AddMinutes(Settings.PrayerGrace);
        });
        if (o is not PrayerOccurrence occ) return;
        var prepAt = Waqti.Core.Focus.PrayerPause.PrepTime(occ, Settings.PrayerPrepMinutes);
        var at = now < prepAt ? now : prepAt;
        Settings.QuickFocusPause = new QuickPause { Remaining = (off - at).TotalSeconds, PrayerId = occ.Id, At = at };
        Settings.OffAt.Remove(key);
        Settings.Save();
        Engine.StopQuickFocusForPrayer();
        Notifier.Show(L.T("توقف الحظر السريع لصلاة %@", occ.Prayer.LocalizedName()),
            L.T("بقي %@. استأنفه بعد الصلاة.", Format.Duration(off - at)), NotifyKind.Session);
    }

    /// <summary>«استئناف» after the prayer: quick focus again for the minutes it still had (same block list).</summary>
    public void ResumeQuickFocus()
    {
        if (Settings.QuickFocusPause is not { } q) return;
        Settings.QuickFocusPause = null;
        Settings.Save();
        Guid? preset = Guid.TryParse(Settings.QuickFocusPreset, out var g) ? g : null;
        Engine.StartQuickFocus(Math.Max(1, (int)Math.Ceiling(q.Remaining / 60)), preset);
    }

    /// <summary>The prayer was confirmed, or its on-time window is over.</summary>
    private bool PrayerReady(string? prayerId)
    {
        if (prayerId == null) return true;
        var o = Prayers.Occurrences().Select(p => (PrayerOccurrence?)p).FirstOrDefault(p => p!.Value.Id == prayerId);
        if (o is not PrayerOccurrence occ) return true;
        if (PrayerLog.Manual.TryGetValue(prayerId, out var v) && v) return true;
        return DateTime.Now >= occ.Date.AddMinutes(Settings.PrayerGrace);
    }

    /// <summary>After the prayer is confirmed (or its window is over), offer «استئناف الجلسة» in the prayer card.</summary>
    public void OfferResumeIfReady()
    {
        if (Snapshot.Running) return;
        string? Name(string? id) => Prayers.Occurrences().Select(p => (PrayerOccurrence?)p).FirstOrDefault(p => p!.Value.Id == id)?.Prayer.LocalizedName();
        if (Focus.Running is { OpenPause: { } pause } s)
        {
            var key = pause.PrayerId ?? pause.Start.Ticks.ToString();
            if (_offeredResume.Contains(key) || !PrayerReady(pause.PrayerId)) return;
            _offeredResume.Add(key);
            var id = s.Id;
            Nag.OfferResume(new PrayerNag.ResumeOffer(s.Title, Name(pause.PrayerId), (int)Math.Ceiling(s.Remaining().TotalMinutes),
                () => { Focus.Resume(id); Nag.CloseResume(); },
                () => { Focus.Finish(id); Nag.CloseResume(); if (Avalonia.Application.Current is App a) a.ShowMain(); }));
        }
        else if (Focus.Running == null && Settings.QuickFocusPause is { } q)
        {
            var key = "quick|" + q.PrayerId;
            if (_offeredResume.Contains(key) || !PrayerReady(q.PrayerId)) return;
            _offeredResume.Add(key);
            Nag.OfferResume(new PrayerNag.ResumeOffer(BlockList.QuickFocusName, Name(q.PrayerId), (int)Math.Ceiling(q.Remaining / 60),
                () => { ResumeQuickFocus(); Nag.CloseResume(); },
                () => { Settings.QuickFocusPause = null; Settings.Save(); Nag.CloseResume(); }));
        }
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
            _prayerFreezeEnd = end;
            _prayerFreezeTitle = L.T("حان وقت صلاة %@", p.Value.Prayer.LocalizedName());
            _freezeStarted = DateTime.UtcNow;
        }
    }

    private BlockerState.FreezeEntry? CurrentFreeze(DateTime now)
    {
        var allowed = Engine.FreezePlan.AllowedApps.Select(a => a.BundleId).Where(a => a.Length > 0).ToList();
        DateTime? manual = Settings.FreezeUntil is DateTime f && f > now ? f : null;
        var scheduled = Engine.FreezePlan.ScheduledEnd(now);
        var end = new[] { manual, scheduled }.Where(d => d != null).Max();
        if (end is DateTime e)
            return new BlockerState.FreezeEntry { Until = e, Title = L.T("الجهاز مجمّد"), Allowed = allowed };
        if (_prayerFreezeEnd is DateTime p && p > now)
            return new BlockerState.FreezeEntry { Until = p, Title = _prayerFreezeTitle, Allowed = allowed };
        return null;
    }

    /// <summary>With the service working, the service shows the cover (it survives quitting or killing Waqti). Without
    /// it, or if the service hasn't shown it within a few seconds, the app shows its own.</summary>
    private void KeepFreezeOnScreen(DateTime now)
    {
        if (Engine.Freeze is not { Until: DateTime until } f || FreezeOverlay.IsShowing) return;
        bool serviceShows = ServiceInstalled && (Service.Heartbeat?.FreezeUntil != null || (DateTime.UtcNow - _freezeStarted).TotalSeconds < 8);
        if (!serviceShows) FreezeOverlay.Show(until - now, f.Title, f.Allowed, null);
    }

    /// <summary>«تجميد الجهاز» for some minutes (the allowed programs stay usable).</summary>
    public void FreezeFor(int minutes)
    {
        Settings.FreezeUntil = TrustedClock.Now.AddMinutes(minutes);
        Settings.Save();
        _freezeStarted = DateTime.UtcNow;
        Engine.Freeze = CurrentFreeze(TrustedClock.Now);
        Engine.Tick(TrustedClock.Now);
        KeepFreezeOnScreen(TrustedClock.Now);
    }

    /// <summary>A blocked program was closed: count it and show a calm notice (once per program per 10 seconds,
    /// whether the app or the service closed it).</summary>
    private void NoticeBlocked(string exe)
    {
        var id = AppRules.Id(exe);
        if (_noticed.TryGetValue(id, out var at) && (DateTime.UtcNow - at).TotalSeconds < 10) return;
        _noticed[id] = DateTime.UtcNow;
        var block = Engine.BlockFor(exe);
        Engine.CountAttempt();
        Notifier.Show(L.T("%@ محظور", id), L.T("بواسطة «%@». ركّز، وعُد إليه لاحقًا.", block?.Name ?? ""), NotifyKind.Blocked);
    }

    private void NoticeServiceKills()
    {
        if (Service.Heartbeat?.Kills is not { Count: > 0 } kills) return;
        foreach (var k in kills.Where(k => k.At > _killsSeen)) NoticeBlocked(k.Exe);
        _killsSeen = kills.Max(k => k.At ?? DateTime.MinValue) is var m && m > _killsSeen ? m : _killsSeen;
    }

    /// <summary>Self-heal: while something is locked and the service is not working (task deleted, stopped, outdated),
    /// say so every 10 minutes; the Blocks screen shows its install banner again.</summary>
    private void WarnIfServiceStopped()
    {
        if (!OperatingSystem.IsWindows() || Service.Health == ServiceHealth.Working || !Engine.AnyLockActive) return;
        if ((DateTime.UtcNow - _serviceWarned).TotalMinutes < 10) return;
        _serviceWarned = DateTime.UtcNow;
        Notifier.Show(Service.HealthLabel, L.T("أعد تثبيت خدمة الحظر من شاشة «الحظر» ليبقى القفل فعّالًا حتى لو أُغلق وقتي."), NotifyKind.Blocked);
    }

    /// <summary>Keeps the times up to date without any button (at launch and every 3 hours): fetches the saved source
    /// (yabiladi, MUIS, JAKIM or Aladhan) when PrayerAutoRefresh says so, at most once a day. `force` = «تحديث الآن».</summary>
    public Task AutoRefreshPrayers(bool force = false) => PrayerRefresh.RunAsync(this, force);
}
