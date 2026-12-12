import XCTest
@testable import Waqt

final class FocusTests: XCTestCase {
    func ev(_ s: Double, _ e: Double, _ b: String, _ t: String = "", url: String? = nil) -> ActivityEvent {
        ActivityEvent(id: 0, start: Date(timeIntervalSince1970: s), end: Date(timeIntervalSince1970: e), bundleID: b, appName: b, title: t, url: url)
    }

    func testKeywordsDecideFocusInsideAnApp() {
        let s = FocusSession(title: "VSL", start: Date(timeIntervalSince1970: 0), plannedEnd: Date(timeIntervalSince1970: 3600),
                             workApps: [BlockedApp(bundleID: "premiere", name: "Premiere")], workSites: ["instagram.com"], keywords: ["العميل"])
        XCTAssertTrue(FocusRules.isOnTask(ev(0, 60, "premiere", "العميل VSL.prproj"), s))
        XCTAssertFalse(FocusRules.isOnTask(ev(0, 60, "premiere", "client B.prproj"), s))       // same app, other project
        XCTAssertTrue(FocusRules.isOnTask(ev(0, 60, "brave", "", url: "https://www.instagram.com/x"), s)) // research allowed
        XCTAssertFalse(FocusRules.isOnTask(ev(0, 60, "brave", "", url: "https://youtube.com/watch"), s))
    }

    func testReportPercent() {
        let s = FocusSession(title: "x", start: Date(timeIntervalSince1970: 0), plannedEnd: Date(timeIntervalSince1970: 400),
                             workApps: [BlockedApp(bundleID: "a", name: "a")])
        let r = FocusRules.report(s, events: [ev(0, 300, "a"), ev(300, 400, "b")])
        XCTAssertEqual(r.focusPercent, 75)
        XCTAssertEqual(r.longestStreak, 300)
    }
}

final class SiteFeatureTests: XCTestCase {
    func testInstagramReelsAndFeedAreNotWork() {
        let s = FocusSession(title: "script", start: Date(), plannedEnd: Date(), workSites: ["instagram.com"],
                             excludedSites: ["instagram.com/reels", "instagram.com/$"])
        func ev(_ url: String) -> ActivityEvent { ActivityEvent(id: 0, start: Date(), end: Date(), bundleID: "brave", appName: "Brave", title: "", url: url) }
        XCTAssertTrue(FocusRules.isOnTask(ev("https://www.instagram.com/some.creator/"), s))
        XCTAssertTrue(FocusRules.isOnTask(ev("https://www.instagram.com/explore/search/"), s))
        XCTAssertFalse(FocusRules.isOnTask(ev("https://www.instagram.com/reels/abc"), s))
        XCTAssertFalse(FocusRules.isOnTask(ev("https://www.instagram.com/"), s))
    }
}
