using System;
using System.Collections.Generic;
using System.Linq;

namespace Waqti.Core.Tracking;

/// <summary>«العافية»: how the day went for the body, from what Waqti already knows and nothing else: time on the PC
/// (tracker events and the gaps between them) and the away entries added by hand. Local only, no medical claims.
/// Port of Wellbeing.swift.</summary>
public static class Wellbeing
{
    /// <summary>Away at least this long = a real break.</summary>
    public const double BreakMinimum = 5 * 60;
    /// <summary>The reference line on the sitting chart: a short break every 90 minutes.</summary>
    public const double SittingLimit = 90 * 60;

    public readonly record struct Stretch(DateTime Start, DateTime End)
    {
        public double Seconds => (End - Start).TotalSeconds;
    }

    /// <summary>Time at the PC (not hand-added entries).</summary>
    public static bool IsComputer(ActivityEvent e) => e.BundleId != ActivityLabels.ManualBundle && e.End > e.Start;

    /// <summary>Continuous stretches at the PC. A gap breaks a stretch when it is a real break: the tracker keeps
    /// recording for `idleCredit` before it notices you left, so a gap of BreakMinimum − idleCredit already means
    /// about BreakMinimum away (at least 1 minute). Hand-added away entries are cut out first.</summary>
    public static List<Stretch> Stretches(IEnumerable<ActivityEvent> events, double idleCredit = 0)
    {
        var all = events.ToList();
        var away = all.Where(e => e.BundleId == ActivityLabels.ManualBundle && e.End > e.Start)
            .Select(e => new Stretch(e.Start, e.End)).OrderBy(s => s.Start).ToList();
        var pieces = new List<Stretch>();
        foreach (var e in all.Where(IsComputer))
        {
            var parts = new List<Stretch> { new(e.Start, e.End) };
            foreach (var a in away.Where(a => a.End > e.Start && a.Start < e.End))
                parts = parts.SelectMany(p =>
                    !(a.End > p.Start && a.Start < p.End) ? new[] { p }
                    : new[] { new Stretch(p.Start, a.Start), new Stretch(a.End, p.End) }.Where(x => x.Seconds > 0).ToArray()).ToList();
            pieces.AddRange(parts);
        }
        pieces.Sort((x, y) => x.Start.CompareTo(y.Start));
        double gap = Math.Max(60, BreakMinimum - idleCredit);
        var outList = new List<Stretch>();
        foreach (var p in pieces)
        {
            if (outList.Count > 0)
            {
                var last = outList[^1];
                if ((p.Start - last.End).TotalSeconds < gap && !away.Any(a => a.Start >= last.End && a.End <= p.Start && a.Seconds > 0))
                {
                    outList[^1] = last with { End = p.End > last.End ? p.End : last.End };
                    continue;
                }
            }
            outList.Add(p);
        }
        return outList;
    }

    public sealed class Day
    {
        public DateTime Date { get; init; }
        public DateTime? First { get; set; }
        public DateTime? Last { get; set; }
        public double Screen { get; set; }
        public List<Stretch> Stretches { get; set; } = new();
        public double Movement { get; set; }
        public double Rest { get; set; }
        public double Sleep { get; set; }
        public int Meals { get; set; }
        public int Prayers { get; set; }
        public double LateNight { get; set; }

        public double Longest => Stretches.Count == 0 ? 0 : Stretches.Max(s => s.Seconds);
        /// <summary>Real breaks between stretches (away ≥ 5 minutes).</summary>
        public int Breaks => Math.Max(0, Stretches.Count - 1);
        public bool HasData => Screen > 0 || Movement + Rest + Sleep > 0 || Meals + Prayers > 0;
    }

    /// <summary>The day `day` as the person's day: from «يبدأ يومي» to the same time the next morning, so screen time
    /// after midnight belongs to the evening before. Late-night = PC time after `bedtime`.</summary>
    public static Day DayOf(DateTime day, IEnumerable<ActivityEvent> events, int dayStart, int bedtime, double idleCredit = 0)
    {
        var d0 = day.Date;
        var from = d0.AddMinutes(dayStart);
        var to = d0.AddDays(1).AddMinutes(dayStart);
        var nightStart = bedtime >= dayStart ? d0.AddMinutes(bedtime) : d0.AddDays(1).AddMinutes(bedtime);
        var inDay = events.Select(e =>
        {
            var a = e.Start > from ? e.Start : from;
            var b = e.End < to ? e.End : to;
            return b > a ? e with { Start = a, End = b } : null;
        }).Where(e => e != null).Select(e => e!).ToList();
        var r = new Day { Date = d0 };
        var comp = inDay.Where(IsComputer).ToList();
        if (comp.Count > 0) { r.First = comp.Min(e => e.Start); r.Last = comp.Max(e => e.End); }
        r.Screen = comp.Sum(e => e.Seconds);
        r.LateNight = comp.Sum(e => Math.Max(0, (e.End - (e.Start > nightStart ? e.Start : nightStart)).TotalSeconds));
        r.Stretches = Stretches(inDay, idleCredit);
        foreach (var e in inDay.Where(e => e.BundleId == ActivityLabels.ManualBundle))
        {
            switch (AwayKinds.Of(e.AppName))
            {
                case AwayKind.Movement: r.Movement += e.Seconds; break;
                case AwayKind.Rest: r.Rest += e.Seconds; break;
                case AwayKind.Sleep: r.Sleep += e.Seconds; break;
                case AwayKind.Food: r.Meals++; break;
                case AwayKind.Prayer: r.Prayers++; break;
            }
        }
        return r;
    }

