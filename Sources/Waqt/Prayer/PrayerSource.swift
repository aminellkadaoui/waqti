import Foundation

/// Where the prayer times come from. Saved in UserDefaults (`prayerSource`, JSON).
/// Research and the reason for each country's choice: docs/prayer-sources.md.
enum PrayerSource: Codable, Hashable {
    /// Morocco: Ministry of Habous times, read from a yabiladi city page.
    case yabiladi(link: String)
    /// Any country: Aladhan API (api.aladhan.com), computed with the method the country officially uses.
    case aladhan(city: String, country: String, method: Int, school: Int)
    /// Singapore: the official MUIS timetable published on data.gov.sg.
    case muis
    /// Months imported from CSV files only.
    case manual

    static let defaultsKey = "prayerSource"

    /// The saved source. Users from before this setting had only a yabiladi link: it becomes their source.
    static var current: PrayerSource? {
        get {
            if let d = UserDefaults.standard.data(forKey: defaultsKey), let s = try? JSONDecoder().decode(PrayerSource.self, from: d) { return s }
            if let link = UserDefaults.standard.string(forKey: "yabiladiLink"), let url = URL(string: link), YabiladiImport.isSupported(url) {
                return .yabiladi(link: link)
            }
            return nil
        }
        set {
            if let newValue, let d = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(d, forKey: defaultsKey)
                if case .yabiladi(let link) = newValue { UserDefaults.standard.set(link, forKey: "yabiladiLink") }
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            }
        }
    }

    var isAutomatic: Bool { self != .manual }

    var countryCode: String? {
        switch self {
        case .yabiladi: "MA"
        case .aladhan(_, let c, _, _): c
        case .muis: "SG"
        case .manual: nil
        }
    }

    /// Shown under the setup and in the prayer screen header.
    var label: String {
        switch self {
        case .yabiladi: String(localized: "المصدر: وزارة الأوقاف المغربية عبر yabiladi")
        case .aladhan(_, _, let method, _): String(localized: "المصدر: Aladhan · طريقة الحساب: \(PrayerMethods.name(method))")
        case .muis: String(localized: "المصدر: المجلس الإسلامي في سنغافورة (MUIS) عبر data.gov.sg")
        case .manual: String(localized: "المصدر: ملف CSV مستورد يدويًا")
        }
    }
}

// MARK: - Countries and their official methods

enum PrayerCountries {
    /// Every ISO country/region code macOS knows (two letters).
    static let codes: [String] = Locale.Region.isoRegions.map(\.identifier)
        .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }

    static func name(_ code: String) -> String {
        AppLanguage.locale.localizedString(forRegionCode: code) ?? code
    }

    /// Sorted by the name in the app's language.
    static func sorted() -> [String] {
        let loc = AppLanguage.locale
        return codes.sorted { name($0).compare(name($1), locale: loc) == .orderedAscending }
    }

    /// Search in the app's language, in English and by code ("المغرب", "Morocco", "MA").
    static func matches(_ code: String, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let english = Locale(identifier: "en").localizedString(forRegionCode: code) ?? ""
        return name(code).range(of: q, options: opts) != nil || english.range(of: q, options: opts) != nil
            || code.caseInsensitiveCompare(q) == .orderedSame
    }

    /// The Mac's region, else Morocco (the app's first users).
    static var regionDefault: String {
        if let r = Locale.current.region?.identifier, codes.contains(r) { return r }
        return "MA"
    }
}

/// Aladhan calculation methods (ids from https://api.aladhan.com/v1/methods).
enum PrayerMethods {
    static let all: [Int] = [3, 2, 1, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 0]

    /// The method the country's own ministry uses (or the closest one Aladhan has).
    static func official(for country: String) -> Int {
        switch country {
        case "MA": 21
        case "DZ": 19
        case "TN": 18
        case "SA", "YE": 4
        case "EG", "SD", "LY", "SY", "LB", "IQ", "PS": 5
        case "AE": 16
        case "KW": 9
        case "QA": 10
        case "BH", "OM": 8
        case "JO": 23
        case "TR": 13
        case "MY", "BN": 17
        case "ID": 20
        case "SG": 11
        case "FR": 12
        case "RU": 14
        case "PT": 22
        case "IR": 7
        case "PK", "IN", "BD", "AF": 1
        case "US", "CA": 2
        default: 3
        }
    }

    /// Asr: 1 = Hanafi (later Asr), used officially in South Asia; 0 = the standard (Shafi'i, Maliki, Hanbali).
    static func school(for country: String) -> Int {
        ["PK", "IN", "BD", "AF"].contains(country) ? 1 : 0
    }

