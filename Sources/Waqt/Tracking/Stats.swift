import Foundation

/// Pure aggregation helpers for the Stats and Reports screens. No UI, no database: easy to test.
enum Stats {
    /// Gap allowed between two events of the same app that still counts as one continuous session.
    static let sessionGap: TimeInterval = 60
    static let otherLabel = String(localized: "غير ذلك")

    static func total(_ events: [ActivityEvent]) -> TimeInterval { events.reduce(0) { $0 + $1.duration } }

    /// Calendar days touched by [start, end) (at least 1).
    static func dayCount(_ range: DateInterval, calendar: Calendar = .current) -> Int {
        let l = WorkDay.labels(of: range, calendar: calendar)
        return max(1, calendar.dateComponents([.day], from: l.from, to: l.to).day ?? 1)
    }

    /// Splits an event at every hour/day boundary, so each piece lies inside one bucket.
    /// Days follow WorkDay (they begin after Fajr); the bucket of a day is its calendar date (midnight).
    static func slices(_ e: ActivityEvent, unit: Calendar.Component, calendar: Calendar = .current) -> [(bucket: Date, duration: TimeInterval)] {
        if unit == .day { return daySlices(e.start, e.end, calendar: calendar).map { ($0.label, $0.piece.duration) } }
        guard e.end > e.start, let first = calendar.dateInterval(of: unit, for: e.start) else { return [] }
        var out: [(Date, TimeInterval)] = []
        var bucket = first
        var cursor = e.start
        while cursor < e.end {
            let stop = min(e.end, bucket.end)
            out.append((bucket.start, stop.timeIntervalSince(cursor)))
            cursor = stop
            guard let next = calendar.dateInterval(of: unit, for: bucket.end) else { break }
            bucket = next
        }
        return out
    }

    /// [start, end) cut at every day boundary (WorkDay): each piece with the calendar date of its day.
    static func daySlices(_ start: Date, _ end: Date, calendar: Calendar = .current) -> [(label: Date, piece: DateInterval)] {
        guard end > start else { return [] }
        var out: [(Date, DateInterval)] = []
        var label = WorkDay.label(start, calendar: calendar)
        var cursor = start
        while cursor < end {
            let day = WorkDay.interval(label, calendar: calendar)
            let stop = min(end, max(day.end, cursor.addingTimeInterval(1)))
            out.append((label, DateInterval(start: cursor, end: stop)))
            cursor = stop
            label = calendar.date(byAdding: .day, value: 1, to: label)!
        }
        return out
    }

    /// Total time per weekday, keyed by `Calendar` weekday (1 = Sunday … 7 = Saturday).
    static func byWeekday(_ events: [ActivityEvent], calendar: Calendar = .current) -> [Int: TimeInterval] {
        var out: [Int: TimeInterval] = [:]
        for e in events {
            for s in slices(e, unit: .day, calendar: calendar) {
                out[calendar.component(.weekday, from: s.bucket), default: 0] += s.duration
            }
        }
        return out
    }

