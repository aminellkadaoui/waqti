import EventKit
import Foundation
import Observation
import SwiftUI
import UIKit

/// One event occurrence as the calendar screens draw it (from EventKit, or demo data).
struct CalEvent: Identifiable, Hashable {
    var id: String
    var eventID: String?
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color
    var calendarID: String
    var calendarTitle: String
    var location: String?
    var notes: String?
    var alarmMinutes: Int?
    var recurring = false
    /// The Mac's own prayer events (URL waqt://prayer/<day>/<prayer>): drawn as prayer blocks instead.
    var prayerMirror = false
}

/// One of the phone's calendars (iCloud, Google, Exchange, subscribed, birthdays…).
struct CalInfo: Identifiable, Hashable {
    var id: String
    var title: String
    var source: String
    var color: Color
    var editable: Bool
}

/// The phone's own calendars (iCloud, Google, Outlook… added in Settings › Calendar › Accounts),
/// read and written through EventKit. Nothing leaves the phone except through those accounts.
@Observable
final class CalendarStore {
    enum Access { case notDetermined, full, writeOnly, denied }

    /// `-WaqtiDemoCalendar`: sample calendars and events (for the simulator and screenshots).
    static let demo = ProcessInfo.processInfo.arguments.contains("-WaqtiDemoCalendar")

