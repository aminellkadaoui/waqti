import Foundation

/// Creating and changing block lists from the assistant / MCP tools. Pure (no store, no UI) so the
/// lock rules are tested: a locked block can only get stricter, exactly like the block editor
/// (`Tightening.loosenings`), and a locked block can never be switched off from a tool.
enum BlockEdits {
    struct Refused: Error, Equatable { var message: String }

    static let lockKinds: [String: BlockLock.Kind] = [
        "none": .none, "timer": .timer, "random_text": .randomText, "range": .range, "delay": .delay, "restart": .restart,
    ]
    static let breakKinds: [String: BreakRule.Kind] = ["none": .none, "pomodoro": .pomodoro, "allowance": .allowance]
    static let scheduleModes: [String: BlockSchedule.Mode] = ["always": .always, "weekly": .weekly, "calendar": .calendar]
    static let weekdays: [String: Int] = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]

    /// Applies the tool arguments to `base` (a new list or a copy of an existing one).
    /// `resolveApp` turns «Safari» or «com.apple.Safari» into an app (nil = not found).
    static func apply(_ a: JSONValue, to base: BlockList, now: Date = Date(),
                      resolveApp: (String) -> BlockedApp? = BlockEdits.bundleIDOnly) throws -> BlockList {
        var b = base
        if let n = a["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { b.name = n }

        func sites(_ key: String) throws -> [String]? {
            guard let list = a[key]?.array else { return nil }
            return try list.compactMap { v -> String? in
                guard let s = v.string else { return nil }
                guard let n = normalizeSite(s) else { throw Refused(message: "«\(s)» is not a site or page address (e.g. instagram.com or youtube.com/shorts). / ليس عنوان موقع صالحًا.") }
                return n
            }
        }
        func merge(_ current: [String], set: [String]?, add: [String]?, remove: [String]?) -> [String] {
            var out = set ?? current
            for s in add ?? [] where !out.contains(s) { out.append(s) }
            if let r = remove { out.removeAll { r.contains($0) } }
            return out
        }
        b.sites = merge(b.sites, set: try sites("sites"), add: try sites("add_sites"), remove: try sites("remove_sites"))
        b.exceptions = merge(b.exceptions, set: try sites("exceptions"), add: try sites("add_exceptions"), remove: try sites("remove_exceptions"))
        let words = { (k: String) in a[k]?.array?.compactMap { $0.string?.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty } }
        let kw = merge(b.keywords ?? [], set: words("keywords"), add: words("add_keywords"), remove: words("remove_keywords"))
        b.keywords = kw.isEmpty ? nil : kw
        if let all = a["block_all_web"]?.bool { b.blockAllWeb = all ? true : nil }

        func apps(_ key: String) throws -> [BlockedApp]? {
            guard let list = a[key]?.array else { return nil }
            return try list.compactMap { v -> BlockedApp? in
                guard let s = v.string?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
                guard let app = resolveApp(s) else { throw Refused(message: "App «\(s)» not found on this Mac. Use its name as shown in /Applications or its bundle id. / لم أجد التطبيق.") }
                return app
            }
        }
        if let set = try apps("apps") { b.apps = set }
        for app in try apps("add_apps") ?? [] where !b.apps.contains(where: { $0.bundleID == app.bundleID }) { b.apps.append(app) }
        if let r = try apps("remove_apps") { b.apps.removeAll { a in r.contains { $0.bundleID == a.bundleID } } }

        if let s = a["schedule"], s.object != nil { b.schedule = try schedule(s, base: b.schedule) }
        if let r = a["break"], r.object != nil { b.breakRule = try breakRule(r, base: b.breakRule) }
        if let p = a["prayer_pause_minutes"]?.int { b.prayerPauseMinutes = max(0, min(60, p)) }
        if let l = a["lock"], l.object != nil {
            let new = try lock(l, now: now)
            if new != b.lock {
                b.lock = new
                b.lock.lockedAt = now; b.lock.lockedBoot = ClockGuard.bootSession(); b.lock.unlockRequestedAt = nil
            }
        }
        return b
    }

    static func schedule(_ s: JSONValue, base: BlockSchedule) throws -> BlockSchedule {
        var out = base
        if let m = s["mode"]?.string {
            guard let mode = scheduleModes[m] else { throw Refused(message: "schedule.mode must be always, weekly or calendar.") }
            out.mode = mode
        }
        if let slots = s["slots"]?.array {
            var cells = Set<WeekCell>()
            for slot in slots {
                guard let start = minutes(slot["start"]?.string), let end = minutes(slot["end"]?.string, allow24: true), end > start else {
                    throw Refused(message: "Each slot needs start and end as \"HH:mm\" with end after start (\"24:00\" = midnight).")
                }
                let days = try (slot["days"]?.array ?? []).map { d -> Int in
                    if let n = d.int, (1...7).contains(n) { return n }
                    if let k = d.string?.lowercased().prefix(3), let n = weekdays[String(k)] { return n }
                    throw Refused(message: "slot.days: use sun, mon, tue, wed, thu, fri, sat (or 1 = Sunday … 7 = Saturday).")
                }
                for day in (days.isEmpty ? Array(1...7) : days) {
                    for m in stride(from: start / 15 * 15, to: end, by: 15) { cells.insert(WeekCell(weekday: day, minute: m)) }
                }
            }
            out.slots = BlockSchedule.merged(cells)
            if s["mode"] == nil { out.mode = .weekly }
        }
        if let ids = s["calendar_ids"]?.array { out.calendarIDs = ids.compactMap(\.string) }
        return out
    }

    static func breakRule(_ r: JSONValue, base: BreakRule) throws -> BreakRule {
        var out = base
        if let k = r["kind"]?.string {
            guard let kind = breakKinds[k] else { throw Refused(message: "break.kind must be none, pomodoro or allowance.") }
            out.kind = kind
        }
        if let w = r["work_minutes"]?.int { out.workMinutes = max(5, min(240, w)) }
        if let w = r["rest_minutes"]?.int { out.restMinutes = max(1, min(120, w)) }
        if let w = r["allowance_minutes"]?.int { out.allowanceMinutes = max(0, min(600, w)) }
        return out
    }

    static func lock(_ l: JSONValue, now: Date) throws -> BlockLock {
        var out = BlockLock()
        guard let k = l["kind"]?.string, let kind = lockKinds[k] else {
            throw Refused(message: "lock.kind must be none, timer, random_text, range, delay or restart.")
        }
        out.kind = kind
        switch kind {
        case .timer:
            if let u = l["until"]?.string, let d = parseDate(u) { out.until = d }
            else { out.until = now.addingTimeInterval(TimeInterval(max(1, l["minutes"]?.int ?? 60) * 60)) }
            guard let u = out.until, u > now else { throw Refused(message: "lock.until must be in the future.") }
        case .randomText: out.textLength = max(20, min(1000, l["text_length"]?.int ?? 100))
        case .range:
            guard let s = minutes(l["range_start"]?.string), let e = minutes(l["range_end"]?.string, allow24: true) else {
                throw Refused(message: "A range lock needs range_start and range_end as \"HH:mm\".")
            }
            out.rangeStart = s; out.rangeEnd = e
        case .delay: out.delayMinutes = max(1, min(24 * 60, l["delay_minutes"]?.int ?? 30))
        default: break  // none, restart, and newer locks (math, password, USB, QR, reason, prayer) are set by the user in the editor
        }
        return out
    }

    /// Refuses a change that would weaken a block that is locked right now.
    static func checkSafe(old: BlockList, new: BlockList, lockState: LockCheck) throws {
        guard lockState != .free else { return }
        let why = Tightening.loosenings(from: old, to: new)
        guard why.isEmpty else {
            throw Refused(message: "«\(old.name)» is locked: a locked block can only get stricter. Refused: \(why.joined(separator: "، ")). / القائمة مقفلة: يمكن تشديدها فقط، لا تخفيفها.")
        }
    }

    /// Switching on is always allowed; switching a locked block off never is (from a tool).
    static func checkSwitch(_ b: BlockList, on: Bool, lockState: LockCheck) throws {
        guard !on, b.enabled else { return }
        guard lockState != .free else { return }
        if case .blocked(let why) = lockState {
            throw Refused(message: "«\(b.name)» is locked and can't be switched off now. \(why) / القائمة مقفلة ولا يمكن إيقافها الآن.")
        }
        // Random text and the other challenges are for the user only, by hand in Waqti › Blocks.
        throw Refused(message: "«\(b.name)» is locked: only the user can unlock it, by hand in Waqti › Blocks. / القائمة مقفلة: يفتحها المستخدم بنفسه من شاشة الحظر.")
    }

    /// True when the arguments would lock something or switch a locked list on (the assistant asks first).
    static func isLocking(_ a: JSONValue, existing: BlockList?) -> Bool {
        if let k = a["lock"]?["kind"]?.string, k != "none" { return true }
        if a["enabled"]?.bool == true, (existing?.lock.kind ?? .none) != .none { return true }
        return false
    }

    // MARK: Small parsers

    /// "21:30" → 1290. `allow24`: "24:00" = 1440 (end of day).
    static func minutes(_ s: String?, allow24: Bool = false) -> Int? {
        guard let s else { return nil }
        let p = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 2, let h = p[0], let m = p[1], (0...59).contains(m) else { return nil }
        if allow24, h == 24, m == 0 { return 1440 }
        guard (0...23).contains(h) else { return nil }
        return h * 60 + m
    }

    /// ISO date-time ("2026-12-12T18:00:00+01:00", "2026-12-12T18:00") or a date ("2026-12-12").
    static func parseDate(_ s: String) -> Date? {
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// Default app resolver for tests and read-only use: only bundle ids.
    static func bundleIDOnly(_ s: String) -> BlockedApp? {
        s.contains(".") && !s.contains(" ") ? BlockedApp(bundleID: s, name: String(s.split(separator: ".").last ?? Substring(s))) : nil
    }
}
