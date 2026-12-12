import Foundation

/// A block list, like a Cold Turkey "block": what is blocked, when, with which break and which lock.
struct BlockList: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var enabled = false
    /// Blocked: whole sites ("instagram.com") or pages ("instagram.com/reels"), see WebRules.
    var sites: [String] = []
    /// Allowed pages inside blocked sites (they beat the block rules; need the browser extension).
    var exceptions: [String] = []
    /// Pages allowed only when opened from outside their site, e.g. "youtube.com/watch" (optional: older files).
    var allowFromOutside: [String]? = nil
    /// Sites whose recommendations the extension hides, e.g. "youtube.com" (optional: older files).
    var hideRecommendations: [String]? = nil
    /// Words that block any page whose address or tab title contains them, and any app window whose
    /// title contains them (optional: older files and the Windows app ignore it).
    var keywords: [String]? = nil
    /// «احظر الإنترنت كله إلا…»: every website is blocked except the exceptions (browser extension; optional).
    var blockAllWeb: Bool? = nil
    var apps: [BlockedApp] = []
    var schedule = BlockSchedule()
    var breakRule = BreakRule()
    var lock = BlockLock()
    /// Minutes the block pauses at each adhan (0 = keeps blocking).
    var prayerPauseMinutes = 0

    static func new(_ name: String) -> BlockList { BlockList(name: name) }

    /// Name of the quick-focus block in the current language. Older names in other languages still match.
    static var quickFocusName: String { String(localized: "تركيز سريع") }
    static func isQuickFocus(_ b: BlockList) -> Bool {
        b.name == quickFocusName || ["تركيز سريع", "Quick focus", "Concentration rapide", "Enfoque rápido"].contains(b.name)
    }
}

struct BlockedApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

struct WeeklySlot: Codable, Hashable {
    /// 1 = Sunday … 7 = Saturday (Calendar.component(.weekday)).
    var weekday: Int
    /// Minutes from midnight, multiples of 15.
    var start: Int
    var end: Int
    func contains(weekday w: Int, minute m: Int) -> Bool { w == weekday && m >= start && m < end }
}

struct BlockSchedule: Codable, Hashable {
    enum Mode: String, Codable, CaseIterable { case always, weekly, calendar }
    var mode: Mode = .always
    var slots: [WeeklySlot] = []
    /// EventKit calendar identifiers: the block is on while an event of these calendars is happening.
    var calendarIDs: [String] = []

    var label: String {
        switch mode {
        case .always: String(localized: "دائم")
        case .weekly: slots.isEmpty ? String(localized: "جدول أسبوعي فارغ") : String(localized: "جدول أسبوعي")
        case .calendar: calendarIDs.isEmpty ? String(localized: "من التقويم: لم تختر تقويمًا") : String(localized: "من التقويم")
        }
    }

    /// Weekly slots stored per 15-minute cell; merge neighbours after painting.
    static func merged(_ cells: Set<WeekCell>) -> [WeeklySlot] {
        var out: [WeeklySlot] = []
        for day in 1...7 {
            let mins = cells.filter { $0.weekday == day }.map(\.minute).sorted()
            var start: Int? = nil, prev = -15
            for m in mins {
                if start == nil { start = m } else if m != prev + 15 { out.append(WeeklySlot(weekday: day, start: start!, end: prev + 15)); start = m }
                prev = m
            }
            if let s = start { out.append(WeeklySlot(weekday: day, start: s, end: prev + 15)) }
        }
        return out
    }

    var cells: Set<WeekCell> {
        Set(slots.flatMap { s in stride(from: s.start, to: s.end, by: 15).map { WeekCell(weekday: s.weekday, minute: $0) } })
    }
}

struct WeekCell: Hashable { var weekday: Int; var minute: Int }

struct BreakRule: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable { case none, pomodoro, allowance }
    var kind: Kind = .none
    var workMinutes = 45
    var restMinutes = 10
    /// Allowance: minutes per day you may still use the blocked items.
    var allowanceMinutes = 30

    var label: String {
        switch kind {
        case .none: String(localized: "بدون استراحة")
        case .pomodoro: String(localized: "بومودورو \(workMinutes)/\(restMinutes)")
        case .allowance: String(localized: "مسموح \(allowanceMinutes) د في اليوم")
        }
    }
}

