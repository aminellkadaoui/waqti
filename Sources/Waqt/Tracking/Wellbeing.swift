import Foundation

/// «العافية»: how the day went for the body, from what Waqti already knows and nothing else:
/// time on the computer (tracker events and the gaps between them) and the away entries added by hand
/// (prayer, walk/sport, rest, sleep/nap, food). Local only; no health data, no HealthKit, no medical claims.
enum Wellbeing {
    // MARK: Settings («يومك والتقارير»)

    /// Bedtime in minutes after midnight: computer time after it counts as late-night (default 23:00).
    static var bedtime: Int { get { UserDefaults.standard.object(forKey: "wellbeing.bedtime") as? Int ?? 23 * 60 } set { UserDefaults.standard.set(newValue, forKey: "wellbeing.bedtime") } }
    /// Daily movement goal in minutes (default 30).
    static var moveGoal: Int { get { UserDefaults.standard.object(forKey: "wellbeing.moveGoal") as? Int ?? 30 } set { UserDefaults.standard.set(newValue, forKey: "wellbeing.moveGoal") } }
    /// «قم وتحرّك قليلًا» after a long stretch at the computer (off by default).
    static var moveReminderOn: Bool { get { UserDefaults.standard.bool(forKey: "wellbeing.moveReminder") } set { UserDefaults.standard.set(newValue, forKey: "wellbeing.moveReminder") } }
    static var moveReminderMinutes: Int { get { UserDefaults.standard.object(forKey: "wellbeing.moveReminderMinutes") as? Int ?? 90 } set { UserDefaults.standard.set(newValue, forKey: "wellbeing.moveReminderMinutes") } }

    /// Away at least this long = a real break.
    static let breakMinimum: TimeInterval = 5 * 60
    /// The reference line on the sitting chart: a short break every 90 minutes.
    static let sittingLimit: TimeInterval = 90 * 60

    // MARK: Stretches

    struct Stretch: Equatable {
        var start: Date
        var end: Date
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Time at the computer (not hand-added entries, not the lock screen).
    static func isComputer(_ e: ActivityEvent) -> Bool {
        e.bundleID != ActivityLabels.manualBundle && !e.bundleID.hasPrefix("com.apple.loginwindow") && e.end > e.start
    }

    /// Continuous stretches at the computer. A gap breaks a stretch when it is a real break:
    /// the tracker keeps recording for `idleCredit` (the away threshold) before it notices you left,
    /// so a gap of `breakMinimum − idleCredit` already means about `breakMinimum` away (at least 1 minute).
    /// Hand-added away entries (`waqt.manual`) are cut out of the computer time first, so a logged absence
    /// always splits the stretch.
    static func stretches(_ events: [ActivityEvent], idleCredit: TimeInterval = 0) -> [Stretch] {
        let away = events.filter { $0.bundleID == ActivityLabels.manualBundle && $0.end > $0.start }
            .map { Stretch(start: $0.start, end: $0.end) }.sorted { $0.start < $1.start }
        var pieces: [Stretch] = []
        for e in events where isComputer(e) {
            var parts = [Stretch(start: e.start, end: e.end)]
            for a in away where a.end > e.start && a.start < e.end {
                parts = parts.flatMap { p -> [Stretch] in
                    guard a.end > p.start, a.start < p.end else { return [p] }
                    return [Stretch(start: p.start, end: a.start), Stretch(start: a.end, end: p.end)].filter { $0.duration > 0 }
                }
            }
            pieces += parts
        }
        pieces.sort { $0.start < $1.start }
        let gap = max(60, breakMinimum - idleCredit)
        var out: [Stretch] = []
        for p in pieces {
            if let last = out.last, p.start.timeIntervalSince(last.end) < gap, !away.contains(where: { $0.start >= last.end && $0.end <= p.start && $0.duration > 0 }) {
                out[out.count - 1].end = max(last.end, p.end)
            } else {
                out.append(p)
            }
        }
        return out
    }

    // MARK: One day

