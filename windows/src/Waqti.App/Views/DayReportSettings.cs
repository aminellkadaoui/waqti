using System;
using System.Linq;
using Avalonia.Controls;
using Waqti.Core;

namespace Waqti.App.Views;

/// <summary>Settings › «يومك والتقارير»: when the day starts and ends (the end brings the daily report), the weekly
/// report and its day, bedtime (use after it counts as late-night), the movement goal and the movement reminder.
/// Port of the Mac's DayReportSettings.</summary>
public static class DayReportSettings
{
    private static TimePicker Time(int minutes, Action<int> set)
    {
        var tp = new TimePicker { SelectedTime = TimeSpan.FromMinutes(minutes), ClockIdentifier = "24HourClock", FlowDirection = Avalonia.Media.FlowDirection.LeftToRight };
        tp.SelectedTimeChanged += (_, _) => { if (tp.SelectedTime is TimeSpan t && (int)t.TotalMinutes != minutes) { minutes = (int)t.TotalMinutes; set(minutes); } };
        return tp;
    }

    public static Control?[] Rows(Settings st, Action rerender)
    {
        var days = Enumerable.Range(0, 7).Select(i => L.Culture.DateTimeFormat.GetDayName((DayOfWeek)i)).ToList();
        var after = new[] { 45, 60, 90, 120 };
        return new Control?[]
        {
            Ui.FormRow(L.T("يبدأ يومي"), Time(st.DayStartMin, m => { st.DayStartMin = m; st.Save(); })),
            Ui.FormRow(L.T("ينتهي يومي (ويصلني تقرير اليوم)"), Time(st.DayEndMin, m => { st.DayEndMin = m; st.Save(); })),
            Ui.FormRow(L.T("تقرير يومي في نهاية اليوم"), Ui.Switch(st.DailyReportOn, on => { st.DailyReportOn = on; st.Save(); })),
            Ui.FormRow(L.T("تقرير أسبوعي"), Ui.Switch(st.WeeklyReportOn, on => { st.WeeklyReportOn = on; st.Save(); })),
            Ui.FormRow(L.T("يوم التقرير الأسبوعي"), Ui.Combo(days, Math.Clamp(st.WeeklyReportDay - 1, 0, 6), i => { st.WeeklyReportDay = i + 1; st.Save(); }, 160)),
            Ui.FormRow(L.T("موعد نومي (الاستخدام بعده يُحسب سهرًا)"), Time(st.WellbeingBedtime, m => { st.WellbeingBedtime = m; st.Save(); })),
            Ui.FormRow("", Ui.Stepper(() => L.T("هدف الحركة اليومي: %lld دقيقة", st.WellbeingMoveGoal), st.WellbeingMoveGoal, 10, 180, 5, n => { st.WellbeingMoveGoal = n; st.Save(); })),
            Ui.FormRow(L.T("ذكّرني بالحركة بعد جلوس طويل"), Ui.Switch(st.WellbeingMoveReminder, on => { st.WellbeingMoveReminder = on; st.Save(); rerender(); })),
            st.WellbeingMoveReminder
                ? Ui.FormRow(L.T("ذكّرني بعد"), Ui.Combo(after.Select(m => L.T("%lld دقيقة متواصلة أمام الجهاز", m)).ToList(),
                    Math.Max(0, Array.IndexOf(after, st.WellbeingMoveReminderMinutes)), i => { st.WellbeingMoveReminderMinutes = after[i]; st.Save(); }, 240))
                : null,
        };
    }
}
