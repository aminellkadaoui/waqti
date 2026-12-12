import XCTest
@testable import Waqt

/// The newer locks: math, password from another person, QR token, written reason, next prayer, and the JSON.
final class UnlockLockTests: XCTestCase {
    /// Deterministic random numbers for the generator tests.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    // MARK: Math

    func testMathProblemsPerLevel() {
        var g = Seeded(state: 42)
        for level in MathLevel.allCases {
            let ps = MathChallenge.problems(level, count: 300, using: &g)
            XCTAssertEqual(ps.count, 300)
            for p in ps {
                XCTAssertEqual(MathChallenge.evaluate(p.text), p.answer, p.text)
                XCTAssertGreaterThanOrEqual(p.answer, 0, p.text)
                let numbers = p.text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                switch level {
                case .easy:
                    XCTAssertEqual(numbers.count, 2); XCTAssertTrue(numbers.allSatisfy { (10...99).contains($0) }, p.text)
                    XCTAssertFalse(p.text.contains("×"))
                case .medium:
                    XCTAssertEqual(numbers.count, 2)
                    if p.text.contains("×") { XCTAssertTrue(numbers.allSatisfy { (12...99).contains($0) }, p.text) }
                    else { XCTAssertTrue(numbers.allSatisfy { (100...999).contains($0) }, p.text) }
                case .hard:
                    XCTAssertTrue(numbers.count == 3 || p.text.contains("÷"), p.text)
                }
            }
            // Every template of the level shows up.
            let ops = Set(ps.map { p in p.text.filter { "+−×÷(".contains($0) } })
            XCTAssertEqual(ops.count, level == .easy ? 2 : 3, "\(level): \(ops)")
        }
    }

    func testMathAnswers() {
        let p = MathProblem(text: "47 + 38", answer: 85)
        XCTAssertTrue(MathChallenge.isCorrect("85", p))
        XCTAssertTrue(MathChallenge.isCorrect(" ٨٥\n", p), "Arabic-Indic digits and spaces")
        XCTAssertFalse(MathChallenge.isCorrect("84", p))
        XCTAssertFalse(MathChallenge.isCorrect("85a", p))
        XCTAssertFalse(MathChallenge.isCorrect("", p))
        XCTAssertEqual(MathChallenge.parse("-12"), -12)
        XCTAssertEqual(MathChallenge.parse("−12"), -12)
        XCTAssertEqual(MathChallenge.evaluate("(47 × 38) − 129"), 1657)
        XCTAssertEqual(MathChallenge.evaluate("546 ÷ 21"), 26)
        XCTAssertNil(MathChallenge.evaluate("5 ÷ 2"))
    }

    // MARK: Password from another person

    func testPasswordHashVerify() {
        var l = BlockLock(); l.kind = .otherPassword
        LockPassword.set("سرّي-2026", on: &l)
        XCTAssertNotNil(l.passwordHash)
        XCTAssertEqual(l.passwordHash?.count, 64)
        XCTAssertFalse(l.passwordHash!.contains("سرّي"))
        XCTAssertTrue(LockPassword.verify("سرّي-2026", lock: l))
        XCTAssertFalse(LockPassword.verify("سري-2026", lock: l))
        XCTAssertFalse(LockPassword.verify("", lock: l))
        // Same password, new salt: another hash.
        var m = l; LockPassword.set("سرّي-2026", on: &m)
        XCTAssertNotEqual(l.passwordHash, m.passwordHash)
        // Known PBKDF2-HMAC-SHA256 vector (RFC 7914 §11: "passwd", salt "salt", 1 round).
        XCTAssertEqual(LockPassword.hash("passwd", saltHex: LANWire.hex(Array("salt".utf8)), rounds: 1),
                       "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc")
        XCTAssertTrue(LockPassword.acceptable("abcd", "abcd"))
        XCTAssertFalse(LockPassword.acceptable("abcd", "abce"))
        XCTAssertFalse(LockPassword.acceptable("abc", "abc"))
        XCTAssertEqual(LockCheck.check(l), .needsChallenge(.otherPassword))
    }