    static func name(_ id: Int) -> String {
        switch id {
        case 0: String(localized: "الشيعة الإثنا عشرية (قم)")
        case 1: String(localized: "جامعة العلوم الإسلامية، كراتشي")
        case 2: String(localized: "الجمعية الإسلامية لأمريكا الشمالية (ISNA)")
        case 3: String(localized: "رابطة العالم الإسلامي")
        case 4: String(localized: "أم القرى، مكة المكرمة")
        case 5: String(localized: "الهيئة المصرية العامة للمساحة")
        case 7: String(localized: "معهد الجيوفيزياء، جامعة طهران")
        case 8: String(localized: "منطقة الخليج")
        case 9: String(localized: "الكويت")
        case 10: String(localized: "قطر")
        case 11: String(localized: "المجلس الإسلامي في سنغافورة (MUIS)")
        case 12: String(localized: "اتحاد المنظمات الإسلامية في فرنسا (UOIF)")
        case 13: String(localized: "رئاسة الشؤون الدينية التركية (Diyanet)")
        case 14: String(localized: "الإدارة الدينية لمسلمي روسيا")
        case 15: String(localized: "لجنة رؤية الهلال (Moonsighting)")
        case 16: String(localized: "دبي (الإمارات)")
        case 17: String(localized: "دائرة التنمية الإسلامية الماليزية (JAKIM)")
        case 18: String(localized: "تونس")
        case 19: String(localized: "الجزائر")
        case 20: String(localized: "وزارة الشؤون الدينية الإندونيسية (Kemenag)")
        case 21: String(localized: "وزارة الأوقاف المغربية")
        case 22: String(localized: "الجالية الإسلامية في لشبونة")
        case 23: String(localized: "وزارة الأوقاف الأردنية")
        default: "\(id)"
        }
    }
}

// MARK: - Fetching

enum PrayerFetch {
    enum FetchError: LocalizedError {
        case cityNotFound, server(String), noDays
        var errorDescription: String? {
            switch self {
            case .cityNotFound: String(localized: "لم أجد هذه المدينة. اكتب اسمها كما يُكتب في بلدك أو بالإنجليزية.")
            case .server(let m): m
            case .noDays: String(localized: "لم يُرجع المصدر أي يوم.")
            }
        }
    }

    /// The current month and the next one (as far as the source has them).
    static func months(for source: PrayerSource, now: Date = Date()) async throws -> [PrayerMonth] {
        switch source {
        case .yabiladi(let link):
            guard let url = URL(string: link), YabiladiImport.isSupported(url) else { throw FetchError.cityNotFound }
            return [try await YabiladiImport.fetch(url)]
        case .aladhan(let city, let country, let method, let school):
            var result: [PrayerMonth] = []
            for (i, ym) in monthsAhead(now).enumerated() {
                do {
                    let data = try await get(aladhanURL(city: city, country: country, method: method, school: school, year: ym.year, month: ym.month))
                    result.append(try parseAladhan(data, city: city, method: method))
                } catch {
                    if i == 0 { throw error }   // the next month is a bonus
                }
            }
            return result
        case .muis:
            let data = try await get(muisURL)
            var result = try parseMUIS(data, now: now)
            // A new year's timetable is published late: fill the missing month with Aladhan's MUIS method.
            let have = Set(result.compactMap { m in m.days.first.map { "\($0.date.year ?? 0)-\($0.date.month ?? 0)" } })
            for ym in monthsAhead(now) where !have.contains("\(ym.year)-\(ym.month)") {
                if let d = try? await get(aladhanURL(city: "Singapore", country: "SG", method: 11, school: 0, year: ym.year, month: ym.month)),
                   let m = try? parseAladhan(d, city: String(localized: "سنغافورة"), method: 11) { result.append(m) }
            }
            guard !result.isEmpty else { throw FetchError.noDays }
            return result
        case .manual:
            return []
        }
    }

    static func monthsAhead(_ now: Date) -> [(year: Int, month: Int)] {
        let cal = Calendar.current
        let next = cal.date(byAdding: .month, value: 1, to: now) ?? now
        return [now, next].map { (cal.component(.year, from: $0), cal.component(.month, from: $0)) }
    }

