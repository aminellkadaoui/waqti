using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Waqti.Core.Tracking;

namespace Waqti.Core.Prayer;

public enum CheckStatus { OnTime, Late, Stayed, DeviceOff, Upcoming, InWindow }

/// <summary>How a prayer went: on time, late, or not prayed (the Mac's PrayerMark).</summary>
public enum PrayerMark { OnTime, Late, Missed }

/// <summary>Did you get up to pray on time? The first time you left the computer (a gap with no activity) inside the
/// grace window after the adhan means you went to pray. You can always confirm or correct it yourself.</summary>
public sealed class PrayerCheck
{
    public PrayerOccurrence Occurrence { get; init; }
    public CheckStatus Status { get; set; } = CheckStatus.Upcoming;
    public double Delay { get; set; }
    public double Away { get; set; }
    /// <summary>true = prayed, false = missed (set by the user).</summary>
    public bool? Manual { get; init; }
    public DateTime? LeftAt { get; set; }
    /// <summary>The user said «prayed late» (Manual == true).</summary>
    public bool LateMark { get; init; }

    public bool? Prayed => Manual ?? Status switch
    {
        CheckStatus.OnTime or CheckStatus.Late => true,
        CheckStatus.Stayed => false,
        _ => null,
    };

    /// <summary>The user's own mark, if any.</summary>
    public PrayerMark? Mark => Manual is bool m ? (m ? (LateMark ? PrayerMark.Late : PrayerMark.OnTime) : PrayerMark.Missed) : null;

    /// <summary>What a past prayer shows: the user's mark first, then what the tracker saw. Once the on-time window is
    /// over with nothing seen, it is «missed».</summary>
    public PrayerMark? Shown => Mark ?? Status switch
    {
        CheckStatus.OnTime => PrayerMark.OnTime,
        CheckStatus.Late => PrayerMark.Late,
        CheckStatus.Stayed or CheckStatus.DeviceOff => PrayerMark.Missed,
        _ => null,
    };

    public bool IsOnTime => Shown == PrayerMark.OnTime;
}

/// <summary>prayer-log.json: {"&lt;occurrence id&gt;": true/false}, shared format with the Mac app; prayer-late.json:
/// the ids marked «prayed late» (each also true in prayer-log.json).</summary>
public sealed class PrayerLogStore
{
    public int MinAwayMinutes { get; } = 4;
    public Dictionary<string, bool> Manual { get; private set; } = new();
    public HashSet<string> Late { get; private set; } = new();
    public event Action? Changed;
    private readonly string _path;
    private readonly string _latePath;

