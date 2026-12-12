import XCTest
@testable import Waqt

final class PrayerSourceTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testAladhanMonthConversion() throws {
        let m = try PrayerFetch.parseAladhan(try fixture("aladhan-algiers-2026-12"), city: "الجزائر", method: 19)
        XCTAssertEqual(m.city, "الجزائر")
        XCTAssertEqual(m.timeZoneID, "Africa/Algiers")
        XCTAssertEqual(m.days.count, 3)
        XCTAssertEqual(m.days[0].id, "2026-12-01")
        let d = m.days[0]
        XCTAssertEqual(d.time(.fajr), ClockTime(hour: 6, minute: 10))
        XCTAssertEqual(d.time(.sunrise), ClockTime(hour: 7, minute: 42))
        XCTAssertEqual(d.time(.dhuhr), ClockTime(hour: 12, minute: 37))
        XCTAssertEqual(d.time(.asr), ClockTime(hour: 15, minute: 13))
        XCTAssertEqual(d.time(.maghrib), ClockTime(hour: 17, minute: 32))
        XCTAssertEqual(d.time(.isha), ClockTime(hour: 18, minute: 58))
    }

    /// Aladhan labels Rabat's times +00, but Morocco is on +01: the instant is kept, so the
    /// wall-clock time shown is the local one (12:21 UTC → 13:21 Casablanca).
    func testAladhanUsesExactInstants() throws {
        let m = try PrayerFetch.parseAladhan(try fixture("aladhan-rabat-2026-12"), city: "Rabat", method: 21)
        XCTAssertEqual(m.timeZoneID, "Africa/Casablanca")
        let dhuhr = try XCTUnwrap(m.date(of: .dhuhr, on: m.days[0]))
        XCTAssertEqual(dhuhr, ISO8601DateFormatter().date(from: "2026-12-01T12:21:00+00:00"))
    }

    func testAladhanErrorIsReadable() {
        let body = Data(#"{"code":400,"status":"BAD_REQUEST","data":"Unable to geocode address: Nowhere, ZZ"}"#.utf8)
        XCTAssertThrowsError(try PrayerFetch.parseAladhan(body, city: "x", method: 3)) { e in
            guard case PrayerFetch.FetchError.cityNotFound = e else { return XCTFail("\(e)") }
        }
    }

    func testMUISKeepsCurrentAndNextMonth() throws {
        let body = Data("""
        {"success":true,"result":{"records":[
        {"Date":"2027-01-02","Subuh":"05:47","Syuruk":"07:09","Zohor":"13:12","Asar":"16:36","Maghrib":"19:12","Isyak":"20:27"},
        {"Date":"2026-12-31","Subuh":"05:44","Syuruk":"07:07","Zohor":"13:10","Asar":"16:34","Maghrib":"19:10","Isyak":"20:25"},
        {"Date":"2026-10-01","Subuh":"05:30","Syuruk":"06:53","Zohor":"12:56","Asar":"16:19","Maghrib":"18:56","Isyak":"20:10"}
        ]}}
        """.utf8)
        let now = ISO8601DateFormatter().date(from: "2026-12-12T08:00:00+08:00")!
        let months = try PrayerFetch.parseMUIS(body, now: now)
        XCTAssertEqual(months.map { $0.days.map(\.id) }, [["2026-12-31"], ["2027-01-02"]])
        XCTAssertEqual(months[0].days[0].time(.isha), ClockTime(hour: 20, minute: 25))
    }

    func testOfficialMethods() {
        XCTAssertEqual(PrayerMethods.official(for: "DZ"), 19)
        XCTAssertEqual(PrayerMethods.official(for: "TR"), 13)
        XCTAssertEqual(PrayerMethods.official(for: "SA"), 4)
        XCTAssertEqual(PrayerMethods.official(for: "DE"), 3)
        XCTAssertEqual(PrayerMethods.school(for: "PK"), 1)
    }

    func testAlertWhenNoTimesForToday() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PrayerStore(folder: folder)
        XCTAssertEqual(store.alert(), .missing)
        store.add(try PrayerFetch.parseAladhan(try fixture("aladhan-algiers-2026-12"), city: "الجزائر", method: 19))
        let inside = ISO8601DateFormatter().date(from: "2026-12-01T09:00:00+01:00")!
        XCTAssertTrue(store.covers(inside))
        // Two days left and refresh failed → «ending soon».
        store.refreshFailed = true
        XCTAssertEqual(store.alert(now: inside), .endingSoon)
    }
}
