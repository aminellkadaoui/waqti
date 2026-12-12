import EventKit
import Foundation
import Observation
import SwiftUI

/// The phone's own calendars (iCloud, Google, Outlook… added in Settings › Calendar › Accounts),
/// read and written through EventKit. Nothing leaves the phone except through those accounts.
@Observable
final class CalendarStore {
    let store = EKEventStore()
    var authorized = false
    var calendars: [EKCalendar] = []
    var status: String?
    var revision = 0

    init() {
        refreshAuthorization()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.revision += 1
        }
    }

    func refreshAuthorization() {
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if authorized { loadCalendars() }
    }

    func requestAccess() async {
        do {
            let ok = try await store.requestFullAccessToEvents()
            await MainActor.run {
                authorized = ok
                if ok { loadCalendars() } else { status = String(localized: "لم تمنح الإذن. يمكنك منحه من الإعدادات › الخصوصية والأمن › التقاويم.") }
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

    func events(from: Date, to: Date) -> [EKEvent] {
        guard authorized else { return [] }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: pred).sorted { $0.startDate < $1.startDate }
    }

    func save(_ d: EventDraft) throws {
        let e = d.id.flatMap { store.event(withIdentifier: $0) } ?? EKEvent(eventStore: store)
        e.title = d.title
        e.startDate = d.start
        e.endDate = max(d.end, d.start.addingTimeInterval(60))
        e.isAllDay = d.allDay
        e.notes = d.notes.isEmpty ? nil : d.notes
        if let c = store.calendar(withIdentifier: d.calendarID) { e.calendar = c }
        else if e.calendar == nil { e.calendar = store.defaultCalendarForNewEvents }
        try store.save(e, span: .thisEvent, commit: true)
        revision += 1
    }

    func delete(_ id: String) throws {
        guard let e = store.event(withIdentifier: id) else { return }
        try store.remove(e, span: .thisEvent, commit: true)
        revision += 1
    }
}

struct EventDraft: Identifiable, Hashable {
    var id: String?
    var title: String
    var start: Date
    var end: Date
    var allDay = false
    var calendarID: String
    var notes: String
    var sheetID: String { id ?? "new" }
}
