import Foundation
import Observation

/// A focus session: a stretch of time for one piece of work. The person decides, for THIS session,
/// what is work and what is a distraction (Instagram can be research while writing a script),
/// and optionally keywords of the project (e.g. «العميل»), so Premiere open on another project
/// does not count as focus. At the end they review the session.
struct FocusSession: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var taskID: UUID? = nil
    var start: Date
    var plannedEnd: Date
    var endedAt: Date? = nil

    /// Apps and sites that are work in this session.
    var workApps: [BlockedApp] = []
    var workSites: [String] = []
    /// Words that must appear in the window title, file path or page address to count as this work.
    var keywords: [String] = []
    /// Parts of work sites that are NOT work (e.g. instagram.com/reels).
    var excludedSites: [String]? = nil
    /// Block the distraction lists during the session (work sites/apps stay open).
    var blockDistractions = true

    // Review, filled at the end
    var rating: Int? = nil           // 1…5
    var distraction: Distraction? = nil
    var note: String = ""
    /// When this session last changed (for the iPhone sync, ios/SYNC.md; optional so older files still decode).
    var updatedAt: Date? = nil

    enum Distraction: String, Codable, CaseIterable { case none, little, lot
        var title: String { switch self { case .none: String(localized: "لا"); case .little: String(localized: "قليلًا"); case .lot: String(localized: "كثيرًا") } }
    }

    var end: Date { endedAt ?? plannedEnd }
    var isRunning: Bool { endedAt == nil && Date() < plannedEnd }
}

/// What the session looked like, computed from the tracked activity.
struct SessionReport {
    struct Item: Identifiable { var id: String; var title: String; var bundleID: String?; var domain: String?; var duration: TimeInterval; var onTask: Bool }
    var onTask: TimeInterval = 0
    var offTask: TimeInterval = 0
    var away: TimeInterval = 0
    var items: [Item] = []
    /// Longest stretch of work without leaving it.
    var longestStreak: TimeInterval = 0
    var focusPercent: Int { onTask + offTask > 0 ? Int((onTask / (onTask + offTask) * 100).rounded()) : 0 }
}

enum FocusRules {
    /// Is this piece of activity the work of the session?
    /// A label set by hand for that time (ActivityLabels) comes first; then the session's own rules.
    static func isOnTask(_ e: ActivityEvent, _ s: FocusSession, labels: ActivityLabels = .shared) -> Bool {
        if let l = labels.label(for: e) { return l == .work }
        let appOK = s.workApps.contains { $0.bundleID == e.bundleID }
        let siteOK = e.domain.map { d in s.workSites.contains { siteMatches($0, domain: d, url: e.url) } } ?? false
        guard appOK || siteOK else { return false }
        if siteOK, let d = e.domain, SiteFeatures.isExcluded(s.excludedSites ?? [], domain: d, url: e.url) { return false }
        // Work sites count as they are; work apps must show a project keyword when keywords are set.
        if siteOK || s.keywords.isEmpty { return true }
        let hay = (e.title + " " + (e.url ?? "")).lowercased()
        return s.keywords.contains { !$0.isEmpty && hay.contains($0.lowercased()) }
    }

    static func report(_ s: FocusSession, events: [ActivityEvent]) -> SessionReport {
        var r = SessionReport()
        var grouped: [String: SessionReport.Item] = [:]
        var streak: TimeInterval = 0, lastEnd: Date? = nil
        for e in events.sorted(by: { $0.start < $1.start }) {
            let on = isOnTask(e, s)
            if on { r.onTask += e.duration } else { r.offTask += e.duration }
            let key = (e.domain ?? e.bundleID) + (on ? "|on" : "|off")
            var it = grouped[key] ?? .init(id: key, title: e.domain ?? e.appName, bundleID: e.domain == nil ? e.bundleID : nil, domain: e.domain, duration: 0, onTask: on)
            it.duration += e.duration
            grouped[key] = it
            if on, let l = lastEnd, e.start.timeIntervalSince(l) < 90 { streak += e.duration } else if on { streak = e.duration } else { streak = 0 }
            r.longestStreak = max(r.longestStreak, streak)
            lastEnd = on ? e.end : nil
        }
        r.away = max(0, s.end.timeIntervalSince(s.start) - r.onTask - r.offTask)
        r.items = grouped.values.sorted { $0.duration > $1.duration }
        return r
    }
}

