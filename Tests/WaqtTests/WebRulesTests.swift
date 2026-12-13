import XCTest
@testable import Waqt

final class WebRulesTests: XCTestCase {
    /// The cases shared with the browser extension (browser-extension/test/vectors.json).
    func testSharedVectorsMatchExtension() throws {
        struct Vectors: Decodable {
            struct Case: Decodable { var url: String; var outside: Bool?; var title: String?; var blocked: Bool }
            struct Group: Decodable { var name: String; var rules: WebRules.RuleSet; var cases: [Case] }
            var groups: [Group]
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("browser-extension/test/vectors.json")
        let v = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        var n = 0
        for g in v.groups {
            for c in g.cases {
                n += 1
                let d = WebRules.decide(url: c.url, fromOutside: c.outside ?? false, rules: g.rules, title: c.title)
                XCTAssertEqual(d.isBlocked, c.blocked, "[\(g.name)] \(c.url) outside=\(c.outside ?? false)")
            }
        }
        XCTAssertGreaterThan(n, 40)
    }

    func testMissingKeysDecode() throws {
        let r = try JSONDecoder().decode(WebRules.RuleSet.self, from: Data(#"{"block":["a.com"]}"#.utf8))
        XCTAssertEqual(r.block, ["a.com"])
        XCTAssertTrue(r.allow.isEmpty)
    }

    func testPatternParsing() {
        XCTAssertEqual(WebRules.parse("instagram.com")?.parts, nil)
        XCTAssertEqual(WebRules.parse("instagram.com/")?.parts, nil)
        XCTAssertEqual(WebRules.parse("instagram.com/$")?.exact, true)
        XCTAssertEqual(WebRules.parse("instagram.com/$")?.parts, [])
        XCTAssertEqual(WebRules.parse("instagram.com/p/*")?.parts, [.name("p"), .any])
        XCTAssertNil(WebRules.parse("not a site"))
        XCTAssertNil(WebRules.parse("*.com/x"))
        // Named parts beat wildcards, wildcards beat the whole site.
        XCTAssertGreaterThan(WebRules.parse("instagram.com/reels")!.specificity, WebRules.parse("instagram.com/*")!.specificity)
        XCTAssertGreaterThan(WebRules.parse("instagram.com/*")!.specificity, WebRules.parse("instagram.com")!.specificity)
    }

    func testAllowBeatsBlockOnSameRule() {
        let r = WebRules.RuleSet(block: ["youtube.com/watch"], allow: ["youtube.com/watch"])
        XCTAssertEqual(WebRules.decide(url: "https://youtube.com/watch?v=1", fromOutside: false, rules: r), .allow)
        let r2 = WebRules.RuleSet(block: ["youtube.com"], allow: ["youtube.com/watch"])
        XCTAssertEqual(WebRules.decide(url: "https://youtube.com/watch?v=1", fromOutside: false, rules: r2), .allow)
        XCTAssertEqual(WebRules.decide(url: "https://youtube.com/", fromOutside: false, rules: r2), .block("youtube.com"))
    }

    func testReferrerRule() {
        let r = WebRules.RuleSet(allowFromOutside: ["youtube.com/watch"])
        XCTAssertFalse(WebRules.decide(url: "https://www.youtube.com/watch?v=a", fromOutside: true, rules: r).isBlocked)
        XCTAssertTrue(WebRules.decide(url: "https://www.youtube.com/watch?v=a", fromOutside: false, rules: r).isBlocked)
        // Not a /watch page: the rule says nothing.
        XCTAssertFalse(WebRules.decide(url: "https://www.youtube.com/@a", fromOutside: false, rules: r).isBlocked)
    }

    /// SPA navigations only change the path: the same decision function is asked for each new address.
    func testSPAPathChanges() {
        let r = WebRules.RuleSet(block: ["instagram.com/$", "instagram.com/reels"], allow: ["instagram.com/*"])
        let visits = ["https://www.instagram.com/natgeo/", "https://www.instagram.com/reels/xyz/", "https://www.instagram.com/natgeo/", "https://www.instagram.com/"]
        XCTAssertEqual(visits.map { WebRules.decide(url: $0, fromOutside: false, rules: r).isBlocked }, [false, true, false, true])
    }

    func testSystemBlockerLeavesSitesWithAllowRules() {
        var b = BlockList.new("الدراسة")
        b.sites = ["instagram.com", "instagram.com/reels", "tiktok.com", "youtube.com"]
        b.exceptions = ["instagram.com/*"]
        b.allowFromOutside = ["youtube.com/watch"]
        let open = WebRules.hostsWithAllowRules(b.webRules)
        XCTAssertEqual(open, ["instagram.com", "youtube.com"])
        XCTAssertTrue(WebRules.keepsOpenForExtension("instagram.com", hosts: open))
        XCTAssertTrue(WebRules.keepsOpenForExtension("m.youtube.com", hosts: open))
        XCTAssertFalse(WebRules.keepsOpenForExtension("tiktok.com", hosts: open))
        // The hosts file never gets path rules either.
        let hosts = BlockerDaemon.renderHosts("", sites: b.sites.filter { !WebRules.keepsOpenForExtension($0, hosts: open) })
        XCTAssertTrue(hosts.contains("0.0.0.0 tiktok.com"))
        XCTAssertFalse(hosts.contains("instagram.com"))
        XCTAssertFalse(hosts.contains("youtube.com"))
    }

    func testChipsToggle() {
        var b = BlockList.new("x")
        let yt = SiteRuleChips.all.first { $0.host == "youtube.com" }!
        for c in SiteRuleChips.defaults(yt) { b.set(c, on: true) }
        XCTAssertEqual(b.sites, ["youtube.com/$", "youtube.com/shorts", "youtube.com/feed"])
        XCTAssertEqual(b.allowFromOutside, ["youtube.com/watch"])
        XCTAssertEqual(b.hideRecommendations, ["youtube.com"])
        XCTAssertTrue(b.has(yt.chips[4]))
        b.set(yt.chips[4], on: false)
        XCTAssertNil(b.allowFromOutside)
    }

    // MARK: File import / export

    func testImportAIFileWithFencesAndApps() throws {
        let reply = """
        Here is your file:
        ```json
        {
          "format": "waqti-block-list", "version": 1, "name": "الدراسة",
          "block": ["https://www.instagram.com/reels/", "instagram.com/$", "youtube.com/shorts", "bad site"],
          "allow": ["instagram.com/*"],
          "allow_from_outside": ["youtube.com/watch"],
          "hide_recommendations": ["youtube.com"],
          "apps": [{"name": "Discord", "bundle_id": "com.hnc.Discord"}, {"name": "WhatsApp"}, {"name": "Nope"}]
        }
        ```
        """
        let p = try BlockListFile.parse(reply) { $0 == "WhatsApp" ? "net.whatsapp.WhatsApp" : nil }
        XCTAssertEqual(p.list.name, "الدراسة")
        XCTAssertEqual(p.list.sites, ["instagram.com/reels", "instagram.com/$", "youtube.com/shorts"])
        XCTAssertEqual(p.list.exceptions, ["instagram.com/*"])
        XCTAssertEqual(p.list.allowFromOutside, ["youtube.com/watch"])
        XCTAssertEqual(p.list.hideRecommendations, ["youtube.com"])
        XCTAssertEqual(p.list.apps.map(\.bundleID), ["com.hnc.Discord", "net.whatsapp.WhatsApp"])
        XCTAssertEqual(p.skippedRules, ["bad site"])
        XCTAssertEqual(p.missingApps, ["Nope"])
    }

    func testImportErrors() {
        XCTAssertThrowsError(try BlockListFile.parse("no json here")) { XCTAssertEqual($0 as? BlockListFile.Failure, .notJSON) }
        XCTAssertThrowsError(try BlockListFile.parse(#"{"format":"other","name":"x","block":["a.com"]}"#)) { XCTAssertEqual($0 as? BlockListFile.Failure, .wrongFormat) }
        XCTAssertThrowsError(try BlockListFile.parse(#"{"format":"waqti-block-list","name":" ","block":["a.com"]}"#)) { XCTAssertEqual($0 as? BlockListFile.Failure, .noName) }
        XCTAssertThrowsError(try BlockListFile.parse(#"{"format":"waqti-block-list","name":"x"}"#)) { XCTAssertEqual($0 as? BlockListFile.Failure, .empty) }
    }

    func testExportRoundTripAndApplyKeepsSchedule() throws {
        var b = BlockList.new("البحث")
        b.sites = ["instagram.com/$", "youtube.com/shorts"]
        b.exceptions = ["instagram.com/p/*"]
        b.allowFromOutside = ["youtube.com/watch"]
        b.apps = [BlockedApp(bundleID: "com.hnc.Discord", name: "Discord")]
        let text = String(decoding: BlockListFile.export(b), as: UTF8.self)
        XCTAssertTrue(text.contains("\"format\" : \"waqti-block-list\""))
        let p = try BlockListFile.parse(text) { _ in nil }
        XCTAssertEqual(p.list.webRules, b.webRules)
        XCTAssertEqual(p.list.apps, b.apps)

        var existing = BlockList.new("البحث")
        existing.schedule.mode = .weekly
        var lists = [existing]
        let id = BlockListFile.apply(p, to: &lists)
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(id, existing.id)
        XCTAssertEqual(lists[0].schedule.mode, .weekly)
        XCTAssertEqual(lists[0].sites, b.sites)
        var other = p; other.list.name = "جديدة"
        _ = BlockListFile.apply(other, to: &lists)
        XCTAssertEqual(lists.count, 2)
    }

    func testOlderBlockListsStillDecode() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"x","enabled":false,"sites":["a.com"],"exceptions":[],"apps":[],"schedule":{"mode":"always","slots":[],"calendarIDs":[]},"breakRule":{"kind":"none","workMinutes":45,"restMinutes":10,"allowanceMinutes":30},"lock":{"kind":"none","textLength":100,"rangeStart":1320,"rangeEnd":1380,"delayMinutes":30},"prayerPauseMinutes":0}]"#
        let lists = try JSONDecoder().decode([BlockList].self, from: Data(old.utf8))
        XCTAssertNil(lists[0].allowFromOutside)
        XCTAssertEqual(lists[0].webRules.block, ["a.com"])
    }

    func testExtensionBridgeOnlyAnswersLocalExtension() {
        let pay = { ExtensionBridge.payload(active: [], sessionEndsAt: nil) }
        let ok = ["host": "127.0.0.1:47615", "origin": "chrome-extension://abc"]
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/rules", headers: ok, payload: pay).0, 200)
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/rules", headers: ["host": "127.0.0.1:47615", "origin": "https://evil.example"], payload: pay).0, 403)
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/rules", headers: ["host": "evil.example:47615"], payload: pay).0, 403)
        XCTAssertEqual(ExtensionBridge.handle(method: "POST", path: "/v1/rules", headers: ok, payload: pay).0, 404)
        // The Chrome Web Store build has its own id (unknown until approval): any extension origin is read-only allowed.
        let store = ["host": "127.0.0.1:47615", "origin": "chrome-extension://abcdefghijklmnopabcdefghijklmnop"]
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/rules", headers: store, payload: pay).0, 200)
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/rules", headers: ["host": "localhost:47615", "origin": "moz-extension://x"], payload: pay).0, 200)
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/rules", headers: ["host": "127.0.0.1:47615", "origin": "null"], payload: pay).0, 403)
        XCTAssertEqual(ExtensionBridge.handle(method: "GET", path: "/v1/rules", headers: ["host": "127.0.0.1:47615", "origin": "http://127.0.0.1:8080"], payload: pay).0, 403)
        XCTAssertEqual(ExtensionBridge.handle(method: "DELETE", path: "/v1/rules", headers: store, payload: pay).0, 404)
        var b = BlockList.new("الدراسة"); b.sites = ["instagram.com/reels"]
        let p = ExtensionBridge.payload(active: [b], sessionEndsAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(p.active)
        XCTAssertEqual(p.name, "الدراسة")
        XCTAssertEqual(p.endsAt, 100)
    }
}
