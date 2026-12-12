import Foundation

// Pure rules behind Cold Turkey-like strictness: what a locked block may still change, clock-change
// protection, the random-text typing check, live status and the «تجميد الجهاز» plan. All testable.

// MARK: - Locked blocks: only stricter changes

enum Tightening {
    /// Why saving `new` over a locked `old` would weaken it (empty = only stricter or equal changes).
    /// Like Cold Turkey: you can always add to a locked block, never remove or loosen.
    static func loosenings(from o: BlockList, to n: BlockList) -> [String] {
        var out: [String] = []
        func removed(_ a: [String], _ b: [String]) -> Bool { a.contains { !b.contains($0) } }
        if removed(o.sites, n.sites) { out.append(String(localized: "حذف مواقع من القائمة")) }
        if (o.blockAllWeb ?? false) && !(n.blockAllWeb ?? false) { out.append(String(localized: "إيقاف حظر الإنترنت كله")) }
        if removed(o.keywords ?? [], n.keywords ?? []) { out.append(String(localized: "حذف كلمات محظورة")) }
        if removed(n.exceptions, o.exceptions) || removed(n.allowFromOutside ?? [], o.allowFromOutside ?? []) {
            out.append(String(localized: "إضافة استثناءات"))
        }
        if removed(o.hideRecommendations ?? [], n.hideRecommendations ?? []) { out.append(String(localized: "إظهار الاقتراحات من جديد")) }
        if o.apps.contains(where: { a in !n.apps.contains { $0.bundleID == a.bundleID } }) { out.append(String(localized: "حذف تطبيقات")) }
        if !scheduleOK(o.schedule, n.schedule) { out.append(String(localized: "تقليل أوقات الجدول")) }
        if !breakOK(o.breakRule, n.breakRule) || n.prayerPauseMinutes > o.prayerPauseMinutes { out.append(String(localized: "زيادة الاستراحة")) }
        if !lockOK(o.lock, n.lock) { out.append(String(localized: "تخفيف القفل")) }
        return out
    }

    static func scheduleOK(_ o: BlockSchedule, _ n: BlockSchedule) -> Bool {
        if n.mode == .always {
            // «يبدأ بعد وقت معيّن»: starting later than before is weaker.
            guard let ns = n.startAt else { return true }
            return o.mode == .always && (o.startAt.map { ns <= $0 } ?? false)
        }
        switch o.mode {
        case .always: return false
        case .weekly: return n.mode == .weekly && o.cells.isSubset(of: n.cells)
        case .calendar: return n.mode == .calendar && Set(o.calendarIDs).isSubset(of: Set(n.calendarIDs))
        }
    }

    static func breakOK(_ o: BreakRule, _ n: BreakRule) -> Bool {
        if n.kind == .none || o == n { return true }
        switch (o.kind, n.kind) {
        case (.pomodoro, .pomodoro): return n.restMinutes <= o.restMinutes && n.workMinutes >= o.workMinutes
        case (.allowance, .allowance): return n.allowanceMinutes <= o.allowanceMinutes
        default: return false
        }
    }

    static func lockOK(_ o: BlockLock, _ n: BlockLock) -> Bool {
        if o.kind == .none { return true }
        guard o.kind == n.kind else { return false }
        switch o.kind {
        case .none: return true
        case .timer: return (n.until ?? .distantPast) >= (o.until ?? .distantPast)
        case .randomText: return n.textLength >= o.textLength
        case .delay: return n.delayMinutes >= o.delayMinutes
        case .range: return n.rangeStart == o.rangeStart && n.rangeEnd == o.rangeEnd
        case .restart, .prayer: return true
        case .math, .otherPassword, .usbKey, .qrCode, .reason: return newerLockOK(o, n)
        }
    }
}

// MARK: - Clock changes don't unlock

/// Moving the Mac's clock forward must not end a lock early. A monotonic clock that keeps counting
/// during sleep (`CLOCK_MONOTONIC_RAW`) is compared with the wall clock every tick; a difference over
/// 90 s is a clock change, kept in `skew`. `now()` is the real time estimate used for locks and schedules.
/// Across a restart of the Mac the monotonic clock starts again, so `boot` tells two boots apart.
struct ClockGuard: Codable, Equatable {
    var skew: TimeInterval = 0
    var lastWall: Date?
    var lastMono: TimeInterval?
    var boot: String?
    static let tolerance: TimeInterval = 90

    /// Returns the clock jump seen since the last call (0 when none).
    @discardableResult
    mutating func observe(wall: Date, mono: TimeInterval, boot: String) -> TimeInterval {
        defer { lastWall = wall; lastMono = mono; self.boot = boot }
        guard let w = lastWall, let m = lastMono, self.boot == boot, mono >= m else { return 0 }
        let jump = wall.timeIntervalSince(w) - (mono - m)
        guard abs(jump) > Self.tolerance else { return 0 }
        skew += jump
        return jump
    }

    func now(_ wall: Date = Date()) -> Date { wall.addingTimeInterval(-skew) }

    /// Nothing locked any more: forget old clock changes (NTP fixing a wrong clock must not linger).
    mutating func settle() { skew = 0 }

