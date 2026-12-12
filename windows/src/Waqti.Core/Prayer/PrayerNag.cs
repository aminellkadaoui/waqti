using System;
using System.Collections.Generic;
using Waqti.Core.Tracking;

namespace Waqti.Core.Prayer;

public enum NagCommand
{
    /// <summary>Nothing to do.</summary>
    None,
    /// <summary>Show the full card again (and play the adhan sound).</summary>
    Show,
    /// <summary>Recorded as prayed on time after «أنا ذاهب الآن» and a real break: say «تقبّل الله».</summary>
    PrayedOnTime,
    /// <summary>The reminder is over (answered, or the prayer's window ended): hide it.</summary>
    Stopped,
}

/// <summary>The rules of the Mac app's PrayerNag, without any UI: at the adhan a reminder that comes back every few
/// minutes until «صلّيت», or until the prayer's on-time window ends (then: not prayed, unless the tracker saw a
/// prayer-length break). «أنا ذاهب الآن» watches the keyboard and mouse: still busy after 90 s → the card comes back
/// ("caught"); idle ≥ 120 s and then active again → prayed on time.</summary>
public sealed class PrayerNagMachine
{
    private readonly PrayerLogStore _log;
    private readonly Func<int> _grace;
    private readonly Func<int> _repeat;

    public PrayerNagMachine(PrayerLogStore log, Func<int> graceMinutes, Func<int> repeatMinutes)
    {
        _log = log; _grace = graceMinutes; _repeat = repeatMinutes;
    }

    public PrayerOccurrence? Current { get; private set; }
    public DateTime NextShow { get; private set; } = DateTime.MaxValue;
    /// <summary>«أنا ذاهب الآن»: when he said he is going.</summary>
    public DateTime? GoingSince { get; private set; }
    /// <summary>The computer really went quiet after «أنا ذاهب الآن».</summary>
    public bool WentAway { get; private set; }
    /// <summary>He said he was going but kept using the mouse.</summary>
    public bool Caught { get; private set; }

    public DateTime? WindowEnd => Current is PrayerOccurrence o ? o.Date.AddMinutes(_grace()) : null;

    /// <summary>Starts reminding about this prayer (called on every tick after the adhan, so it resumes after a restart).
    /// Returns true when the card should be shown now.</summary>
    public bool Start(PrayerOccurrence occ, DateTime now)
    {
        if (Current?.Id == occ.Id || _log.Manual.ContainsKey(occ.Id)) return false;
        if (now >= occ.Date.AddMinutes(_grace())) return false;
        if (Current is PrayerOccurrence cur && cur.Date > occ.Date) return false;   // a newer prayer is already being reminded
        Current = occ;
        GoingSince = null; WentAway = false; Caught = false;
        return true;
    }

    /// <summary>The card was shown: it comes back after the repeat interval.</summary>
    public void Shown(DateTime now) => NextShow = now.AddMinutes(Math.Max(1, _repeat()));

    public void Going(DateTime now)
    {
        GoingSince = now; WentAway = false; Caught = false;
    }

    public void Answer(bool prayed)
    {
        if (Current is PrayerOccurrence o) _log.Set(o, prayed);
        Stop();
    }

    public void Stop()
    {
        Current = null; NextShow = DateTime.MaxValue;
        GoingSince = null; WentAway = false; Caught = false;
    }

    /// <param name="idleSeconds">Seconds since the last keyboard or mouse input.</param>
    /// <param name="events">Recorded activity between two dates (to see whether he left the computer to pray).</param>
    public (NagCommand command, PrayerOccurrence? prayer) Tick(DateTime now, double idleSeconds, Func<DateTime, DateTime, IReadOnlyList<ActivityEvent>> events)
    {
        if (Current is not PrayerOccurrence o || WindowEnd is not DateTime end) return (NagCommand.None, null);
        if (_log.Manual.TryGetValue(o.Id, out var done) && done) { Stop(); return (NagCommand.Stopped, o); }
        if (GoingSince is DateTime g)
        {
            if (!WentAway)
            {
                if (idleSeconds >= 120) WentAway = true;                                     // the computer went quiet: he left
                else if ((now - g).TotalSeconds > 90 && idleSeconds < 20)                    // still using the mouse after saying he left
                {
                    GoingSince = null; Caught = true;
                    return (NagCommand.Show, o);
                }
            }
            else if (idleSeconds < 10)
            {
                // Back at the computer after leaving: the prayer counts as done on time.
                Answer(true);
                return (NagCommand.PrayedOnTime, o);
            }
            return (NagCommand.None, o);
        }
        if (now >= end)
        {
            // Window over without «صلّيت»: a fault, unless the tracker saw a prayer-length break.
            if (!_log.Manual.ContainsKey(o.Id))
            {
                var evs = events(o.Date.AddMinutes(-10), now);
                if (_log.Check(o, evs, _grace(), now).Status != CheckStatus.OnTime) _log.Set(o, false);
            }
            Stop();
            return (NagCommand.Stopped, o);
        }
        return now >= NextShow ? (NagCommand.Show, o) : (NagCommand.None, o);
    }
}