    struct Day: Equatable {
        var day: Date
        var first: Date?
        var last: Date?
        var screen: TimeInterval = 0
        var stretches: [Stretch] = []
        var movement: TimeInterval = 0
        var rest: TimeInterval = 0
        var sleep: TimeInterval = 0
        var meals = 0
        var prayers = 0
        var lateNight: TimeInterval = 0

        var longest: TimeInterval { stretches.map(\.duration).max() ?? 0 }
        /// Real breaks between stretches (away ≥ 5 minutes).
        var breaks: Int { max(0, stretches.count - 1) }
        var hasData: Bool { screen > 0 || movement + rest + sleep > 0 || meals + prayers > 0 }
    }

    /// The day `day` (any time in it) as the person's day: from «يبدأ يومي» to the same time the next morning,
    /// so screen time after midnight belongs to the evening before. Late-night = computer time after `bedtime`.
    static func day(_ day: Date, events: [ActivityEvent], dayStart: Int, bedtime: Int, idleCredit: TimeInterval = 0, calendar cal: Calendar = .current) -> Day {
        let d0 = cal.startOfDay(for: day)
        let from = d0.addingTimeInterval(TimeInterval(dayStart * 60))
        let to = cal.date(byAdding: .day, value: 1, to: d0)!.addingTimeInterval(TimeInterval(dayStart * 60))
        let nightStart = bedtime >= dayStart ? d0.addingTimeInterval(TimeInterval(bedtime * 60))
            : cal.date(byAdding: .day, value: 1, to: d0)!.addingTimeInterval(TimeInterval(bedtime * 60))
        let inDay = events.compactMap { e -> ActivityEvent? in
            let a = max(e.start, from), b = min(e.end, to)
            guard b > a else { return nil }
            var c = e; c.start = a; c.end = b; return c
        }
        var r = Day(day: d0)
        let comp = inDay.filter(isComputer)
        r.first = comp.map(\.start).min()
        r.last = comp.map(\.end).max()
        r.screen = comp.reduce(0) { $0 + $1.duration }
        r.lateNight = comp.reduce(0) { $0 + max(0, $1.end.timeIntervalSince(max($1.start, nightStart))) }
        r.stretches = stretches(inDay, idleCredit: idleCredit)
        for e in inDay where e.bundleID == ActivityLabels.manualBundle {
            switch TimelineBand.awayKind(e.appName) {
            case .movement: r.movement += e.duration
            case .rest: r.rest += e.duration
            case .sleep: r.sleep += e.duration
            case .food: r.meals += 1
            case .prayer: r.prayers += 1
            default: break
            }
        }
        return r
    }

    /// Every day that starts inside `interval` (up to now).
    static func days(in interval: DateInterval, events: [ActivityEvent], dayStart: Int = DailyReport.dayStart, bedtime: Int = Wellbeing.bedtime,
                     idleCredit: TimeInterval = 0, now: Date = Date(), calendar cal: Calendar = .current) -> [Day] {
        var out: [Day] = []
        var t = cal.startOfDay(for: interval.start)
        while t < interval.end, t <= now {
            out.append(day(t, events: events, dayStart: dayStart, bedtime: bedtime, idleCredit: idleCredit, calendar: cal))
            t = cal.date(byAdding: .day, value: 1, to: t)!
        }
        return out
    }

    // MARK: Insights

