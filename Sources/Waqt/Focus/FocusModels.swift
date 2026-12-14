import Foundation
import Observation

/// A focus session: a stretch of time for one piece of work. The person decides, for THIS session,
/// what is work and what is a distraction (Instagram can be research while writing a report),
/// and optionally keywords of the project (e.g. «التقرير»), so the same app open on another project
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
    /// «قائمة الحظر» of this session: one block list (preset); nil = all lists together.
    var presetID: UUID? = nil

    // Review, filled at the end
    var rating: Int? = nil           // 1…5
    var distraction: Distraction? = nil
    var note: String = ""
    /// When this session last changed (for the iPhone sync, ios/SYNC.md; optional so older files still decode).
    var updatedAt: Date? = nil
    /// Stretches when the session stood still for a prayer (optional so older files still decode).
    /// Paused time counts neither as focus nor as distraction.
    var pauses: [Pause]? = nil

    /// A stop for a prayer: from its get-ready time until «استئناف» (`end` is nil while paused).
    struct Pause: Codable, Hashable {
        var start: Date
        var end: Date? = nil
        /// PrayerStore.Occurrence id ("maghrib@…"), so one prayer pauses a session only once.
        var prayerID: String? = nil
    }

    enum Distraction: String, Codable, CaseIterable { case none, little, lot
        var title: String { switch self { case .none: String(localized: "لا"); case .little: String(localized: "قليلًا"); case .lot: String(localized: "كثيرًا") } }
    }

    var end: Date { endedAt ?? plannedEnd }
    /// Running includes «متوقفة للصلاة»: the session is not over, it waits for «استئناف».
    var isRunning: Bool { endedAt == nil && (isPaused || Date() < plannedEnd) }

    /// The open pause, while the session stands still for a prayer.
    var openPause: Pause? { endedAt == nil ? pauses?.last.flatMap { $0.end == nil ? $0 : nil } : nil }
    var isPaused: Bool { openPause != nil }

    /// Time left on the countdown (frozen while paused).
    func remaining(at now: Date = Date()) -> TimeInterval {
        max(0, plannedEnd.timeIntervalSince(openPause?.start ?? now))
    }

    /// Paused stretches as closed intervals (an open pause runs until `now`).
    func pauseIntervals(now: Date = Date()) -> [DateInterval] {
        (pauses ?? []).compactMap { p in
            let e = p.end ?? max(now, p.start)
            return e > p.start ? DateInterval(start: p.start, end: e) : nil
        }
    }

    /// Is this moment inside the session and not in a prayer pause?
    func covers(_ date: Date, now: Date = Date()) -> Bool {
        date >= start && date < end && !pauseIntervals(now: now).contains { date >= $0.start && date < $0.end }
    }

    /// Session time between `from` and `to` (at most until now), without the prayer pauses.
    func activeTime(from: Date = .distantPast, to: Date = .distantFuture, now: Date = Date()) -> TimeInterval {
        let a = max(start, from), b = min(end, to, now)
        guard b > a else { return 0 }
        let paused = pauseIntervals(now: now).reduce(0.0) { t, p in t + max(0, min(p.end, b).timeIntervalSince(max(p.start, a))) }
        return max(0, b.timeIntervalSince(a) - paused)
    }

    /// The events cut to the session's working time (prayer pauses removed).
    func activeEvents(_ events: [ActivityEvent], now: Date = Date()) -> [ActivityEvent] {
        let gaps = pauseIntervals(now: now)
        guard !gaps.isEmpty else { return events }
        return events.flatMap { e -> [ActivityEvent] in
            var pieces = [e]
            for g in gaps {
                pieces = pieces.flatMap { x -> [ActivityEvent] in
                    guard x.end > g.start, x.start < g.end else { return [x] }
                    var out: [ActivityEvent] = []
                    if x.start < g.start { var a = x; a.end = g.start; out.append(a) }
                    if x.end > g.end { var b = x; b.start = g.end; out.append(b) }
                    return out
                }
            }
            return pieces
        }
    }
}

/// «الصلاة أولًا»: a focus session never runs over a prayer. Pure rules, tested in FocusTests.
enum PrayerPause {
    /// The prayer times for the start UI. `--fake-prayer-warning` (hidden, for snapshots) adds
    /// a Maghrib whose get-ready time is 16 minutes from launch.
    static func occurrences(_ prayers: PrayerStore) -> [PrayerStore.Occurrence] {
        guard CommandLine.arguments.contains("--fake-prayer-warning") else { return prayers.occurrences() }
        return [PrayerStore.Occurrence(prayer: .maghrib, date: fakeAdhan, city: "")]
    }
    private static let fakeAdhan = Date().addingTimeInterval(TimeInterval((BlockEngine.prepMinutes + 16) * 60 + 30))