    @ObservationIgnored private(set) var store = EKEventStore()
    var access = Access.notDetermined
    var authorized: Bool { access == .full }
    var calendars: [CalInfo] = []
    var status: String?
    var revision = 0
    var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "calendarHidden") ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: "calendarHidden"); invalidate() }
    }
    var showPrayers = UserDefaults.standard.object(forKey: "calendarShowPrayers") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showPrayers, forKey: "calendarShowPrayers") }
    }

    /// Day (start of day) → that day's events. Filled a month at a time, emptied on any change.
    @ObservationIgnored private var cache: [Date: [CalEvent]] = [:]
    @ObservationIgnored private var demoEvents: [CalEvent] = []

    init() {
        if Self.demo {
            access = .full
            calendars = DemoCalendar.calendars
            demoEvents = DemoCalendar.events()
            return
        }
        refreshAuthorization()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.loadCalendars()
            self.invalidate()
        }
    }

    func refreshAuthorization() {
        guard !Self.demo else { return }
        let before = access
        access = switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .full
        case .writeOnly: .writeOnly
        case .notDetermined: .notDetermined
        default: .denied
        }
        if access == .full {
            // A store made before the permission was granted can keep returning no calendars and
            // no events: start a fresh one the first time we see full access.
            if before != .full { store = EKEventStore() }
            store.refreshSourcesIfNecessary()
            loadCalendars()
            invalidate()
        }
    }

    func requestAccess() async {
        if access == .denied || access == .writeOnly {
            await MainActor.run { openSettings() }
            return
        }
        do {
            let ok = try await store.requestFullAccessToEvents()
            await MainActor.run {
                if ok {
                    store = EKEventStore()   // see refreshAuthorization
                    access = .full
                    loadCalendars()
                    invalidate()
                } else {
                    access = .denied
                    status = String(localized: "لم تمنح الإذن. يمكنك منحه من الإعدادات › الخصوصية والأمن › التقاويم.")
                }
            }
        } catch {
            await MainActor.run { status = error.localizedDescription }
        }
    }

    @MainActor func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    func loadCalendars() {
        guard !Self.demo, access == .full else { return }
        calendars = store.calendars(for: .event)
            .map { CalInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? "",
                           color: Color(cgColor: $0.cgColor), editable: $0.allowsContentModifications) }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }

    /// Calendars grouped by account, in a stable order.
    var sources: [(name: String, calendars: [CalInfo])] {
        Dictionary(grouping: calendars, by: \.source).map { ($0.key, $0.value) }.sorted { $0.name < $1.name }
    }

    var editableCalendars: [CalInfo] { calendars.filter(\.editable) }

    var defaultCalendarID: String {
        if Self.demo { return calendars.first?.id ?? "" }
        return store.defaultCalendarForNewEvents?.calendarIdentifier ?? editableCalendars.first?.id ?? ""
    }

    func invalidate() {
        cache.removeAll()
        revision += 1
    }

    // MARK: Reading

    /// Events that touch this day, all-day first, then by start time. Hidden calendars are left out.
    func events(on day: Date) -> [CalEvent] {
        let cal = Calendar.current
        let d = cal.startOfDay(for: day)
        if let hit = cache[d] { return hit }
        // Fetch the whole month grid (6 weeks) around the day in one query.
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: d))!
        let from = cal.date(byAdding: .day, value: -7, to: monthStart)!
        let to = cal.date(byAdding: .day, value: 45, to: monthStart)!
        fill(from: from, to: to)
        return cache[d] ?? []
    }

    private func fill(from: Date, to: Date) {
        let cal = Calendar.current
        var buckets: [Date: [CalEvent]] = [:]
        var day = from
        while day < to { buckets[day] = []; day = cal.date(byAdding: .day, value: 1, to: day)! }
        for e in fetch(from: from, to: to) {
            var d = cal.startOfDay(for: max(e.start, from))
            let last = e.end > e.start ? e.end.addingTimeInterval(-1) : e.end
            while d <= last && d < to {
                buckets[d, default: []].append(e)
                d = cal.date(byAdding: .day, value: 1, to: d)!
            }
        }
        for (k, v) in buckets {
            cache[k] = v.sorted { ($0.allDay ? 0 : 1, $0.start, $0.title) < ($1.allDay ? 0 : 1, $1.start, $1.title) }
        }
    }

    private func fetch(from: Date, to: Date) -> [CalEvent] {
        if Self.demo {
            return demoEvents.filter { $0.end > from && $0.start < to && !hidden.contains($0.calendarID) }
        }
        guard authorized else { return [] }
        let visible = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !visible.isEmpty else { return [] }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: visible)
        return store.events(matching: pred).map(Self.make)
    }

    private static func make(_ e: EKEvent) -> CalEvent {
        let url = e.url?.absoluteString ?? ""
        return CalEvent(id: (e.eventIdentifier ?? UUID().uuidString) + "@\(e.startDate.timeIntervalSince1970)",
                        eventID: e.eventIdentifier, title: e.title ?? "", start: e.startDate, end: e.endDate,
                        allDay: e.isAllDay, color: Color(cgColor: e.calendar.cgColor),
                        calendarID: e.calendar.calendarIdentifier, calendarTitle: e.calendar.title,
                        location: e.location, notes: e.notes,
                        alarmMinutes: e.alarms?.first.map { Int(-$0.relativeOffset / 60) },
                        recurring: e.hasRecurrenceRules, prayerMirror: url.hasPrefix("waqt://prayer/"))
    }

    /// The exact occurrence (event(withIdentifier:) returns the first one of a repeating event).
    private func ekEvent(_ id: String, at start: Date?) -> EKEvent? {
        guard let start, let first = store.event(withIdentifier: id) else { return store.event(withIdentifier: id) }
        let pred = store.predicateForEvents(withStart: start.addingTimeInterval(-1), end: start.addingTimeInterval(1),
                                            calendars: [first.calendar])
        return store.events(matching: pred).first { $0.eventIdentifier == id } ?? first
    }

    // MARK: Writing

    func save(_ d: EventDraft) throws {
        if Self.demo {
            let c = calendars.first { $0.id == d.calendarID } ?? calendars[0]
            let newID = d.id ?? UUID().uuidString
            let e = CalEvent(id: newID + "@\(d.start.timeIntervalSince1970)", eventID: newID, title: d.title, start: d.start,
                             end: max(d.end, d.start.addingTimeInterval(60)), allDay: d.allDay, color: c.color,
                             calendarID: c.id, calendarTitle: c.title, location: d.location.isEmpty ? nil : d.location,
                             notes: d.notes.isEmpty ? nil : d.notes, alarmMinutes: d.alarmMinutes)
            demoEvents.removeAll { $0.eventID == newID }
            demoEvents.append(e)
            invalidate()
            return
        }
        let e = d.id.flatMap { ekEvent($0, at: d.originalStart) } ?? EKEvent(eventStore: store)
        e.title = d.title
        e.startDate = d.start
        e.endDate = max(d.end, d.start.addingTimeInterval(60))
        e.isAllDay = d.allDay
        e.location = d.location.isEmpty ? nil : d.location
        e.notes = d.notes.isEmpty ? nil : d.notes
        if let c = store.calendar(withIdentifier: d.calendarID) { e.calendar = c }
        else if e.calendar == nil { e.calendar = store.defaultCalendarForNewEvents }
        e.alarms = d.alarmMinutes.map { [EKAlarm(relativeOffset: TimeInterval(-$0 * 60))] }
        try store.save(e, span: .thisEvent, commit: true)
        invalidate()
    }

    func delete(_ id: String, at start: Date?, future: Bool = false) throws {
        if Self.demo {
            demoEvents.removeAll { $0.eventID == id }
            invalidate()
            return
        }
        guard let e = ekEvent(id, at: start) else { return }
        try store.remove(e, span: future ? .futureEvents : .thisEvent, commit: true)
        invalidate()
    }
}

struct EventDraft: Identifiable, Hashable {
    var id: String?
    var originalStart: Date?
    var title: String
    var start: Date
    var end: Date
    var allDay = false
    var calendarID: String
    var location = ""
    var notes: String
    var alarmMinutes: Int?
    var sheetID: String { id ?? "new" }

    init(id: String? = nil, originalStart: Date? = nil, title: String, start: Date, end: Date, allDay: Bool = false,
         calendarID: String, location: String = "", notes: String, alarmMinutes: Int? = nil) {
        self.id = id; self.originalStart = originalStart; self.title = title; self.start = start; self.end = end
        self.allDay = allDay; self.calendarID = calendarID; self.location = location; self.notes = notes
        self.alarmMinutes = alarmMinutes
    }

    init(_ e: CalEvent) {
        self.init(id: e.eventID, originalStart: e.start, title: e.title, start: e.start, end: e.end, allDay: e.allDay,
                  calendarID: e.calendarID, location: e.location ?? "", notes: e.notes ?? "", alarmMinutes: e.alarmMinutes)
    }
}