    static func monotonic() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }

    /// A new value after each restart of the Mac (not changed by setting the clock, unlike kern.boottime).
    static func bootSession() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buf, &size, nil, 0) == 0 else { return "" }
        return String(cString: buf)
    }
}

// MARK: - Random-text unlock: typed, not pasted

enum UnlockTyping {
    /// One change of the answer field is accepted only if it adds at most 2 characters (a keystroke,
    /// or two fast ones). Pasting, dropping or dictating the whole text at once is refused.
    static func accepts(old: String, new: String) -> Bool { new.count <= old.count + 2 }
}

// MARK: - Weekly runs

extension BlockSchedule {
    /// From `t`, while the 15-minute cells are painted: where the run ends. nil if `t` is not painted.
    static func runEnd(cells: Set<WeekCell>, from t: Date, calendar c: Calendar = .current) -> Date? {
        func cell(_ d: Date) -> WeekCell {
            WeekCell(weekday: c.component(.weekday, from: d), minute: (c.component(.hour, from: d) * 60 + c.component(.minute, from: d)) / 15 * 15)
        }
        guard !cells.isEmpty, cells.contains(cell(t)) else { return nil }
        var q = quarter(t, c)
        for _ in 0..<(7 * 96) {
            q = q.addingTimeInterval(900)
            if !cells.contains(cell(q)) { return q }
        }
        return nil  // painted all week: no end
    }

    /// The next painted 15-minute cell after `t` (the start of the next run). nil when nothing is painted.
    static func nextStart(cells: Set<WeekCell>, after t: Date, calendar c: Calendar = .current) -> Date? {
        guard !cells.isEmpty else { return nil }
        var q = quarter(t, c)
        for _ in 0..<(7 * 96 + 1) {
            q = q.addingTimeInterval(900)
            let cell = WeekCell(weekday: c.component(.weekday, from: q), minute: c.component(.hour, from: q) * 60 + c.component(.minute, from: q))
            if cells.contains(cell) { return q }
        }
        return nil
    }

    private static func quarter(_ t: Date, _ c: Calendar) -> Date {
        let m = c.component(.minute, from: t)
        return c.date(bySettingHour: c.component(.hour, from: t), minute: m / 15 * 15, second: 0, of: t) ?? t
    }
}

// MARK: - «تجميد الجهاز» plan

/// Frozen-Turkey-like settings: a weekly schedule of freezes and the apps still usable while frozen.
/// Kept in `freeze.json` (Mac only; optional keys).
struct FreezePlan: Codable, Equatable {
    var scheduleOn = false
    var slots: [WeeklySlot] = []
    var allowedApps: [BlockedApp] = []

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scheduleOn = try c.decodeIfPresent(Bool.self, forKey: .scheduleOn) ?? false
        slots = try c.decodeIfPresent([WeeklySlot].self, forKey: .slots) ?? []
        allowedApps = try c.decodeIfPresent([BlockedApp].self, forKey: .allowedApps) ?? []
    }

    var cells: Set<WeekCell> { BlockSchedule(mode: .weekly, slots: slots).cells }

    /// End of the scheduled freeze running at `now`, if any.
    func scheduledEnd(at now: Date, calendar: Calendar = .current) -> Date? {
        guard scheduleOn else { return nil }
        return BlockSchedule.runEnd(cells: cells, from: now, calendar: calendar)
    }
}

// MARK: - Live status of a block (for the cards)

enum BlockStatus: Equatable {
    case off
    /// On now. `lockedUntil`: a timer lock's end; `locked`: any other lock; `until`: end of the scheduled run.
    case on(lockedUntil: Date?, locked: Bool, until: Date?)
    case onBreak(left: TimeInterval)
    case allowance(left: TimeInterval)
    case startsAt(Date)
    case waiting
    case prayerPause(until: Date)

    var isLive: Bool { if case .on = self { return true }; return false }

    func text(now: Date = Date()) -> String {
        switch self {
        case .off: return String(localized: "متوقف")
        case .on(let lockedUntil, let locked, let until):
            if let u = lockedUntil { return String(localized: "مقفل حتى \(Self.when(u, now: now))") }
            if let u = until { return locked ? String(localized: "مقفل · يعمل حتى \(Self.when(u, now: now))") : String(localized: "يعمل حتى \(Self.when(u, now: now))") }
            return locked ? String(localized: "يعمل الآن · مقفل") : String(localized: "يعمل الآن")
        case .onBreak(let left): return String(localized: "في استراحة \(Self.minutes(left)) د")
        case .allowance(let left): return String(localized: "مسموح الآن · بقي \(Self.minutes(left)) د")
        case .startsAt(let d): return String(localized: "يبدأ \(Self.when(d, now: now))")
        case .waiting: return String(localized: "ينتظر حدثًا في التقويم")
        case .prayerPause(let u): return String(localized: "متوقف للصلاة حتى \(Self.when(u, now: now))")
        }
    }

    static func minutes(_ t: TimeInterval) -> Int { max(1, Int((t / 60).rounded(.up))) }

    /// "18:00" today, "الأحد 18:00" on another day.
    static func when(_ d: Date, now: Date) -> String {
        if Calendar.current.isDate(d, inSameDayAs: now) { return clock.string(from: d) }
        return day.string(from: d)
    }
    private static let clock: DateFormatter = { let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "HH:mm"; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE HH:mm"; return f }()
}