@Observable
final class FocusStore {
    var sessions: [FocusSession] = [] { didSet { save() } }
    /// Session waiting for its review (shown as a sheet).
    var reviewing: FocusSession?
    var showStart = false
    var startTitle = ""
    var startTaskID: UUID?
    /// Duration picked on the Focus screen (25/50/90), used by the start sheet.
    var startMinutes: Int?

    private let url: URL
    private var timer: Timer?
    private weak var engine: BlockEngine?
    private weak var calendar: CalendarSync?
    private weak var eventWork: EventWorkStore?
    private weak var tracker: ActivityTracker?
    weak var tasks: TaskStore?
    weak var prayers: PrayerStore?
    weak var planSlips: PlanSlipStore?
    private var lastSlipScan = Date.distantPast
    private var warnedAt: Date?
    /// Events already turned into a session (so finishing one does not restart it).
    private var startedEvents = Set<String>()

    private var loading = false
    /// Called after every local change (the iPhone sync uses it to sync soon after).
    @ObservationIgnored var onLocalChange: (() -> Void)?

    init(folder: URL = PrayerStore.defaultFolder) {
        url = folder.appendingPathComponent("sessions.json")
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode([FocusSession].self, from: d) { sessions = s }
    }

    static func encode(_ s: [FocusSession]) -> Data? { try? JSONEncoder().encode(s) }

