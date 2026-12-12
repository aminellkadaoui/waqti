import Foundation
import Observation

/// A label the person puts on a stretch of time while reviewing it: «Instagram between 11:00 and 12:00 was a distraction»
/// (or work). It applies to that time only, not forever, because the same app can be work at another time.
/// `target` is an app bundle ID or a site domain; nil means everything used in that time.
struct ActivityLabel: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case distraction, work }

    var id = UUID()
    var start: Date
    var end: Date
    var target: String?
    var label: Kind
    var createdAt = Date()
    /// A short note shown in the «تصنيفات يدوية» list and on hover (optional so older files still decode).
    var note: String? = nil

    init(id: UUID = UUID(), start: Date, end: Date, target: String?, label: Kind, createdAt: Date = Date(), note: String? = nil) {
        self.id = id; self.start = start; self.end = end; self.target = target; self.label = label; self.createdAt = createdAt; self.note = note
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        target = try c.decodeIfPresent(String.self, forKey: .target)
        label = try c.decode(Kind.self, forKey: .label)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? start
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }

    /// Does this label speak about this piece of activity's app or site?
    func matches(_ e: ActivityEvent) -> Bool {
        guard let t = target, !t.isEmpty else { return true }
        if e.bundleID == t { return true }
        if let d = e.domain { return d == t || d.hasSuffix("." + t) }
        return false
    }
}

/// A piece of time to label: one app or site (or everything, `target` nil) between two times.
/// `exact` spans come from blocks the person selected: clearing them removes any label over that time.
struct LabelSpan: Hashable {
    var target: String?
    var start: Date
    var end: Date
    var exact = false

    /// Selected timeline blocks → one span per app/site, neighbouring pieces merged.
    static func from(_ events: [ActivityEvent]) -> [LabelSpan] {
        let real = events.filter { $0.bundleID != ActivityLabels.manualBundle && $0.end > $0.start }
        let byTarget = Dictionary(grouping: real) { $0.domain ?? $0.bundleID }
        var out: [LabelSpan] = []
        for (t, evs) in byTarget {
            var cur: LabelSpan?
            for e in evs.sorted(by: { $0.start < $1.start }) {
                if var c = cur, e.start.timeIntervalSince(c.end) <= 5 { c.end = max(c.end, e.end); cur = c }
                else { if let c = cur { out.append(c) }; cur = LabelSpan(target: t, start: e.start, end: e.end, exact: true) }
            }
            if let c = cur { out.append(c) }
        }
        return out.sorted { $0.start < $1.start }
    }
}

/// Labels set by hand while reviewing a period, saved in `activity-labels.json`.
/// They come first everywhere distraction is decided (`FocusRules.isOnTask`, the Activities screen, reports).
@Observable
final class ActivityLabels {
    static let manualBundle = "waqt.manual"
    nonisolated(unsafe) static var shared: ActivityLabels = {
        // Hidden launch argument for screenshots: `--labels-file x.json` reads (and writes) another file.
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--labels-file"), i + 1 < a.count { return ActivityLabels(url: URL(fileURLWithPath: a[i + 1])) }
        return ActivityLabels(folder: ActivityLabels.defaultFolder)
    }()

    private(set) var entries: [ActivityLabel] = []
    /// Bumped on every change, so screens can recompute their numbers.
    private(set) var revision = 0
    /// Asked from a menu: write a note for these spans (shown as a popup by MainView).
    var noteRequest: NoteRequest?

    struct NoteRequest: Identifiable { var id = UUID(); var spans: [LabelSpan] }

    private let url: URL

    /// Tests never read or write the person's real labels.
    private static var defaultFolder: URL {
        NSClassFromString("XCTestCase") != nil
            ? FileManager.default.temporaryDirectory.appendingPathComponent("waqt-tests-\(UUID().uuidString)")
            : PrayerStore.defaultFolder
    }

    convenience init(folder: URL) { self.init(url: folder.appendingPathComponent("activity-labels.json")) }

    init(url: URL) {
        self.url = url
        if let d = try? Data(contentsOf: url) { entries = Self.decode(d) }
    }

