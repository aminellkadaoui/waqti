import Foundation

/// When a "day" begins for stats, reports and the activity timeline.
/// Default: at Fajr — staying up past midnight still counts as the same day; the new day starts after Fajr.
/// Days are named by their calendar date ("label" = midnight of that date); the real interval runs Fajr → next Fajr.
enum WorkDay {
    enum Mode: String, CaseIterable, Identifiable {
        case fajr, midnight
        var id: String { rawValue }
        var title: String {
            switch self {
            case .fajr: String(localized: "بعد الفجر")
            case .midnight: String(localized: "منتصف الليل")
            }
        }
    }

    nonisolated(unsafe) static var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: "dayBeginsAt") ?? "") ?? .fajr }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "dayBeginsAt"); changed += 1 }
    }
    /// Bumped whenever the rule or the Fajr table changes, so views can refresh.
    nonisolated(unsafe) static var changed = 0

    /// Fajr minute-of-day per calendar date (midnight), sorted by date. Fed by the app's PrayerStore.
    nonisolated(unsafe) private static var fajr: [(day: Date, minutes: Int)] = []

    static func setFajr(_ times: [Date], calendar cal: Calendar = .current) {
        var seen = Set<Date>()
        fajr = times.sorted().compactMap { t in
            let d = cal.startOfDay(for: t)
            guard seen.insert(d).inserted else { return nil }
            let m = Int(t.timeIntervalSince(d) / 60)
            return (0..<12 * 60).contains(m) ? (d, m) : nil
        }
        changed += 1
    }

    /// Minutes after midnight at which the day of calendar date `day` (a midnight) begins.
    static func startMinutes(_ day: Date, mode: Mode = mode) -> Int {
        guard mode == .fajr, !fajr.isEmpty else { return 0 }
        // Exact day, otherwise the nearest known day (history before the first import, or after the last one).
        var lo = 0, hi = fajr.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if fajr[mid].day < day { lo = mid + 1 } else { hi = mid }
        }
        if fajr[lo].day == day { return fajr[lo].minutes }
        let candidates = [lo - 1, lo].filter { fajr.indices.contains($0) }
        let best = candidates.min { abs(fajr[$0].day.timeIntervalSince(day)) < abs(fajr[$1].day.timeIntervalSince(day)) }!
        return fajr[best].minutes
    }

    /// Real instant at which the day of calendar date `day` begins.
    static func boundary(_ day: Date, mode: Mode = mode, calendar cal: Calendar = .current) -> Date {
        let d = cal.startOfDay(for: day)
        return d.addingTimeInterval(TimeInterval(startMinutes(d, mode: mode) * 60))
    }

    /// The calendar date (midnight) whose day contains `t`: 02:00 before Fajr still belongs to yesterday.
    static func label(_ t: Date, mode: Mode = mode, calendar cal: Calendar = .current) -> Date {
        let d = cal.startOfDay(for: t)
        return t >= boundary(d, mode: mode, calendar: cal) ? d : cal.date(byAdding: .day, value: -1, to: d)!
    }

    /// Fajr → next Fajr for calendar date `day`.
    static func interval(_ day: Date, mode: Mode = mode, calendar cal: Calendar = .current) -> DateInterval {
        let d = cal.startOfDay(for: day)
        return DateInterval(start: boundary(d, mode: mode, calendar: cal),
                            end: boundary(cal.date(byAdding: .day, value: 1, to: d)!, mode: mode, calendar: cal))
    }

    /// Real interval covering the calendar dates [from, to) (both midnights).
    static func span(from: Date, to: Date, mode: Mode = mode, calendar cal: Calendar = .current) -> DateInterval {
        DateInterval(start: boundary(from, mode: mode, calendar: cal), end: max(boundary(from, mode: mode, calendar: cal), boundary(to, mode: mode, calendar: cal)))
    }

    /// The calendar dates a real range covers: first label and the exclusive end label.
    static func labels(of r: DateInterval, mode: Mode = mode, calendar cal: Calendar = .current) -> (from: Date, to: Date) {
        let last = r.end > r.start ? r.end.addingTimeInterval(-0.001) : r.start
        return (label(r.start, mode: mode, calendar: cal), cal.date(byAdding: .day, value: 1, to: label(last, mode: mode, calendar: cal))!)
    }

    static func today(now: Date = .now) -> Date { label(now) }
    static func isToday(_ day: Date, now: Date = .now) -> Bool { Calendar.current.startOfDay(for: day) == label(now) }
}