    /// Weekdays in display order, starting at the calendar's first weekday.
    static func orderedWeekdays(calendar: Calendar = .current) -> [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    /// Total time per hour of day (24 values, index = hour 0–23).
    static func byHour(_ events: [ActivityEvent], calendar: Calendar = .current) -> [TimeInterval] {
        var out = Array(repeating: TimeInterval(0), count: 24)
        for e in events {
            for s in slices(e, unit: .hour, calendar: calendar) {
                out[calendar.component(.hour, from: s.bucket)] += s.duration
            }
        }
        return out
    }

    struct Session: Equatable {
        var bundleID: String
        var appName: String
        var start: Date
        var end: Date
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Longest continuous stretch in the same app (window changes inside the app don't break it;
    /// gaps up to `sessionGap` are bridged).
    static func longestSession(_ events: [ActivityEvent], maxGap: TimeInterval = sessionGap) -> Session? {
        var best: Session?
        var cur: Session?
        for e in events.sorted(by: { $0.start < $1.start }) {
            if var c = cur, c.bundleID == e.bundleID, e.start.timeIntervalSince(c.end) <= maxGap {
                c.end = max(c.end, e.end)
                cur = c
            } else {
                cur = Session(bundleID: e.bundleID, appName: e.appName, start: e.start, end: e.end)
            }
            if let c = cur, c.duration > (best?.duration ?? 0) { best = c }
        }
        return best
    }

    /// Merges overlapping intervals.
    static func union(_ intervals: [DateInterval]) -> [DateInterval] {
        var out: [DateInterval] = []
        for i in intervals.filter({ $0.duration > 0 }).sorted(by: { $0.start < $1.start }) {
            if let last = out.last, i.start <= last.end {
                out[out.count - 1] = DateInterval(start: last.start, end: max(last.end, i.end))
            } else {
                out.append(i)
            }
        }
        return out
    }

    /// Share (0…1) of planned calendar time during which some activity was tracked. nil when nothing is planned.
    static func plannedCoverage(planned: [DateInterval], tracked: [ActivityEvent]) -> Double? {
        let p = union(planned)
        let plannedTotal = p.reduce(0) { $0 + $1.duration }
        guard plannedTotal > 0 else { return nil }
        let t = union(tracked.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
        var overlap: TimeInterval = 0
        var j = 0
        for a in p {
            while j < t.count, t[j].end <= a.start { j += 1 }
            var k = j
            while k < t.count, t[k].start < a.end {
                overlap += min(a.end, t[k].end).timeIntervalSince(max(a.start, t[k].start))
                k += 1
            }
        }
        return min(1, overlap / plannedTotal)
    }

    struct Slice: Identifiable, Hashable {
        var key: String        // bundle ID / domain, or `otherLabel`
        var label: String
        var duration: TimeInterval
        var id: String { key }
    }

    /// Ranked apps (by bundle ID) with the tail folded into "غيره" after `top` items.
    static func topApps(_ events: [ActivityEvent], top: Int) -> [Slice] {
        let g = Dictionary(grouping: events, by: \.bundleID)
        let all = g.map { Slice(key: $0.key, label: $0.value.first?.appName ?? $0.key, duration: total($0.value)) }
        return fold(all, top: top)
    }

    /// Ranked websites (domain) with the tail folded into "غيره".
    static func topSites(_ events: [ActivityEvent], top: Int) -> [Slice] {
        let g = Dictionary(grouping: events.filter { $0.domain != nil }) { $0.domain! }
        return fold(g.map { Slice(key: $0.key, label: $0.key, duration: total($0.value)) }, top: top)
    }

    static func fold(_ slices: [Slice], top: Int) -> [Slice] {
        let sorted = slices.sorted { $0.duration != $1.duration ? $0.duration > $1.duration : $0.label < $1.label }
        guard sorted.count > top else { return sorted }
        let rest = sorted.dropFirst(top).reduce(0) { $0 + $1.duration }
        return Array(sorted.prefix(top)) + [Slice(key: otherLabel, label: otherLabel, duration: rest)]
    }

    struct Bar: Identifiable, Hashable {
        var bucket: Date
        var key: String   // bundle ID or `otherLabel`
        var label: String
        var duration: TimeInterval
        var id: String { "\(bucket.timeIntervalSince1970)|\(key)" }
    }

    /// Time per app per hour/day bucket, for the stacked chart. Apps outside the top `top` become "غيره".
    static func perApp(_ events: [ActivityEvent], unit: Calendar.Component, top: Int = 6, calendar: Calendar = .current) -> [Bar] {
        let ranked = topApps(events, top: top)
        let keep = Set(ranked.map(\.key)).subtracting([otherLabel])
        // Labels come from the ranking so they always match the chart legend.
        var names = Dictionary(uniqueKeysWithValues: ranked.map { ($0.key, $0.label) })
        var sums: [Date: [String: TimeInterval]] = [:]
        for e in events {
            let key = keep.contains(e.bundleID) ? e.bundleID : otherLabel
            if names[key] == nil { names[key] = key == otherLabel ? otherLabel : e.appName }
            for s in slices(e, unit: unit, calendar: calendar) { sums[s.bucket, default: [:]][key, default: 0] += s.duration }
        }
        return sums.flatMap { bucket, apps in
            apps.map { Bar(bucket: bucket, key: $0.key, label: names[$0.key] ?? $0.key, duration: $0.value) }
        }
        .sorted { $0.bucket != $1.bucket ? $0.bucket < $1.bucket : $0.key < $1.key }
    }
}

// MARK: - Reports

struct ReportNode: Identifiable, Hashable {
    var id: String
    var title: String
    var detail: String? = nil
    var duration: TimeInterval
    var start: Date
    var end: Date
    var children: [ReportNode]? = nil
}

enum Report {
    enum GroupKey: String, CaseIterable, Identifiable {
        case day = "اليوم", app = "التطبيق", item = "الموقع/العنوان"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: String(localized: "اليوم")
            case .app: String(localized: "التطبيق")
            case .item: String(localized: "الموقع/العنوان")
            }
        }
    }

    static let shortThreshold: TimeInterval = 5 * 60
    static let shortLabel = String(localized: "(أقل من 5 د لكل عنصر)")

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE d MMMM yyyy"; return f
    }()

    static func key(_ e: ActivityEvent, _ k: GroupKey, calendar: Calendar) -> (id: String, title: String) {
        switch k {
        case .day:
            let d = WorkDay.label(e.start, calendar: calendar)
            return (String(Int(d.timeIntervalSince1970)), dayFormatter.string(from: d))
        case .app: return (e.bundleID, e.appName)
        case .item:
            let t = e.domain ?? (e.title.isEmpty ? "—" : e.title)
            return (t, t)
        }
    }

    /// Grouped outline: level 1 by `group`, level 2 by `then` (if any). Days stay in date order,
    /// everything else is sorted by duration. Without `includeShort`, items under 5 min are folded into one row.
    static func build(_ events: [ActivityEvent], group: GroupKey, then: GroupKey?, includeShort: Bool,
                      calendar: Calendar = .current) -> [ReportNode] {
        // Day grouping uses events already split at midnight, so a day's total is exact.
        let needsDaySplit = group == .day || then == .day
        let source: [ActivityEvent] = needsDaySplit ? events.flatMap { splitByDay($0, calendar: calendar) } : events
        return level(source, keys: [group] + (then.map { [$0] } ?? []), prefix: "r", includeShort: includeShort, calendar: calendar)
    }

    private static func level(_ events: [ActivityEvent], keys: [GroupKey], prefix: String, includeShort: Bool, calendar: Calendar) -> [ReportNode] {
        guard let k = keys.first else { return [] }
        var titles: [String: String] = [:]
        let groups = Dictionary(grouping: events) { e -> String in
            let kk = key(e, k, calendar: calendar); titles[kk.id] = kk.title; return kk.id
        }
        var nodes: [ReportNode] = groups.map { id, list in
            let nid = prefix + "|" + id
            let kids = keys.count > 1 ? level(list, keys: Array(keys.dropFirst()), prefix: nid, includeShort: includeShort, calendar: calendar) : nil
            return ReportNode(id: nid, title: titles[id] ?? id, duration: Stats.total(list),
                              start: list.map(\.start).min()!, end: list.map(\.end).max()!, children: kids)
        }
        if k == .day {
            nodes.sort { $0.start < $1.start }
            return nodes
        }
        nodes.sort { $0.duration != $1.duration ? $0.duration > $1.duration : $0.title < $1.title }
        guard !includeShort else { return nodes }
        let big = nodes.filter { $0.duration >= shortThreshold }
        let small = nodes.filter { $0.duration < shortThreshold }
        guard !small.isEmpty else { return big }
        return big + [ReportNode(id: prefix + "|short", title: shortLabel, duration: small.reduce(0) { $0 + $1.duration },
                                 start: small.map(\.start).min()!, end: small.map(\.end).max()!)]
    }

    /// One row per event, in time order (consecutive pieces of the same app+window merged when < 60 s apart).
    static func raw(_ events: [ActivityEvent], includeShort: Bool) -> [ReportNode] {
        var out: [ReportNode] = []
        for e in events.sorted(by: { $0.start < $1.start }) {
            let detail = e.domain ?? e.title
            if let last = out.last, last.title == e.appName, last.detail == detail, e.start.timeIntervalSince(last.end) < 60 {
                out[out.count - 1].end = e.end
                out[out.count - 1].duration += e.duration
            } else {
                out.append(ReportNode(id: "raw|\(e.id)|\(e.start.timeIntervalSince1970)", title: e.appName, detail: detail,
                                      duration: e.duration, start: e.start, end: e.end))
            }
        }
        return includeShort ? out : out.filter { $0.duration >= 60 }
    }

    static func splitByDay(_ e: ActivityEvent, calendar: Calendar) -> [ActivityEvent] {
        Stats.daySlices(e.start, e.end, calendar: calendar).map { s in
            var c = e
            c.start = s.piece.start
            c.end = s.piece.end
            return c
        }
    }

    static func total(_ nodes: [ReportNode]) -> TimeInterval { nodes.reduce(0) { $0 + $1.duration } }

    /// "09:15–10:40", or with the date when the span leaves one day.
    static func timespan(_ n: ReportNode, calendar: Calendar = .current) -> String {
        if calendar.isDate(n.start, inSameDayAs: n.end.addingTimeInterval(-0.001)) {
            return "\(clockFormatter.string(from: n.start))–\(clockFormatter.string(from: n.end))"
        }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d/M HH:mm"
        return "\(f.string(from: n.start))–\(f.string(from: n.end))"
    }

    // MARK: Export

    static func csv(_ nodes: [ReportNode], timespans: Bool) -> String {
        var header = [String(localized: "المجموعة"), String(localized: "الفرعي")]
        if timespans { header += [String(localized: "من"), String(localized: "إلى")] }
        header += [String(localized: "المدة (دقائق)"), String(localized: "المدة")]
        var lines = [header.map(csvField).joined(separator: ",")]
        let iso = DateFormatter(); iso.locale = Locale(identifier: "en_US_POSIX"); iso.dateFormat = "yyyy-MM-dd HH:mm"
        func row(_ group: String, _ sub: String, _ n: ReportNode) {
            var f = [group, sub]
            if timespans { f += [iso.string(from: n.start), iso.string(from: n.end)] }
            f += [String(format: "%.1f", n.duration / 60), durationText(n.duration)]
            lines.append(f.map(csvField).joined(separator: ","))
        }
        for n in nodes {
            if let kids = n.children, !kids.isEmpty {
                for k in kids { row(n.title, k.title, k) }
            } else {
                row(n.title, n.detail ?? "", n)
            }
        }
        // BOM so Excel/Numbers read the Arabic text as UTF-8.
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    static func csvField(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func html(_ nodes: [ReportNode], title: String, timespans: Bool) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var rows = ""
        func add(_ n: ReportNode, depth: Int) {
            let name = esc(n.title) + (n.detail.map { " <span class=\"d\">\(esc($0))</span>" } ?? "")
            let span = timespans ? "<td class=\"t\">\(esc(timespan(n)))</td>" : ""
            rows += "<tr class=\"l\(depth)\"><td>\(name)</td>\(span)<td class=\"n\">\(esc(durationText(n.duration)))</td></tr>\n"
            n.children?.forEach { add($0, depth: depth + 1) }
        }
        nodes.forEach { add($0, depth: 0) }
        return """
        <!DOCTYPE html>
        <html lang="\(AppLanguage.code)" dir="\(AppLanguage.isRightToLeft ? "rtl" : "ltr")"><head><meta charset="utf-8"><title>\(esc(title))</title>
        <style>
        body{font-family:-apple-system,system-ui,sans-serif;margin:32px;color:#1d1d1f}
        h1{font-size:22px;margin:0 0 16px}
        table{border-collapse:collapse;width:100%;font-size:14px}
        td{padding:6px 8px;border-bottom:1px solid #e5e5e5}
        .n,.t{white-space:nowrap;color:#555;font-variant-numeric:tabular-nums}
        .n{text-align:end}
        .l0 td:first-child{font-weight:600}
        .l1 td:first-child{padding-inline-start:28px}
        .d{color:#888}
        </style></head><body>
        <h1>\(esc(title))</h1>
        <table>
        \(rows)</table>
        </body></html>
        """
    }
}
