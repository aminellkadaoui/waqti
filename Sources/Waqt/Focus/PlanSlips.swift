import EventKit
import Foundation
import Observation

/// When a planned calendar event is moved later after its time already started, Waqti keeps what
/// happened in the original slot: it was postponed, and what was done instead (apps, sites, distraction).
struct PlanSlip: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var originalStart: Date
    var originalEnd: Date
    var newStart: Date
    var detectedAt: Date
    var deviceTime: TimeInterval
    var offTask: TimeInterval?          // when the event has a work definition
    var instead: [String]               // top apps/sites used instead
}

@Observable
final class PlanSlipStore {
    var slips: [PlanSlip] = [] { didSet { save() } }
    private var snapshots: [String: [Double]] = [:]   // eventIdentifier → [start, end]
    private let folder = PrayerStore.defaultFolder

    init() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: folder.appendingPathComponent("plan-slips.json")), let s = try? dec.decode([PlanSlip].self, from: d) {
            var seen = Set<String>()
            slips = s.filter { seen.insert("\($0.title)|\($0.originalStart.timeIntervalSince1970)|\($0.newStart.timeIntervalSince1970)").inserted }
        }
        if let d = try? Data(contentsOf: folder.appendingPathComponent("plan-snapshots.json")), let s = try? dec.decode([String: [Double]].self, from: d) { snapshots = s }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(slips).write(to: folder.appendingPathComponent("plan-slips.json"), options: .atomic)
        try? JSONEncoder().encode(snapshots).write(to: folder.appendingPathComponent("plan-snapshots.json"), options: .atomic)
    }

    /// Compare the calendar with what was planned before; record every event moved after its start.
    func scan(calendar: CalendarSync, tracker: ActivityTracker?, eventWork: EventWorkStore?, now: Date = Date()) {
        guard calendar.authorized else { return }
        let pred = calendar.store.predicateForEvents(withStart: now.addingTimeInterval(-3 * 86_400), end: now.addingTimeInterval(30 * 86_400), calendars: nil)
        var changed = false
        for e in calendar.store.events(matching: pred) where !e.isAllDay && e.url?.absoluteString.hasPrefix(CalendarSync.marker) != true {
            // Repeating events share one identifier: key each occurrence by its original date,
            // otherwise every day's occurrence looks like the event "moved" (bug: repeated «أجّلت» alerts).
            guard let base = e.eventIdentifier else { continue }
            let id = base + "@" + String(Int((e.occurrenceDate ?? e.startDate).timeIntervalSince1970))
            let start = e.startDate.timeIntervalSince1970, end = e.endDate.timeIntervalSince1970
            if let snap = snapshots[id], snap.count == 2 {
                let oldStart = Date(timeIntervalSince1970: snap[0]), oldEnd = Date(timeIntervalSince1970: snap[1])
                if start > snap[0] + 300, oldStart < now {
                    let to = min(oldEnd, now)
                    let evs = (try? tracker?.db?.events(from: oldStart, to: to)) ?? []
                    var off: TimeInterval? = nil
                    if let rule = eventWork?.rule(for: e) {
                        var s = rule.session(for: e); s.start = oldStart; s.plannedEnd = to
                        off = FocusRules.report(s, events: evs).offTask
                    }
                    let instead = (ActivitySummary.applications(evs).prefix(3).map(\.title) + ActivitySummary.websites(evs).prefix(2).map(\.title))
                    slips.append(PlanSlip(title: e.title ?? "", originalStart: oldStart, originalEnd: oldEnd, newStart: e.startDate,
                                          detectedAt: now, deviceTime: ActivitySummary.total(evs), offTask: off, instead: Array(instead)))
                    Notifier.show(String(localized: "أجّلت «\(e.title ?? "")»"),
                                  String(localized: "سُجّل ما فعلته في الوقت الأصلي. الموعد الجديد: \(relativeDay(e.startDate, time: true))"), kind: .distraction)
                }
                if snap != [start, end] { snapshots[id] = [start, end]; changed = true }
            } else {
                snapshots[id] = [start, end]; changed = true
            }
        }
        if changed { save() }
    }

    func slips(from: Date, to: Date) -> [PlanSlip] { slips.filter { $0.originalStart >= from && $0.originalStart < to } }
}
