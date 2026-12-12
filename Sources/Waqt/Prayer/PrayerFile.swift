import Foundation

/// Reads the monthly prayer file (`.csv`). Format: docs/prayer-file-format.md
///
///     # city: الرباط
///     # source: وزارة الأوقاف والشؤون الإسلامية
///     # timezone: Africa/Casablanca
///     date,fajr,sunrise,dhuhr,asr,maghrib,isha
///     2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38
enum PrayerFile {
    enum ParseError: LocalizedError {
        case empty, missingHeader, badLine(Int, String), noDays
        var errorDescription: String? {
            switch self {
            case .empty: String(localized: "الملف فارغ.")
            case .missingHeader: String(localized: "لم أجد سطر العناوين: date,fajr,sunrise,dhuhr,asr,maghrib,isha")
            case .badLine(let n, let why): String(localized: "السطر \(n): \(why)")
            case .noDays: String(localized: "لا يحتوي الملف على أي يوم.")
            }
        }
    }

    static let columns: [Prayer] = [.fajr, .sunrise, .dhuhr, .asr, .maghrib, .isha]

    static func parse(_ text: String, now: Date = Date()) throws -> PrayerMonth {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains(where: { !$0.isEmpty }) else { throw ParseError.empty }

        var meta: [String: String] = [:]
        var header: [String]? = nil
        var days: [PrayerDay] = []

        for (i, line) in lines.enumerated() {
            let n = i + 1
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if let colon = body.firstIndex(of: ":") {
                    let key = body[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    meta[key] = value
                }
                continue
            }
            let cells = line.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if header == nil {
                let lower = cells.map { $0.lowercased() }
                guard lower.first == "date" else { throw ParseError.missingHeader }
                header = lower
                continue
            }
            guard let header else { throw ParseError.missingHeader }
            guard cells.count >= header.count else {
                throw ParseError.badLine(n, String(localized: "فيه \(cells.count) خانات بدل \(header.count)."))
            }
            let dateParts = ClockTime.westernDigits(cells[0]).split(separator: "-").compactMap { Int($0) }
            guard dateParts.count == 3 else { throw ParseError.badLine(n, String(localized: "يجب أن يكون التاريخ بصيغة YYYY-MM-DD.")) }
            var times: [Prayer: ClockTime] = [:]
            for p in columns {
                guard let idx = header.firstIndex(of: p.rawValue) else { continue }
                guard let t = ClockTime(cells[idx]) else {
                    throw ParseError.badLine(n, String(localized: "وقت \(p.localizedName) «\(cells[idx])» غير مكتوب بشكل صحيح (HH:MM)."))
                }
                times[p] = t
            }
            let prayers = columns.compactMap { times[$0] }
            if prayers != prayers.sorted() {
                throw ParseError.badLine(n, String(localized: "الأوقات ليست مرتبة. تأكد أن العصر والمغرب والعشاء بنظام 24 ساعة (15:52 وليس 3:52)."))
            }
            days.append(PrayerDay(date: DateComponents(year: dateParts[0], month: dateParts[1], day: dateParts[2]), times: times))
        }
        guard header != nil else { throw ParseError.missingHeader }
        guard !days.isEmpty else { throw ParseError.noDays }

        let tz = meta["timezone"].flatMap { TimeZone(identifier: $0) } ?? .current
        return PrayerMonth(city: meta["city"] ?? String(localized: "مدينتي"),
                           source: meta["source"] ?? "",
                           timeZoneID: tz.identifier,
                           days: days.sorted { $0.id < $1.id },
                           importedAt: now)
    }

    /// Text the user pastes into Claude (or any assistant) together with the Habous sheet.
    static var assistantPrompt: String { String(localized: """
    حوّل جدول مواقيت الصلاة المرفق (من وزارة الأوقاف) إلى ملف CSV بهذا الشكل بالضبط، دون أي كلام آخر:

    # city: اسم المدينة
    # source: وزارة الأوقاف والشؤون الإسلامية
    # timezone: Africa/Casablanca
    date,fajr,sunrise,dhuhr,asr,maghrib,isha
    2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38

    القواعد:
    - سطر لكل يوم من الشهر، والتاريخ ميلادي بصيغة YYYY-MM-DD.
    - الأوقات بنظام 24 ساعة (العصر 15:52 وليس 3:52)، وبالأرقام 0-9.
    - انقل الأوقات من الجدول حرفيًا دون أي حساب أو تعديل.
    - الشروق = عمود «الشروق».
    """) }
}