    /// Reads the file entry by entry: one damaged or unknown entry does not lose the others.
    static func decode(_ d: Data) -> [ActivityLabel] {
        struct Lossy: Decodable { var value: ActivityLabel?
            init(from d: Decoder) throws { value = try? ActivityLabel(from: d) } }
        return ((try? JSONDecoder().decode([Lossy].self, from: d)) ?? []).compactMap(\.value)
    }

    private func save() {
        revision += 1
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .deferredToDate
        try? enc.encode(entries).write(to: url, options: .atomic)
    }

    // MARK: Lookup (the one place every screen asks)

    /// The label for this piece of activity: entries whose time holds the event's midpoint and whose target
    /// matches its app or site; the newest one wins. Time added by hand while away is never labelled.
    static func lookup(_ e: ActivityEvent, in entries: [ActivityLabel]) -> ActivityLabel? {
        guard e.bundleID != manualBundle, !entries.isEmpty else { return nil }
        let mid = e.start.addingTimeInterval(e.end.timeIntervalSince(e.start) / 2)
        var best: ActivityLabel?
        for l in entries where mid >= l.start && mid < l.end && l.matches(e) {
            if best == nil || l.createdAt >= best!.createdAt { best = l }
        }
        return best
    }

    func entry(for e: ActivityEvent) -> ActivityLabel? { Self.lookup(e, in: entries) }
    func label(for e: ActivityEvent) -> ActivityLabel.Kind? { entry(for: e)?.label }

    /// The day's labels, oldest first.
    func entries(from: Date, to: Date) -> [ActivityLabel] {
        entries.filter { $0.end > from && $0.start < to }.sorted { $0.start < $1.start }
    }

    // MARK: Changes

    /// Labels each span; older labels of the same target that lie fully inside it are replaced.
    func set(_ kind: ActivityLabel.Kind, spans: [LabelSpan], note: String? = nil, now: Date = Date()) {
        guard !spans.isEmpty else { return }
        let n = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        for s in spans where s.end > s.start {
            entries.removeAll { $0.target == s.target && $0.start >= s.start && $0.end <= s.end }
            entries.append(ActivityLabel(start: s.start, end: s.end, target: s.target, label: kind, createdAt: now,
                                         note: (n?.isEmpty ?? true) ? nil : n))
        }
        save()
    }

    /// Removes labels over these spans. Longer labels are cut, so the time outside the span keeps its label.
    /// An exact span (selected blocks) clears every label there; otherwise only labels of the same target.
    func clear(spans: [LabelSpan]) {
        var changed = false
        for s in spans where s.end > s.start {
            var out: [ActivityLabel] = []
            for l in entries {
                guard l.end > s.start, l.start < s.end, s.exact || l.target == s.target else { out.append(l); continue }
                changed = true
                if l.start < s.start { var a = l; a.id = UUID(); a.end = s.start; out.append(a) }
                if l.end > s.end { var b = l; b.id = UUID(); b.start = s.end; out.append(b) }
            }
            entries = out
        }
        if changed { save() }
    }

    /// Writes a note on the labels over these spans; spans with no label yet get `kind`.
    func setNote(_ note: String, spans: [LabelSpan], kind: ActivityLabel.Kind) {
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var missing: [LabelSpan] = []
        for s in spans {
            let idx = entries.indices.filter { entries[$0].end > s.start && entries[$0].start < s.end && (s.exact || entries[$0].target == s.target) }
            if idx.isEmpty { missing.append(s) }
            for i in idx { entries[i].note = n.isEmpty ? nil : n; entries[i].label = kind }
        }
        if missing.isEmpty { save() } else { set(kind, spans: missing, note: n) }
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    /// The label shared by all these spans' time, if they all have the same one (for showing a tag).
    func current(_ spans: [LabelSpan]) -> ActivityLabel.Kind? {
        let all = spans.map { s -> ActivityLabel.Kind? in
            let mid = s.start.addingTimeInterval(s.end.timeIntervalSince(s.start) / 2)
            return entries.filter { mid >= $0.start && mid < $0.end && (s.target == nil ? $0.target == nil : ($0.target == nil || $0.target == s.target)) }
                .max { $0.createdAt < $1.createdAt }?.label
        }
        guard let first = all.first ?? nil, all.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}