struct BlockLock: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable { case none, timer, randomText, range, delay, restart }
    var kind: Kind = .none
    var until: Date? = nil              // timer
    var textLength = 100                // randomText
    var rangeStart = 22 * 60            // range: edits allowed only in [start, end)
    var rangeEnd = 23 * 60
    var delayMinutes = 30               // delay
    var unlockRequestedAt: Date? = nil  // delay
    var lockedAt: Date? = nil           // restart (and all)
    /// Boot session when locked (restart lock; optional). Unlike the boot time, setting the clock does not change it.
    var lockedBoot: String? = nil

    var label: String {
        switch kind {
        case .none: String(localized: "بدون قفل")
        case .timer: until.map { String(localized: "مقفل حتى \(Self.short.string(from: $0))") } ?? String(localized: "مؤقت")
        case .randomText: String(localized: "نص عشوائي من \(textLength) حرف")
        case .range: String(localized: "التعديل فقط \(Self.hm(rangeStart))–\(Self.hm(rangeEnd))")
        case .delay: String(localized: "مهلة \(delayMinutes) د")
        case .restart: String(localized: "حتى إعادة التشغيل")
        }
    }

    /// What each lock does, in plain words (shown in the lock tab).
    static func explanation(_ k: Kind) -> String {
        switch k {
        case .none: String(localized: "يمكنك إيقاف الحظر أو تعديله في أي وقت.")
        case .timer: String(localized: "لا يمكن إيقافه ولا حذفه ولا تخفيفه قبل الوقت الذي تختاره. تغيير ساعة الجهاز لا يفتحه، وإنهاء وقتي لا يرفعه.")
        case .randomText: String(localized: "لإيقافه أو تخفيفه تكتب نصًا عشوائيًا طويلًا بيدك، حرفًا حرفًا. النسخ واللصق ممنوعان، فيأخذ الأمر وقتًا وتزول الرغبة غالبًا.")
        case .range: String(localized: "التعديل مسموح فقط في ساعات تختارها، مثل المساء. خارجها لا يمكنك إيقافه.")
        case .delay: String(localized: "تضغط «اطلب فتح القفل»، فيُفتح بعد المدة التي تختارها. يفيد عندما تكون الرغبة مؤقتة.")
        case .restart: String(localized: "لا يُفتح إلا بعد إعادة تشغيل الجهاز. إعادة التشغيل مزعجة بما يكفي لتمنعك من الاستسلام.")
        }
    }

    static func hm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
    static let short: DateFormatter = { let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEE HH:mm"; return f }()
}

/// Can the user change or switch off this block right now?
enum LockCheck: Equatable {
    case free
    case needsText(Int)             // type N random characters first
    case blocked(String)            // reason shown to the user

    static func check(_ lock: BlockLock, now: Date = Date(), bootTime: Date = LockCheck.bootTime(),
                      bootSession: String = ClockGuard.bootSession()) -> LockCheck {
        switch lock.kind {
        case .none: return .free
        case .timer:
            guard let u = lock.until, now < u else { return .free }
            return .blocked(String(localized: "مقفل حتى \(BlockLock.short.string(from: u))."))
        case .randomText: return .needsText(lock.textLength)
        case .range:
            let m = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
            let inside = lock.rangeStart <= lock.rangeEnd ? (m >= lock.rangeStart && m < lock.rangeEnd) : (m >= lock.rangeStart || m < lock.rangeEnd)
            return inside ? .free : .blocked(String(localized: "يمكنك التعديل فقط بين \(BlockLock.hm(lock.rangeStart)) و\(BlockLock.hm(lock.rangeEnd))."))
        case .delay:
            guard let r = lock.unlockRequestedAt else { return .blocked(String(localized: "اطلب فتح القفل، وسيُفتح بعد \(lock.delayMinutes) دقيقة.")) }
            let ready = r.addingTimeInterval(TimeInterval(lock.delayMinutes * 60))
            return now >= ready ? .free : .blocked(String(localized: "يُفتح القفل \(BlockLock.short.string(from: ready))."))
        case .restart:
            if let b = lock.lockedBoot, !b.isEmpty, !bootSession.isEmpty {
                return b != bootSession ? .free : .blocked(String(localized: "لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز."))
            }
            guard let at = lock.lockedAt else { return .free }
            return bootTime > at ? .free : .blocked(String(localized: "لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز."))
        }
    }

    static func bootTime() -> Date {
        var tv = timeval(), size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return .distantPast }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec))
    }

    static func randomText(_ n: Int) -> String {
        let chars = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<n).map { _ in chars.randomElement()! })
    }
}

/// Ready-made site lists for the Import menu.
enum SiteCategories {
    static let all: [(String, [String])] = [
        (String(localized: "التواصل الاجتماعي"), ["instagram.com", "facebook.com", "x.com", "twitter.com", "tiktok.com", "snapchat.com", "reddit.com", "threads.net", "pinterest.com", "linkedin.com"]),
        (String(localized: "فيديو"), ["youtube.com", "netflix.com", "twitch.tv", "primevideo.com", "disneyplus.com", "shahid.mbc.net", "vimeo.com"]),
        (String(localized: "أخبار"), ["news.google.com", "cnn.com", "bbc.com", "aljazeera.net", "hespress.com", "le360.ma"]),
        (String(localized: "ألعاب"), ["store.steampowered.com", "epicgames.com", "roblox.com", "chess.com", "miniclip.com"]),
        (String(localized: "تسوّق"), ["amazon.com", "aliexpress.com", "temu.com", "shein.com", "jumia.ma", "avito.ma"]),
    ]
}

/// "https://www.YouTube.com/shorts/" → "youtube.com/shorts"
func normalizeSite(_ raw: String) -> String? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
    if s.hasPrefix("www.") { s.removeFirst(4) }
    while s.hasSuffix("/") { s.removeLast() }
    guard !s.isEmpty, !s.contains(" "), s.contains(".") else { return nil }
    return s
}
