import XCTest
@testable import Waqt

/// «الصلاة أولًا»: start warning, pause/resume math, reports without paused time, old files.
final class PrayerPauseTests: XCTestCase {
    private func d(_ m: Double) -> Date { Date(timeIntervalSince1970: m * 60) }
    private func occ(_ p: Prayer, _ m: Double) -> PrayerStore.Occurrence { .init(prayer: p, date: d(m), city: "") }
    private func ev(_ s: Double, _ e: Double, _ b: String) -> ActivityEvent {
        ActivityEvent(id: 0, start: d(s), end: d(e), bundleID: b, appName: b, title: "", url: nil)
    }

    func testCrossingDetection() {
        // Maghrib adhan at minute 100, get ready 5 minutes before → 95.
        let o = [occ(.sunrise, 40), occ(.maghrib, 100)]
        XCTAssertEqual(PrayerPause.crossing(start: d(0), end: d(120), occurrences: o, prepMinutes: 5)?.prayer, .maghrib)
        XCTAssertEqual(PrayerPause.minutesBefore(o[1], from: d(79), prepMinutes: 5), 16)
        // Ends before the get-ready time: no warning (sunrise never counts).
        XCTAssertNil(PrayerPause.crossing(start: d(0), end: d(95), occurrences: o, prepMinutes: 5))
        XCTAssertNil(PrayerPause.crossing(start: d(30), end: d(60), occurrences: o, prepMinutes: 5))
        // Started inside the prayer's time: no crossing, but «أنت في وقت صلاة المغرب الآن».
        XCTAssertNil(PrayerPause.crossing(start: d(96), end: d(150), occurrences: o, prepMinutes: 5))
        XCTAssertEqual(PrayerPause.current(at: d(96), occurrences: o, graceMinutes: 60, prepMinutes: 5)?.prayer, .maghrib)
        XCTAssertNil(PrayerPause.current(at: d(170), occurrences: o, graceMinutes: 60, prepMinutes: 5))
    }

    func testPauseResumeKeepsRemainingTime() {
        var s = FocusSession(title: "x", start: d(0), plannedEnd: d(50))
        let o = [occ(.maghrib, 21)] // get ready at 16
        XCTAssertNil(PrayerPause.due(for: s, occurrences: o, now: d(10), graceMinutes: 60, prepMinutes: 5))
        let due = PrayerPause.due(for: s, occurrences: o, now: d(16), graceMinutes: 60, prepMinutes: 5)
        XCTAssertEqual(due?.prayer, .maghrib)
        PrayerPause.pause(&s, at: d(16), prayerID: due?.id)
        XCTAssertTrue(s.isPaused)
        XCTAssertTrue(s.endedAt == nil)
        // Frozen countdown: 34 minutes left whatever the clock says.
        XCTAssertEqual(s.remaining(at: d(30)), 34 * 60)
        XCTAssertEqual(s.remaining(at: d(90)), 34 * 60)
        // Same prayer never pauses it twice.
        PrayerPause.resume(&s, at: d(40))
        XCTAssertFalse(s.isPaused)
        XCTAssertEqual(s.plannedEnd, d(74))
        XCTAssertEqual(s.remaining(at: d(40)), 34 * 60)
        XCTAssertNil(PrayerPause.due(for: s, occurrences: o, now: d(41), graceMinutes: 60, prepMinutes: 5))
        XCTAssertEqual(s.activeTime(now: d(74)), 50 * 60)
    }

    func testSeveralPrayersInOneLongSession() {
        var s = FocusSession(title: "long", start: d(0), plannedEnd: d(300))
        let o = [occ(.asr, 60), occ(.maghrib, 200)]
        let first = PrayerPause.due(for: s, occurrences: o, now: d(56), graceMinutes: 60, prepMinutes: 5)
        XCTAssertEqual(first?.prayer, .asr)
        PrayerPause.pause(&s, at: d(55), prayerID: first?.id)
        PrayerPause.resume(&s, at: d(75))          // 20 min paused → planned end 320
        XCTAssertEqual(s.plannedEnd, d(320))
        let second = PrayerPause.due(for: s, occurrences: o, now: d(195), graceMinutes: 60, prepMinutes: 5)
        XCTAssertEqual(second?.prayer, .maghrib)
        PrayerPause.pause(&s, at: d(195), prayerID: second?.id)
        PrayerPause.resume(&s, at: d(215))
        XCTAssertEqual(s.plannedEnd, d(340))
        XCTAssertEqual(s.pauses?.count, 2)
        XCTAssertEqual(s.activeTime(now: d(340)), 300 * 60)
    }

    func testEndingWhilePausedEndsAtThePause() {
        var s = FocusSession(title: "x", start: d(0), plannedEnd: d(50))
        PrayerPause.pause(&s, at: d(16), prayerID: "maghrib@1")
        PrayerPause.endWhilePaused(&s)
        XCTAssertEqual(s.endedAt, d(16))
        XCTAssertNil(s.pauses)
        XCTAssertFalse(s.isRunning)
    }

    func testReportsExcludePausedIntervals() {
        var s = FocusSession(title: "x", start: d(0), plannedEnd: d(60), workApps: [BlockedApp(bundleID: "a", name: "a")])
        s.pauses = [.init(start: d(20), end: d(40), prayerID: "asr@1")]
        s.endedAt = d(60)
        // 0–30 work (10 min of it inside the pause), 30–50 distraction (10 inside the pause), nothing 50–60.
        let r = FocusRules.report(s, events: [ev(0, 30, "a"), ev(30, 50, "b")])
        XCTAssertEqual(r.onTask, 20 * 60)
        XCTAssertEqual(r.offTask, 10 * 60)
        XCTAssertEqual(r.away, 10 * 60)                // 40 active minutes − 30 used
        XCTAssertEqual(s.activeTime(), 40 * 60)
        XCTAssertEqual(s.activeTime(from: d(10), to: d(30)), 10 * 60)
        XCTAssertFalse(s.covers(d(25)))
        XCTAssertTrue(s.covers(d(45)))
    }

    func testOldSessionsJSONStillDecodes() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"قديم","start":700000000,"plannedEnd":700003000,"workApps":[],"workSites":[],"keywords":[],"blockDistractions":true,"note":""}]"#
        let s = try JSONDecoder().decode([FocusSession].self, from: Data(old.utf8))
        XCTAssertEqual(s.first?.title, "قديم")
        XCTAssertNil(s.first?.pauses)
        XCTAssertFalse(s.first?.isPaused ?? true)
        // New field round-trips.
        var n = s[0]
        n.pauses = [.init(start: Date(timeIntervalSinceReferenceDate: 700001000), end: nil, prayerID: "isha@1")]
        let back = try JSONDecoder().decode(FocusSession.self, from: JSONEncoder().encode(n))
        XCTAssertEqual(back.pauses, n.pauses)
    }
}
