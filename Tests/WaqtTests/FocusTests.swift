import XCTest
@testable import Waqt

final class FocusTests: XCTestCase {
    func ev(_ s: Double, _ e: Double, _ b: String, _ t: String = "", url: String? = nil) -> ActivityEvent {
        ActivityEvent(id: 0, start: Date(timeIntervalSince1970: s), end: Date(timeIntervalSince1970: e), bundleID: b, appName: b, title: t, url: url)
    }

    func testKeywordsDecideFocusInsideAnApp() {
        let s = FocusSession(title: "التقرير", start: Date(timeIntervalSince1970: 0), plannedEnd: Date(timeIntervalSince1970: 3600),
                             workApps: [BlockedApp(bundleID: "pages", name: "Pages")], workSites: ["instagram.com"], keywords: ["التقرير"])
        XCTAssertTrue(FocusRules.isOnTask(ev(0, 60, "pages", "التقرير النهائي.pages"), s))
        XCTAssertFalse(FocusRules.isOnTask(ev(0, 60, "pages", "other project.pages"), s))       // same app, other project
        XCTAssertTrue(FocusRules.isOnTask(ev(0, 60, "browser", "", url: "https://www.instagram.com/x"), s)) // research allowed
        XCTAssertFalse(FocusRules.isOnTask(ev(0, 60, "browser", "", url: "https://youtube.com/watch"), s))
        // Another project in a work app is not this session's work, but it is not a distraction either.
        XCTAssertFalse(FocusRules.isDistraction(ev(0, 60, "pages", "other project.pages"), s, labels: ActivityLabels(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))))
        XCTAssertTrue(FocusRules.isDistraction(ev(0, 60, "browser", "", url: "https://youtube.com/watch"), s, labels: ActivityLabels(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))))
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
        func ev(_ url: String) -> ActivityEvent { ActivityEvent(id: 0, start: Date(), end: Date(), bundleID: "browser", appName: "Browser", title: "", url: url) }
        XCTAssertTrue(FocusRules.isOnTask(ev("https://www.instagram.com/some.creator/"), s))
        XCTAssertTrue(FocusRules.isOnTask(ev("https://www.instagram.com/explore/search/"), s))
        XCTAssertFalse(FocusRules.isOnTask(ev("https://www.instagram.com/reels/abc"), s))
        XCTAssertFalse(FocusRules.isOnTask(ev("https://www.instagram.com/"), s))
    }
}