    static func aladhanURL(city: String, country: String, method: Int, school: Int, year: Int, month: Int) -> URL {
        var c = URLComponents(string: "https://api.aladhan.com/v1/calendarByCity/\(year)/\(month)")!
        c.queryItems = [
            URLQueryItem(name: "city", value: city),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "method", value: String(method)),
            URLQueryItem(name: "school", value: String(school)),
            URLQueryItem(name: "iso8601", value: "true"),
        ]
        return c.url!
    }

    /// MUIS consolidated timetable (official, Open Data Licence). Newest days first.
    static let muisURL = URL(string: "https://data.gov.sg/api/action/datastore_search?resource_id=d_a6a206cba471fe04b62dd886ef5eaf22&limit=120&sort=Date%20desc")!

    private static func get(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("Waqti (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        return data
    }

    // MARK: Parsing (pure, tested)

    /// Aladhan `calendarByCity` JSON → one month. Times are read as exact instants (iso8601=true)
    /// and written as wall-clock times in the city's time zone, so a wrong offset on the server side doesn't shift them.
    static func parseAladhan(_ data: Data, city: String, method: Int, now: Date = Date()) throws -> PrayerMonth {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FetchError.noDays }
        if let msg = root["data"] as? String {
            throw msg.localizedCaseInsensitiveContains("geocode") ? FetchError.cityNotFound : FetchError.server(msg)
        }
        guard let items = root["data"] as? [[String: Any]], !items.isEmpty else { throw FetchError.noDays }
        let tzID = ((items[0]["meta"] as? [String: Any])?["timezone"] as? String) ?? TimeZone.current.identifier
        let tz = TimeZone(identifier: tzID) ?? .current
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let iso = ISO8601DateFormatter()
        let keys: [(String, Prayer)] = [("Fajr", .fajr), ("Sunrise", .sunrise), ("Dhuhr", .dhuhr), ("Asr", .asr), ("Maghrib", .maghrib), ("Isha", .isha)]

        var days: [PrayerDay] = []
        for item in items {
            guard let timings = item["timings"] as? [String: String],
                  let greg = ((item["date"] as? [String: Any])?["gregorian"] as? [String: Any])?["date"] as? String else { continue }
            let dmy = greg.split(separator: "-").compactMap { Int($0) }
            guard dmy.count == 3 else { continue }
            var times: [Prayer: ClockTime] = [:]
            for (key, p) in keys {
                guard let raw = timings[key] else { continue }
                if let instant = iso.date(from: raw) {
                    let c = cal.dateComponents([.hour, .minute], from: instant)
                    times[p] = ClockTime(hour: c.hour ?? 0, minute: c.minute ?? 0)
                } else if let t = ClockTime(String(raw.prefix(5))) {
                    times[p] = t
                }
            }
            guard times.count == keys.count else { continue }
            days.append(PrayerDay(date: DateComponents(year: dmy[2], month: dmy[1], day: dmy[0]), times: times))
        }
        guard !days.isEmpty else { throw FetchError.noDays }
        return PrayerMonth(city: city, source: "Aladhan (method \(method))", timeZoneID: tz.identifier,
                           days: days.sorted { $0.id < $1.id }, importedAt: now)
    }

    /// data.gov.sg datastore JSON → the current and next month.
    static func parseMUIS(_ data: Data, now: Date = Date()) throws -> [PrayerMonth] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let records = (root["result"] as? [String: Any])?["records"] as? [[String: Any]] else { throw FetchError.noDays }
        let wanted = Set(monthsAhead(now).map { "\($0.year)-\($0.month)" })
        var byMonth: [String: [PrayerDay]] = [:]
        let cols: [(String, Prayer)] = [("Subuh", .fajr), ("Syuruk", .sunrise), ("Zohor", .dhuhr), ("Asar", .asr), ("Maghrib", .maghrib), ("Isyak", .isha)]
        for r in records {
            guard let date = r["Date"] as? String else { continue }
            let ymd = date.split(separator: "-").compactMap { Int($0) }
            guard ymd.count == 3, wanted.contains("\(ymd[0])-\(ymd[1])") else { continue }
            var times: [Prayer: ClockTime] = [:]
            for (k, p) in cols { if let s = r[k] as? String, let t = ClockTime(s) { times[p] = t } }
            guard times.count == cols.count else { continue }
            byMonth["\(ymd[0])-\(ymd[1])", default: []].append(PrayerDay(date: DateComponents(year: ymd[0], month: ymd[1], day: ymd[2]), times: times))
        }
        return byMonth.values.map { days in
            PrayerMonth(city: String(localized: "سنغافورة"), source: "MUIS (data.gov.sg)", timeZoneID: "Asia/Singapore",
                        days: days.sorted { $0.id < $1.id }, importedAt: now)
        }.sorted { ($0.days.first?.id ?? "") < ($1.days.first?.id ?? "") }
    }
}

// MARK: - Automatic refresh

/// Keeps the times up to date without any button (at launch and every 3 hours, from the menu bar label).
enum PrayerAutoRefresh {
    static let lastFetchKey = "prayerLastFetch"

    static func run(_ prayers: PrayerStore, force: Bool = false) {
        guard let source = PrayerSource.current, source.isAutomatic, !prayers.refreshing else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let defaults = UserDefaults.standard
        let last = (defaults.object(forKey: lastFetchKey) ?? defaults.object(forKey: "yabiladiLastFetch")) as? Date
        if !force {
            if let last, cal.isDate(last, inSameDayAs: today), prayers.covers() { return }
            let needed: Bool = switch source {
            case .yabiladi: prayers.daysCovered() < 7 || prayers.next() == nil || cal.component(.day, from: today) <= 2
            default: prayers.daysCovered() < 25 || !prayers.covers()
            }
            guard needed else { return }
        }
        prayers.refreshing = true
        Task {
            do {
                let months = try await PrayerFetch.months(for: source)
                await MainActor.run {
                    months.forEach(prayers.add)
                    UserDefaults.standard.set(today, forKey: lastFetchKey)
                    prayers.refreshFailed = false
                    prayers.refreshing = false
                }
            } catch {
                await MainActor.run {
                    prayers.refreshFailed = true
                    prayers.lastError = error.localizedDescription
                    prayers.refreshing = false
                }
            }
        }
    }
}
