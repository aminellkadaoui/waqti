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
    /// Malaysia: the official JAKIM timetable (e-solat.gov.my) for one prayer zone (e.g. `WLY01`).
    case jakim(zone: String)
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
        case .jakim: "MY"
        case .manual: nil
        }
    }

    /// Shown under the setup and in the prayer screen header.
    var label: String {
        switch self {
        case .yabiladi: String(localized: "المصدر: وزارة الأوقاف المغربية عبر yabiladi")
        case .muis: String(localized: "المصدر: المجلس الإسلامي في سنغافورة (MUIS) عبر data.gov.sg")
        case .jakim(let zone): String(localized: "المصدر: الجدول الرسمي لدائرة التنمية الإسلامية الماليزية (JAKIM) · المنطقة \(zone)")
        case .aladhan where !PrayerOfficial.isSupported(countryCode ?? ""):
            String(localized: "المصدر: حساب تقريبي مؤقت من Aladhan، وليس جدول الوزارة")
        case .aladhan(_, _, let method, _): String(localized: "المصدر: Aladhan · طريقة الحساب: \(PrayerMethods.name(method))")
        case .manual: String(localized: "المصدر: ملف CSV مستورد يدويًا")
        }
    }
}

// MARK: - Countries with an official timetable the app can read

/// Countries whose ministry timetable is read automatically (docs/prayer-sources.md).
/// Every other country gets the guided monthly file (search → AI → upload).
enum PrayerOfficial {
    static let supported: Set<String> = ["MA", "SG", "MY"]
    static func isSupported(_ country: String) -> Bool { supported.contains(country) }

    /// The country chosen in the setup, kept even when the source is a file (`.manual`).
    static let countryKey = "prayerCountry"
    static let cityKey = "prayerCity"
}