    // MARK: QR token

    func testQRToken() {
        var l = BlockLock(); l.kind = .qrCode; l.qrToken = QRUnlock.newToken()
        let t = l.qrToken!
        XCTAssertEqual(t.count, 32)
        XCTAssertTrue(QRUnlock.matches(l, token: t))
        XCTAssertTrue(QRUnlock.matches(l, token: t.uppercased()))
        XCTAssertFalse(QRUnlock.matches(l, token: QRUnlock.newToken()))
        XCTAssertFalse(QRUnlock.matches(l, token: ""))
        var other = l; other.kind = .math
        XCTAssertFalse(QRUnlock.matches(other, token: t), "only a QR lock opens with its code")
        XCTAssertEqual(LANWire.parseUnlockQR(LANWire.unlockQR(t)), t)
        XCTAssertNil(LANWire.parseUnlockQR("waqti-unlock:xyz"))
        XCTAssertNil(LANWire.parseUnlockQR(t))
        XCTAssertNil(LANWire.parseUnlockQR("waqti://pair?x"))
    }

    // MARK: Reason

    func testWordCount() {
        XCTAssertEqual(ReasonCheck.words("أريد أن أرد على رسالة مهمة من العميل"), 8)
        XCTAssertEqual(ReasonCheck.words("I need to answer one client, now."), 6, "«I» is one letter")
        XCTAssertEqual(ReasonCheck.words("a a a 1 2 3 ... !!"), 0, "single letters and numbers don't count")
        XCTAssertEqual(ReasonCheck.words("  "), 0)
        XCTAssertEqual(ReasonCheck.words("مرحبا،كيف\nالحال"), 3)
        XCTAssertTrue(ReasonCheck.enough(String(repeating: "كلمة ", count: 20), min: 20))
        XCTAssertFalse(ReasonCheck.enough(String(repeating: "كلمة ", count: 19), min: 20))
        var l = BlockLock(); l.kind = .reason
        XCTAssertEqual(l.minWords, 20)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reasons-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let r = UnlockReason(date: Date(timeIntervalSince1970: 1_800_000_000), block: "X", text: "سبب")
        // ReasonLog.append skips snapshot runs only; tests write to their own file.
        try? JSONEncoder().encode([r]).write(to: url)
        XCTAssertEqual(ReasonLog.load(from: url), [r])
    }

    // MARK: Prayer

