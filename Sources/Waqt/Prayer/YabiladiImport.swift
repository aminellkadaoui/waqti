import Foundation

/// Imports a month from a yabiladi.com prayer page (it publishes the Ministry of Habous times per city),
/// e.g. https://ar.yabiladi.com/prieres/details/…/city.html. The page is read on your Mac; no server of ours.
enum YabiladiImport {
    /// Kept for callers of the old name: on the Mac, refreshing is done for every source by `PrayerAutoRefresh`.
    /// The iPhone (which shares this file but not PrayerSource.swift) keeps the yabiladi-only refresh.
    static func autoRefresh(_ prayers: PrayerStore) {
        #if os(macOS)
        PrayerAutoRefresh.run(prayers)
        #else
        guard let link = UserDefaults.standard.string(forKey: "yabiladiLink"), let url = URL(string: link), isSupported(url) else { return }
        let today = Calendar.current.startOfDay(for: .now)
        if let last = UserDefaults.standard.object(forKey: "yabiladiLastFetch") as? Date, Calendar.current.isDate(last, inSameDayAs: today),
           prayers.daysCovered() > 0 { return }
        guard prayers.daysCovered() < 7 || prayers.next() == nil || Calendar.current.component(.day, from: today) <= 2 else { return }
        Task {
            if let m = try? await fetch(url) {
                await MainActor.run {
                    prayers.add(m)
                    UserDefaults.standard.set(today, forKey: "yabiladiLastFetch")
                }
            }
        }
        #endif
    }

    static func isSupported(_ url: URL) -> Bool { url.host()?.hasSuffix("yabiladi.com") == true && url.path.contains("/prieres/") }

    static func fetch(_ url: URL) async throws -> PrayerMonth {
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        let html = String(decoding: data, as: UTF8.self)
        let slug = url.deletingPathExtension().lastPathComponent
        return try parse(html, city: cityName(html) ?? slug.capitalized)
    }

    /// Rows "dd/mm" + five times (fajr, dhuhr, asr, maghrib, isha).
    static func parse(_ html: String, city: String, today: Date = Date()) throws -> PrayerMonth {
        let rowRx = try NSRegularExpression(pattern: "<tr[^>]*>(.*?)</tr>", options: [.dotMatchesLineSeparators])
        let cellRx = try NSRegularExpression(pattern: "<t[dh][^>]*>(.*?)</t[dh]>", options: [.dotMatchesLineSeparators])
        let tagRx = try NSRegularExpression(pattern: "<[^>]+>")
        let dateRx = try NSRegularExpression(pattern: "(\\d{1,2})/(\\d{1,2})")
        let ns = html as NSString
        let cal = Calendar.current
        let thisYear = cal.component(.year, from: today), thisMonth = cal.component(.month, from: today)
        var days: [String: PrayerDay] = [:]
        for row in rowRx.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let rowText = ns.substring(with: row.range(at: 1)) as NSString
            let cells = cellRx.matches(in: rowText as String, range: NSRange(location: 0, length: rowText.length)).map { m -> String in
                let inner = rowText.substring(with: m.range(at: 1))
                return tagRx.stringByReplacingMatches(in: inner, range: NSRange(location: 0, length: (inner as NSString).length), withTemplate: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard cells.count == 6,
                  let dm = dateRx.firstMatch(in: cells[0], range: NSRange(location: 0, length: (cells[0] as NSString).length)),
                  let d = Int((cells[0] as NSString).substring(with: dm.range(at: 1))),
                  let mo = Int((cells[0] as NSString).substring(with: dm.range(at: 2))) else { continue }
            let times = cells[1...].compactMap { ClockTime($0) }
            guard times.count == 5 else { continue }
            // December page showing January days → next year.
            let year = (thisMonth == 12 && mo == 1) ? thisYear + 1 : thisYear
            let day = PrayerDay(date: DateComponents(year: year, month: mo, day: d),
                                times: [.fajr: times[0], .dhuhr: times[1], .asr: times[2], .maghrib: times[3], .isha: times[4]])
            days[day.id] = day
        }
        guard !days.isEmpty else { throw PrayerFile.ParseError.noDays }
        return PrayerMonth(city: city, source: "وزارة الأوقاف (عن yabiladi.com)", timeZoneID: "Africa/Casablanca",
                           days: days.values.sorted { $0.id < $1.id }, importedAt: Date())
    }

    /// The page title holds the city name, e.g. "مواقيت الصلاة الرباط".
    static func cityName(_ html: String) -> String? {
        guard let r = html.range(of: "<title>"), let e = html.range(of: "</title>", range: r.upperBound..<html.endIndex) else { return nil }
        let t = html[r.upperBound..<e.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["أوقات الصلاة حسب توقيت ", "مواقيت الصلاة في ", "مواقيت الصلاة "] where t.hasPrefix(prefix) {
            return String(t.dropFirst(prefix.count)).components(separatedBy: CharacterSet(charactersIn: "-|،,")).first?
                .trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}
