import XCTest
@testable import Waqt

final class PrayerFileTests: XCTestCase {
    let sample = """
    # city: مثال
    # source: وزارة الأوقاف والشؤون الإسلامية
    # timezone: Africa/Casablanca
    date,fajr,sunrise,dhuhr,asr,maghrib,isha
    2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38
    2026-12-02,٠٦:٣٩,08:08,13:18,15:52,18:17,19:38
    """

    func testParsesMetaAndDays() throws {
        let m = try PrayerFile.parse(sample)
        XCTAssertEqual(m.city, "مثال")
        XCTAssertEqual(m.timeZoneID, "Africa/Casablanca")
        XCTAssertEqual(m.days.count, 2)
        XCTAssertEqual(m.days[1].time(.fajr), ClockTime(hour: 6, minute: 39)) // Arabic-Indic digits
    }

    func testInstantUsesSheetTimeZone() throws {
        let m = try PrayerFile.parse(sample)
        let d = try XCTUnwrap(m.date(of: .dhuhr, on: m.days[0]))
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Africa/Casablanca")!
        let c = cal.dateComponents([.hour, .minute], from: d)
        XCTAssertEqual(c.hour, 13); XCTAssertEqual(c.minute, 18)
    }

    func testRejects12HourAsr() {
        let bad = "date,fajr,sunrise,dhuhr,asr,maghrib,isha\n2026-12-01,06:38,08:07,13:18,3:52,18:17,19:38"
        XCTAssertThrowsError(try PrayerFile.parse(bad))
    }

    func testRejectsMissingHeader() {
        XCTAssertThrowsError(try PrayerFile.parse("2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38"))
    }

    func testNewSheetReplacesSameDays() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PrayerStore(folder: dir)
        store.add(try PrayerFile.parse(sample))
        let fix = sample.replacingOccurrences(of: "13:18,15:52,18:17,19:38\n2026-12-02", with: "13:19,15:52,18:17,19:38\n2026-12-02")
        store.add(try PrayerFile.parse(fix))
        let days = store.months.flatMap(\.days)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days.first { $0.id == "2026-12-01" }?.time(.dhuhr), ClockTime(hour: 13, minute: 19))
    }
}

final class SampleFileTests: XCTestCase {
    func testSampleFileImports() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("samples/example-december-2026.csv")
        let m = try PrayerFile.parse(String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(m.days.count, 31)
    }
}

final class StoreSaveTests: XCTestCase {
    func testSavesAndReloads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PrayerStore(folder: dir)
        store.add(try PrayerFile.parse("date,fajr,sunrise,dhuhr,asr,maghrib,isha\n2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("prayer-months.json").path))
        XCTAssertEqual(PrayerStore(folder: dir).months.count, 1)
    }
}

final class ActivityTests: XCTestCase {
    func ev(_ s: Double, _ e: Double, _ b: String, _ t: String = "", url: String? = nil) -> ActivityEvent {
        ActivityEvent(id: 0, start: Date(timeIntervalSince1970: s), end: Date(timeIntervalSince1970: e), bundleID: b, appName: b, title: t, url: url)
    }

    func testDBRoundTripAndClipping() throws {
        let db = try ActivityDB(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite"))
        let id = try db.insert(ev(100, 200, "a", "doc"))
        try db.extend(id: id, to: Date(timeIntervalSince1970: 400))
        let got = try db.events(from: Date(timeIntervalSince1970: 150), to: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got[0].duration, 150)
    }

    func testUnifiedGroupsSitesAndFoldsSmall() {
        let rows = ActivitySummary.unified([
            ev(0, 3600, "browser", url: "https://www.youtube.com/watch?v=1"),
            ev(3600, 4000, "browser", url: "https://x.com/home"),
            ev(4000, 4100, "notes", "n"),
        ])
        XCTAssertEqual(rows.first?.title, "browser")
        XCTAssertEqual(rows.first?.children?.first?.title, "youtube.com")
        XCTAssertEqual(rows.last?.kind, .small)          // notes (100 s) folded
    }

    func testDurationText() {
        XCTAssertEqual(durationText(30), "<1د")
        XCTAssertEqual(durationText(12 * 60), "12د")
        XCTAssertEqual(durationText(312 * 60), "5س 12د")
    }
}
