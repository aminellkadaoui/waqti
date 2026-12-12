import Foundation

/// End-of-day and weekly summaries sent as notifications.
/// The person sets when the day starts and ends, and which day gets the weekly report (Friday by default).
enum DailyReport {
    static var dayStart: Int { get { UserDefaults.standard.object(forKey: "dayStartMin") as? Int ?? 6 * 60 } set { UserDefaults.standard.set(newValue, forKey: "dayStartMin") } }
    static var dayEnd: Int { get { UserDefaults.standard.object(forKey: "dayEndMin") as? Int ?? 21 * 60 } set { UserDefaults.standard.set(newValue, forKey: "dayEndMin") } }
    /// 1 = Sunday … 7 = Saturday; 6 = Friday.
    static var weeklyDay: Int { get { UserDefaults.standard.object(forKey: "weeklyReportDay") as? Int ?? 6 } set { UserDefaults.standard.set(newValue, forKey: "weeklyReportDay") } }
    static var dailyOn: Bool { get { UserDefaults.standard.object(forKey: "dailyReportOn") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "dailyReportOn") } }
    static var weeklyOn: Bool { get { UserDefaults.standard.object(forKey: "weeklyReportOn") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "weeklyReportOn") } }

    /// Called every few seconds; sends each report once.
    static func check(tracker: ActivityTracker?, focus: FocusStore?, tasks: TaskStore?, prayers: PrayerStore?, now: Date = Date()) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let minute = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        guard minute >= dayEnd, minute < dayEnd + 30 else { return }
        let key = "reportSent-" + ISO8601DateFormatter().string(from: today)
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)

        let from = today.addingTimeInterval(TimeInterval(dayStart * 60))
        if dailyOn {
            let line = summary(from: from, to: now, tracker: tracker, focus: focus, tasks: tasks, prayers: prayers)
            Notifier.show(String(localized: "تقرير يومك"), line, kind: .report)
        }
        if weeklyOn, cal.component(.weekday, from: now) == weeklyDay {
            let weekFrom = cal.date(byAdding: .day, value: -6, to: from)!
            let line = summary(from: weekFrom, to: now, tracker: tracker, focus: focus, tasks: tasks, prayers: prayers)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { Notifier.show(String(localized: "تقرير أسبوعك"), line, kind: .report) }
        }
    }

    static func summary(from: Date, to: Date, tracker: ActivityTracker?, focus: FocusStore?, tasks: TaskStore?, prayers: PrayerStore?) -> String {
        let evs = (try? tracker?.db?.events(from: from, to: to)) ?? []
        var on = 0.0, off = 0.0
        for s in (focus?.sessions ?? []) where s.start >= from && s.start < to {
            let r = FocusRules.report(s, events: evs.filter { $0.end > s.start && $0.start < s.end })
            on += r.onTask; off += r.offTask
        }
        let done = tasks?.tasks.filter { t in t.completedAt.map { $0 >= from && $0 < to } ?? false }.count ?? 0
        let log = PrayerLogStore()
        let checks = (prayers?.occurrences() ?? []).filter { $0.date >= from && $0.date <= to }.map { log.check($0, events: evs) }
        let prayed = checks.filter { $0.prayed == true }.count
        var parts = [String(localized: "على الجهاز \(durationText(ActivitySummary.total(evs)))")]
        if on + off > 0 { parts.append(String(localized: "تركيز \(Int(on / (on + off) * 100))%")) }
        parts.append(String(localized: "مهام منجزة \(done)"))
        if !checks.isEmpty { parts.append(String(localized: "صلوات \(prayed)/\(checks.count)")) }
        let slips = PlanSlipStore().slips(from: from, to: to)
        if !slips.isEmpty { parts.append(String(localized: "تأجيلات \(slips.count)")) }
        // «حركة 20د · أطول جلوس 1س 40د» for one day (the weekly report keeps its own totals).
        if to.timeIntervalSince(from) <= 86_400,
           let w = Wellbeing.reportLine(Wellbeing.day(from, events: evs, dayStart: dayStart, bedtime: Wellbeing.bedtime, idleCredit: tracker?.idleThreshold ?? 0)) {
            parts.append(w)
        }
        if let top = ActivitySummary.applications(evs).first { parts.append(String(localized: "الأكثر: \(top.title)")) }
        return parts.joined(separator: " · ")
    }
}
