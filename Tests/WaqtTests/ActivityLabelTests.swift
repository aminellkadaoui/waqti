import XCTest
@testable import Waqt

final class ActivityLabelTests: XCTestCase {
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }
    func ev(_ s: Double, _ e: Double, _ b: String, url: String? = nil) -> ActivityEvent {
        ActivityEvent(id: 0, start: t(s), end: t(e), bundleID: b, appName: b, title: "", url: url)
    }
    func store() -> ActivityLabels {
        ActivityLabels(folder: FileManager.default.temporaryDirectory.appendingPathComponent("waqt-labels-\(UUID().uuidString)"))
    }

    func testOverlapUsesTheMidpoint() {
        let l = [ActivityLabel(start: t(100), end: t(200), target: nil, label: .distraction)]
        XCTAssertEqual(ActivityLabels.lookup(ev(90, 130, "a"), in: l)?.label, .distraction)   // mid 110: inside
        XCTAssertNil(ActivityLabels.lookup(ev(40, 140, "a"), in: l))                          // mid 90: outside
        XCTAssertNil(ActivityLabels.lookup(ev(190, 250, "a"), in: l))                         // mid 220: outside
        XCTAssertNil(ActivityLabels.lookup(ev(150, 160, ActivityLabels.manualBundle), in: l))   // away time is never labelled
    }

    func testNewestWins() {
        let l = [ActivityLabel(start: t(0), end: t(1000), target: "instagram.com", label: .work, createdAt: t(5000)),
                 ActivityLabel(start: t(100), end: t(200), target: "instagram.com", label: .distraction, createdAt: t(4000))]
        XCTAssertEqual(ActivityLabels.lookup(ev(120, 140, "browser", url: "https://www.instagram.com/x"), in: l)?.label, .work)
        let l2 = [l[0], ActivityLabel(start: t(100), end: t(200), target: nil, label: .distraction, createdAt: t(6000))]
        XCTAssertEqual(ActivityLabels.lookup(ev(120, 140, "browser", url: "https://www.instagram.com/x"), in: l2)?.label, .distraction)
    }

    func testAppSiteAndWholeRange() {
        let site = ActivityLabel(start: t(0), end: t(1000), target: "instagram.com", label: .distraction)
        let app = ActivityLabel(start: t(0), end: t(1000), target: "com.anthropic.claude", label: .distraction)
        XCTAssertNotNil(ActivityLabels.lookup(ev(10, 20, "browser", url: "https://instagram.com/reels"), in: [site]))
        XCTAssertNotNil(ActivityLabels.lookup(ev(10, 20, "browser", url: "https://help.instagram.com/"), in: [site]))  // subdomain
        XCTAssertNil(ActivityLabels.lookup(ev(10, 20, "browser", url: "https://youtube.com/"), in: [site]))
        XCTAssertNil(ActivityLabels.lookup(ev(10, 20, "pages"), in: [site]))
        XCTAssertNotNil(ActivityLabels.lookup(ev(10, 20, "com.anthropic.claude"), in: [app]))
        XCTAssertNil(ActivityLabels.lookup(ev(10, 20, "pages"), in: [app]))
        let all = ActivityLabel(start: t(0), end: t(1000), target: nil, label: .distraction)
        XCTAssertNotNil(ActivityLabels.lookup(ev(10, 20, "pages"), in: [all]))
    }

    func testLabelsOverrideFocusRules() {
        let s = FocusSession(title: "script", start: t(0), plannedEnd: t(1000), workSites: ["instagram.com"])
        let insta = ev(100, 200, "browser", url: "https://instagram.com/x"), yt = ev(300, 400, "browser", url: "https://youtube.com/x")
        let labels = store()
        XCTAssertTrue(FocusRules.isOnTask(insta, s, labels: labels))
        XCTAssertFalse(FocusRules.isOnTask(yt, s, labels: labels))
        labels.set(.distraction, spans: [LabelSpan(target: "instagram.com", start: t(0), end: t(250))], now: t(1))
        labels.set(.work, spans: [LabelSpan(target: "youtube.com", start: t(250), end: t(500))], now: t(2))
        XCTAssertFalse(FocusRules.isOnTask(insta, s, labels: labels))   // work site, but marked distraction for that time
        XCTAssertTrue(FocusRules.isOnTask(yt, s, labels: labels))       // not work, but marked work for that time
        XCTAssertTrue(FocusRules.isOnTask(ev(600, 700, "browser", url: "https://instagram.com/x"), s, labels: labels)) // later: rules again
    }

    func testClearCutsLongerLabelsAndSpansMerge() {
        let labels = store()
        labels.set(.distraction, spans: [LabelSpan(target: "instagram.com", start: t(0), end: t(1000))])
        labels.clear(spans: [LabelSpan(target: "instagram.com", start: t(400), end: t(600))])
        XCTAssertEqual(labels.entries.map { [$0.start, $0.end] }.sorted { $0[0] < $1[0] }, [[t(0), t(400)], [t(600), t(1000)]])
        XCTAssertNil(labels.label(for: ev(450, 550, "browser", url: "https://instagram.com/")))
        XCTAssertEqual(labels.label(for: ev(100, 200, "browser", url: "https://instagram.com/")), .distraction)

        let spans = LabelSpan.from([ev(0, 10, "browser", url: "https://instagram.com/a"), ev(10, 20, "browser", url: "https://instagram.com/b"),
                                    ev(20, 30, "pages"), ev(100, 110, "browser", url: "https://instagram.com/c")])
        XCTAssertEqual(spans.filter { $0.target == "instagram.com" }.map { [$0.start, $0.end] }, [[t(0), t(20)], [t(100), t(110)]])
        XCTAssertEqual(spans.filter { $0.target == "pages" }.count, 1)
    }

    func testOldOrDamagedFileStillReads() throws {
        let json = #"[{"start":100,"end":200,"label":"distraction"},{"start":1,"end":2,"label":"something-new"},{"start":300,"end":400,"target":"x.com","label":"work","note":"بحث"}]"#
        let l = ActivityLabels.decode(Data(json.utf8))
        XCTAssertEqual(l.count, 2)
        XCTAssertNil(l[0].target)
        XCTAssertEqual(l[1].note, "بحث")
    }
}