    public PrayerLogStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "prayer-log.json");
        _latePath = Path.Combine(folder ?? Paths.Folder, "prayer-late.json");
        try { if (File.Exists(_path)) Manual = JsonSerializer.Deserialize<Dictionary<string, bool>>(File.ReadAllText(_path)) ?? new(); }
        catch { }
        try
        {
            if (File.Exists(_latePath))
                Late = (JsonSerializer.Deserialize<List<string>>(File.ReadAllText(_latePath)) ?? new()).Where(id => Manual.TryGetValue(id, out var v) && v).ToHashSet();
        }
        catch { }
    }

    public void Set(PrayerOccurrence occ, bool? prayed) => Set(occ.Id, prayed is bool b ? (b ? PrayerMark.OnTime : PrayerMark.Missed) : null);

    public void Set(PrayerOccurrence occ, PrayerMark? mark) => Set(occ.Id, mark);

    public void Set(string id, PrayerMark? mark)
    {
        if (mark is PrayerMark m) Manual[id] = m != PrayerMark.Missed; else Manual.Remove(id);
        bool wasLate = Late.Contains(id);
        if (mark == PrayerMark.Late) Late.Add(id); else Late.Remove(id);
        try { Paths.WriteAtomic(_path, JsonSerializer.Serialize(Manual)); } catch { }
        if (wasLate != Late.Contains(id))
            try { Paths.WriteAtomic(_latePath, JsonSerializer.Serialize(Late.OrderBy(x => x, StringComparer.Ordinal).ToList())); } catch { }
        Changed?.Invoke();
    }

    /// <summary>The user's own mark for an occurrence id.</summary>
    public PrayerMark? MarkFor(string id) => Manual.TryGetValue(id, out var v) ? (v ? (Late.Contains(id) ? PrayerMark.Late : PrayerMark.OnTime) : PrayerMark.Missed) : null;

    /// <summary>A hand-added away entry («ماذا فعلت أثناء غيابك؟») that was a prayer or wudu (the Mac's
    /// TimelineBand.awayKind == .prayer): Arabic words match anywhere, Latin words at a word start.</summary>
    public static bool IsPrayerEntry(ActivityEvent e)
    {
        if (e.BundleId != "waqt.manual") return false;
        var t = e.AppName.ToLowerInvariant();
        if (t.Contains("صلا") || t.Contains("وضوء")) return true;
        var words = System.Text.RegularExpressions.Regex.Split(t, @"[^\p{L}]+").Where(w => w.Length > 0);
        var latin = new[] { "pray", "salat", "rezar", "prière", "priere", "oración", "oracion" };
        return words.Any(w => latin.Any(k => w.StartsWith(k, StringComparison.Ordinal)));
    }

    public PrayerCheck Check(PrayerOccurrence occ, IReadOnlyList<ActivityEvent> events, int graceMinutes, DateTime? nowOpt = null)
    {
        var now = nowOpt ?? DateTime.Now;
        var grace = TimeSpan.FromMinutes(graceMinutes);
        var windowEnd = occ.Date + grace;
        var c = new PrayerCheck { Occurrence = occ, Manual = Manual.TryGetValue(occ.Id, out var m) ? m : null, LateMark = Late.Contains(occ.Id) };
        if (occ.Date > now) return c;
        var evs = events.Where(e => e.End > occ.Date.AddMinutes(-10) && e.Start < windowEnd + grace).OrderBy(e => e.Start).ToList();
        // A prayer/wudu entry added by hand after the adhan counts like a detected break.
        if (evs.FirstOrDefault(e => e.End > occ.Date && IsPrayerEntry(e)) is ActivityEvent pe)
        {
            c.Delay = Math.Max(0, (pe.Start - occ.Date).TotalSeconds);
            c.LeftAt = pe.Start > occ.Date ? pe.Start : occ.Date;
            c.Away = (pe.End - c.LeftAt.Value).TotalSeconds;
            c.Status = pe.Start <= windowEnd ? CheckStatus.OnTime : CheckStatus.Late;
            return c;
        }
        if (evs.Count == 0) { c.Status = now < windowEnd ? CheckStatus.InWindow : CheckStatus.DeviceOff; return c; }
        var cursor = occ.Date > evs[0].Start ? occ.Date : evs[0].Start;
        var minAway = TimeSpan.FromMinutes(MinAwayMinutes);
        foreach (var e in evs.Where(e => e.End > occ.Date))
        {
            if (e.End <= cursor) continue;
            if (e.Start - cursor >= minAway)
            {
                c.LeftAt = cursor;
                c.Delay = Math.Max(0, (cursor - occ.Date).TotalSeconds);
                c.Away = (e.Start - cursor).TotalSeconds;
                c.Status = cursor <= windowEnd ? CheckStatus.OnTime : CheckStatus.Late;
                return c;
            }
            if (e.End > cursor) cursor = e.End;
        }
        // Still away now (no activity since cursor)?
        if (now - cursor >= minAway)
        {
            c.LeftAt = cursor;
            c.Delay = Math.Max(0, (cursor - occ.Date).TotalSeconds);
            c.Away = (now - cursor).TotalSeconds;
            c.Status = cursor <= windowEnd ? CheckStatus.OnTime : CheckStatus.Late;
            return c;
        }
        c.Status = now < windowEnd ? CheckStatus.InWindow : CheckStatus.Stayed;
        return c;
    }
}
