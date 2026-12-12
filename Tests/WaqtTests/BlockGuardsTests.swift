import XCTest
@testable import Waqt

final class BlockGuardsTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: Locked blocks: only stricter

    func testAddingIsAllowedRemovingIsNot() {
        var o = BlockList.new("a"); o.sites = ["x.com"]; o.apps = [BlockedApp(bundleID: "d", name: "D")]
        var n = o; n.sites.append("y.com"); n.keywords = ["poker"]; n.blockAllWeb = true
        XCTAssertEqual(Tightening.loosenings(from: o, to: n), [])
        n = o; n.sites = []
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        n = o; n.exceptions = ["x.com/a"]
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        n = o; n.apps = []
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        var w = o; w.blockAllWeb = true; w.keywords = ["a1"]
        n = w; n.blockAllWeb = nil; n.keywords = nil
        XCTAssertEqual(Tightening.loosenings(from: w, to: n).count, 2)
        // Removing an exception or a name change is fine.
        w.exceptions = ["x.com/a"]; n = w; n.exceptions = []; n.name = "b"
        XCTAssertEqual(Tightening.loosenings(from: w, to: n), [])
    }

    func testScheduleBreakAndLockTightening() {
        var a = BlockSchedule(); a.mode = .weekly; a.slots = [WeeklySlot(weekday: 2, start: 540, end: 600)]
        var b = a; b.slots = [WeeklySlot(weekday: 2, start: 480, end: 660)]
        XCTAssertTrue(Tightening.scheduleOK(a, b))
        XCTAssertFalse(Tightening.scheduleOK(b, a))
        XCTAssertTrue(Tightening.scheduleOK(a, BlockSchedule()))           // weekly → always is stricter
        XCTAssertFalse(Tightening.scheduleOK(BlockSchedule(), a))          // always → weekly is looser

        var p = BreakRule(); p.kind = .pomodoro; p.workMinutes = 45; p.restMinutes = 10
        var q = p; q.restMinutes = 5
        XCTAssertTrue(Tightening.breakOK(p, q))
        XCTAssertFalse(Tightening.breakOK(q, p))
        XCTAssertTrue(Tightening.breakOK(p, BreakRule()))
        XCTAssertFalse(Tightening.breakOK(BreakRule(), p))

        let now = Date()
        var t = BlockLock(); t.kind = .timer; t.until = now.addingTimeInterval(3600)
        var later = t; later.until = now.addingTimeInterval(7200)
        XCTAssertTrue(Tightening.lockOK(t, later))
        XCTAssertFalse(Tightening.lockOK(later, t))
        XCTAssertFalse(Tightening.lockOK(t, BlockLock()))
        var r = BlockLock(); r.kind = .randomText; r.textLength = 100
        var longer = r; longer.textLength = 200
        XCTAssertTrue(Tightening.lockOK(r, longer))
        XCTAssertFalse(Tightening.lockOK(longer, r))
    }

    // MARK: Clock

    func testClockChangeDoesNotShortenLocks() {
        var g = ClockGuard()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(g.observe(wall: t0, mono: 100, boot: "A"), 0)
        // 2 s later on both clocks: normal.
        XCTAssertEqual(g.observe(wall: t0.addingTimeInterval(2), mono: 102, boot: "A"), 0)
        // The user moves the clock 3 h forward.
        let jump = g.observe(wall: t0.addingTimeInterval(4 + 3 * 3600), mono: 104, boot: "A")
        XCTAssertEqual(jump, 3 * 3600, accuracy: 0.01)
        XCTAssertEqual(g.now(t0.addingTimeInterval(4 + 3 * 3600)).timeIntervalSince(t0), 4, accuracy: 0.01)
        // Sleep: both clocks advance together (the monotonic one counts during sleep), no jump.
        XCTAssertEqual(g.observe(wall: t0.addingTimeInterval(4 + 3 * 3600 + 7200), mono: 104 + 7200, boot: "A"), 0)
        // NTP-sized corrections are ignored.
        XCTAssertEqual(g.observe(wall: t0.addingTimeInterval(4 + 3 * 3600 + 7200 + 32), mono: 104 + 7202, boot: "A"), 0)
        // A new boot can't be compared.
        XCTAssertEqual(g.observe(wall: t0.addingTimeInterval(99_999), mono: 5, boot: "B"), 0)
        g.settle()
        XCTAssertEqual(g.skew, 0)
    }

    func testRestartLockUsesBootSession() {
        var l = BlockLock(); l.kind = .restart; l.lockedAt = Date(); l.lockedBoot = "A"
        if case .blocked = LockCheck.check(l, bootSession: "A") {} else { XCTFail("same boot must stay locked") }
        // Even if the clock made the boot time look later than the lock.
        if case .blocked = LockCheck.check(l, bootTime: Date().addingTimeInterval(86_400), bootSession: "A") {} else { XCTFail() }
        XCTAssertEqual(LockCheck.check(l, bootSession: "B"), .free)
    }

    // MARK: Typing

    func testUnlockTypingRefusesPaste() {
        XCTAssertTrue(UnlockTyping.accepts(old: "ab", new: "abc"))
        XCTAssertTrue(UnlockTyping.accepts(old: "ab", new: "abcd"))
        XCTAssertFalse(UnlockTyping.accepts(old: "", new: "abcdefgh"))
        XCTAssertTrue(UnlockTyping.accepts(old: "abc", new: "a"))  // deleting is fine
    }

    // MARK: Weekly runs, freeze plan

    func testRunEndAndNextStart() {
        // Monday 2026-12-14 (weekday 2), 21:00–23:00.
        let cells = BlockSchedule(mode: .weekly, slots: [WeeklySlot(weekday: 2, start: 21 * 60, end: 23 * 60)]).cells
        XCTAssertEqual(BlockSchedule.nextStart(cells: cells, after: date(2026, 12, 14, 18, 7), calendar: cal), date(2026, 12, 14, 21))
        XCTAssertEqual(BlockSchedule.runEnd(cells: cells, from: date(2026, 12, 14, 21, 40), calendar: cal), date(2026, 12, 14, 23))
        XCTAssertNil(BlockSchedule.runEnd(cells: cells, from: date(2026, 12, 14, 20), calendar: cal))
        // After it: next Monday.
        XCTAssertEqual(BlockSchedule.nextStart(cells: cells, after: date(2026, 12, 14, 23, 5), calendar: cal), date(2026, 12, 21, 21))
        // Across midnight: Monday 23:00 – Tuesday 01:00.
        let night = BlockSchedule(mode: .weekly, slots: [WeeklySlot(weekday: 2, start: 23 * 60, end: 1440), WeeklySlot(weekday: 3, start: 0, end: 60)]).cells
        XCTAssertEqual(BlockSchedule.runEnd(cells: night, from: date(2026, 12, 14, 23, 30), calendar: cal), date(2026, 12, 15, 1))
    }

    func testFreezePlan() throws {
        var p = FreezePlan()
        p.slots = [WeeklySlot(weekday: 2, start: 13 * 60, end: 14 * 60)]
        XCTAssertNil(p.scheduledEnd(at: date(2026, 12, 14, 13, 30), calendar: cal))  // schedule off
        p.scheduleOn = true
        XCTAssertEqual(p.scheduledEnd(at: date(2026, 12, 14, 13, 30), calendar: cal), date(2026, 12, 14, 14))
        XCTAssertNil(p.scheduledEnd(at: date(2026, 12, 14, 15), calendar: cal))
        // Missing keys decode.
        XCTAssertEqual(try JSONDecoder().decode(FreezePlan.self, from: Data("{}".utf8)), FreezePlan())
    }

    // MARK: Daemon

    func testDaemonLockedNowAndHosts() {
        let now = Date()
        XCTAssertTrue(BlockerDaemon.lockedNow(sticky: [.init(site: "x.com", until: now.addingTimeInterval(60))], guard: nil, now: now))
        XCTAssertFalse(BlockerDaemon.lockedNow(sticky: [.init(site: "x.com", until: now.addingTimeInterval(-60))], guard: nil, now: now))
        var g = BlockerDaemon.Guard(); g.freezeUntil = now.addingTimeInterval(60)
        XCTAssertTrue(BlockerDaemon.lockedNow(sticky: [], guard: g, now: now))
        // The clock moved 2 h forward: a lock that "ended" on the wall clock still holds.
        g = BlockerDaemon.Guard(); g.clock.skew = 7200; g.keepAppUntil = now.addingTimeInterval(3600)
        XCTAssertTrue(BlockerDaemon.lockedNow(sticky: [], guard: g, now: now.addingTimeInterval(5000)))
        // "*" never goes into /etc/hosts.
        XCTAssertFalse(BlockerDaemon.renderHosts("", sites: ["*", "a.com"]).contains("0.0.0.0 *"))
    }

    func testSecureDNSPolicies() {
        let on = BlockerDaemon.secureDNSPolicy(["Other": 1], browser: "com.google.Chrome", off: true)
        XCTAssertEqual(on["DnsOverHttpsMode"] as? String, "off")
        let off = BlockerDaemon.secureDNSPolicy(on, browser: "com.google.Chrome", off: false)
        XCTAssertNil(off["DnsOverHttpsMode"]); XCTAssertEqual(off["Other"] as? Int, 1)
        let ff = BlockerDaemon.secureDNSPolicy([:], browser: BlockerDaemon.firefox, off: true)
        XCTAssertEqual((ff["DNSOverHTTPS"] as? [String: Bool])?["Enabled"], false)
        XCTAssertTrue(BlockerDaemon.secureDNSPolicy(ff, browser: BlockerDaemon.firefox, off: false).isEmpty)
    }

    // MARK: Format

    func testKeywordsAndWholeWebRoundTrip() throws {
        var b = BlockList.new("x"); b.sites = ["a.com"]; b.blockAllWeb = true; b.keywords = ["poker"]; b.exceptions = ["wikipedia.org"]
        XCTAssertEqual(b.webRules.block, ["*", "a.com"])
        XCTAssertTrue(b.webRules.needsExtension)
        let parsed = try BlockListFile.parse(String(decoding: BlockListFile.export(b), as: UTF8.self)) { _ in nil }
        XCTAssertEqual(parsed.list.blockAllWeb, true)
        XCTAssertEqual(parsed.list.sites, ["a.com"])
        XCTAssertEqual(parsed.list.keywords, ["poker"])
        // Older blocks.json without the new keys still decodes.
        let old = #"[{"id":"9C1F0B7E-1D2E-4E59-9F43-0D6C2E6B1A10","name":"n","enabled":false,"sites":[],"exceptions":[],"apps":[],"schedule":{"mode":"always","slots":[],"calendarIDs":[]},"breakRule":{"kind":"none","workMinutes":45,"restMinutes":10,"allowanceMinutes":30},"lock":{"kind":"none","textLength":100,"rangeStart":1320,"rangeEnd":1380,"delayMinutes":30},"prayerPauseMinutes":0}]"#
        let lists = try JSONDecoder().decode([BlockList].self, from: Data(old.utf8))
        XCTAssertNil(lists[0].keywords); XCTAssertNil(lists[0].blockAllWeb)
        XCTAssertEqual(BlockListFile.canonical("*.reddit.com"), "reddit.com")
    }

    func testExtensionCountsBlockedPages() {
        let h = ["host": "127.0.0.1:47615", "origin": "chrome-extension://abc"]
        let p = ExtensionBridge.Payload(active: false, rules: .init())
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/blocked", headers: h) { p }.0, 200)
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/other", headers: h) { p }.0, 404)
        // Payload without keywords stays as before (no "keywords" key).
        let data = try! JSONEncoder().encode(WebRules.RuleSet(block: ["a.com"]))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("keywords"))
    }
}
