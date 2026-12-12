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
    /// SF Symbol shown on the list's template card (optional: older files and other apps ignore it).
    var icon: String? = nil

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
    /// «يبدأ بعد وقت معيّن»: with `always`, the block waits until this time (optional; older apps start at once).
    var startAt: Date? = nil

    var label: String {
        switch mode {
        case .always: startAt.map { $0 > Date() ? String(localized: "يبدأ \(BlockStatus.when($0, now: Date()))") : String(localized: "دائم") } ?? String(localized: "دائم")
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
    /// The last six (math…prayer) need an up-to-date app: older apps can't read them (docs/block-list-format.md).
    enum Kind: String, Codable, CaseIterable { case none, timer, randomText, range, delay, restart, math, otherPassword, usbKey, qrCode, reason, prayer }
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
    // New kinds: optional fields only, so older files still decode.
    var mathLevel: MathLevel? = nil     // math (default medium)
    var mathCount: Int? = nil           // math (default 5)
    var passwordHash: String? = nil     // otherPassword: PBKDF2-SHA256, hex. The password itself is never kept.
    var passwordSalt: String? = nil     // otherPassword: hex
    var passwordRounds: Int? = nil      // otherPassword
    var usbSerial: String? = nil        // usbKey: the USB serial number of the phone or stick
    var usbName: String? = nil          // usbKey: its name, for the screen
    var qrToken: String? = nil          // qrCode: random hex, printed as «waqti-unlock:<token>»
    var reasonWords: Int? = nil         // reason (default 20)

    var math: MathLevel { mathLevel ?? .medium }
    var mathProblems: Int { max(1, mathCount ?? 5) }
    var minWords: Int { max(1, reasonWords ?? 20) }

    var label: String {
        switch kind {
        case .none: String(localized: "بدون قفل")
        case .timer: until.map { String(localized: "مقفل حتى \(Self.short.string(from: $0))") } ?? String(localized: "مؤقت")
        case .randomText: String(localized: "نص عشوائي من \(textLength) حرف")
        case .range: String(localized: "التعديل فقط \(Self.hm(rangeStart))–\(Self.hm(rangeEnd))")
        case .delay: String(localized: "مهلة \(delayMinutes) د")
        case .restart: String(localized: "حتى إعادة التشغيل")
        case .math: String(localized: "\(mathProblems) مسائل \(math.title)")
        case .otherPassword: String(localized: "كلمة سرّ من شخص آخر")
        case .usbKey: String(localized: "مفتاح USB: \(usbName ?? "USB")")
        case .qrCode: String(localized: "رمز QR في غرفة أخرى")
        case .reason: String(localized: "اكتب السبب (\(minWords) كلمة)")
        case .prayer: String(localized: "حتى الصلاة القادمة")
        }
    }

    static func title(_ k: Kind) -> String {
        switch k {
        case .none: String(localized: "بدون قفل")
        case .timer: String(localized: "مؤقت")
        case .randomText: String(localized: "نص عشوائي")
        case .range: String(localized: "فترة للتعديل")
        case .delay: String(localized: "مهلة")
        case .restart: String(localized: "حتى إعادة التشغيل")
        case .math: String(localized: "مسائل حسابية")
        case .otherPassword: String(localized: "كلمة سرّ من شخص آخر")
        case .usbKey: String(localized: "الجوال مفتاحًا (USB)")
        case .qrCode: String(localized: "رمز QR في غرفة أخرى")
        case .reason: String(localized: "اكتب لماذا تريد فتحه")
        case .prayer: String(localized: "حتى الصلاة القادمة")
        }
    }

    static func symbol(_ k: Kind) -> String {
        switch k {
        case .none: "lock.open"
        case .timer: "timer"
        case .randomText: "character.cursor.ibeam"
        case .range: "clock.badge.checkmark"
        case .delay: "hourglass"
        case .restart: "arrow.clockwise.circle"
        case .math: "plus.forwardslash.minus"
        case .otherPassword: "person.2"
        case .usbKey: "cable.connector"
        case .qrCode: "qrcode"
        case .reason: "pencil.line"
        case .prayer: "moon.stars"
        }
    }

    /// One plain sentence per lock, for its card.
    static func cardLine(_ k: Kind) -> String {
        switch k {
        case .none: String(localized: "تستطيع إيقافه أو تعديله متى شئت.")
        case .timer: String(localized: "لا يُفتح قبل الوقت الذي تختاره، حتى لو غيّرت الساعة.")
        case .randomText: String(localized: "تكتب نصًا عشوائيًا طويلًا بيدك، بلا نسخ ولصق.")
        case .range: String(localized: "التعديل مسموح فقط في ساعات تختارها.")
        case .delay: String(localized: "تطلب الفتح، فيُفتح بعد مدة تختارها.")
        case .restart: String(localized: "لا يُفتح إلا بعد إعادة تشغيل الجهاز.")
        case .math: String(localized: "تحل مسائل حسابية، وأي خطأ يعيدك إلى البداية.")
        case .otherPassword: String(localized: "يكتب شخص آخر كلمة سرّ لا تعرفها، ويكتبها لك عند الفتح.")
        case .usbKey: String(localized: "لا يُفتح إلا وجوالك أو فلاشتك موصولة بالكيبل.")
        case .qrCode: String(localized: "تمسح رمزًا ألصقته بعيدًا بتطبيق وقتي في الآيفون.")
        case .reason: String(localized: "تكتب سبب الفتح، وتُحفظ أسبابك لتقرأها لاحقًا.")
        case .prayer: String(localized: "لا يُفتح حتى تسجّل أنك صلّيت الصلاة القادمة.")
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
        case .math, .otherPassword, .usbKey, .qrCode, .reason, .prayer: cardLine(k)
        }
    }

    static func hm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
    static let short: DateFormatter = { let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEE HH:mm"; return f }()
}

/// Can the user change or switch off this block right now?
enum LockCheck: Equatable {
    case free
    case needsText(Int)             // type N random characters first
    /// math, otherPassword, reason, usbKey, qrCode: locked until the challenge is met (BlocksView asks for it).
    case needsChallenge(BlockLock.Kind)
    case blocked(String)            // reason shown to the user

    /// `prayerDone`: for the prayer lock, the prayer after `lockedAt` is marked prayed (PrayerUnlock).
    static func check(_ lock: BlockLock, now: Date = Date(), bootTime: Date = LockCheck.bootTime(),
                      bootSession: String = ClockGuard.bootSession(), prayerDone: Bool = false) -> LockCheck {
        switch lock.kind {
        case .math, .otherPassword, .usbKey, .qrCode, .reason: return .needsChallenge(lock.kind)
        case .prayer:
            return prayerDone ? .free : .blocked(String(localized: "يُفتح بعد أن تسجّل أنك صلّيت الصلاة القادمة."))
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
