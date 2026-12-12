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
            if line.isEmpty || line.hasPrefix("```") { continue }   // code fences from an AI reply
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
                // A sentence before the table (e.g. "Here is the file:") is skipped; a table without the header is not.
                if lower.first != "date", !(ClockTime.westernDigits(cells[0]).first?.isNumber ?? false) { continue }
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

    #if os(macOS)
    /// Text the user pastes into Claude (or any assistant) together with the Habous sheet.
    static var assistantPrompt: String {
        PrayerWizard.aiPrompt(city: "", countryName: PrayerCountries.name("MA"),
                              timeZone: TimeZone(identifier: "Africa/Casablanca") ?? .current)
    }
    #else
    /// iPhone: same idea, short version (the full wizard lives in the Mac app).
    static var assistantPrompt: String {
        """
        حوّل جدول مواقيت الصلاة الشهري المرفق (صورة أو PDF أو رابط) إلى ملف CSV بهذا الشكل بالضبط، بدون أي كلام آخر:
        date,fajr,sunrise,dhuhr,asr,maghrib,isha
        2026-12-01,05:20,06:50,12:05,14:40,17:05,18:25
        الأوقات بنظام 24 ساعة، والتاريخ YYYY-MM-DD، وسطر لكل يوم.
        Convert the attached monthly prayer timetable into this exact CSV (24h times, one line per day), nothing else.
        """
    }
    #endif
}
