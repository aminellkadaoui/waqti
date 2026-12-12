using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.Core.Blocking;

/// <summary>Keeps the block lists (blocks.json) and decides which ones are on. The Windows layer calls Tick()
/// every 2 seconds, closes blocked apps and lets the elevated task write the hosts file from blocker-state.json.</summary>
public sealed class BlockEngine
{
    public List<BlockList> Blocks { get; private set; } = new();
    /// <summary>Blocks on right now (enabled, in schedule, not in a break or prayer pause), plus a focus session's block.</summary>
    public List<BlockList> Active { get; private set; } = new();
    /// <summary>Set by FocusStore while a focus session that blocks distractions is running.</summary>
    public BlockList? SessionBlock { get; set; }
    public int AttemptsToday { get; private set; }
    public event Action? Changed;

    private readonly string _folder;
    private readonly Settings _settings;
    public Func<IReadOnlyList<PrayerOccurrence>>? Prayers { get; set; }
    public Func<DateTime, DateTime, IReadOnlyList<ActivityEvent>>? Activity { get; set; }
    /// <summary>Calendar events now ± 1 day: (calendar id, start, end).</summary>
    public Func<IReadOnlyList<(string calendarId, DateTime start, DateTime end)>>? CalendarEvents { get; set; }

    public BlockEngine(Settings settings, string? folder = null)
    {
        _settings = settings;
        _folder = folder ?? Paths.Folder;
        Blocks = AppleJson.Load<List<BlockList>>(Path.Combine(_folder, "blocks.json")) ?? new();
        AttemptsToday = _settings.AttemptsFor(DateTime.Today);
    }

    public static string StatePath => Paths.File("blocker-state.json");

    public void Save()
    {
        AppleJson.Save(Path.Combine(_folder, "blocks.json"), Blocks);
        Changed?.Invoke();
    }

    public void Update(Guid id, Action<BlockList> change)
    {
        var b = Blocks.FirstOrDefault(x => x.Id == id);
        if (b == null) return;
        change(b);
        Save();
    }

    // MARK: Decide

    public static int Weekday(DateTime d) => (int)d.DayOfWeek + 1;

    public bool IsOn(BlockList b, DateTime now)
    {
        if (!b.Enabled || !InSchedule(b, now)) return false;
        if (InBreak(b, now)) return false;
        if (b.PrayerPauseMinutes > 0 && Prayers != null)
        {
            var last = Prayers().LastOrDefault(p => p.Date <= now);
            if (last.City != null && now < last.Date.AddMinutes(b.PrayerPauseMinutes)) return false;
        }
        return true;
    }

    private IEnumerable<(string calendarId, DateTime start, DateTime end)> LiveEvents =>
        CalendarEvents?.Invoke() ?? Array.Empty<(string, DateTime, DateTime)>();

    public bool InSchedule(BlockList b, DateTime now)
    {
        switch (b.Schedule.Mode)
        {
            case ScheduleMode.Always: return true;
            case ScheduleMode.Weekly:
                int w = Weekday(now), m = now.Hour * 60 + now.Minute;
                return b.Schedule.Slots.Any(s => s.Contains(w, m));
            default:
                return LiveEvents.Any(e => b.Schedule.CalendarIds.Contains(e.calendarId) && e.start <= now && now < e.end);
        }
    }

    /// <summary>Start of the current scheduled stretch, for Pomodoro counting.</summary>
    private DateTime PeriodStart(BlockList b, DateTime now)
    {
        switch (b.Schedule.Mode)
        {
            case ScheduleMode.Always: return now.Date;
            case ScheduleMode.Weekly:
                int w = Weekday(now), m = now.Hour * 60 + now.Minute;
                var s = b.Schedule.Slots.FirstOrDefault(x => x.Contains(w, m))?.Start ?? 0;
                return now.Date.AddMinutes(s);
            default:
                var starts = LiveEvents.Where(e => b.Schedule.CalendarIds.Contains(e.calendarId) && e.start <= now && now < e.end).Select(e => e.start).ToList();
                return starts.Count > 0 ? starts.Min() : now;
        }
    }

    public bool InBreak(BlockList b, DateTime now)
    {
        switch (b.BreakRule.Kind)
        {
            case BreakKind.None: return false;
            case BreakKind.Pomodoro:
                double cycle = (b.BreakRule.WorkMinutes + b.BreakRule.RestMinutes) * 60.0;
                if (cycle <= 0) return false;
                double t = (now - PeriodStart(b, now)).TotalSeconds % cycle;
                return t >= b.BreakRule.WorkMinutes * 60.0;
            default:
                if (Activity == null) return false;
                var used = Activity(now.Date, now).Where(e =>
                    b.Apps.Any(a => a.BundleId == e.BundleId) ||
                    (e.Domain is string d && b.Sites.Any(s => Sites.Matches(s, d, e.Url)))).Sum(e => e.Seconds);
                return used < b.BreakRule.AllowanceMinutes * 60.0;
        }
    }

