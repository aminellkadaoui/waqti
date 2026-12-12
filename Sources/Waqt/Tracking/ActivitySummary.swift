import Foundation
import SwiftUI

/// Rows for the Activities list (outline: app ▸ site/window).
struct ActivityRow: Identifiable, Hashable {
    var id: String
    var title: String
    var duration: TimeInterval
    var bundleID: String?
    var kind: Kind
    var children: [ActivityRow]?

    enum Kind: Hashable { case app, site, window, small }
}

enum ActivitySummary {
    /// Items shorter than this are folded into one "(أقل من 5 د)" row, like Timing.
    static let smallThreshold: TimeInterval = 5 * 60

    static func total(_ events: [ActivityEvent]) -> TimeInterval { events.reduce(0) { $0 + $1.duration } }

    /// Unified outline: one row per app, children per website (browsers) or window title.
    static func unified(_ events: [ActivityEvent]) -> [ActivityRow] {
        let byApp = Dictionary(grouping: events, by: \.bundleID)
        var apps: [ActivityRow] = byApp.map { bundle, evs in
            let appName = evs.first?.appName ?? bundle
            let groups = Dictionary(grouping: evs) { e -> String in
                // Hand-added away time: one line per activity, with its note («صلاة العصر · …»).
                if bundle == ActivityLabels.manualBundle { return [e.appName, e.manualNote].compactMap { $0 }.joined(separator: " · ") }
                return e.domain ?? (e.title.isEmpty ? "—" : cleanWindowTitle(e.title, app: appName))
            }
            let kids: [ActivityRow] = groups.map { key, list in
                ActivityRow(id: bundle + "|" + key, title: key, duration: total(list), bundleID: bundle,
                            kind: list.first?.domain != nil ? .site : .window, children: nil)
            }
            return ActivityRow(id: bundle, title: evs.first?.appName ?? bundle, duration: total(evs), bundleID: bundle,
                               kind: .app, children: foldSmall(kids, idPrefix: bundle))
        }
        apps.sort { $0.duration > $1.duration }
        return foldSmall(apps, idPrefix: "root")
    }

    static func websites(_ events: [ActivityEvent]) -> [ActivityRow] {
        let g = Dictionary(grouping: events.filter { $0.domain != nil }) { $0.domain! }
        return g.map { ActivityRow(id: "w|" + $0.key, title: $0.key, duration: total($0.value), kind: .site) }
            .sorted { $0.duration > $1.duration }
    }

    static func applications(_ events: [ActivityEvent]) -> [ActivityRow] {
        let g = Dictionary(grouping: events, by: \.bundleID)
        return g.map { ActivityRow(id: "a|" + $0.key, title: $0.value.first?.appName ?? $0.key, duration: total($0.value), bundleID: $0.key, kind: .app) }
            .sorted { $0.duration > $1.duration }
    }

    static func titles(_ events: [ActivityEvent]) -> [ActivityRow] {
        let g = Dictionary(grouping: events.filter { !$0.title.isEmpty }, by: \.title)
        return g.map { ActivityRow(id: "t|" + $0.key, title: $0.key, duration: total($0.value), kind: .window) }
            .sorted { $0.duration > $1.duration }
    }

    /// Chronological: consecutive events of the same app merged into one row.
    static func chronological(_ events: [ActivityEvent]) -> [(start: Date, end: Date, app: String, bundle: String, detail: String)] {
        var out: [(start: Date, end: Date, app: String, bundle: String, detail: String)] = []
        for e in events {
            if let last = out.last, last.bundle == e.bundleID, e.start.timeIntervalSince(last.end) < 60 {
                out[out.count - 1].end = e.end
            } else {
                out.append((e.start, e.end, e.appName, e.bundleID, e.domain ?? (e.bundleID == ActivityLabels.manualBundle ? e.manualNote ?? "" : e.title)))
            }
        }
        return out.filter { $0.end.timeIntervalSince($0.start) >= 60 }
    }

    private static func foldSmall(_ rows: [ActivityRow], idPrefix: String) -> [ActivityRow] {
        let sorted = rows.sorted { $0.duration > $1.duration }
        let big = sorted.filter { $0.duration >= smallThreshold }
        let small = sorted.filter { $0.duration < smallThreshold }
        guard !small.isEmpty, !big.isEmpty else { return sorted }
        return big + [ActivityRow(id: idPrefix + "|small", title: String(localized: "(أقل من 5 د لكل عنصر)"), duration: total(small), kind: .small, children: small)]
    }

    private static func total(_ rows: [ActivityRow]) -> TimeInterval { rows.reduce(0) { $0 + $1.duration } }
}

/// "5س 12د", "12د", "<1د"
func durationText(_ t: TimeInterval) -> String {
    let m = Int(t / 60)
    if m < 1 { return String(localized: "<1د") }
    if m < 60 { return String(localized: "\(m)د") }
    return m % 60 == 0 ? String(localized: "\(m / 60)س") : String(localized: "\(m / 60)س \(m % 60)د")
}

/// Stable colour per app, so each app keeps its colour on the timeline (Timing's device lane logic).
func appColor(_ bundleID: String) -> Color {
    var h: UInt64 = 5381
    for b in bundleID.utf8 { h = (h &* 33) &+ UInt64(b) }
    return Color(hue: Double(h % 360) / 360, saturation: 0.55, brightness: 0.9)
}

/// System helpers and Waqti's own entries are not "apps you work with": keep them out of pickers.
let notUserApps: Set<String> = ["waqt.manual", "app.waqt.mac", "com.apple.loginwindow", "com.apple.UserNotificationCenter",
    "com.apple.universalAccessAuthWarn", "com.apple.SecurityAgent", "com.apple.coreservices.uiagent", "com.apple.dock",
    "com.apple.notificationcenterui", "com.apple.controlcenter", "com.apple.Spotlight", "com.apple.WindowManager"]
extension ActivitySummary {
    static func userApplications(_ events: [ActivityEvent]) -> [ActivityRow] {
        applications(events.filter { !notUserApps.contains($0.bundleID) && !$0.bundleID.hasPrefix("com.apple.loginwindow") })
    }
}