    /// "23:00" for a bedtime in minutes.
    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60) }

    /// Three short, gentle sentences from the data: sitting, movement, late nights. Never medical advice.
    static func insights(_ days: [Day], goal: TimeInterval = TimeInterval(Wellbeing.moveGoal * 60), bedtime: Int = Wellbeing.bedtime) -> [String] {
        let active = days.filter(\.hasData)
        guard !active.isEmpty else { return [] }
        var out: [String] = []
        let single = days.count == 1
        // 1. Sitting.
        let longest = active.map(\.longest).max() ?? 0
        if longest >= sittingLimit {
            out.append(single ? String(localized: "أطول جلوس متواصل اليوم \(durationText(longest)). جرّب استراحة قصيرة كل 90 دقيقة.")
                       : String(localized: "أطول جلوس متواصل في هذه الفترة \(durationText(longest)). جرّب استراحة قصيرة كل 90 دقيقة."))
        } else if longest > 0 {
            out.append(String(localized: "أطول جلوس متواصل \(durationText(longest)). تأخذ استراحات بانتظام، أحسنت."))
        }
        // 2. Movement.
        if single, let d = active.first {
            if d.movement >= goal { out.append(String(localized: "تحركت \(durationText(d.movement)) اليوم وبلغت هدفك.")) }
            else if d.movement > 0 { out.append(String(localized: "تحركت \(durationText(d.movement)). بقي \(durationText(goal - d.movement)) لتبلغ هدفك.")) }
            else { out.append(String(localized: "لم تسجّل حركة اليوم. اختر «مشي» أو «رياضة» عند عودتك إلى الجهاز.")) }
        } else {
            let reached = active.filter { $0.movement >= goal }.count
            if active.contains(where: { $0.movement > 0 }) { out.append(String(localized: "بلغت هدف الحركة في \(reached) من \(active.count) أيام.")) }
            else { out.append(String(localized: "لم تسجّل حركة في هذه الفترة. اختر «مشي» أو «رياضة» عند عودتك إلى الجهاز.")) }
        }
        // 3. Late night.
        let late = active.reduce(0) { $0 + $1.lateNight }
        let lateDays = active.filter { $0.lateNight >= 60 }.count
        if late >= 60 {
            out.append(single ? String(localized: "استخدمت الجهاز \(durationText(late)) بعد \(clock(bedtime)). جرّب أن تغلقه قبل موعد نومك.")
                       : String(localized: "استخدمت الجهاز بعد \(clock(bedtime)) في \(lateDays) من \(active.count) أيام (\(durationText(late)) في المجموع)."))
        } else {
            out.append(String(localized: "لم تستخدم الجهاز بعد \(clock(bedtime)). أحسنت."))
        }
        return out
    }

    // MARK: Daily report line

    /// «حركة 20د · أطول جلوس 1س 40د» for the end-of-day notification.
    static func reportLine(_ d: Day) -> String? {
        guard d.screen > 0 else { return nil }
        let move = d.movement >= 60 ? durationText(d.movement) : String(localized: "\(0)د")
        return String(localized: "حركة \(move)") + " · " + String(localized: "أطول جلوس \(durationText(d.longest))")
    }

    // MARK: Gentle reminder

    private static var lastCheck = Date.distantPast
    private static var remindedAt: Date?

    /// The stretch still going on at `now` (its last activity less than 2 minutes ago), if any.
    static func currentStretch(_ events: [ActivityEvent], now: Date, idleCredit: TimeInterval) -> Stretch? {
        guard let s = stretches(events, idleCredit: idleCredit).last, now.timeIntervalSince(s.end) < 120 else { return nil }
        return s
    }

    /// Called every few seconds; checks once a minute. One reminder per stretch, through the usual notices
    /// (`Notifier` mutes snapshot runs and uses the app icon).
    static func checkMoveReminder(tracker: ActivityTracker?, now: Date = Date()) {
        guard moveReminderOn, let tracker, tracker.isTracking, !tracker.isAway, now.timeIntervalSince(lastCheck) >= 60 else { return }
        lastCheck = now
        let limit = TimeInterval(moveReminderMinutes * 60)
        guard let evs = try? tracker.db?.events(from: now.addingTimeInterval(-limit - 3600), to: now),
              let s = currentStretch(evs, now: now, idleCredit: tracker.idleThreshold), s.duration >= limit else { return }
        if let r = remindedAt, s.start <= r { return }
        remindedAt = now
        Notifier.show(String(localized: "قم وتحرّك قليلًا"),
                      String(localized: "أنت أمام الجهاز منذ \(durationText(s.duration)) بلا استراحة. بضع دقائق من المشي تكفي."), kind: .reminder)
    }
}
