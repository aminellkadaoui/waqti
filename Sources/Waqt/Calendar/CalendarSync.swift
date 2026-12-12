import EventKit
import Foundation
import Observation

/// Writes prayer events into a calendar the user picks, through the Mac's own Calendar database.
/// A Google calendar added in System Settings › Internet Accounts syncs on to Google and Notion Calendar.
/// Only events that Waqt wrote (marked with `waqt://prayer/...` in their URL) are ever changed or removed.
@Observable
final class CalendarSync {
    let store = EKEventStore()
    var authorized = false
    var calendars: [EKCalendar] = []
    var status: String?

    static let marker = "waqt://prayer/"

    init() { refreshAuthorization() }

    func refreshAuthorization() {
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if authorized { loadCalendars() }
    }

    func requestAccess() async {
        do {
            let ok = try await store.requestFullAccessToEvents()
            await MainActor.run {
                authorized = ok
                if ok { loadCalendars() } else { status = String(localized: "لم تمنح الإذن. يمكنك منحه من System Settings › Privacy & Security › Calendars.") }
            }
        } catch {
            await MainActor.run { status = error.localizedDescription }
        }
    }

    func loadCalendars() {
        calendars = store.calendars(for: .event)
            .filter { $0.allowsContentModifications }
            .sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) }
    }

    func calendar(id: String?) -> EKCalendar? {
        guard let id else { return nil }
        return store.calendar(withIdentifier: id)
    }

    struct Result { var added = 0; var updated = 0; var removed = 0 }

    /// Makes the calendar match the imported times from today on: adds missing events,
    /// moves changed ones, deletes Waqt's own events that no longer match.
    func syncPrayers(_ prayers: PrayerStore, now: Date = Date()) throws -> Result {
        guard authorized else { throw NSError(domain: "Waqt", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "يجب السماح بالوصول إلى التقويم أولًا.")]) }
        guard let cal = calendar(id: prayers.settings.calendarID) else {
            throw NSError(domain: "Waqt", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "اختر التقويم الذي تُكتب فيه مواقيت الصلاة.")])
        }
        let startOfToday = Calendar.current.startOfDay(for: now)
        let wanted = prayers.occurrences(includeSunrise: true).filter {
            $0.date >= startOfToday && prayers.settings.options(for: $0.prayer).enabled
        }
        guard let lastWanted = wanted.last?.date else { return Result() }

        // Existing Waqt events in the range, keyed by day+prayer.
        let range = store.predicateForEvents(withStart: startOfToday, end: lastWanted.addingTimeInterval(86_400), calendars: [cal])
        var existing: [String: EKEvent] = [:]
        for e in store.events(matching: range) {
            if let key = e.url?.absoluteString, key.hasPrefix(Self.marker) { existing[key] = e }
        }

        var result = Result()
        let dayFormat = DateFormatter(); dayFormat.dateFormat = "yyyy-MM-dd"; dayFormat.locale = Locale(identifier: "en_US_POSIX")
        for occ in wanted {
            let opts = prayers.settings.options(for: occ.prayer)
            let key = Self.marker + dayFormat.string(from: occ.date) + "/" + occ.prayer.rawValue
            let end = occ.date.addingTimeInterval(TimeInterval(opts.durationMinutes * 60))
            // The block starts with getting ready (wudu), so the calendar shows the real time the prayer takes.
            let begin = occ.prayer.isPrayer ? occ.date.addingTimeInterval(TimeInterval(-BlockEngine.prepMinutes * 60)) : occ.date
            let title = occ.prayer.isPrayer ? String(localized: "صلاة \(occ.prayer.localizedName)") : occ.prayer.localizedName
            if let e = existing.removeValue(forKey: key) {
                if e.startDate != begin || e.endDate != end || e.title != title {
                    e.startDate = begin; e.endDate = end; e.title = title
                    apply(opts, to: e, busy: prayers.settings.markBusy)
                    try store.save(e, span: .thisEvent, commit: false)
                    result.updated += 1
                }
            } else {
                let e = EKEvent(eventStore: store)
                e.calendar = cal
                e.title = title
                e.startDate = begin
                e.endDate = end
                e.url = URL(string: key)
                e.notes = String(localized: "أضافه تطبيق وقتي من جدول \(occ.city).")
                apply(opts, to: e, busy: prayers.settings.markBusy)
                try store.save(e, span: .thisEvent, commit: false)
                result.added += 1
            }
        }
        // Waqt events left over (prayer turned off or times replaced) are removed.
        for e in existing.values {
            try store.remove(e, span: .thisEvent, commit: false)
            result.removed += 1
        }
        try store.commit()
        return result
    }

    private func apply(_ opts: PrayerEventOptions, to e: EKEvent, busy: Bool) {
        e.alarms = opts.alertMinutesBefore.map { [EKAlarm(relativeOffset: TimeInterval(-$0 * 60))] }
        e.availability = busy ? .busy : .free
    }

    /// Removes every event Waqt wrote, from today on.
    func removeAllPrayerEvents(calendarID: String?, now: Date = Date()) throws -> Int {
        guard let cal = calendar(id: calendarID) else { return 0 }
        let start = Calendar.current.startOfDay(for: now)
        let pred = store.predicateForEvents(withStart: start, end: start.addingTimeInterval(86_400 * 120), calendars: [cal])
        var n = 0
        for e in store.events(matching: pred) where e.url?.absoluteString.hasPrefix(Self.marker) == true {
            try store.remove(e, span: .thisEvent, commit: false); n += 1
        }
        try store.commit()
        return n
    }
}