    /// Get-ready time of a prayer (adhan − BlockEngine.prepMinutes).
    static func prepTime(_ o: PrayerStore.Occurrence, prepMinutes: Int = BlockEngine.prepMinutes) -> Date {
        o.date.addingTimeInterval(TimeInterval(-prepMinutes * 60))
    }

    /// First prayer (sunrise excluded) whose get-ready time falls inside [start, end): the start warning.
    static func crossing(start: Date, end: Date, occurrences: [PrayerStore.Occurrence], prepMinutes: Int = BlockEngine.prepMinutes) -> PrayerStore.Occurrence? {
        occurrences.first { $0.prayer.isPrayer && prepTime($0, prepMinutes: prepMinutes) > start && prepTime($0, prepMinutes: prepMinutes) < end }
    }

    /// Whole minutes from `start` to the get-ready time (for «اجعلها تنتهي قبل الصلاة»).
    static func minutesBefore(_ o: PrayerStore.Occurrence, from start: Date, prepMinutes: Int = BlockEngine.prepMinutes) -> Int {
        max(1, Int(prepTime(o, prepMinutes: prepMinutes).timeIntervalSince(start) / 60))
    }

    /// The prayer whose time it is now (from its get-ready time to the end of its on-time window).
    static func current(at now: Date, occurrences: [PrayerStore.Occurrence], graceMinutes: Int, prepMinutes: Int = BlockEngine.prepMinutes) -> PrayerStore.Occurrence? {
        occurrences.last { $0.prayer.isPrayer && prepTime($0, prepMinutes: prepMinutes) <= now && now < $0.date.addingTimeInterval(TimeInterval(graceMinutes * 60)) }
    }

    /// The prayer that should pause this running session now, if any: its get-ready time came
    /// after the session started and before its planned end, it is still inside its window,
    /// and it has not paused this session already.
    static func due(for s: FocusSession, occurrences: [PrayerStore.Occurrence], now: Date, graceMinutes: Int, prepMinutes: Int = BlockEngine.prepMinutes) -> PrayerStore.Occurrence? {
        guard s.endedAt == nil, !s.isPaused else { return nil }
        let done = Set((s.pauses ?? []).compactMap(\.prayerID))
        return occurrences.first { o in
            let prep = prepTime(o, prepMinutes: prepMinutes)
            return o.prayer.isPrayer && !done.contains(o.id) && prep > s.start && prep < s.plannedEnd && prep <= now
                && now < o.date.addingTimeInterval(TimeInterval(graceMinutes * 60))
        }
    }

    /// Stops the countdown at `at` (kept: the remaining time).
    static func pause(_ s: inout FocusSession, at: Date, prayerID: String?) {
        guard !s.isPaused else { return }
        s.pauses = (s.pauses ?? []) + [FocusSession.Pause(start: max(at, s.start), prayerID: prayerID)]
    }

    /// Continues the countdown: the planned end moves by the time spent paused.
    static func resume(_ s: inout FocusSession, at: Date) {
        guard var ps = s.pauses, let i = ps.indices.last, ps[i].end == nil else { return }
        let end = max(at, ps[i].start)
        ps[i].end = end
        s.pauses = ps
        s.plannedEnd = s.plannedEnd.addingTimeInterval(end.timeIntervalSince(ps[i].start))
    }

    /// Ending a paused session: it ended when it stopped for the prayer.
    static func endWhilePaused(_ s: inout FocusSession) {
        guard let p = s.openPause, var ps = s.pauses else { return }
        ps.removeLast()
        s.pauses = ps.isEmpty ? nil : ps
        s.endedAt = min(p.start, s.plannedEnd)
    }
}

/// What the session looked like, computed from the tracked activity.
struct SessionReport {
    struct Item: Identifiable { var id: String; var title: String; var bundleID: String?; var domain: String?; var duration: TimeInterval; var onTask: Bool }
    var onTask: TimeInterval = 0
    /// Distraction: neither the session's work nor one of its work apps/sites.
    var offTask: TimeInterval = 0
    /// In a work app or site, but on another project (its keywords don't show): not a distraction.
    var otherWork: TimeInterval = 0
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

    /// In one of the session's work apps or work sites (whatever project the window shows).
    /// Time there may count for another project, but it is never a distraction.
    static func isWorkTool(_ e: ActivityEvent, _ s: FocusSession) -> Bool {
        if s.workApps.contains(where: { $0.bundleID == e.bundleID }) { return true }
        guard let d = e.domain, s.workSites.contains(where: { siteMatches($0, domain: d, url: e.url) }) else { return false }
        return !SiteFeatures.isExcluded(s.excludedSites ?? [], domain: d, url: e.url)
    }

