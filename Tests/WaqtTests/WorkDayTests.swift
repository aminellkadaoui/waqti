import XCTest
@testable import Waqt

final class WorkDayTests: XCTestCase {
    let cal = Calendar.current
    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }

    override func tearDown() { WorkDay.setFajr([]) }

    func testNoPrayerTimesMeansMidnight() {
        WorkDay.setFajr([])
        XCTAssertEqual(WorkDay.label(at(14, 2)), at(14, 0))
        XCTAssertEqual(WorkDay.interval(at(14, 0)), DateInterval(start: at(14, 0), end: at(15, 0)))
    }

    func testDayBeginsAtFajr() {
        WorkDay.setFajr([at(13, 5, 50), at(14, 5, 51), at(15, 5, 52)])
        XCTAssertEqual(WorkDay.label(at(14, 2), mode: .fajr), at(13, 0))     // up late: still yesterday
        XCTAssertEqual(WorkDay.label(at(14, 6), mode: .fajr), at(14, 0))     // after Fajr: new day
        XCTAssertEqual(WorkDay.interval(at(14, 0), mode: .fajr), DateInterval(start: at(14, 5, 51), end: at(15, 5, 52)))
        XCTAssertEqual(WorkDay.boundary(at(20, 0), mode: .fajr), at(20, 5, 52))  // unknown day: nearest known Fajr
        XCTAssertEqual(WorkDay.label(at(14, 2), mode: .midnight), at(14, 0))
    }

    func testStatsSplitAtFajr() {
        WorkDay.setFajr([at(13, 5, 50), at(14, 5, 50), at(15, 5, 50)])
        guard WorkDay.mode == .fajr else { return }
        // 23:00 → 07:00: 6h50 belong to the 13th, 1h10 to the 14th.
        let s = Stats.daySlices(at(13, 23), at(14, 7))
        XCTAssertEqual(s.map(\.label), [at(13, 0), at(14, 0)])
        XCTAssertEqual(s[0].piece.duration, 6 * 3600 + 50 * 60)
        XCTAssertEqual(s[1].piece.duration, 3600 + 10 * 60)
        XCTAssertEqual(DateRangePreset.today.range(now: at(14, 3)), DateInterval(start: at(13, 5, 50), end: at(14, 5, 50)))
    }
}
