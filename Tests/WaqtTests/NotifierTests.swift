import AppKit
import XCTest
@testable import Waqt

final class BannerQueueTests: XCTestCase {
    func testSameNoticeTwiceKeepsOneBanner() {
        var q = BannerQueue()
        guard case .added(let a, _) = q.push(title: "استعد لصلاة العصر", body: "x", kind: .prayerPrep) else { return XCTFail() }
        XCTAssertEqual(q.push(title: "استعد لصلاة العصر", body: "x", kind: .prayerPrep), .unchanged(a))
        XCTAssertEqual(q.items.count, 1)
    }

    func testNewGetReadyNoticeUpdatesTheOldOneInPlace() {
        var q = BannerQueue()
        _ = q.push(title: "استعد لصلاة العصر", body: "x", kind: .prayerPrep)
        guard case .updated(let it) = q.push(title: "استعد لصلاة المغرب", body: "y", kind: .prayerPrep) else { return XCTFail() }
        XCTAssertEqual(it.title, "استعد لصلاة المغرب")
        XCTAssertEqual(q.items.count, 1)
    }

    func testTooManyDropsTheOldestButNeverTheGetReadyNotice() {
        var q = BannerQueue()
        _ = q.push(title: "prep", body: "", kind: .prayerPrep)
        for i in 0..<BannerQueue.maxVisible {
            _ = q.push(title: "n\(i)", body: "", kind: .blocked)
        }
        XCTAssertEqual(q.items.count, BannerQueue.maxVisible)
        XCTAssertTrue(q.items.contains { $0.kind == .prayerPrep })
        XCTAssertEqual(q.items.first?.title, "n\(BannerQueue.maxVisible - 1)")   // newest on top
    }

    func testLifetimes() {
        XCTAssertNil(Notifier.Kind.prayerPrep.lifetime)
        XCTAssertEqual(Notifier.Kind.blocked.lifetime, 8)
        XCTAssertEqual(Notifier.Kind.general.lifetime, 8)
    }

    func testFramesStackOnTheNotificationSideAndBelowTheAdhanCard() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 340, height: 74)
        let rtl = BannerQueue.frames(count: 2, size: size, in: screen, rightToLeft: true, below: nil)
        XCTAssertEqual(rtl[0].minX, 14)
        XCTAssertEqual(rtl[0].maxY, 890)
        XCTAssertEqual(rtl[1].maxY, rtl[0].minY - 8)          // stacked, no overlap
        let ltr = BannerQueue.frames(count: 1, size: size, in: screen, rightToLeft: false, below: nil)
        XCTAssertEqual(ltr[0].maxX, 1440 - 14)
        let card = NSRect(x: 16, y: 740, width: 440, height: 148)
        let below = BannerQueue.frames(count: 1, size: size, in: screen, rightToLeft: true, below: card)
        XCTAssertEqual(below[0].maxY, card.minY - 8)
        XCTAssertFalse(below[0].intersects(card))
        // A card on the other side does not push the banners down.
        let other = BannerQueue.frames(count: 1, size: size, in: screen, rightToLeft: false, below: card)
        XCTAssertEqual(other[0].maxY, 890)
    }
}

final class SoundPrefsTests: XCTestCase {
    override func setUp() { for s in SoundPrefs.Slot.allCases { UserDefaults.standard.removeObject(forKey: "sound." + s.rawValue) } }
    override func tearDown() { setUp() }

    func testNewDefaultsAreWaqtisOwnSounds() {
        XCTAssertEqual(SoundPrefs.value(.prep), "waqti-soft-bell")
        XCTAssertEqual(SoundPrefs.value(.other), "waqti-calm")
        XCTAssertEqual(SoundPrefs.value(.adhan), "waqti-adhan-chime")
        XCTAssertEqual(Set(SoundPrefs.bundledSounds.map(\.id)), ["waqti-soft-bell", "waqti-calm", "waqti-adhan-chime"])
    }

    func testAValueTheUserChoseIsKept() {
        SoundPrefs.set(.prep, "Tink")
        XCTAssertEqual(SoundPrefs.value(.prep), "Tink")
        XCTAssertEqual(SoundPrefs.value(.other), "waqti-calm")
    }

    func testBundledSoundFilesExist() {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Sounds").standardized
        for s in SoundPrefs.bundledSounds {
            let u = dir.appendingPathComponent(s.id + ".wav")
            XCTAssertNotNil(NSSound(contentsOf: u, byReference: true), u.path)
        }
    }
}
