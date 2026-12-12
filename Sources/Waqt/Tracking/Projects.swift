import EventKit
import Foundation
import Observation
import SwiftUI

/// Projects are your calendars. Every tracked minute belongs to the calendar event that was
/// happening at that minute (what you planned), or to «غير مصنف» when nothing was planned.
/// So planned vs actual comes for free, without writing rules.
@Observable
final class ProjectModel {
    struct Project: Identifiable, Hashable {
        var id: String          // calendar identifier, or Self.unassigned
        var title: String
        var color: Color
    }
    static let unassigned = "__unassigned__"

    /// Selected in the sidebar; nil = all activities.
    var filter: String?
    var calendarsShown: [String] = UserDefaults.standard.stringArray(forKey: "projectCalendars") ?? [] {
        didSet { UserDefaults.standard.set(calendarsShown, forKey: "projectCalendars") }
    }

    /// Calendars that hold your own plans. Calendars with the same name (e.g. «البكلوريا» in iCloud
    /// and in Google) become ONE project; holidays, birthdays and subscriptions are left out.
    func usableCalendars(_ cal: CalendarSync) -> [EKCalendar] {
        guard cal.authorized else { return [] }
        let all = cal.store.calendars(for: .event).filter { c in
            !c.title.isEmpty && c.type != .birthday && c.type != .subscription
                && !c.title.localizedCaseInsensitiveContains("holiday") && !c.title.contains("@")
        }
        return calendarsShown.isEmpty ? all : all.filter { calendarsShown.contains($0.calendarIdentifier) }
    }

    func projects(_ cal: CalendarSync) -> [Project] {
        var seen: [String: Project] = [:]
        for c in usableCalendars(cal) where seen[c.title] == nil {
            seen[c.title] = Project(id: c.title, title: c.title, color: Color(cgColor: c.cgColor))
        }
        return seen.values.sorted { $0.title < $1.title }
    }

    struct Span { var calendarID: String; var start: Date; var end: Date; var title: String }

    func spans(_ cal: CalendarSync, from: Date, to: Date) -> [Span] {
        let cals = usableCalendars(cal)
        guard !cals.isEmpty else { return [] }
        let pred = cal.store.predicateForEvents(withStart: from, end: to, calendars: cals)
        // Project id = calendar name, so same-named calendars from different accounts merge.
        return cal.store.events(matching: pred)
            .filter { !$0.isAllDay && $0.url?.absoluteString.hasPrefix(CalendarSync.marker) != true }
            .map { Span(calendarID: $0.calendar.title, start: $0.startDate, end: $0.endDate, title: $0.title ?? "") }
    }

    /// Splits events at project boundaries and returns the pieces of one project.
    static func pieces(_ events: [ActivityEvent], spans: [Span], project: String) -> [ActivityEvent] {
        var out: [ActivityEvent] = []
        for e in events {
            // Merge this project's overlapping spans so time is not counted twice.
            var mine: [Span] = []
            for sp in spans.filter({ $0.calendarID == project && $0.start < e.end && $0.end > e.start }).sorted(by: { $0.start < $1.start }) {
                if let last = mine.last, sp.start <= last.end { mine[mine.count - 1].end = max(last.end, sp.end) } else { mine.append(sp) }
            }
            if project == unassigned {
                // Cut out every planned span from the event.
                var parts = [(e.start, e.end)]
                for s in spans where s.start < e.end && s.end > e.start {
                    parts = parts.flatMap { p -> [(Date, Date)] in
                        var r: [(Date, Date)] = []
                        if s.start > p.0 { r.append((p.0, min(s.start, p.1))) }
                        if s.end < p.1 { r.append((max(s.end, p.0), p.1)) }
                        return r.filter { $0.1 > $0.0 }
                    }
                }
                for p in parts { var c = e; c.start = p.0; c.end = p.1; out.append(c) }
            } else {
                for s in mine {
                    var c = e; c.start = max(e.start, s.start); c.end = min(e.end, s.end)
                    if c.end > c.start { out.append(c) }
                }
            }
        }
        return out
    }
}
