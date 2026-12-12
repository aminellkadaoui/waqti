import XCTest
@testable import Waqt

@MainActor
final class WellbeingTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// 2026-03-02 00:00 UTC.
    let d0 = Date(timeIntervalSince1970: 1_772_409_600)
    func at(_ h: Double, _ m: Double = 0) -> Date { d0.addingTimeInterval(h * 3600 + m * 60) }
    func app(_ a: Date, _ b: Date, _ bundle: String = "com.apple.Safari") -> ActivityEvent {
        ActivityEvent(id: 0, start: a, end: b, bundleID: bundle, appName: "App", title: "", url: nil)
    }
    func away(_ name: String, _ a: Date, _ b: Date) -> ActivityEvent {
        ActivityEvent(id: 0, start: a, end: b, bundleID: ActivityLabels.manualBundle, appName: name, title: "", url: nil)
    }

    // MARK: Classification

    func testAwayKindKeywords() {
        let k = TimelineBand.awayKind
        for n in ["مشي", "رياضة", "تمشية مع الأهل", "جري", "النادي", "Walk", "Morning run", "gym", "Marche", "Caminar", "Deporte"] { XCTAssertEqual(k(n), .movement, n) }
        for n in ["نوم", "قيلولة", "Nap", "sleep", "Sieste", "Siesta"] { XCTAssertEqual(k(n), .sleep, n) }
        for n in ["استراحة", "راحة", "Break", "Pause", "Descanso"] { XCTAssertEqual(k(n), .rest, n) }
        for n in ["صلاة العصر", "Prayer", "Prière"] { XCTAssertEqual(k(n), .prayer, n) }
        for n in ["طعام", "غداء", "Lunch", "Breakfast", "Brunch", "Restaurant", "Repas", "Comida"] { XCTAssertEqual(k(n), .food, n) }
        for n in ["زيارة الأهل", "Meeting", "snapshot"] { XCTAssertEqual(k(n), .otherAway, n) }
    }

    // MARK: Stretches and breaks

    func testGapsShorterThanABreakDoNotSplit() {
        let s = Wellbeing.stretches([app(at(9), at(10)), app(at(10, 3), at(11))])
        XCTAssertEqual(s, [.init(start: at(9), end: at(11))])
    }

    func testRealBreakSplitsStretch() {
        let s = Wellbeing.stretches([app(at(9), at(10)), app(at(10, 10), at(11)), app(at(11, 30), at(13, 40))])
        XCTAssertEqual(s.map(\.duration), [3600, 50 * 60, 130 * 60])
    }

    func testIdleCreditCountsTheTrackersDelay() {
        // The tracker notices you left only after 5 minutes: a 2-minute gap means ~7 minutes away.
        let evs = [app(at(9), at(10)), app(at(10, 2), at(11))]
        XCTAssertEqual(Wellbeing.stretches(evs).count, 1)
        XCTAssertEqual(Wellbeing.stretches(evs, idleCredit: 300).count, 2)
    }

    func testLoggedAwayEntryAlwaysSplits() {
        // The entry overlaps the idle tail of the first event; it is cut out and splits the stretch.
        let evs = [app(at(9), at(10)), away("مشي", at(9, 56), at(10, 1)), app(at(10, 1), at(11))]
        let s = Wellbeing.stretches(evs)
        XCTAssertEqual(s, [.init(start: at(9), end: at(9, 56)), .init(start: at(10, 1), end: at(11))])
    }

    func testManualAndLockScreenAreNotComputerTime() {
        let s = Wellbeing.stretches([away("طعام", at(12), at(13)), app(at(13), at(14), "com.apple.loginwindow")])
        XCTAssertTrue(s.isEmpty)
    }

    // MARK: Day

    func testDayMetrics() {
        let evs = [
            app(at(8), at(10)),                       // 2h
            away("صلاة الظهر", at(10), at(10, 15)),
            app(at(10, 15), at(11)),                  // 45m
            away("مشي", at(11), at(11, 20)),
            away("غداء", at(11, 20), at(11, 50)),
            app(at(11, 50), at(12, 30)),              // 40m
            away("قيلولة", at(12, 30), at(13)),
            app(at(23, 30), at(24, 30)),              // late: 1h after 23:00 (30m after midnight still today)
        ]
        let d = Wellbeing.day(at(9), events: evs, dayStart: 6 * 60, bedtime: 23 * 60, calendar: cal)
        XCTAssertEqual(d.longest, 2 * 3600)
        XCTAssertEqual(d.breaks, 3)
        XCTAssertEqual(d.movement, 20 * 60)
        XCTAssertEqual(d.meals, 1)
        XCTAssertEqual(d.prayers, 1)
        XCTAssertEqual(d.sleep, 30 * 60)
        XCTAssertEqual(d.lateNight, 3600)
        XCTAssertEqual(d.first, at(8))
        XCTAssertEqual(d.last, at(24, 30))
        XCTAssertEqual(Wellbeing.insights([d], goal: 30 * 60, bedtime: 23 * 60).count, 3)
        XCTAssertNotNil(Wellbeing.reportLine(d))
    }

    func testEarlyMorningBelongsToTheDayBefore() {
        let evs = [app(at(2), at(3))]
        let today = Wellbeing.day(at(12), events: evs, dayStart: 6 * 60, bedtime: 23 * 60, calendar: cal)
        let yesterday = Wellbeing.day(at(-12), events: evs, dayStart: 6 * 60, bedtime: 23 * 60, calendar: cal)
        XCTAssertEqual(today.screen, 0)
        XCTAssertEqual(yesterday.screen, 3600)
        XCTAssertEqual(yesterday.lateNight, 3600)
    }

    func testCurrentStretch() {
        let evs = [app(at(8), at(9, 59))]
        XCTAssertEqual(Wellbeing.currentStretch(evs, now: at(10), idleCredit: 300)?.duration, 119 * 60)
        XCTAssertNil(Wellbeing.currentStretch(evs, now: at(10, 30), idleCredit: 300))
    }
}