    /// Distraction inside a plan: neither on task nor in a work app/site, unless labelled by hand.
    static func isDistraction(_ e: ActivityEvent, _ s: FocusSession, labels: ActivityLabels = .shared) -> Bool {
        if let l = labels.label(for: e) { return l == .distraction }
        return !isOnTask(e, s, labels: labels) && !isWorkTool(e, s)
    }

    static func report(_ s: FocusSession, events: [ActivityEvent]) -> SessionReport {
        var r = SessionReport()
        var grouped: [String: SessionReport.Item] = [:]
        var streak: TimeInterval = 0, lastEnd: Date? = nil
        for e in s.activeEvents(events).sorted(by: { $0.start < $1.start }) {
            let on = isOnTask(e, s)
            let bad = !on && isDistraction(e, s)
            if on { r.onTask += e.duration } else if bad { r.offTask += e.duration } else { r.otherWork += e.duration }
            let key = (e.domain ?? e.bundleID) + (bad ? "|off" : "|on")
            var it = grouped[key] ?? .init(id: key, title: e.domain ?? e.appName, bundleID: e.domain == nil ? e.bundleID : nil, domain: e.domain, duration: 0, onTask: !bad)
            it.duration += e.duration
            grouped[key] = it
            if on, let l = lastEnd, e.start.timeIntervalSince(l) < 90 { streak += e.duration } else if on { streak = e.duration } else { streak = 0 }
            r.longestStreak = max(r.longestStreak, streak)
            lastEnd = on ? e.end : nil
        }
        r.away = max(0, s.activeTime() - r.onTask - r.offTask - r.otherWork)
        r.items = grouped.values.sorted { $0.duration > $1.duration }
        return r
    }
}

@Observable
final class FocusStore {
    var sessions: [FocusSession] = [] { didSet { save() } }
    /// Session waiting for its review (shown as a sheet).
    var reviewing: FocusSession?
    var showStart = false { didSet { if !showStart { editingID = nil } } }
    /// The running session being edited in the start sheet (nil = the sheet starts a new session).
    var editingID: UUID?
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
    weak var prayerLog: PrayerLogStore?
    weak var planSlips: PlanSlipStore?
    /// Opens the main window (set by the menu bar at launch), for «إنهاء الجلسة» from the resume card.
    @ObservationIgnored var openMain: (() -> Void)?
    /// Prayer pauses already offered «استئناف» (once each per launch).
    private var offeredResume = Set<String>()
    /// Start sheet: «اجعلها تنتهي قبل الصلاة» picked on the Focus screen card.
    var startEndBeforePrayer = false
    /// Start sheet: «قائمة الحظر» picked on the Focus screen card (nil = all lists).
    var startPresetID: UUID?
    var startPresetPicked = false

