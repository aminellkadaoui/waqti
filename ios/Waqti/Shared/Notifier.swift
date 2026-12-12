import Foundation
import UserNotifications

/// Local notifications only (no server, no push). iOS allows at most 64 pending requests per app,
/// so prayers are scheduled a few days ahead and rescheduled every time the app opens.
enum Notifier {
    static let prayerPrefix = "prayer-"
    static let focusPrefix = "focus-"

    static var prayerAlertsOn: Bool {
        get { UserDefaults.standard.object(forKey: "prayerAlertsOn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "prayerAlertsOn") }
    }

    /// Same key and default as the Mac (BlockEngine.prepMinutes).
    static var prepMinutes: Int {
        get { UserDefaults.standard.object(forKey: "prayerPrepMinutes") as? Int ?? 5 }
        set { UserDefaults.standard.set(newValue, forKey: "prayerPrepMinutes") }
    }

    static func requestAuthorization(_ done: ((Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            DispatchQueue.main.async { done?(ok) }
        }
    }

    static func status(_ done: @escaping (UNAuthorizationStatus) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { s in DispatchQueue.main.async { done(s.authorizationStatus) } }
    }

    /// Getting ready (prep minutes before) and the adhan itself, for the next days, within iOS's limit.
    static func schedulePrayers(_ prayers: PrayerStore, now: Date = Date()) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(prayerPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard prayerAlertsOn else { return }
            let prep = prepMinutes
            // Keep room for focus-session alerts: 60 prayer notifications at most.
            var budget = 60
            for o in prayers.occurrences() where o.date > now {
                guard budget > 0 else { break }
                let prepDate = o.date.addingTimeInterval(TimeInterval(-prep * 60))
                if prep > 0, prepDate > now {
                    add(id: prayerPrefix + "prep-" + o.id, at: prepDate,
                        title: String(localized: "استعد لصلاة \(o.prayer.localizedName)"),
                        body: String(localized: "الأذان بعد \(prep) دقائق: وقت الوضوء والاستعداد."))
                    budget -= 1
                }
                add(id: prayerPrefix + "adhan-" + o.id, at: o.date,
                    title: String(localized: "حان وقت صلاة \(o.prayer.localizedName)"),
                    body: clockFormatter.string(from: o.date))
                budget -= 1
            }
        }
    }

    static func scheduleFocusEnd(_ s: FocusSession) {
        cancelFocus()
        add(id: focusPrefix + s.id.uuidString, at: s.plannedEnd,
            title: String(localized: "كيف كانت الجلسة؟"),
            body: String(localized: "انتهت جلسة «\(s.title)». افتح وقتي لتقييمها."))
    }

    static func cancelFocus() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(focusPrefix) })
        }
    }

    private static func add(id: String, at date: Date, title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let req = UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
        UNUserNotificationCenter.current().add(req)
    }
}

/// Shows Waqti's notifications as banners even while the app is open.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
