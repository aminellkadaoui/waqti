import EventKit
import Foundation
import Observation

/// What is "work" in a calendar event: the apps, sites and project words used in it.
/// Saved for one event, or for every event with the same title (e.g. every «الدوام»).
/// While such an event is happening, Waqti treats it as a focus session: it measures focus
/// against these items, can block the rest, and asks for a short review at the end.
struct EventWork: Codable, Hashable, Identifiable {
    enum Scope: String, Codable { case thisEvent, sameTitle }
    var id: String { key }
    var key: String                  // "event:<identifier>" or "title:<title>"
    var scope: Scope
    var workApps: [BlockedApp] = []
    var workSites: [String] = []
    var keywords: [String] = []
    var excludedSites: [String]? = nil
    var blockDistractions = false

    var isEmpty: Bool { workApps.isEmpty && workSites.isEmpty && keywords.isEmpty }

    static func key(for e: EKEvent, scope: Scope) -> String {
        scope == .thisEvent ? "event:" + (e.calendarItemExternalIdentifier ?? e.eventIdentifier ?? "") : "title:" + (e.title ?? "")
    }

    /// The same definition as a focus session over the event's time.
    func session(for e: EKEvent) -> FocusSession {
        FocusSession(title: e.title ?? "", start: e.startDate, plannedEnd: e.endDate,
                     workApps: workApps, workSites: workSites, keywords: keywords, excludedSites: excludedSites, blockDistractions: blockDistractions)
    }
}

@Observable
final class EventWorkStore {
    var rules: [EventWork] = [] { didSet { save() } }
    private let url: URL

    init(folder: URL = PrayerStore.defaultFolder) {
        url = folder.appendingPathComponent("event-work.json")
        if let d = try? Data(contentsOf: url), let r = try? JSONDecoder().decode([EventWork].self, from: d) { rules = r }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(rules).write(to: url, options: .atomic)
    }

    /// The rule for this event: its own first, then the one for its title.
    func rule(for e: EKEvent) -> EventWork? {
        rules.first { $0.key == EventWork.key(for: e, scope: .thisEvent) } ?? rules.first { $0.key == EventWork.key(for: e, scope: .sameTitle) }
    }

    func set(_ r: EventWork) {
        rules.removeAll { $0.key == r.key }
        if !r.isEmpty { rules.append(r) }
    }

    func remove(for e: EKEvent) {
        rules.removeAll { $0.key == EventWork.key(for: e, scope: .thisEvent) || $0.key == EventWork.key(for: e, scope: .sameTitle) }
    }
}
