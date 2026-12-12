import XCTest
@testable import Waqt

final class BlockingTests: XCTestCase {
    func testHostsSectionAddedAndRemoved() {
        let base = "127.0.0.1 localhost\n"
        let on = BlockerDaemon.renderHosts(base, sites: ["youtube.com", "youtube.com/shorts"])
        XCTAssertTrue(on.contains("0.0.0.0 youtube.com"))
        XCTAssertTrue(on.contains("0.0.0.0 www.youtube.com"))
        XCTAssertFalse(on.contains("shorts"))
        XCTAssertTrue(on.hasPrefix(base))
        let off = BlockerDaemon.renderHosts(on, sites: [])
        XCTAssertEqual(off, base)
        XCTAssertEqual(BlockerDaemon.renderHosts(on, sites: ["youtube.com", "youtube.com/shorts"]), on) // stable
    }

    func testSiteMatching() {
        XCTAssertTrue(siteMatches("youtube.com", domain: "m.youtube.com", url: nil))
        XCTAssertFalse(siteMatches("youtube.com", domain: "notyoutube.com", url: nil))
        XCTAssertTrue(siteMatches("youtube.com/shorts", domain: "youtube.com", url: "https://www.youtube.com/shorts/abc"))
        XCTAssertFalse(siteMatches("youtube.com/shorts", domain: "youtube.com", url: "https://www.youtube.com/watch?v=1"))
    }

    func testNormalizeSite() {
        XCTAssertEqual(normalizeSite("https://www.YouTube.com/shorts/"), "youtube.com/shorts")
        XCTAssertNil(normalizeSite("hello"))
    }

    func testWeeklyMerge() {
        let cells: Set<WeekCell> = [WeekCell(weekday: 2, minute: 540), WeekCell(weekday: 2, minute: 555), WeekCell(weekday: 2, minute: 600)]
        let slots = BlockSchedule.merged(cells)
        XCTAssertEqual(slots, [WeeklySlot(weekday: 2, start: 540, end: 570), WeeklySlot(weekday: 2, start: 600, end: 615)])
    }

    func testLocks() {
        let now = Date()
        var l = BlockLock(); l.kind = .timer; l.until = now.addingTimeInterval(600)
        if case .blocked = LockCheck.check(l, now: now) {} else { XCTFail("timer should block") }
        XCTAssertEqual(LockCheck.check(l, now: now.addingTimeInterval(601)), .free)
        l.kind = .restart; l.lockedAt = now
        if case .blocked = LockCheck.check(l, now: now, bootTime: now.addingTimeInterval(-100)) {} else { XCTFail() }
        XCTAssertEqual(LockCheck.check(l, now: now, bootTime: now.addingTimeInterval(100)), .free)
        l.kind = .delay; l.delayMinutes = 10; l.unlockRequestedAt = now
        XCTAssertEqual(LockCheck.check(l, now: now.addingTimeInterval(601)), .free)
        l.kind = .randomText; l.textLength = 50
        XCTAssertEqual(LockCheck.check(l, now: now), .needsText(50))
    }

    func testPomodoroBreak() {
        let engine = BlockEngine(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var b = BlockList.new("x"); b.enabled = true; b.breakRule.kind = .pomodoro; b.breakRule.workMinutes = 45; b.breakRule.restMinutes = 15
        let day = Calendar.current.startOfDay(for: .now)
        XCTAssertFalse(engine.inBreak(b, at: day.addingTimeInterval(30 * 60)))
        XCTAssertTrue(engine.inBreak(b, at: day.addingTimeInterval(50 * 60)))
        XCTAssertFalse(engine.inBreak(b, at: day.addingTimeInterval(61 * 60)))
    }
}

final class YabiladiTests: XCTestCase {
    func testParsesSavedPage() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("yabiladi-page.html").path
        guard let html = try? String(contentsOfFile: path, encoding: .utf8) else { throw XCTSkip("no saved page") }
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 12
        let m = try YabiladiImport.parse(html, city: YabiladiImport.cityName(html) ?? "?", today: Calendar.current.date(from: c)!)
        XCTAssertFalse(m.city.isEmpty)
        XCTAssertEqual(m.days.count, 21)
        XCTAssertEqual(m.days.first { $0.id == "2026-12-12" }?.time(.dhuhr), ClockTime(hour: 12, minute: 11))
    }
}
