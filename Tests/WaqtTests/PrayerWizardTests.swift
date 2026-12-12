import XCTest
@testable import Waqt

/// The guided monthly file (search → AI → upload) and the JAKIM source.
final class PrayerWizardTests: XCTestCase {
    func testSearchQueryHasCityCountryAndMinistry() {
        let q = PrayerWizard.searchQuery(city: " القاهرة ", countryName: "مصر")
        XCTAssertEqual(q, "مواقيت الصلاة الشهرية القاهرة مصر وزارة الأوقاف")
        // No city: no double space.
        XCTAssertEqual(PrayerWizard.searchQuery(city: "", countryName: "مصر"), "مواقيت الصلاة الشهرية مصر وزارة الأوقاف")
    }

    func testSearchURLIsAPlainGoogleQuery() throws {
        let query = "مواقيت الصلاة الشهرية القاهرة مصر وزارة الأوقاف"
        let url = PrayerWizard.searchURL(query: query)
        let c = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(c.scheme, "https")
        XCTAssertEqual(c.host, "www.google.com")
        XCTAssertEqual(c.path, "/search")
        XCTAssertEqual(c.queryItems, [URLQueryItem(name: "q", value: query)])   // nothing else is sent
        XCTAssertFalse(url.absoluteString.contains(" "))
        XCTAssertFalse(url.absoluteString.contains("القاهرة"))                 // percent-encoded
    }

    func testPromptContainsTheExactFileFormat() throws {
        let month = ISO8601DateFormatter().date(from: "2026-12-12T10:00:00+02:00")!
        let prompt = PrayerWizard.aiPrompt(city: "القاهرة", countryName: "مصر", month: month,
                                           timeZone: TimeZone(identifier: "Africa/Cairo")!)
        for needle in ["# city: القاهرة", "# month: 2026-12", "# source:", "# timezone: Africa/Cairo",
                       "date,fajr,sunrise,dhuhr,asr,maghrib,isha", "2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38",
                       "24", "YYYY-MM-DD", "Read the attached official monthly prayer timetable"] {
            XCTAssertTrue(prompt.contains(needle), needle)
        }
        // The example in the prompt is itself a valid file for the importer.
        let example = prompt.split(separator: "\n").filter { $0.hasPrefix("#") || $0.hasPrefix("date,") || $0.hasPrefix("2026-") }
            .joined(separator: "\n")
        let m = try PrayerFile.parse(example)
        XCTAssertEqual(m.city, "القاهرة")
        XCTAssertEqual(m.timeZoneID, "Africa/Cairo")
        XCTAssertEqual(m.days.first?.time(.asr), ClockTime(hour: 15, minute: 52))
    }

    /// AI replies often wrap the file in ``` fences or add a sentence before it.
    func testParserAcceptsAnAIReply() throws {
        let reply = """
        Here is the CSV file, as requested:
        ```csv
        # city: القاهرة
        date,fajr,sunrise,dhuhr,asr,maghrib,isha
        2026-12-01,05:05,06:35,11:47,14:36,16:59,18:21
        ```
        """
        let m = try PrayerFile.parse(reply)
        XCTAssertEqual(m.days.count, 1)
        // Data without the header is still refused (so a wrong column order can't slip in).
        XCTAssertThrowsError(try PrayerFile.parse("2026-12-01,05:05,06:35,11:47,14:36,16:59,18:21"))
        // A wrong line is reported with its number.
        XCTAssertThrowsError(try PrayerFile.parse("date,fajr,sunrise,dhuhr,asr,maghrib,isha\n2026-12-01,05:05,06:35,11:47,2:36,16:59,18:21")) { e in
            guard case PrayerFile.ParseError.badLine(2, _) = e else { return XCTFail("\(e)") }
        }
    }

    func testJAKIMParsing() throws {
        let body = Data("""
        {"prayerTime":[
        {"hijri":"1448-06-21","date":"01-Dis-2026","day":"Tuesday","imsak":"05:42:00","fajr":"05:52:00","syuruk":"07:03:00","dhuha":"07:28:00","dhuhr":"13:05:00","asr":"16:27:00","maghrib":"19:02:00","isha":"20:16:00"},
        {"hijri":"1448-07-12","date":"01-Jan-2027","day":"Friday","imsak":"05:56:00","fajr":"06:06:00","syuruk":"07:15:00","dhuha":"07:40:00","dhuhr":"13:16:00","asr":"16:39:00","maghrib":"19:13:00","isha":"20:27:00"}
        ],"status":"OK!","zone":"WLY01"}
        """.utf8)
        let months = try PrayerFetch.parseJAKIM(body, zone: "WLY01")
        XCTAssertEqual(months.map { $0.days.map(\.id) }, [["2026-12-01"], ["2027-01-01"]])
        XCTAssertEqual(months[0].city, "Kuala Lumpur")
        XCTAssertEqual(months[0].timeZoneID, "Asia/Kuala_Lumpur")
        XCTAssertEqual(months[0].days[0].time(.fajr), ClockTime(hour: 5, minute: 52))
        XCTAssertEqual(months[0].days[0].time(.isha), ClockTime(hour: 20, minute: 16))
        XCTAssertThrowsError(try PrayerFetch.parseJAKIM(Data(#"{"prayerTime":{"data":["No data"]},"status":"NO_RECORD!"}"#.utf8), zone: "WLY01"))
    }

    func testJAKIMRangeIsCurrentAndNextMonth() {
        let now = ISO8601DateFormatter().date(from: "2026-12-12T10:00:00+08:00")!
        XCTAssertEqual(PrayerFetch.jakimRange(now), "datestart=2026-12-01&dateend=2027-01-31")
    }

    func testOfficialCountries() {
        XCTAssertTrue(PrayerOfficial.isSupported("MA"))
        XCTAssertTrue(PrayerOfficial.isSupported("SG"))
        XCTAssertTrue(PrayerOfficial.isSupported("MY"))
        XCTAssertFalse(PrayerOfficial.isSupported("EG"))
        XCTAssertEqual(PrayerSource.jakim(zone: "SGR01").countryCode, "MY")
        XCTAssertEqual(JAKIMZones.all.count, 60)
        XCTAssertEqual(Set(JAKIMZones.all.map(\.code)).count, 60)
    }
}
