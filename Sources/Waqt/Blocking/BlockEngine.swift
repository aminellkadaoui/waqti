import AppKit
import EventKit
import Foundation
import Observation
import UserNotifications

/// Keeps the block lists, decides every 2 seconds which ones are on, closes blocked apps,
/// and writes the list of blocked websites for the system service (BlockerService) to apply.
@Observable
final class BlockEngine {
    var blocks: [BlockList] = [] { didSet { save() } }
    /// Blocks on right now (enabled, in schedule, not in a break or prayer pause), plus a running focus session's block.
    private(set) var active: [BlockList] = []
    /// Set by FocusStore while a focus session that blocks distractions is running.
    var sessionBlock: BlockList?
    /// End of the running session (for the extension's «remaining time»), set by FocusStore.
    var sessionEndsAt: Date?
    /// Page rules of everything on now, for the browser extension (ExtensionBridge).
    var activeWebRules: WebRules.RuleSet {
        active.reduce(into: WebRules.RuleSet()) { $0.merge($1.webRules) }
    }
    private(set) var pausedForPrayer: [UUID: Date] = [:]
    /// Times a blocked app or site was opened today.
    private(set) var attemptsToday = 0
    /// Ends of the on-demand "freeze the Mac" mode.
    var freezeUntil: Date? { didSet { if !AppDelegate.snapshotRun { UserDefaults.standard.set(freezeUntil, forKey: "freezeUntil") }; applyFreeze() } }
    /// «تجميد الجهاز» schedule and allowed apps (freeze.json).
    var freezePlan = FreezePlan() { didSet { saveFreezePlan(); applyFreeze() } }
    /// End of the freeze running now (manual or scheduled), nil when the Mac is not frozen.
    private(set) var frozenUntil: Date?
    /// Real time for locks and schedules: the Mac's clock minus any change made to it (see ClockGuard).
    private(set) var clock: ClockGuard = (UserDefaults.standard.data(forKey: "clockGuard")).flatMap { try? JSONDecoder().decode(ClockGuard.self, from: $0) } ?? ClockGuard()
    var trustedNow: Date { clock.now() }
    /// The engine of the running app (for the quit check in AppDelegate).
    static weak var current: BlockEngine?
    /// Quick focus stopped for a prayer (kept across restarts): the time it still had.
    struct QuickPause: Codable, Equatable { var remaining: TimeInterval; var prayerID: String?; var at: Date }
    var quickPause: QuickPause? = BlockEngine.loadQuickPause() {
        didSet { UserDefaults.standard.set(quickPause.flatMap { try? JSONEncoder().encode($0) }, forKey: "quickFocusPause") }
    }
    private static func loadQuickPause() -> QuickPause? {
        (UserDefaults.standard.data(forKey: "quickFocusPause")).flatMap { try? JSONDecoder().decode(QuickPause.self, from: $0) }
    }
    var prayerFreezeMinutes = UserDefaults.standard.integer(forKey: "prayerFreezeMinutes") { didSet { UserDefaults.standard.set(prayerFreezeMinutes, forKey: "prayerFreezeMinutes") } }

    private let folder: URL
    private var timer: Timer?
    private weak var prayers: PrayerStore?
    private weak var calendar: CalendarSync?
    private weak var tracker: ActivityTracker?
    private var liveCalendarEvents: [(calendarID: String, start: Date, end: Date)] = []
    private var calendarFetchedAt = Date.distantPast
    private var attemptsDay = Calendar.current.startOfDay(for: .now)

    init(folder: URL = PrayerStore.defaultFolder) {
        self.folder = folder
        if let d = try? Data(contentsOf: folder.appendingPathComponent("blocks.json")),
           let b = try? JSONDecoder().decode([BlockList].self, from: d) { blocks = b }
        if let d = try? Data(contentsOf: folder.appendingPathComponent("freeze.json")),
           let p = try? JSONDecoder().decode(FreezePlan.self, from: d) { freezePlan = p }
        // The root service keeps the freeze's end too: deleting the app's settings does not end it.
        let kept = BlockerDaemon.keptFreezeUntil()
        let own = UserDefaults.standard.object(forKey: "freezeUntil") as? Date
        freezeUntil = [own, kept].compactMap { $0 }.max()
        attemptsToday = UserDefaults.standard.integer(forKey: "attempts-\(Self.dayKey(.now))")
    }

