import Foundation

/// The six daily times printed on the Moroccan Ministry of Habous monthly sheet.
enum Prayer: String, CaseIterable, Codable, Identifiable {
    case fajr, sunrise, dhuhr, asr, maghrib, isha
    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .fajr: String(localized: "الفجر")
        case .sunrise: String(localized: "الشروق")
        case .dhuhr: String(localized: "الظهر")
        case .asr: String(localized: "العصر")
        case .maghrib: String(localized: "المغرب")
        case .isha: String(localized: "العشاء")
        }
    }

    /// Sunrise is a time, not a prayer: shown in the table, off in the calendar by default.
    var isPrayer: Bool { self != .sunrise }
}

/// Wall-clock time as printed on the sheet ("13:18").
struct ClockTime: Codable, Hashable, Comparable {
    var hour: Int
    var minute: Int

    init(hour: Int, minute: Int) { self.hour = hour; self.minute = minute }

    init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "h", with: ":")
            .split(separator: ":")
        guard parts.count == 2,
              let h = Int(Self.westernDigits(String(parts[0]))),
              let m = Int(Self.westernDigits(String(parts[1]))),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        hour = h; minute = m
    }

    var text: String { String(format: "%02d:%02d", hour, minute) }
    var minutes: Int { hour * 60 + minute }
    static func < (a: ClockTime, b: ClockTime) -> Bool { a.minutes < b.minutes }

    /// Accepts Arabic-Indic digits too (٠١٢٣…), as copied from Arabic PDFs.
    static func westernDigits(_ s: String) -> String {
        let map: [Character: Character] = ["٠":"0","١":"1","٢":"2","٣":"3","٤":"4","٥":"5","٦":"6","٧":"7","٨":"8","٩":"9",
                                           "۰":"0","۱":"1","۲":"2","۳":"3","۴":"4","۵":"5","۶":"6","۷":"7","۸":"8","۹":"9"]
        return String(s.map { map[$0] ?? $0 })
    }
}

struct PrayerDay: Codable, Hashable, Identifiable {
    var date: DateComponents          // year, month, day
    var times: [Prayer: ClockTime]
    var id: String { String(format: "%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0) }

    func time(_ p: Prayer) -> ClockTime? { times[p] }
}

/// One imported monthly sheet.
struct PrayerMonth: Codable, Hashable, Identifiable {
    var city: String
    var source: String
    var timeZoneID: String
    var days: [PrayerDay]
    var importedAt: Date

    var id: String { "\(city)|\(days.first?.id ?? "")" }
    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }

    var title: String {
        guard let first = days.first, let y = first.date.year, let m = first.date.month else { return city }
        return "\(city) · \(Self.monthName(m)) \(y)"
    }

    /// Moroccan month names in Arabic (as on the Habous sheet); the system's names in other languages.
    static func monthName(_ m: Int) -> String {
        guard (1...12).contains(m) else { return "\(m)" }
        if AppLanguage.isRightToLeft {
            let names = ["يناير","فبراير","مارس","أبريل","ماي","يونيو","يوليوز","غشت","شتنبر","أكتوبر","نونبر","دجنبر"]
            return names[m - 1]
        }
        let f = DateFormatter(); f.locale = AppLanguage.locale
        return f.standaloneMonthSymbols[m - 1].capitalized(with: AppLanguage.locale)
    }

    /// Exact instant of a prayer on a day, in the sheet's time zone.
    func date(of prayer: Prayer, on day: PrayerDay) -> Date? {
        guard let t = day.times[prayer] else { return nil }
        var c = day.date
        c.hour = t.hour; c.minute = t.minute
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal.date(from: c)
    }
}