    /// The block list used last for a session with this title (a calendar event's title, e.g. «الدراسة»).
    static func rememberedPreset(for title: String) -> UUID? {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let d = UserDefaults.standard.dictionary(forKey: "presetForTitle") as? [String: String] else { return nil }
        return d[t].flatMap(UUID.init)
    }
    static func rememberPreset(_ id: UUID?, for title: String) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !AppDelegate.snapshotRun else { return }
        var d = (UserDefaults.standard.dictionary(forKey: "presetForTitle") as? [String: String]) ?? [:]
        d[t] = id?.uuidString
        UserDefaults.standard.set(d, forKey: "presetForTitle")
    }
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
        PrayerNag.shared.onAnswered = { [weak self] in self?.offerResumeIfReady() }
        tick()
    }

    /// Opens the start sheet on the running session to change its name, length, work apps/sites or block list.
    func openEdit(_ id: UUID) { editingID = id; showStart = true }

    /// Applies an edit to a session and re-applies its blocking at once.
    func edit(_ id: UUID, _ change: (inout FocusSession) -> Void) {
        update(id, change)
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
            if s.isPaused { PrayerPause.endWhilePaused(&s); PrayerNag.shared.closeResume() }
            else { s.endedAt = min(Date(), s.plannedEnd) }
            s.updatedAt = Date()
            sessions[i] = s
        }
        engine?.sessionBlock = nil
        reviewing = sessions[i]
    }

    // MARK: Prayer pause («الصلاة أولًا»)

    /// Stops the session for a prayer: the remaining time is kept, the session's blocking is lifted.
    func pause(_ id: UUID, for o: PrayerStore.Occurrence, at: Date) {
        update(id) { PrayerPause.pause(&$0, at: at, prayerID: o.id) }
        engine?.sessionBlock = nil
        guard let s = sessions.first(where: { $0.id == id }) else { return }
        Notifier.show(String(localized: "توقفت الجلسة لصلاة \(o.prayer.localizedName)"),
                      String(localized: "«\(s.title)» متوقفة حتى تصلّي. بقي \(durationText(s.remaining())) تكملها بعد الصلاة."), kind: .session)
    }

    /// «استئناف»: the countdown continues with the remaining minutes, blocking comes back.
    func resume(_ id: UUID) {
        update(id) { PrayerPause.resume(&$0, at: Date()) }
        PrayerNag.shared.closeResume()
        tick()
    }

    /// The prayer this paused session waits for.
    func pausedPrayer(_ s: FocusSession) -> PrayerStore.Occurrence? {
        guard let id = s.openPause?.prayerID else { return nil }
        return prayers?.occurrences().first { $0.id == id }
    }

    /// After the prayer is confirmed (any way: «صلّيت», the prayer list, an away entry, «أنا ذاهب الآن»),
    /// or once its on-time window is over, offer «استئناف الجلسة» in the prayer card.
    /// Not resumed within the window: it stays paused and is asked again when the app opens.
    func offerResumeIfReady() {
        guard !AppDelegate.snapshotRun else { return }
        if let s = running, let p = s.openPause {
            let key = p.prayerID ?? "\(p.start.timeIntervalSince1970)"
            guard !offeredResume.contains(key), ready(pausedPrayer(s)) else { return }
            offeredResume.insert(key)
            let id = s.id
            PrayerNag.shared.offerResume(title: s.title, prayer: pausedPrayer(s)?.prayer.localizedName, minutesLeft: Int((s.remaining() / 60).rounded(.up)),
                                         resume: { [weak self] in self?.resume(id) },
                                         end: { [weak self] in self?.finish(id); self?.openMain?() })
        } else if let engine, let q = engine.quickPause {
            let key = "quick|" + (q.prayerID ?? "")
            let o = prayers?.occurrences().first { $0.id == q.prayerID }
            guard !offeredResume.contains(key), ready(o) else { return }
            offeredResume.insert(key)
            PrayerNag.shared.offerResume(title: BlockList.quickFocusName, prayer: o?.prayer.localizedName, minutesLeft: Int((q.remaining / 60).rounded(.up)),
                                         resume: { [weak engine] in engine?.resumeQuickFocus(); PrayerNag.shared.closeResume() },
                                         end: { [weak engine] in engine?.quickPause = nil; PrayerNag.shared.closeResume() })
        }
    }

    /// The prayer was confirmed, or its on-time window is over.
    private func ready(_ o: PrayerStore.Occurrence?) -> Bool {
        guard let o else { return true }
        if prayerLog?.manual[o.id] == true || PrayerNag.shared.prayedAlready(o) { return true }
        return Date() >= o.date.addingTimeInterval(TimeInterval((prayerLog?.graceMinutes ?? 60) * 60))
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
            s.presetID = Self.rememberedPreset(for: s.title)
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
        let off = evs.filter { FocusRules.isDistraction($0, s) }.reduce(0) { $0 + $1.duration }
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
        let now = Date()
        // Prayer always wins: at a prayer's get-ready time the running session stops and waits.
        if !AppDelegate.snapshotRun, let s = running, !s.isPaused, let ps = prayers,
           let o = PrayerPause.due(for: s, occurrences: ps.occurrences(), now: now, graceMinutes: prayerLog?.graceMinutes ?? 60) {
            pause(s.id, for: o, at: min(now, max(s.start, PrayerPause.prepTime(o))))
        }
        // A session that reached its end goes to review (a paused one waits for «استئناف»).
        if let s = sessions.last(where: { $0.endedAt == nil && !$0.isPaused && now >= $0.plannedEnd }) { finish(s.id); return }
        startSessionForCurrentEvent()
        if running == nil, engine.quickPause != nil { offerResumeIfReady() }
        engine.sessionEndsAt = running?.plannedEnd
        guard let s = running else { engine.sessionBlock = nil; return }
        if s.isPaused { engine.sessionBlock = nil; offerResumeIfReady(); return }
        warnIfDistracted(s)
        guard s.blockDistractions else { engine.sessionBlock = nil; return }
        // The session's block list (or all lists), minus what is work in this session.
        var b = engine.contents(preset: s.presetID)
        b.name = s.presetID == nil ? String(localized: "جلسة: \(s.title)") : b.name
        b.id = s.id
        b.enabled = true
        b.sites = b.sites.filter { site in !s.workSites.contains { site == $0 || site.hasPrefix($0 + "/") || $0.hasPrefix(site) } }
        b.apps = b.apps.filter { a in !s.workApps.contains { $0.bundleID == a.bundleID } }
        if engine.sessionBlock != b { engine.sessionBlock = b }
    }
}
