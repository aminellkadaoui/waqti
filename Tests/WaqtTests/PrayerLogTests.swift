import XCTest
@testable import Waqt

final class PrayerLogTests: XCTestCase {
    private func tempFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("waqt-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// prayer-log.json from older versions (id → Bool) still loads: true = on time, false = not prayed.
    func testDecodesOldBoolFile() throws {
        let dir = try tempFolder()
        try Data(#"{"fajr@1765000000.0":true,"dhuhr@1765020000.0":false}"#.utf8).write(to: dir.appendingPathComponent("prayer-log.json"))
        let log = PrayerLogStore(folder: dir)
        XCTAssertEqual(log.mark(for: "fajr@1765000000.0"), .onTime)
        XCTAssertEqual(log.mark(for: "dhuhr@1765020000.0"), .missed)
        XCTAssertNil(log.mark(for: "asr@1765030000.0"))
    }

    /// «Late» is stored beside the old file, which keeps its Bool format for the iPhone and Windows apps.
    func testLateMarkRoundTripKeepsBoolFormat() throws {
        let dir = try tempFolder()
        let log = PrayerLogStore(folder: dir)
        log.set("asr@1765030000.0", mark: .late)
        log.set("isha@1765040000.0", mark: .missed)
        let old = try JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: dir.appendingPathComponent("prayer-log.json")))
        XCTAssertEqual(old, ["asr@1765030000.0": true, "isha@1765040000.0": false])
        let again = PrayerLogStore(folder: dir)
        XCTAssertEqual(again.mark(for: "asr@1765030000.0"), .late)
        XCTAssertEqual(again.mark(for: "isha@1765040000.0"), .missed)
        again.set("asr@1765030000.0", mark: .onTime)
        XCTAssertEqual(PrayerLogStore(folder: dir).mark(for: "asr@1765030000.0"), .onTime)
        again.set("asr@1765030000.0", mark: nil)
        XCTAssertNil(PrayerLogStore(folder: dir).mark(for: "asr@1765030000.0"))
    }

    /// Every reminder in the bundled list has text and a reference.
    func testRemindersFileIsComplete() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Reminders/reminders.json")
        let items = try JSONDecoder().decode([Reminder].self, from: Data(contentsOf: url))
        XCTAssertGreaterThanOrEqual(items.count, 40)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        for r in items { XCTAssertFalse(r.ar.isEmpty); XCTAssertFalse(r.refAr.isEmpty) }
    }
}
