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
        _saved = Blocks.Select(b => b.Clone()).ToList();
        FreezePlan = AppleJson.Load<FreezePlan>(Path.Combine(_folder, "freeze.json")) ?? new();
        AttemptsToday = _settings.AttemptsFor(DateTime.Today);
    }

    /// <summary>Where blocker-state.json goes (tests use their own folder).</summary>
    public string StateFile => _folder == Paths.Folder ? StatePath : Path.Combine(_folder, "blocker-state.json");

    public static string StatePath => Paths.File("blocker-state.json");

    // MARK: Saving, with the locks enforced here (not only in the screens)

    private List<BlockList> _saved;
    private readonly Dictionary<Guid, DateTime> _unlockedAt = new();
    /// <summary>Set when the last Save had to undo a change to a locked block (the reason to show), else null.</summary>
    public string? LastRefusal { get; private set; }

    /// <summary>Saves blocks.json. A change that loosens a locked block (delete, switch off, remove sites or programs,
    /// shorten the timer, …) is undone first, unless the lock was opened (random text typed, delay over, inside the
    /// range, after a restart).</summary>
    public void Save()
    {
        LastRefusal = null;
        // A restart lock set during this start-up remembers which start-up it was (a clock change can't fake a restart).
        var boot = LockCheck.BootSession();
        foreach (var b in Blocks.Where(b => b.Lock.Kind == LockKind.Restart && b.Lock.LockedBoot == null && b.Lock.LockedAt is DateTime at && at > LockCheck.BootTime()))
            if (boot.Length > 0) b.Lock.LockedBoot = boot;
        foreach (var old in _saved)
        {
            if (!old.Enabled || IsUnlocked(old.Id)) continue;
            var check = LockCheck.Check(old.Lock);
            if (check.State == LockState.Free) continue;
            var next = Blocks.FirstOrDefault(b => b.Id == old.Id);
            if (!LockGuard.IsLoosening(old, next)) continue;
            var restored = LockGuard.Restore(old, next);
            int i = next == null ? -1 : Blocks.IndexOf(next);
            if (i >= 0) Blocks[i] = restored; else Blocks.Add(restored);
            LastRefusal = check.State == LockState.NeedsText
                ? L.T("«%@» مقفل. اكتب النص العشوائي أولًا.", old.Name)
                : L.T("«%@» مقفل. %@", old.Name, check.Reason);
        }
        AppleJson.Save(Path.Combine(_folder, "blocks.json"), Blocks);
        _saved = Blocks.Select(b => b.Clone()).ToList();
        Changed?.Invoke();
    }

    /// <summary>Call after the random-text challenge was typed correctly: the block can be changed for 10 minutes.</summary>
    public void MarkUnlocked(Guid id) => _unlockedAt[id] = TrustedClock.Now;

    public bool IsUnlocked(Guid id) => _unlockedAt.TryGetValue(id, out var at) && TrustedClock.Now - at < TimeSpan.FromMinutes(10);

    /// <summary>Can this block be loosened now? Free, or the lock state to show.</summary>
    public LockCheck EditCheck(BlockList b) => IsUnlocked(b.Id) ? LockCheck.Free : LockStateOf(b);

    /// <summary>Deletes a block unless its lock holds. Returns the lock state (Free = deleted).</summary>
    public LockCheck TryDelete(Guid id)
    {
        var b = Blocks.FirstOrDefault(x => x.Id == id);
        if (b == null) return LockCheck.Free;
        var c = EditCheck(b);
        if (c.State != LockState.Free) return c;
        Blocks.RemoveAll(x => x.Id == id);
        Save();
        return LockCheck.Free;
    }

    /// <summary>Switching on is always allowed (and starts a restart lock); switching off needs the lock to be free.</summary>
    public LockCheck TrySetEnabled(Guid id, bool on)
    {
        var b = Blocks.FirstOrDefault(x => x.Id == id);
        if (b == null) return LockCheck.Free;
        if (on)
        {
            b.Enabled = true;
            if (b.Lock.Kind != LockKind.None) { b.Lock.LockedAt = TrustedClock.Now; b.Lock.LockedBoot = null; }
        }
        else
        {
            var c = EditCheck(b);
            if (c.State != LockState.Free) return c;
            b.Enabled = false;
            b.Lock.UnlockRequestedAt = null;
            _unlockedAt.Remove(id);
        }
        Save();
        Tick(TrustedClock.Now);
        return LockCheck.Free;
    }

    /// <summary>True while any switched-on block is locked or the PC is frozen: the blocking service can't be removed.</summary>
    public bool AnyLockActive =>
        Blocks.Any(b => b.Enabled && LockStateOf(b).State != LockState.Free) || (Freeze?.Until is DateTime f && f > TrustedClock.Now);

    // MARK: Freeze («تجميد الجهاز»)

    /// <summary>«تجميد الجهاز» schedule and allowed programs (freeze.json, same layout as the Mac).</summary>
    public FreezePlan FreezePlan { get; private set; } = new();

    public void SaveFreezePlan(FreezePlan plan)
    {
        FreezePlan = plan;
        AppleJson.Save(Path.Combine(_folder, "freeze.json"), plan);
        Changed?.Invoke();
    }

    /// <summary>The PC freeze in force (set by the app from its settings), written for the service so it holds even when
    /// Waqti is closed or killed.</summary>
    public BlockerState.FreezeEntry? Freeze { get; set; }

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
    private DateTime _lastWrite;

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
        Active.FirstOrDefault(b => b.Apps.Any(a => AppRules.Matches(a.BundleId, Path.GetFileNameWithoutExtension(bundleId), bundleId.Contains('\\') ? bundleId : null, null)
                                                   || string.Equals(a.BundleId, bundleId, StringComparison.OrdinalIgnoreCase)));

    /// <summary>The active block with a keyword in this window or page title, and the keyword.</summary>
    public (BlockList block, string keyword)? KeywordIn(string? title)
    {
        if (string.IsNullOrWhiteSpace(title)) return null;
        foreach (var b in Active)
            foreach (var k in b.Keywords ?? new())
                if (k.Trim().Length > 0 && title.Contains(k.Trim(), StringComparison.CurrentCultureIgnoreCase)) return (b, k.Trim());
        return null;
    }

    public void CountAttempt()
    {
        if (DateTime.Today != _attemptsDay) { _attemptsDay = DateTime.Today; AttemptsToday = 0; }
        AttemptsToday++;
        _settings.SetAttempts(DateTime.Today, AttemptsToday);
    }

    /// <summary>What the blocker service must enforce now. Each item carries how long the service keeps it by itself
    /// (until the timer ends, until a restart, or while locked), so quitting Waqti or deleting this file doesn't lift a lock.</summary>
    public BlockerState BuildState(DateTime now)
    {
        var entries = new Dictionary<string, BlockerState.Entry>(StringComparer.Ordinal);
        var apps = new Dictionary<string, BlockerState.AppEntry>(StringComparer.OrdinalIgnoreCase);
        BlockerState.InternetEntry? internet = null;
        foreach (var b in Active)
        {
            var (until, reboot, locked) = HoldOf(b, now);
            foreach (var s in b.Sites.Where(s => s != "*"))
                entries[s] = Stronger(entries.GetValueOrDefault(s) ?? new BlockerState.Entry { Site = s }, until, reboot, locked);
            foreach (var a in b.Apps.Where(a => !string.IsNullOrWhiteSpace(a.BundleId)))
                apps[a.BundleId] = Stronger(apps.GetValueOrDefault(a.BundleId) ?? new BlockerState.AppEntry { Exe = a.BundleId }, until, reboot, locked);
            if (b.BlocksAllWeb)
            {
                var allow = b.Exceptions.Select(e => e.Split('/')[0]).Where(e => e.Length > 0);
                if (internet == null) internet = new BlockerState.InternetEntry { Allow = allow.Distinct().ToList() };
                else internet.Allow = internet.Allow.Intersect(allow).ToList();   // two internet blocks: only what both allow
                Stronger(internet, until, reboot, locked);
            }
        }
        var freeze = Freeze is { Until: DateTime fu } f && fu > now ? f : null;
        return new BlockerState
        {
            Updated = now,
            Entries = entries.Values.OrderBy(e => e.Site, StringComparer.Ordinal).ToList(),
            Apps = apps.Count > 0 ? apps.Values.OrderBy(a => a.Exe, StringComparer.Ordinal).ToList() : null,
            Internet = internet,
            Freeze = freeze,
        };
    }

    private (DateTime? until, bool reboot, bool locked) HoldOf(BlockList b, DateTime now)
    {
        if (b.Lock.Kind == LockKind.None || LockCheck.Check(b.Lock, now).State == LockState.Free) return (null, false, false);
        return b.Lock.Kind switch
        {
            LockKind.Timer => (b.Lock.Until, false, false),
            LockKind.Restart => (null, true, false),
            _ => (null, false, true),
        };
    }

    private static T Stronger<T>(T e, DateTime? until, bool reboot, bool locked) where T : BlockerState.IHold
    {
        if (until is DateTime u && (e.Until == null || u > e.Until)) e.Until = u;
        if (reboot) e.UntilReboot = true;
        if (locked) e.Locked = true;
        return e;
    }

    /// <summary>Writes blocker-state.json when it changes, and again every minute or when the file went missing.</summary>
    private void WriteState(DateTime now)
    {
        var st = BuildState(now);
        var key = string.Join("|", st.Entries.Select(e => $"{e.Site}@{e.Until?.Ticks}{e.UntilReboot}{e.Locked}"))
                  + "#" + string.Join("|", (st.Apps ?? new()).Select(a => $"{a.Exe}@{a.Until?.Ticks}{a.UntilReboot}{a.Locked}"))
                  + "#" + (st.Internet == null ? "" : string.Join(",", st.Internet.Allow) + st.Internet.Until?.Ticks + st.Internet.UntilReboot + st.Internet.Locked)
                  + "#" + st.Freeze?.Until?.Ticks + string.Join(",", st.Freeze?.Allowed ?? new());
        if (key == _lastState && (DateTime.UtcNow - _lastWrite).TotalSeconds < 60 && File.Exists(StateFile)) return;
        try
        {
            Paths.WriteAtomic(StateFile, st.Serialize());
            _lastState = key;
            _lastWrite = DateTime.UtcNow;
        }
        catch { /* retried at the next tick */ }
    }

    // MARK: Editing with locks

    public LockCheck LockStateOf(BlockList b) => b.Enabled ? LockCheck.Check(b.Lock) : LockCheck.Free;

    /// <summary>Quick focus: one block «تركيز سريع» with everything from the other blocks, locked with a timer.</summary>
    public void StartQuickFocus(int minutes)
    {
        var until = TrustedClock.Now.AddMinutes(minutes);
        var b = Blocks.FirstOrDefault(BlockList.IsQuickFocus);
        bool isNew = b == null;
        b ??= BlockList.New(BlockList.QuickFocusName);
        // A shorter quick focus can't cut a running one short.
        if (b.Enabled && b.Lock.Kind == LockKind.Timer && b.Lock.Until is DateTime cur && cur > until) until = cur;
        b.Name = BlockList.QuickFocusName;
        var others = Blocks.Where(x => !BlockList.IsQuickFocus(x)).ToList();
        var sites = others.SelectMany(x => x.Sites).ToHashSet();
        if (sites.Count == 0) foreach (var s in SiteCategories.All[0].sites.Concat(SiteCategories.All[1].sites)) sites.Add(s);
        b.Sites = sites.OrderBy(s => s, StringComparer.Ordinal).ToList();
        b.Apps = others.SelectMany(x => x.Apps).GroupBy(a => a.BundleId).Select(g => g.First()).ToList();
        b.Schedule = new BlockSchedule();
        b.BreakRule = new BreakRule();
        b.Lock = new BlockLock { Kind = LockKind.Timer, Until = until, LockedAt = TrustedClock.Now };
        b.Enabled = true;
        if (isNew) Blocks.Add(b);
        _settings.OffAt[b.Id.ToString("D").ToUpperInvariant()] = until;
        _settings.Save();
        Save();
        Tick(TrustedClock.Now);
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

    public void RequestDelayUnlock(Guid id) => Update(id, b => b.Lock.UnlockRequestedAt = TrustedClock.Now);
}
