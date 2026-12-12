import Foundation
import SwiftUI

/// Sample data for `-WaqtiDemoCalendar` (simulator screenshots): a few calendars, a realistic
/// week of events around today, and prayer times if none were imported. Never used otherwise.
enum DemoCalendar {
    static let calendars: [CalInfo] = [
        CalInfo(id: "work", title: String(localized: "العمل"), source: "iCloud", color: Color(red: 0.11, green: 0.50, blue: 0.95), editable: true),
        CalInfo(id: "home", title: String(localized: "شخصي"), source: "iCloud", color: Color(red: 0.20, green: 0.75, blue: 0.35), editable: true),
        CalInfo(id: "clients", title: String(localized: "العملاء"), source: "Gmail", color: Color(red: 0.62, green: 0.35, blue: 0.90), editable: true),
        CalInfo(id: "study", title: String(localized: "الدراسة"), source: "Gmail", color: Color(red: 0.95, green: 0.75, blue: 0.10), editable: true),
        CalInfo(id: "birthdays", title: String(localized: "أعياد الميلاد"), source: String(localized: "أخرى"), color: Color(red: 0.55, green: 0.55, blue: 0.60), editable: false),
    ]

    static func events() -> [CalEvent] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        var out: [CalEvent] = []
        func add(_ day: Int, _ h: Double, _ dur: Double, _ title: String, _ c: Int, place: String? = nil, allDay: Bool = false) {
            let d = cal.date(byAdding: .day, value: day, to: today)!
            let start = allDay ? d : d.addingTimeInterval(h * 3600)
            let end = allDay ? cal.date(byAdding: .day, value: max(1, Int(dur)), to: d)! : start.addingTimeInterval(dur * 3600)
            let info = calendars[c]
            let id = "demo-\(out.count)"
            out.append(CalEvent(id: id, eventID: id, title: title, start: start, end: end, allDay: allDay, color: info.color,
                                calendarID: info.id, calendarTitle: info.title, location: place, notes: nil, alarmMinutes: allDay ? nil : 15))
        }
        for day in -45...45 {
            let wd = cal.component(.weekday, from: cal.date(byAdding: .day, value: day, to: today)!)
            if wd != 6 && wd != 7 { add(day, 10, 2.5, String(localized: "مونتاج فيديو العميل"), 0) }
            if day % 3 == 0 { add(day, 14.5, 0.75, String(localized: "مكالمة مع العميل"), 2, place: "Google Meet") }
            if day % 2 == 0 { add(day, 17.25, 1, String(localized: "رياضة"), 1, place: String(localized: "النادي")) }
            if day % 4 == 1 { add(day, 20.5, 1.5, String(localized: "مراجعة البكالوريا"), 3) }
        }
        add(0, 11, 1, String(localized: "اجتماع الفريق"), 2)
        add(0, 8, 0.5, String(localized: "فطور مع العائلة"), 1)
        add(0, 0, 1, String(localized: "تسليم مشروع الإعلان"), 0, allDay: true)
        add(2, 0, 1, String(localized: "عيد ميلاد أحمد"), 4, allDay: true)
        add(5, 0, 3, String(localized: "سفر إلى مراكش"), 1, allDay: true)
        add(1, 9, 1, String(localized: "طبيب الأسنان"), 1, place: String(localized: "عيادة النور"))
        return out
    }

    /// Plausible prayer times for this month and the next (only when none were imported).
    static func prayerMonths() -> [PrayerMonth] {
        let cal = Calendar.current
        let first = cal.date(from: cal.dateComponents([.year, .month], from: .now))!
        return (0..<2).map { i in
            let m = cal.date(byAdding: .month, value: i, to: first)!
            let n = cal.range(of: .day, in: .month, for: m)!.count
            let days = (0..<n).map { k -> PrayerDay in
                let d = cal.date(byAdding: .day, value: k, to: m)!
                let t: [Prayer: ClockTime] = [.fajr: ClockTime(hour: 6, minute: 32), .sunrise: ClockTime(hour: 8, minute: 2),
                                              .dhuhr: ClockTime(hour: 13, minute: 22), .asr: ClockTime(hour: 15, minute: 58),
                                              .maghrib: ClockTime(hour: 18, minute: 30), .isha: ClockTime(hour: 19, minute: 52)]
                return PrayerDay(date: cal.dateComponents([.year, .month, .day], from: d), times: t)
            }
            return PrayerMonth(city: "Casablanca", source: "demo", timeZoneID: TimeZone.current.identifier, days: days, importedAt: .now)
        }
    }

    /// Fills the demo: prayer times and a few marks so every status colour shows.
    static func seed(prayers: PrayerStore, log: PrayerLogStore) {
        guard CalendarStore.demo else { return }
        if prayers.months.isEmpty { prayerMonths().forEach(prayers.add) }
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -3, to: cal.startOfDay(for: .now))!
        for (i, o) in prayers.occurrences().filter({ $0.date >= start && $0.date < .now }).enumerated() where log.manual[o.id] == nil {
            switch i % 5 {
            case 1: log.setLate(o)
            case 3: log.set(o, prayed: false)
            default: log.set(o, prayed: true)
            }
        }
    }
}