/// JAKIM prayer zones (from e-solat.gov.my, checked 2026-12-12). Place names stay as JAKIM writes them.
enum JAKIMZones {
    static let all: [(code: String, places: String)] = [
        ("JHR01", "Pulau Aur, Pulau Pemanggil"), ("JHR02", "Johor Bahru, Kota Tinggi, Mersing, Kulai"),
        ("JHR03", "Kluang, Pontian"), ("JHR04", "Batu Pahat, Muar, Segamat, Gemas Johor, Tangkak"),
        ("KDH01", "Kota Setar, Kubang Pasu, Pokok Sena"), ("KDH02", "Kuala Muda, Yan, Pendang"),
        ("KDH03", "Padang Terap, Sik"), ("KDH04", "Baling"), ("KDH05", "Bandar Baharu, Kulim"),
        ("KDH06", "Langkawi"), ("KDH07", "Puncak Gunung Jerai"),
        ("KTN01", "Kota Bharu, Bachok, Machang, Pasir Mas, Pasir Puteh, Tanah Merah, Tumpat, Kuala Krai, Mukim Chiku"),
        ("KTN02", "Gua Musang, Jeli, Lojing"), ("MLK01", "Melaka"),
        ("NGS01", "Tampin, Jempol"), ("NGS02", "Jelebu, Kuala Pilah, Rembau"), ("NGS03", "Port Dickson, Seremban"),
        ("PHG01", "Pulau Tioman"), ("PHG02", "Kuantan, Pekan, Muadzam Shah"),
        ("PHG03", "Jerantut, Temerloh, Maran, Bera, Chenor, Jengka"), ("PHG04", "Bentong, Lipis, Raub"),
        ("PHG05", "Genting Sempah, Janda Baik, Bukit Tinggi"), ("PHG06", "Cameron Highlands, Genting Highlands, Bukit Fraser"),
        ("PHG07", "Rompin, Endau, Pontian (Pahang)"), ("PLS01", "Kangar, Padang Besar, Arau"), ("PNG01", "Pulau Pinang"),
        ("PRK01", "Tapah, Slim River, Tanjung Malim"), ("PRK02", "Ipoh, Kuala Kangsar, Sg. Siput, Batu Gajah, Kampar"),
        ("PRK03", "Lenggong, Pengkalan Hulu, Grik"), ("PRK04", "Temengor, Belum"),
        ("PRK05", "Teluk Intan, Kg Gajah, Bagan Datuk, Seri Iskandar, Beruas, Parit, Lumut, Sitiawan, Pulau Pangkor"),
        ("PRK06", "Taiping, Selama, Bagan Serai, Parit Buntar"), ("PRK07", "Bukit Larut"),
        ("SBH01", "Sandakan (Timur), Bukit Garam, Semawang, Temanggong, Tambisan, Sukau"),
        ("SBH02", "Beluran, Telupid, Pinangah, Terusan, Kuamut, Sandakan (Barat)"),
        ("SBH03", "Lahad Datu, Silabukan, Kunak, Sahabat, Semporna, Tungku, Tawau (Timur)"),
        ("SBH04", "Tawau, Balong, Merotai, Kalabakan, Tawau (Barat)"), ("SBH05", "Kudat, Kota Marudu, Pitas, Pulau Banggi"),
        ("SBH06", "Gunung Kinabalu"), ("SBH07", "Kota Kinabalu, Ranau, Kota Belud, Tuaran, Penampang, Papar, Putatan"),
        ("SBH08", "Keningau, Pensiangan, Tambunan, Nabawan"),
        ("SBH09", "Beaufort, Kuala Penyu, Sipitang, Tenom, Long Pasia, Membakut, Weston"),
        ("SGR01", "Shah Alam, Petaling, Gombak, Sepang, Hulu Langat, Hulu Selangor"), ("SGR02", "Kuala Selangor, Sabak Bernam"),
        ("SGR03", "Klang, Kuala Langat"), ("SWK01", "Limbang, Lawas, Sundar, Trusan"), ("SWK02", "Miri, Niah, Bekenu, Sibuti, Marudi"),
        ("SWK03", "Bintulu, Pandan, Belaga, Suai, Tatau, Sebauh"),
        ("SWK04", "Sibu, Mukah, Dalat, Song, Igan, Oya, Balingian, Kanowit, Kapit"),
        ("SWK05", "Sarikei, Matu, Julau, Rajang, Daro, Bintangor, Belawai"),
        ("SWK06", "Sri Aman, Lubok Antu, Roban, Debak, Kabong, Lingga, Engkelili, Betong, Spaoh, Pusa, Saratok"),
        ("SWK07", "Serian, Simunjan, Samarahan, Sebuyau, Meludam"), ("SWK08", "Kuching, Bau, Lundu, Sematan"),
        ("SWK09", "Kampung Patarikan"), ("TRG01", "Kuala Terengganu, Marang, Kuala Nerus"), ("TRG02", "Besut, Setiu"),
        ("TRG03", "Hulu Terengganu"), ("TRG04", "Dungun, Kemaman"), ("WLY01", "Kuala Lumpur, Putrajaya"), ("WLY02", "Labuan"),
    ]
    static let defaultZone = "WLY01"
    static func places(_ code: String) -> String { all.first { $0.code == code }?.places ?? code }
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
        case .jakim(let zone):
            var req = URLRequest(url: jakimURL(zone: zone), timeoutInterval: 30)
            req.httpMethod = "POST"
            req.setValue("Waqti (macOS)", forHTTPHeaderField: "User-Agent")
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(jakimRange(now).utf8)
            let (data, _) = try await URLSession.shared.data(for: req)
            let result = try parseJAKIM(data, zone: zone, now: now)
            guard !result.isEmpty else { throw FetchError.noDays }
            return result
        case .manual:
            return []
        }
    }

    /// JAKIM e-solat (official, no key). POST `datestart`/`dateend` for the current and next month;
    /// JAKIM publishes one Gregorian year at a time, so in December the next month may come later.
    static func jakimURL(zone: String) -> URL {
        var c = URLComponents(string: "https://www.e-solat.gov.my/index.php")!
        c.queryItems = [URLQueryItem(name: "r", value: "esolatApi/takwimsolat"),
                        URLQueryItem(name: "period", value: "duration"),
                        URLQueryItem(name: "zone", value: zone)]
        return c.url!
    }

    static func jakimRange(_ now: Date) -> String {
        let m = monthsAhead(now)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Kuala_Lumpur") ?? .current
        let last = cal.date(from: DateComponents(year: m[1].year, month: m[1].month, day: 1))
            .flatMap { cal.range(of: .day, in: .month, for: $0)?.count } ?? 28
        return String(format: "datestart=%04d-%02d-01&dateend=%04d-%02d-%02d", m[0].year, m[0].month, m[1].year, m[1].month, last)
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

// MARK: - JAKIM parsing

extension PrayerFetch {
    /// e-solat JSON (`prayerTime[]`, dates like `01-Dis-2026`, Malay month names) → one PrayerMonth per month.
    static func parseJAKIM(_ data: Data, zone: String, now: Date = Date()) throws -> [PrayerMonth] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FetchError.noDays }
        guard let items = root["prayerTime"] as? [[String: Any]] else {
            throw FetchError.server(String(localized: "لم يُرجع موقع JAKIM مواقيت لهذه المنطقة."))
        }
        let months = ["jan": 1, "feb": 2, "mac": 3, "mar": 3, "apr": 4, "mei": 5, "may": 5, "jun": 6, "jul": 7,
                      "ogo": 8, "aug": 8, "sep": 9, "okt": 10, "oct": 10, "nov": 11, "dis": 12, "dec": 12]
        let cols: [(String, Prayer)] = [("fajr", .fajr), ("syuruk", .sunrise), ("dhuhr", .dhuhr), ("asr", .asr), ("maghrib", .maghrib), ("isha", .isha)]
        var byMonth: [String: [PrayerDay]] = [:]
        for item in items {
            guard let raw = item["date"] as? String else { continue }
            let parts = raw.split(separator: "-")
            guard parts.count == 3, let d = Int(parts[0]), let y = Int(parts[2]),
                  let m = months[String(parts[1].prefix(3)).lowercased()] else { continue }
            var times: [Prayer: ClockTime] = [:]
            for (k, p) in cols { if let s = item[k] as? String, let t = ClockTime(String(s.prefix(5))) { times[p] = t } }
            guard times.count == cols.count else { continue }
            byMonth["\(y)-\(m)", default: []].append(PrayerDay(date: DateComponents(year: y, month: m, day: d), times: times))
        }
        let city = JAKIMZones.places(zone).components(separatedBy: ",").first ?? zone
        return byMonth.values.map { days in
            PrayerMonth(city: city, source: "JAKIM e-solat (\(zone))", timeZoneID: "Asia/Kuala_Lumpur",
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