    /// <summary>When the current Pomodoro work or rest stretch ends (for the tray menu).</summary>
    public DateTime? NextChange(BlockList b, DateTime now)
    {
        if (b.BreakRule.Kind != BreakKind.Pomodoro) return null;
        double work = b.BreakRule.WorkMinutes * 60.0, cycle = work + b.BreakRule.RestMinutes * 60.0;
        if (cycle <= 0) return null;
        double t = (now - PeriodStart(b, now)).TotalSeconds % cycle;
        return now.AddSeconds(t < work ? work - t : cycle - t);
    }

    // MARK: Tick

    private DateTime _attemptsDay = DateTime.Today;
    private string? _lastState;

    /// <summary>Recomputes the active blocks and writes blocker-state.json when it changes.</summary>
    public void Tick(DateTime now)
    {
        if (now.Date != _attemptsDay) { _attemptsDay = now.Date; AttemptsToday = 0; }
        ApplyScheduledOffs(now);
        var active = Blocks.Where(b => IsOn(b, now)).ToList();
        if (SessionBlock != null) active.Add(SessionBlock);
        bool changed = active.Count != Active.Count || active.Zip(Active).Any(p => p.First.Id != p.Second.Id);
        Active = active;
        WriteState(now);
        if (changed) Changed?.Invoke();
    }

    /// <summary>The block that closes this app, if any.</summary>
    public BlockList? BlockFor(string bundleId) =>
        Active.FirstOrDefault(b => b.Apps.Any(a => string.Equals(a.BundleId, bundleId, StringComparison.OrdinalIgnoreCase)));

    public void CountAttempt()
    {
        AttemptsToday++;
        _settings.SetAttempts(DateTime.Today, AttemptsToday);
    }

    /// <summary>Websites to block now, for the blocker task. Locked blocks are "sticky": the task keeps them blocked
    /// until the lock's end even if this file is edited or deleted.</summary>
    private void WriteState(DateTime now)
    {
        var entries = new List<BlockerState.Entry>();
        foreach (var b in Active)
        {
            DateTime? sticky = b.Lock.Kind == LockKind.Timer ? b.Lock.Until : null;
            foreach (var s in b.Sites) entries.Add(new BlockerState.Entry { Site = s, Until = sticky });
        }
        entries = entries.OrderBy(e => e.Site, StringComparer.Ordinal).ToList();
        var key = string.Join("|", entries.Select(e => e.Site + "@" + e.Until?.Ticks));
        if (key == _lastState) return;
        _lastState = key;
        try { Paths.WriteAtomic(StatePath, new BlockerState { Updated = now, Entries = entries }.Serialize()); } catch { }
    }

    // MARK: Editing with locks

    public LockCheck LockStateOf(BlockList b) => b.Enabled ? LockCheck.Check(b.Lock) : LockCheck.Free;

    /// <summary>Quick focus: one block «تركيز سريع» with everything from the other blocks, locked with a timer.</summary>
    public void StartQuickFocus(int minutes)
    {
        var until = DateTime.Now.AddMinutes(minutes);
        var b = Blocks.FirstOrDefault(BlockList.IsQuickFocus);
        bool isNew = b == null;
        b ??= BlockList.New(BlockList.QuickFocusName);
        b.Name = BlockList.QuickFocusName;
        var others = Blocks.Where(x => !BlockList.IsQuickFocus(x)).ToList();
        var sites = others.SelectMany(x => x.Sites).ToHashSet();
        if (sites.Count == 0) foreach (var s in SiteCategories.All[0].sites.Concat(SiteCategories.All[1].sites)) sites.Add(s);
        b.Sites = sites.OrderBy(s => s, StringComparer.Ordinal).ToList();
        b.Apps = others.SelectMany(x => x.Apps).GroupBy(a => a.BundleId).Select(g => g.First()).ToList();
        b.Schedule = new BlockSchedule();
        b.BreakRule = new BreakRule();
        b.Lock = new BlockLock { Kind = LockKind.Timer, Until = until, LockedAt = DateTime.Now };
        b.Enabled = true;
        if (isNew) Blocks.Add(b);
        _settings.OffAt[b.Id.ToString("D").ToUpperInvariant()] = until;
        _settings.Save();
        Save();
        Tick(DateTime.Now);
    }

    private void ApplyScheduledOffs(DateTime now)
    {
        bool any = false;
        foreach (var b in Blocks)
        {
            var key = b.Id.ToString("D").ToUpperInvariant();
            if (_settings.OffAt.TryGetValue(key, out var d) && now >= d)
            {
                b.Enabled = false;
                b.Lock = new BlockLock();
                _settings.OffAt.Remove(key);
                any = true;
            }
        }
        if (any) { _settings.Save(); Save(); }
    }

    public void RequestDelayUnlock(Guid id) => Update(id, b => b.Lock.UnlockRequestedAt = DateTime.Now);
}