    /// <summary>Every day that starts inside [start, end) (up to now).</summary>
    public static List<Day> Days(DateTime start, DateTime end, IEnumerable<ActivityEvent> events, int dayStart, int bedtime, double idleCredit = 0, DateTime? now = null)
    {
        var n = now ?? DateTime.Now;
        var list = events.ToList();
        var outList = new List<Day>();
        for (var t = start.Date; t < end && t <= n; t = t.AddDays(1)) outList.Add(DayOf(t, list, dayStart, bedtime, idleCredit));
        return outList;
    }

    /// <summary>"23:00" for minutes after midnight.</summary>
    public static string Clock(int minutes) => $"{minutes / 60 % 24:00}:{minutes % 60:00}";

    /// <summary>Three short, gentle sentences from the data: sitting, movement, late nights.</summary>
    public static List<string> Insights(IReadOnlyList<Day> days, double goal, int bedtime)
    {
        var active = days.Where(d => d.HasData).ToList();
        var outList = new List<string>();
        if (active.Count == 0) return outList;
        bool single = days.Count == 1;
        string D(double s) => Format.Duration(s);
        double longest = active.Max(d => d.Longest);
        if (longest >= SittingLimit)
            outList.Add(single ? L.T("أطول جلوس متواصل اليوم %@. جرّب استراحة قصيرة كل 90 دقيقة.", D(longest))
                               : L.T("أطول جلوس متواصل في هذه الفترة %@. جرّب استراحة قصيرة كل 90 دقيقة.", D(longest)));
        else if (longest > 0)
            outList.Add(L.T("أطول جلوس متواصل %@. تأخذ استراحات بانتظام، أحسنت.", D(longest)));
        if (single)
        {
            var d = active[0];
            if (d.Movement >= goal) outList.Add(L.T("تحركت %@ اليوم وبلغت هدفك.", D(d.Movement)));
            else if (d.Movement > 0) outList.Add(L.T("تحركت %@. بقي %@ لتبلغ هدفك.", D(d.Movement), D(goal - d.Movement)));
            else outList.Add(L.T("لم تسجّل حركة اليوم. اختر «مشي» أو «رياضة» عند عودتك إلى الجهاز."));
        }
        else
        {
            int reached = active.Count(d => d.Movement >= goal);
            outList.Add(active.Any(d => d.Movement > 0)
                ? L.T("بلغت هدف الحركة في %lld من %lld أيام.", reached, active.Count)
                : L.T("لم تسجّل حركة في هذه الفترة. اختر «مشي» أو «رياضة» عند عودتك إلى الجهاز."));
        }
        double late = active.Sum(d => d.LateNight);
        int lateDays = active.Count(d => d.LateNight >= 60);
        if (late >= 60)
            outList.Add(single ? L.T("استخدمت الجهاز %@ بعد %@. جرّب أن تغلقه قبل موعد نومك.", D(late), Clock(bedtime))
                               : L.T("استخدمت الجهاز بعد %@ في %lld من %lld أيام (%@ في المجموع).", Clock(bedtime), lateDays, active.Count, D(late)));
        else outList.Add(L.T("لم تستخدم الجهاز بعد %@. أحسنت.", Clock(bedtime)));
        return outList;
    }

    /// <summary>«حركة 20د · أطول جلوس 1س 40د» for the end-of-day report.</summary>
    public static string? ReportLine(Day d)
    {
        if (d.Screen <= 0) return null;
        var move = d.Movement >= 60 ? Format.Duration(d.Movement) : L.T("%lldد", 0);
        return L.T("حركة %@", move) + " · " + L.T("أطول جلوس %@", Format.Duration(d.Longest));
    }

    /// <summary>The stretch still going on at `now` (its last activity less than 2 minutes ago), if any.</summary>
    public static Stretch? CurrentStretch(IEnumerable<ActivityEvent> events, DateTime now, double idleCredit)
    {
        var s = Stretches(events, idleCredit);
        if (s.Count == 0 || (now - s[^1].End).TotalSeconds >= 120) return null;
        return s[^1];
    }
}