    func testPrayerCondition() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let occ = [(id: "dhuhr@1", date: base.addingTimeInterval(-600)), (id: "asr@2", date: base.addingTimeInterval(3600)),
                   (id: "maghrib@3", date: base.addingTimeInterval(9000))]
        XCTAssertEqual(PrayerUnlock.target(after: base, occurrences: occ)?.id, "asr@2")
        XCTAssertFalse(PrayerUnlock.satisfied(lockedAt: base, occurrences: occ, marks: [:]))
        XCTAssertFalse(PrayerUnlock.satisfied(lockedAt: base, occurrences: occ, marks: ["dhuhr@1": true]), "an earlier prayer doesn't count")
        XCTAssertFalse(PrayerUnlock.satisfied(lockedAt: base, occurrences: occ, marks: ["asr@2": false]), "missed doesn't open")
        XCTAssertTrue(PrayerUnlock.satisfied(lockedAt: base, occurrences: occ, marks: ["asr@2": true]))
        XCTAssertFalse(PrayerUnlock.satisfied(lockedAt: nil, occurrences: occ, marks: ["asr@2": true]))
        XCTAssertFalse(PrayerUnlock.satisfied(lockedAt: base, occurrences: [], marks: [:]), "no times: stays locked")
        var l = BlockLock(); l.kind = .prayer; l.lockedAt = base
        XCTAssertEqual(LockCheck.check(l, now: base, prayerDone: true), .free)
        if case .blocked = LockCheck.check(l, now: base, prayerDone: false) {} else { XCTFail("prayer lock must block") }
    }

    // MARK: Tightening and JSON

    func testNewerLocksOnlyGetStricter() {
        var o = BlockList.new("a"); o.lock.kind = .math; o.lock.mathLevel = .medium; o.lock.mathCount = 5
        var n = o; n.lock.mathLevel = .hard; n.lock.mathCount = 8
        XCTAssertEqual(Tightening.loosenings(from: o, to: n), [])
        n = o; n.lock.mathLevel = .easy
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        n = o; n.lock.mathCount = 3
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        o.lock = BlockLock(); o.lock.kind = .usbKey; o.lock.usbSerial = "A"
        n = o; n.lock.usbSerial = "B"
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        o.lock = BlockLock(); o.lock.kind = .reason; o.lock.reasonWords = 30
        n = o; n.lock.reasonWords = 20
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        n = o; n.lock.kind = .none
        XCTAssertEqual(Tightening.loosenings(from: o, to: n).count, 1)
        // «يبدأ بعد وقت»: starting later is weaker, starting sooner is fine.
        var s = BlockList.new("s"); s.schedule.startAt = Date(timeIntervalSince1970: 1000)
        var t = s; t.schedule.startAt = Date(timeIntervalSince1970: 2000)
        XCTAssertEqual(Tightening.loosenings(from: s, to: t).count, 1)
        t.schedule.startAt = nil
        XCTAssertEqual(Tightening.loosenings(from: s, to: t), [])
        s.schedule.startAt = nil; t.schedule.startAt = Date(timeIntervalSince1970: 2000)
        XCTAssertEqual(Tightening.loosenings(from: s, to: t).count, 1)
    }

    func testJSONRoundTrip() throws {
        var b = BlockList.new("ج"); b.icon = "book"
        b.schedule.startAt = Date(timeIntervalSince1970: 1_800_000_000)
        b.lock.kind = .math; b.lock.mathLevel = .hard; b.lock.mathCount = 7
        b.lock.passwordHash = "ab"; b.lock.passwordSalt = "cd"; b.lock.passwordRounds = 3
        b.lock.usbSerial = "SN1"; b.lock.usbName = "iPhone"; b.lock.qrToken = "00ff"; b.lock.reasonWords = 25
        let data = try JSONEncoder().encode([b])
        XCTAssertEqual(try JSONDecoder().decode([BlockList].self, from: data), [b])
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"kind\":\"math\"") && json.contains("\"mathLevel\":\"hard\""), json)
        for kind in BlockLock.Kind.allCases {
            var l = BlockLock(); l.kind = kind
            XCTAssertEqual(try JSONDecoder().decode(BlockLock.self, from: try JSONEncoder().encode(l)), l)
        }
        // An older file without the new keys still reads, with the defaults.
        let old = #"{"kind":"randomText","textLength":100,"rangeStart":1320,"rangeEnd":1380,"delayMinutes":30}"#
        let l = try JSONDecoder().decode(BlockLock.self, from: Data(old.utf8))
        XCTAssertEqual(l.kind, .randomText)
        XCTAssertNil(l.mathLevel); XCTAssertEqual(l.mathProblems, 5); XCTAssertEqual(l.minWords, 20); XCTAssertEqual(l.math, .medium)
        let sched = try JSONDecoder().decode(BlockSchedule.self, from: Data(#"{"mode":"always","slots":[],"calendarIDs":[]}"#.utf8))
        XCTAssertNil(sched.startAt)
    }

    func testChallengeLocksStayLocked() {
        for k in [BlockLock.Kind.math, .otherPassword, .usbKey, .qrCode, .reason] {
            var l = BlockLock(); l.kind = k
            XCTAssertEqual(LockCheck.check(l), .needsChallenge(k), "\(k) is locked until its challenge is met, like randomText")
        }
    }
}
