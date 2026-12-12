using System;
using System.Collections.Generic;

namespace Waqti.Core;

/// <summary>«يومك والتقارير» and «العافية» settings (the Mac keeps them in UserDefaults: dayStartMin, dayEndMin,
/// weeklyReportDay, dailyReportOn, weeklyReportOn, wellbeing.*).</summary>
public sealed partial class Settings
{
    /// <summary>Minutes after midnight when the day starts (default 06:00).</summary>
    public int DayStartMin { get; set; } = 6 * 60;
    /// <summary>Minutes after midnight when the day ends and the daily report comes (default 21:00).</summary>
    public int DayEndMin { get; set; } = 21 * 60;
    /// <summary>1 = Sunday … 7 = Saturday; 6 = Friday.</summary>
    public int WeeklyReportDay { get; set; } = 6;
    public bool DailyReportOn { get; set; } = true;
    public bool WeeklyReportOn { get; set; } = true;
    /// <summary>Days ("yyyy-MM-dd") whose end-of-day report was already sent.</summary>
    public List<string> ReportsSent { get; set; } = new();

    /// <summary>Bedtime in minutes: computer time after it counts as late-night (default 23:00).</summary>
    public int WellbeingBedtime { get; set; } = 23 * 60;
    /// <summary>Daily movement goal in minutes (default 30).</summary>
    public int WellbeingMoveGoal { get; set; } = 30;
    /// <summary>«قم وتحرّك قليلًا» after a long stretch at the computer (off by default).</summary>
    public bool WellbeingMoveReminder { get; set; }
    public int WellbeingMoveReminderMinutes { get; set; } = 90;
}
