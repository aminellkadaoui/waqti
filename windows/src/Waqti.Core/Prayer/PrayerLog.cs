using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Waqti.Core.Tracking;

namespace Waqti.Core.Prayer;

public enum CheckStatus { OnTime, Late, Stayed, DeviceOff, Upcoming, InWindow }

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

    public bool? Prayed => Manual ?? Status switch
    {
        CheckStatus.OnTime or CheckStatus.Late => true,
        CheckStatus.Stayed => false,
        _ => null,
    };
}

/// <summary>prayer-log.json: {"&lt;occurrence id&gt;": true/false}, shared format with the Mac app.</summary>
public sealed class PrayerLogStore
{
    public int MinAwayMinutes { get; } = 4;
    public Dictionary<string, bool> Manual { get; private set; } = new();
    private readonly string _path;

    public PrayerLogStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "prayer-log.json");
        try { if (File.Exists(_path)) Manual = JsonSerializer.Deserialize<Dictionary<string, bool>>(File.ReadAllText(_path)) ?? new(); }
        catch { }
    }

    public void Set(PrayerOccurrence occ, bool? prayed)
    {
        if (prayed is bool b) Manual[occ.Id] = b; else Manual.Remove(occ.Id);
        try { Paths.WriteAtomic(_path, JsonSerializer.Serialize(Manual)); } catch { }
    }

    public PrayerCheck Check(PrayerOccurrence occ, IReadOnlyList<ActivityEvent> events, int graceMinutes, DateTime? nowOpt = null)
    {
        var now = nowOpt ?? DateTime.Now;
        var grace = TimeSpan.FromMinutes(graceMinutes);
        var windowEnd = occ.Date + grace;
        var c = new PrayerCheck { Occurrence = occ, Manual = Manual.TryGetValue(occ.Id, out var m) ? m : null };
        if (occ.Date > now) return c;
        var evs = events.Where(e => e.End > occ.Date.AddMinutes(-10) && e.Start < windowEnd + grace).OrderBy(e => e.Start).ToList();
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
