using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Waqti.Core;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Platform;

/// <summary>Background work of the tracking side, called from AppState's 2-second tick: the end-of-day and weekly
/// reports (the Mac's DailyReport), «قم وتحرّك قليلًا» (Wellbeing.checkMoveReminder) and postponed calendar events
/// (PlanSlipStore.scan). Never runs in snapshot runs (AppState.Start isn't called there).</summary>
public static class TrackingHost
{
    private static PlanSlipStore? _slips;
    /// <summary>Postponed calendar events (plan-slips.json).</summary>
    public static PlanSlipStore Slips => _slips ??= new PlanSlipStore(Snapshot.Running ? null : Paths.Folder);

    private static DateTime _lastMove = DateTime.MinValue, _lastSlips = DateTime.MinValue;
    private static DateTime? _remindedAt;

    public static void Tick(AppState s)
    {
        var now = DateTime.Now;
        try { CheckReports(s, now); } catch { }
        try { CheckMove(s, now); } catch { }
        if ((now - _lastSlips).TotalSeconds >= 60)
        {
            _lastSlips = now;
            try { ScanSlips(s, now); } catch { }
        }
    }

    // MARK: End-of-day report

    private static void CheckReports(AppState s, DateTime now)
    {
        var st = s.Settings;
        if (!ReportMath.ReportDue(now, st.DayEndMin, st.ReportsSent)) return;
        st.ReportsSent.Add(now.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture));
        if (st.ReportsSent.Count > 30) st.ReportsSent.RemoveRange(0, st.ReportsSent.Count - 30);
        st.Save();
        var from = now.Date.AddMinutes(st.DayStartMin);
        if (st.DailyReportOn) Notifier.Show(L.T("تقرير يومك"), Summary(s, from, now), NotifyKind.Report);
        if (st.WeeklyReportOn && (int)now.DayOfWeek + 1 == st.WeeklyReportDay)
        {
            var line = Summary(s, from.AddDays(-6), now);
            _ = Task.Delay(6000).ContinueWith(_ => Notifier.Show(L.T("تقرير أسبوعك"), line, NotifyKind.Report));
        }
    }

    /// <summary>The report line for [from, to) (the Mac's DailyReport.summary).</summary>
    public static string Summary(AppState s, DateTime from, DateTime to)
    {
        var evs = s.Events(from, to);
        double on = 0, off = 0;
        foreach (var x in s.Focus.Sessions.Where(x => x.Start >= from && x.Start < to))
        {
            var r = FocusRules.Report(x, evs.Where(e => e.End > x.Start && e.Start < x.End).ToList());
            on += r.OnTask; off += r.OffTask;
        }
        int done = s.Tasks.Tasks.Count(t => t.CompletedAt is DateTime c && c >= from && c < to);
        var checks = s.Prayers.Occurrences().Where(o => o.Date >= from && o.Date <= to).Select(o => s.PrayerLog.Check(o, evs, s.Settings.PrayerGrace)).ToList();
        string? well = (to - from).TotalSeconds <= 86_400
            ? Wellbeing.ReportLine(Wellbeing.DayOf(from, evs, s.Settings.DayStartMin, s.Settings.WellbeingBedtime, s.Tracker.IdleThreshold))
            : null;
        var top = ActivitySummary.Applications(evs).FirstOrDefault()?.Title;
        return ReportMath.SummaryLine(ActivitySummary.Total(evs), on, off, done, checks.Count(c => c.Prayed == true), checks.Count,
            Slips.Between(from, to).Count, well, top);
    }

    // MARK: Move reminder

    private static void CheckMove(AppState s, DateTime now)
    {
        var st = s.Settings;
        if (!st.WellbeingMoveReminder || !s.Tracker.IsTracking || s.Tracker.IsAway || (now - _lastMove).TotalSeconds < 60) return;
        _lastMove = now;
        double limit = Math.Max(15, st.WellbeingMoveReminderMinutes) * 60;
        var evs = s.Events(now.AddSeconds(-limit - 3600), now);
        if (Wellbeing.CurrentStretch(evs, now, s.Tracker.IdleThreshold) is not { } cur || cur.Seconds < limit) return;
        if (_remindedAt is DateTime r && cur.Start <= r) return;
        _remindedAt = now;
        Notifier.Show(L.T("قم وتحرّك قليلًا"), L.T("أنت أمام الجهاز منذ %@ بلا استراحة. بضع دقائق من المشي تكفي.", Format.Duration(cur.Seconds)), NotifyKind.Reminder);
    }

    // MARK: Postponed events

    private static void ScanSlips(AppState s, DateTime now)
    {
        if (!s.Calendar.HasFeeds) return;
        var events = s.Calendar.Events(now.AddDays(-3), now.AddDays(30)).Where(e => !e.AllDay && e.Uid.Length > 0).ToList();
        // A repeating event shares one UID: key each occurrence by its day.
        var repeating = events.GroupBy(e => e.FeedId + "|" + e.Uid).Where(g => g.Count() > 1).Select(g => g.Key).ToHashSet();
        var planned = events.Select(e =>
        {
            var k = e.FeedId + "|" + e.Uid;
            return new PlanSlipStore.PlannedEvent(repeating.Contains(k) ? k + "@" + e.Start.ToString("yyyyMMdd", System.Globalization.CultureInfo.InvariantCulture) : k, e.Title, e.Start, e.End);
        }).GroupBy(p => p.Key).Select(g => g.First()).ToList();
        foreach (var slip in Slips.Scan(planned, (a, b) => s.Events(a, b), now))
            Notifier.Show(L.T("أجّلت «%@»", slip.Title), L.T("سُجّل ما فعلته في الوقت الأصلي. الموعد الجديد: %@", Format.RelativeDay(slip.NewStart, true)), NotifyKind.Distraction);
    }
}