    /// Last time anything changed on this Mac (sync uses it for sessions without `updatedAt`).
    var lastLocalChange: Date {
        get { UserDefaults.standard.object(forKey: "sessionsLastLocalChange") as? Date
              ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "sessionsLastLocalChange") }
    }
    /// Sessions deleted on this Mac, so sync does not bring them back from the iPhone's copy.
    var deletedIDs: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: "sessionsDeletedIDs") ?? []).compactMap(UUID.init)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: "sessionsDeletedIDs") }
    }

    private func save() {
        guard !loading else { return }
        lastLocalChange = Date()
        write()
        onLocalChange?()
    }

    private func write() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.encode(sessions)?.write(to: url, options: .atomic)
    }

    /// Replaces the sessions with the result of a sync, in one save (not counted as a local change).
    func replace(with s: [FocusSession]) {
        loading = true
        sessions = s
        loading = false
        write()
        if let r = reviewing, let fresh = s.first(where: { $0.id == r.id }) { reviewing = fresh }
    }

    var running: FocusSession? { sessions.last { $0.isRunning } }

    func attach(_ engine: BlockEngine, calendar: CalendarSync? = nil, eventWork: EventWorkStore? = nil, tracker: ActivityTracker? = nil) {
        self.engine = engine
        self.tracker = tracker
        self.calendar = calendar
        self.eventWork = eventWork
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    func start(_ s: FocusSession) {
        if let r = running { finish(r.id) }
        var s = s
        s.updatedAt = Date()
        sessions.append(s)
        tick()
    }

    var distractionWarnings = UserDefaults.standard.object(forKey: "distractionWarnings") as? Bool ?? true {
        didSet { UserDefaults.standard.set(distractionWarnings, forKey: "distractionWarnings") }
    }

    func update(_ id: UUID, _ change: (inout FocusSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        var s = sessions[i]
        change(&s)
        guard s != sessions[i] else { return }
        s.updatedAt = Date()
        sessions[i] = s
    }

    func finish(_ id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        if sessions[i].endedAt == nil {
            var s = sessions[i]
            s.endedAt = min(Date(), s.plannedEnd)
            s.updatedAt = Date()
            sessions[i] = s
        }
        engine?.sessionBlock = nil
        reviewing = sessions[i]
    }

    func saveReview(_ s: FocusSession) {
        var s = s
        s.updatedAt = Date()
        if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s }
        reviewing = nil
    }

    /// Mark something that was counted as distraction as work, for this session (and its review).
    func markAsWork(_ id: UUID, item: SessionReport.Item) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        var s = sessions[i]
        if let d = item.domain, !s.workSites.contains(d) { s.workSites.append(d) }
        if let b = item.bundleID, !s.workApps.contains(where: { $0.bundleID == b }) { s.workApps.append(BlockedApp(bundleID: b, name: item.title)) }
        if s != sessions[i] { s.updatedAt = Date(); sessions[i] = s }
        if reviewing?.id == id { reviewing = sessions[i] }
    }

    /// A calendar event with a work definition becomes a focus session while it happens.
    private func startSessionForCurrentEvent() {
        guard running == nil, let cal = calendar, cal.authorized, let ew = eventWork, !ew.rules.isEmpty else { return }
        let now = Date()
        let pred = cal.store.predicateForEvents(withStart: now.addingTimeInterval(-60), end: now.addingTimeInterval(60), calendars: nil)
        for e in cal.store.events(matching: pred) where !e.isAllDay && e.startDate <= now && e.endDate > now {
            let key = (e.eventIdentifier ?? "") + "@\(e.startDate.timeIntervalSince1970)"
            guard !startedEvents.contains(key), let rule = ew.rule(for: e) else { continue }
            startedEvents.insert(key)
            var s = rule.session(for: e)
            s.start = max(e.startDate, now.addingTimeInterval(-60))
            s.updatedAt = Date()
            sessions.append(s)
            Notifier.show(String(localized: "بدأت جلسة: \(e.title ?? "")"), String(localized: "حسب ما حددته لهذا الحدث في التقويم."), kind: .session)
            return
        }
    }

    /// 3 minutes in a row on something that is not this session's work → one gentle warning.
    private func warnIfDistracted(_ s: FocusSession) {
        guard distractionWarnings else { return }
        let now = Date()
        guard let db = tracker?.db, let evs = try? db.events(from: now.addingTimeInterval(-180), to: now), !evs.isEmpty else { return }
        let off = evs.filter { !FocusRules.isOnTask($0, s) }.reduce(0) { $0 + $1.duration }
        guard off >= 170, warnedAt.map({ now.timeIntervalSince($0) > 600 }) ?? true else { return }
        warnedAt = now
        let what = evs.last.map { $0.domain ?? $0.appName } ?? ""
        Notifier.show(String(localized: "انتبه: أنت خارج «\(s.title)»"), String(localized: "\(what) ليس من عمل هذه الجلسة. عُد إلى ما خطّطت له."), kind: .distraction)
    }

    private func tick() {
        DailyReport.check(tracker: tracker, focus: self, tasks: tasks, prayers: prayers)
        Wellbeing.checkMoveReminder(tracker: tracker)
        if Date().timeIntervalSince(lastSlipScan) > 60, let cal = calendar {
            lastSlipScan = Date()
            planSlips?.scan(calendar: cal, tracker: tracker, eventWork: eventWork)
        }
        guard let engine else { return }
        // A session that reached its end goes to review.
        if let s = sessions.last(where: { $0.endedAt == nil && Date() >= $0.plannedEnd }) { finish(s.id); return }
        startSessionForCurrentEvent()
        guard let s = running else { engine.sessionBlock = nil; return }
        warnIfDistracted(s)
        guard s.blockDistractions else { engine.sessionBlock = nil; return }
        // Everything on the block lists, minus what is work in this session.
        let others = engine.blocks.filter { !BlockList.isQuickFocus($0) }
        var sites = Set(others.flatMap(\.sites))
        if sites.isEmpty { sites = Set(SiteCategories.all[0].1 + SiteCategories.all[1].1) }
        sites = sites.filter { site in !s.workSites.contains { site == $0 || site.hasPrefix($0 + "/") || $0.hasPrefix(site) } }
        var b = BlockList.new(String(localized: "جلسة: \(s.title)"))
        b.id = s.id
        b.enabled = true
        b.sites = sites.sorted()
        b.apps = Array(Dictionary(others.flatMap(\.apps).map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a }).values)
            .filter { a in !s.workApps.contains { $0.bundleID == a.bundleID } }
        if engine.sessionBlock != b { engine.sessionBlock = b }
    }
}