    static var stateURL: URL { PrayerStore.defaultFolder.appendingPathComponent("blocker-state.json") }
    static func dayKey(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }

    private func saveFreezePlan() {
        guard !AppDelegate.snapshotRun else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(freezePlan).write(to: folder.appendingPathComponent("freeze.json"), options: .atomic)
    }

    private func save() {
        // A snapshot run is a hidden second copy of the app: it never writes the user's lists.
        guard !AppDelegate.snapshotRun else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(blocks).write(to: folder.appendingPathComponent("blocks.json"), options: .atomic)
    }

    func start(prayers: PrayerStore, calendar: CalendarSync, tracker: ActivityTracker) {
        guard timer == nil else { return }
        Self.current = self
        self.prayers = prayers; self.calendar = calendar; self.tracker = tracker
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.enforce(app) }
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in self?.calendarFetchedAt = .distantPast }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        ExtensionBridge.shared.start(engine: self)
        tick()
    }

    // MARK: Decide

    func isOn(_ b: BlockList, at now: Date = Date()) -> Bool {
        guard b.enabled, inSchedule(b, at: now) else { return false }
        if inBreak(b, at: now) { return false }
        if b.prayerPauseMinutes > 0, let p = prayers?.occurrences().last(where: { $0.date <= now }),
           now < p.date.addingTimeInterval(TimeInterval(b.prayerPauseMinutes * 60)) { return false }
        return true
    }

    func inSchedule(_ b: BlockList, at now: Date) -> Bool {
        switch b.schedule.mode {
        case .always: return b.schedule.startAt.map { now >= $0 } ?? true
        case .weekly:
            let c = Calendar.current
            let w = c.component(.weekday, from: now), m = c.component(.hour, from: now) * 60 + c.component(.minute, from: now)
            return b.schedule.slots.contains { $0.contains(weekday: w, minute: m) }
        case .calendar:
            return liveCalendarEvents.contains { b.schedule.calendarIDs.contains($0.calendarID) && $0.start <= now && now < $0.end }
        }
    }

    /// Start of the current scheduled stretch, for Pomodoro counting.
    private func periodStart(_ b: BlockList, at now: Date) -> Date {
        let c = Calendar.current
        switch b.schedule.mode {
        case .always: return c.startOfDay(for: now)
        case .weekly:
            let w = c.component(.weekday, from: now), m = c.component(.hour, from: now) * 60 + c.component(.minute, from: now)
            let s = b.schedule.slots.first { $0.contains(weekday: w, minute: m) }?.start ?? 0
            return c.startOfDay(for: now).addingTimeInterval(TimeInterval(s * 60))
        case .calendar:
            return liveCalendarEvents.filter { b.schedule.calendarIDs.contains($0.calendarID) && $0.start <= now && now < $0.end }.map(\.start).min() ?? now
        }
    }

    func inBreak(_ b: BlockList, at now: Date) -> Bool {
        switch b.breakRule.kind {
        case .none: return false
        case .pomodoro:
            let cycle = Double(b.breakRule.workMinutes + b.breakRule.restMinutes) * 60
            guard cycle > 0 else { return false }
            let t = now.timeIntervalSince(periodStart(b, at: now)).truncatingRemainder(dividingBy: cycle)
            return t >= Double(b.breakRule.workMinutes) * 60
        case .allowance:
            guard let used = allowanceUsed(b, at: now) else { return false }
            return used < Double(b.breakRule.allowanceMinutes) * 60
        }
    }

    /// Time spent today on the block's sites and apps (for the allowance break).
    private func allowanceUsed(_ b: BlockList, at now: Date) -> TimeInterval? {
        guard let db = tracker?.db,
              let evs = try? db.events(from: Calendar.current.startOfDay(for: now), to: now) else { return nil }
        return evs.filter { e in
            b.apps.contains { $0.bundleID == e.bundleID } || (e.domain.map { d in b.sites.contains { siteMatches($0, domain: d, url: e.url) } } ?? false)
        }.reduce(0) { $0 + $1.duration }
    }

    // MARK: Live status (cards)

    func status(_ b: BlockList) -> BlockStatus {
        let now = trustedNow
        guard b.enabled else { return .off }
        guard inSchedule(b, at: now) else {
            switch b.schedule.mode {
            case .weekly: return BlockSchedule.nextStart(cells: b.schedule.cells, after: now).map { .startsAt($0) } ?? .waiting
            case .calendar:
                let next = liveCalendarEvents.filter { b.schedule.calendarIDs.contains($0.calendarID) && $0.start > now }.map(\.start).min()
                return next.map { .startsAt($0) } ?? .waiting
            case .always: return b.schedule.startAt.map { .startsAt($0) } ?? .waiting
            }
        }
        if b.prayerPauseMinutes > 0, let p = prayers?.occurrences().last(where: { $0.date <= now }) {
            let end = p.date.addingTimeInterval(TimeInterval(b.prayerPauseMinutes * 60))
            if now < end { return .prayerPause(until: end) }
        }
        switch b.breakRule.kind {
        case .pomodoro where inBreak(b, at: now):
            return .onBreak(left: nextChange(b, at: now).map { $0.timeIntervalSince(now) } ?? 0)
        case .allowance where inBreak(b, at: now):
            let used = allowanceUsed(b, at: now) ?? 0
            return .allowance(left: Double(b.breakRule.allowanceMinutes) * 60 - used)
        default: break
        }
        let lock = lockState(b)
        let timerEnd = b.lock.kind == .timer ? b.lock.until.flatMap { $0 > now ? $0 : nil } : nil
        let offAt = UserDefaults.standard.object(forKey: "offAt-\(b.id.uuidString)") as? Date
        var until: Date? = offAt
        if b.schedule.mode == .weekly { until = BlockSchedule.runEnd(cells: b.schedule.cells, from: now) ?? until }
        if b.schedule.mode == .calendar {
            until = liveCalendarEvents.filter { b.schedule.calendarIDs.contains($0.calendarID) && $0.start <= now && now < $0.end }.map(\.end).max()
        }
        return .on(lockedUntil: timerEnd, locked: lock != .free, until: until)
    }

    /// When the current Pomodoro work or rest stretch ends (for the menu bar).
    func nextChange(_ b: BlockList, at now: Date = Date()) -> Date? {
        guard b.breakRule.kind == .pomodoro else { return nil }
        let work = Double(b.breakRule.workMinutes) * 60, cycle = work + Double(b.breakRule.restMinutes) * 60
        let start = periodStart(b, at: now)
        let t = now.timeIntervalSince(start).truncatingRemainder(dividingBy: cycle)
        return now.addingTimeInterval(t < work ? work - t : cycle - t)
    }

    // MARK: Tick

    private func tick() {
        observeClock()
        let now = trustedNow
        if now.timeIntervalSince(calendarFetchedAt) > 60 { refreshCalendar(now) }
        if !Calendar.current.isDate(attemptsDay, inSameDayAs: now) { attemptsDay = Calendar.current.startOfDay(for: now); attemptsToday = 0 }
        pauseQuickFocusForPrayer(now)
        applyScheduledOffs(now)
        active = blocks.filter { isOn($0, at: now) } + (sessionBlock.map { [$0] } ?? [])
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { enforce(app) }
        enforceTitles()
        if let f = freezeUntil, now >= f { freezeUntil = nil }
        applyFreeze(now)
        writeState(now)
        if !hasActiveLock && clock.skew != 0 { clock.settle(); saveClock() }
        prayerFreeze(now)
        prayerAlerts(now)
    }

    private func refreshCalendar(_ now: Date) {
        calendarFetchedAt = now
        guard let cal = calendar, cal.authorized else { liveCalendarEvents = []; return }
        let ids = Set(blocks.flatMap(\.schedule.calendarIDs))
        let cals = cal.store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { liveCalendarEvents = []; return }
        let pred = cal.store.predicateForEvents(withStart: now.addingTimeInterval(-86_400), end: now.addingTimeInterval(86_400), calendars: cals)
        liveCalendarEvents = cal.store.events(matching: pred).filter { !$0.isAllDay }.map { ($0.calendar.calendarIdentifier, $0.startDate, $0.endDate) }
    }

    // MARK: Clock changes

    private func observeClock() {
        let jump = clock.observe(wall: Date(), mono: ClockGuard.monotonic(), boot: ClockGuard.bootSession())
        if jump != 0 { notifyLog.notice("clock changed by \(Int(jump), privacy: .public)s; locks keep the real time") }
        saveClock()
    }

    private func saveClock() {
        guard !AppDelegate.snapshotRun else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(clock), forKey: "clockGuard")
    }

    /// A locked block is on, or the Mac is frozen: quitting Waqti or removing the service is refused.
    var hasActiveLock: Bool {
        frozenUntil != nil || active.contains { b in blocks.contains { $0.id == b.id } && lockState(b) != .free }
    }

    // MARK: Freeze (Frozen Turkey-like)

    /// Puts the cover up or takes it down for the manual or scheduled freeze.
    private func applyFreeze(_ now: Date? = nil) {
        let now = now ?? trustedNow
        let manual = freezeUntil.flatMap { $0 > now ? $0 : nil }
        let end = [manual, freezePlan.scheduledEnd(at: now)].compactMap { $0 }.max()
        guard end != frozenUntil || (end != nil && !FreezeOverlay.shared.isShown) else { return }
        frozenUntil = end
        guard !AppDelegate.snapshotRun else { return }
        // The overlay counts down on the Mac's clock: convert the real end back to it.
        FreezeOverlay.shared.update(until: end.map { $0.addingTimeInterval(clock.skew) }, title: String(localized: "الجهاز مجمّد"),
                                    allowed: freezePlan.allowedApps)
    }

    // MARK: Keywords in window titles

    private var lastTitleBlock = Date.distantPast
    /// Keyword rules also close a window whose title contains a blocked word (any app but browsers,
    /// where the extension blocks just that tab). Needs the Accessibility permission.
    private func enforceTitles() {
        let words = active.flatMap { $0.keywords ?? [] }
        guard !words.isEmpty, let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier, !BrowserURL.isBrowser(id), id != "org.mozilla.firefox",
              let title = tracker?.windowTitle(pid: app.processIdentifier),
              let hit = WebRules.keywordHit(title, keywords: words) else { return }
        app.hide()
        guard Date().timeIntervalSince(lastTitleBlock) > 5 else { return }
        lastTitleBlock = Date()
        countAttempt()
        notify(String(localized: "«\(hit)» محظور"), String(localized: "أُخفيت نافذة \(app.localizedName ?? id) لأن عنوانها فيه كلمة محظورة."))
    }

    private func enforce(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
              let block = active.first(where: { b in b.apps.contains { $0.bundleID == id } }) else { return }
        app.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if !app.isTerminated { app.forceTerminate() } }
        countAttempt()
        notify(String(localized: "\(app.localizedName ?? id) محظور"), String(localized: "بواسطة «\(block.name)». ركّز، وعُد إليه لاحقًا."))
    }

    func countAttempt() {
        attemptsToday += 1
        UserDefaults.standard.set(attemptsToday, forKey: "attempts-\(Self.dayKey(.now))")
    }

    private func notify(_ title: String, _ body: String) {
        Notifier.show(title, body, kind: .blocked)
    }

    /// Websites to block now, for the system service. Locked blocks are "sticky": the service keeps
    /// them blocked until the lock's end even if this file is edited or deleted.
    private var lastStateData: Data?
    private func writeState(_ now: Date) {
        var entries: [BlockerState.Entry] = []
        // Quick focus is held by the service only until the next get-ready time: it pauses for the prayer.
        let nextPrep = prayers?.occurrences().map { PrayerPause.prepTime($0) }.first { $0 > now }
        // A site with allow rules (instagram.com/* …) stays open at system level: the extension decides per page.
        let open = WebRules.hostsWithAllowRules(activeWebRules)
        var keepApp: Date? = frozenUntil
        // Locks without an end keep Waqti alive in 10-minute steps (the service relaunches it if it is killed).
        let rolling = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 600).rounded(.up) * 600 + 600)
        for b in active {
            var sticky: Date? = b.lock.kind == .timer ? b.lock.until : nil
            if BlockList.isQuickFocus(b), let s = sticky, let p = nextPrep, p < s { sticky = p }
            for s in b.sites where s != WebRules.everything && !WebRules.keepsOpenForExtension(s, hosts: open) { entries.append(.init(site: s, until: sticky)) }
            if blocks.contains(where: { $0.id == b.id }), lockState(b) != .free {
                let end = (b.lock.kind == .timer ? b.lock.until : nil) ?? rolling
                keepApp = max(keepApp ?? end, end)
            }
        }
        var state = BlockerState(updated: now, entries: entries.sorted { $0.site < $1.site })
        state.freezeUntil = frozenUntil
        state.keepAppUntil = keepApp
        state.appPath = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : nil
        guard !AppDelegate.snapshotRun else { return }
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys; enc.dateEncodingStrategy = .secondsSince1970
        var stamp = state; stamp.updated = .distantPast
        guard let data = try? enc.encode(stamp), data != lastStateData else { return }
        lastStateData = data
        try? enc.encode(state).write(to: Self.stateURL, options: .atomic)
    }

    // MARK: Prayer alerts (getting ready, then the adhan)

    static var prepMinutes: Int {
        get { UserDefaults.standard.object(forKey: "prayerPrepMinutes") as? Int ?? 5 }
        set { UserDefaults.standard.set(newValue, forKey: "prayerPrepMinutes") }
    }
    private var alerted = Set<String>()
    private func prayerAlerts(_ now: Date) {
        // A snapshot run is a hidden second copy of the app: it must not remind (its banner and sound
        // showed for ~1 s each time it started, then vanished when it quit).
        guard !AppDelegate.snapshotRun else { return }
        guard let occs = prayers?.occurrences().filter({ $0.date.timeIntervalSince(now) > -3 * 3600 && $0.date.timeIntervalSince(now) < 3600 }) else { return }
        for o in occs {
            let prep = o.date.addingTimeInterval(TimeInterval(-Self.prepMinutes * 60))
            if Self.prepMinutes > 0, now >= prep, now < o.date, alerted.insert("prep-" + o.id).inserted {
                notifyLog.notice("tick prep \(o.id, privacy: .public) adhan in \(Int(o.date.timeIntervalSince(now)), privacy: .public)s")
                Notifier.show(String(localized: "استعد لصلاة \(o.prayer.localizedName)"),
                              String(localized: "الأذان بعد \(Self.prepMinutes) دقائق: وقت الوضوء والاستعداد."), kind: .prayerPrep)
            }
            if now >= o.date, now < o.date.addingTimeInterval(120), alerted.insert("adhan-" + o.id).inserted {
                notifyLog.notice("tick adhan \(o.id, privacy: .public) card=\(o.prayer.isPrayer, privacy: .public)")
                // For the five prayers the adhan card (PrayerNag) is the on-screen notice: no second banner.
                Notifier.show(String(localized: "حان وقت صلاة \(o.prayer.localizedName)"), clockFormatter.string(from: o.date), kind: .adhan,
                              inAppBanner: !o.prayer.isPrayer)
            }
            // Keep reminding during the prayer's window, also after the app was restarted.
            if o.prayer.isPrayer, now >= o.date { PrayerNag.shared.start(o) }
        }
    }

    // MARK: Prayer freeze

    private var frozenPrayer: Date?
    private func prayerFreeze(_ now: Date) {
        guard !AppDelegate.snapshotRun, prayerFreezeMinutes > 0, let p = prayers?.occurrences().last(where: { $0.date <= now }) else { return }
        let end = p.date.addingTimeInterval(TimeInterval(prayerFreezeMinutes * 60))
        if now < end, frozenPrayer != p.date, frozenUntil == nil {
            frozenPrayer = p.date
            FreezeOverlay.shared.update(until: end, title: String(localized: "حان وقت صلاة \(p.prayer.localizedName)"))
        }
    }

    // MARK: Editing with locks

    /// True when a session's block list (or, for «كل القوائم», any list) is locked, whether or not the list is
    /// switched on by itself: editing the session may then only make its blocking stricter.
    func presetLocked(_ preset: UUID?) -> Bool {
        let lists = presets.filter { preset == nil || $0.id == preset }
        return (lists.isEmpty ? presets : lists).contains {
            LockCheck.check($0.lock, now: trustedNow, prayerDone: $0.lock.kind == .prayer && prayerUnlocked($0.lock)) != .free
        }
    }

    func lockState(_ b: BlockList) -> LockCheck {
        guard b.enabled else { return .free }
        return LockCheck.check(b.lock, now: trustedNow, prayerDone: b.lock.kind == .prayer && prayerUnlocked(b.lock))
    }

    // MARK: Newer locks

    /// Blocks opened by a challenge (typed text, math, password, reason, USB key, QR from the iPhone): editable
    /// for 15 minutes, in memory only.
    private(set) var unlockedAt: [UUID: Date] = [:]
    func isUnlocked(_ id: UUID) -> Bool { unlockedAt[id].map { Date().timeIntervalSince($0) < 15 * 60 } ?? false }
    func grantUnlock(_ id: UUID) { unlockedAt[id] = Date() }
    func revokeUnlock(_ id: UUID) { unlockedAt[id] = nil }

    /// `POST /v1/unlock` from the paired iPhone: the token of a «رمز QR» lock.
    func unlockWithQR(_ token: String) -> LANWire.UnlockResponse {
        guard let b = blocks.first(where: { QRUnlock.matches($0.lock, token: token) }) else { return .init(result: "unknown") }
        guard lockState(b) != .free else { return .init(result: "notLocked", block: b.name) }
        grantUnlock(b.id)
        Notifier.show(String(localized: "فُتح قفل «\(b.name)»"), String(localized: "مسحتَ الرمز من الآيفون. يمكنك تعديل الحظر أو إيقافه خلال 15 دقيقة."), kind: .blocked)
        return .init(result: "unlocked", block: b.name)
    }

    @ObservationIgnored private var marksCache: (date: Date, marks: [String: Bool])?
    /// The prayer after the lock started is marked prayed in prayer-log.json.
    private func prayerUnlocked(_ lock: BlockLock) -> Bool {
        let url = folder.appendingPathComponent("prayer-log.json")
        let mod = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
        if marksCache?.date != mod {
            marksCache = (mod, (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:])
        }
        let occ = (prayers?.occurrences() ?? []).map { (id: $0.id, date: $0.date) }
        return PrayerUnlock.satisfied(lockedAt: lock.lockedAt, occurrences: occ, marks: marksCache?.marks ?? [:])
    }

    /// The prayer a prayer lock waits for (for the card and the alert).
    func prayerTarget(_ lock: BlockLock) -> PrayerStore.Occurrence? {
        guard let at = lock.lockedAt else { return nil }
        return prayers?.occurrences().first { $0.date > at }
    }

    /// Quick focus: one block «تركيز سريع» with everything from the other blocks, locked with a timer.
    /// `preset`: one block list (its sites, page rules and apps); nil = everything from all lists.
    func startQuickFocus(minutes: Int, preset: UUID? = nil) {
        quickPause = nil
        let until = Date().addingTimeInterval(TimeInterval(minutes * 60))
        var b = blocks.first(where: BlockList.isQuickFocus) ?? BlockList.new(BlockList.quickFocusName)
        b.name = BlockList.quickFocusName
        let content = contents(preset: preset)
        b.sites = content.sites; b.exceptions = content.exceptions
        b.allowFromOutside = content.allowFromOutside; b.hideRecommendations = content.hideRecommendations
        b.apps = content.apps
        UserDefaults.standard.set(preset?.uuidString, forKey: "quickFocusPreset")
        b.schedule = BlockSchedule(); b.breakRule = BreakRule()
        b.lock = BlockLock(); b.lock.kind = .timer; b.lock.until = until; b.lock.lockedAt = Date()
        b.enabled = true
        if let i = blocks.firstIndex(where: { $0.id == b.id }) { blocks[i] = b } else { blocks.append(b) }
        scheduleOff(b.id, at: until)
    }

    /// At a prayer's get-ready time a running quick focus stops and keeps the time it had left.
    private func pauseQuickFocusForPrayer(_ now: Date) {
        guard !AppDelegate.snapshotRun, let i = blocks.firstIndex(where: BlockList.isQuickFocus), blocks[i].enabled,
              let off = UserDefaults.standard.object(forKey: "offAt-\(blocks[i].id.uuidString)") as? Date, off > now,
              let started = blocks[i].lock.lockedAt, let ps = prayers else { return }
        let grace = TimeInterval((UserDefaults.standard.object(forKey: "prayerGrace") as? Int ?? 60) * 60)
        guard let o = ps.occurrences().first(where: { o in
            let prep = PrayerPause.prepTime(o)
            return prep > started && prep < off && prep <= now && now < o.date.addingTimeInterval(grace)
        }) else { return }
        let at = min(now, PrayerPause.prepTime(o))
        quickPause = QuickPause(remaining: off.timeIntervalSince(at), prayerID: o.id, at: at)
        blocks[i].enabled = false
        blocks[i].lock = BlockLock()
        UserDefaults.standard.removeObject(forKey: "offAt-\(blocks[i].id.uuidString)")
        Notifier.show(String(localized: "توقف الحظر السريع لصلاة \(o.prayer.localizedName)"),
                      String(localized: "بقي \(durationText(off.timeIntervalSince(at))). استأنفه بعد الصلاة."), kind: .session)
    }

    /// «استئناف» after the prayer: quick focus again for the minutes it still had (same block list).
    func resumeQuickFocus() {
        guard let q = quickPause else { return }
        quickPause = nil
        let preset = UserDefaults.standard.string(forKey: "quickFocusPreset").flatMap(UUID.init)
        startQuickFocus(minutes: max(1, Int((q.remaining / 60).rounded(.up))), preset: preset)
    }

    /// `--demo-preset` (hidden, snapshot runs only; never saved): a sample list «الكتابة» for screenshots.
    func addDemoPreset() {
        guard AppDelegate.snapshotRun, !blocks.contains(where: { $0.name == "الكتابة" }) else { return }
        var b = BlockList.new("الكتابة")
        for site in SiteRuleChips.all { for c in SiteRuleChips.defaults(site) { b.set(c, on: true) } }
        b.sites.append("tiktok.com")
        b.exceptions.append("instagram.com/natgeo")
        b.keywords = ["poker"]
        b.icon = "doc.text"
        b.lock.kind = .qrCode; b.lock.qrToken = QRUnlock.newToken()
        blocks.insert(b, at: 0)
        // Live statuses for the cards: locked until a time, a later weekly start, a Pomodoro.
        let now = Date(), c = Calendar.current
        var work = BlockList.new("العمل العميق")
        work.sites = SiteCategories.all[0].1; work.enabled = true
        work.lock.kind = .timer; work.lock.until = now.addingTimeInterval(3 * 3600); work.lock.lockedAt = now
        var evening = BlockList.new("المساء")
        evening.sites = SiteCategories.all[1].1; evening.enabled = true; evening.schedule.mode = .weekly
        let later = c.date(byAdding: .hour, value: 3, to: now) ?? now
        let m = (c.component(.hour, from: later) * 60) / 15 * 15
        evening.schedule.slots = (1...7).map { WeeklySlot(weekday: $0, start: m, end: min(1440, m + 120)) }
        var study = BlockList.new("المذاكرة")
        study.blockAllWeb = true; study.exceptions = ["wikipedia.org"]; study.enabled = true
        study.breakRule.kind = .pomodoro; study.breakRule.workMinutes = 5; study.breakRule.restMinutes = 55
        study.lock.kind = .math; study.lock.mathLevel = .hard; study.lock.lockedAt = now
        blocks.append(contentsOf: [work, evening, study])
    }

    /// Lists that can be picked as «قائمة الحظر» of a session (not the quick-focus one).
    var presets: [BlockList] { blocks.filter { !BlockList.isQuickFocus($0) } }

    /// What a session or quick focus blocks: one block list (preset), or all lists together (nil, or a deleted list).
    /// With no list at all, social media and video sites.
    func contents(preset: UUID?) -> BlockList {
        let lists = presets.filter { preset == nil || $0.id == preset }
        let chosen = lists.isEmpty ? presets : lists
        var out = BlockList.new(chosen.count == 1 ? chosen[0].name : String(localized: "كل القوائم"))
        var rules = WebRules.RuleSet()
        for l in chosen { rules.merge(l.webRules) }
        if rules.block.isEmpty && preset == nil { rules.block = SiteCategories.all[0].1 + SiteCategories.all[1].1 }
        out.sites = rules.block; out.exceptions = rules.allow
        out.allowFromOutside = rules.allowFromOutside.isEmpty ? nil : rules.allowFromOutside
        out.hideRecommendations = rules.hideRecommendations.isEmpty ? nil : rules.hideRecommendations
        out.apps = Array(Dictionary(chosen.flatMap(\.apps).map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a }).values)
            .sorted { $0.name < $1.name }
        return out
    }

    /// Switches a block off at a time (used by quick focus). Kept in the block itself so it survives restarts.
    func scheduleOff(_ id: UUID, at date: Date) {
        UserDefaults.standard.set(date, forKey: "offAt-\(id.uuidString)")
    }

    private func applyScheduledOffs(_ now: Date) {
        for i in blocks.indices {
            let key = "offAt-\(blocks[i].id.uuidString)"
            if let d = UserDefaults.standard.object(forKey: key) as? Date, now >= d {
                blocks[i].enabled = false
                blocks[i].lock = BlockLock()
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    func requestDelayUnlock(_ id: UUID) {
        guard let i = blocks.firstIndex(where: { $0.id == id }) else { return }
        blocks[i].lock.unlockRequestedAt = Date()
    }
}

/// File shared between the app (writes) and the root service (reads).
struct BlockerState: Codable, Equatable {
    struct Entry: Codable, Equatable { var site: String; var until: Date? }
    var updated: Date
    var entries: [Entry]
    /// End of the running freeze (optional): the service keeps it and relaunches Waqti until then.
    var freezeUntil: Date? = nil
    /// Until when the service must relaunch Waqti if it is quit or killed (a lock or a freeze is on).
    var keepAppUntil: Date? = nil
    /// Where Waqti.app is, for that relaunch.
    var appPath: String? = nil
}

/// youtube.com blocks youtube.com and its subdomains; youtube.com/shorts only that path (needs the page URL).
func siteMatches(_ rule: String, domain: String, url: String?) -> Bool {
    let parts = rule.split(separator: "/", maxSplits: 1).map(String.init)
    let host = parts[0]
    guard domain == host || domain.hasSuffix("." + host) else { return false }
    guard parts.count == 2 else { return true }
    guard let url, let u = URL(string: url) else { return false }
    return u.path.lowercased().hasPrefix("/" + parts[1])
}
