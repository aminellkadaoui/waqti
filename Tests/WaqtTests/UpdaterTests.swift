import XCTest
@testable import Waqt

/// The update check: version compare, «تخطّي هذا الإصدار», GitHub's releases/latest JSON, the Mac asset.
final class UpdaterTests: XCTestCase {
    func fixture() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "github-release-latest", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testSemVerParsing() {
        XCTAssertEqual(SemVer("v0.2.6")?.description, "0.2.6")
        XCTAssertEqual(SemVer("1.2")?.description, "1.2.0")
        XCTAssertEqual(SemVer("1.2.3-beta.1")?.description, "1.2.3")
        XCTAssertNil(SemVer("abc"))
        XCTAssertNil(SemVer("1..2"))
        XCTAssertNil(SemVer(""))
    }

    func testSemVerCompare() {
        XCTAssertTrue(UpdateLogic.isNewer("v0.2.7", than: "0.2.6"))
        XCTAssertTrue(UpdateLogic.isNewer("0.10.0", than: "0.9.9"))   // numeric, not text order
        XCTAssertTrue(UpdateLogic.isNewer("1.0.0", than: "0.99.99"))
        XCTAssertFalse(UpdateLogic.isNewer("0.2.6", than: "0.2.6"))
        XCTAssertFalse(UpdateLogic.isNewer("0.2.5", than: "0.2.6"))
        XCTAssertFalse(UpdateLogic.isNewer("garbage", than: "0.2.6"))
    }

    func testSkipVersion() {
        XCTAssertTrue(UpdateLogic.shouldOffer(remote: "0.3.0", current: "0.2.7", skipped: nil))
        XCTAssertFalse(UpdateLogic.shouldOffer(remote: "0.3.0", current: "0.2.7", skipped: "0.3.0"))
        XCTAssertFalse(UpdateLogic.shouldOffer(remote: "v0.3.0", current: "0.2.7", skipped: "0.3.0"))
        // A newer release after the skipped one is offered again.
        XCTAssertTrue(UpdateLogic.shouldOffer(remote: "0.3.1", current: "0.2.7", skipped: "0.3.0"))
        XCTAssertFalse(UpdateLogic.shouldOffer(remote: "0.2.7", current: "0.2.7", skipped: nil))
    }

    func testParsesReleasesLatest() throws {
        let r = try GitHubRelease.decode(fixture())
        XCTAssertEqual(r.tagName, "v0.2.6")
        XCTAssertEqual(r.version, "0.2.6")
        XCTAssertEqual(r.htmlURL.absoluteString, "https://github.com/aminellkadaoui/waqti/releases/tag/v0.2.6")
        XCTAssertFalse(r.body?.isEmpty ?? true)
        XCTAssertEqual(r.assets.count, 2)
        XCTAssertTrue(UpdateLogic.shouldOffer(r, current: "0.2.5", skipped: nil))
        XCTAssertFalse(UpdateLogic.shouldOffer(r, current: "0.2.6", skipped: nil))
        XCTAssertFalse(UpdateLogic.shouldOffer(r, current: "0.2.5", skipped: "0.2.6"))
    }

    func testMacAssetSelection() throws {
        let r = try GitHubRelease.decode(fixture())
        XCTAssertEqual(r.macAsset?.name, "Waqti-macOS.zip")
        XCTAssertEqual(r.macAsset?.browserDownloadURL.absoluteString,
                       "https://github.com/aminellkadaoui/waqti/releases/download/v0.2.6/Waqti-macOS.zip")

        let u = URL(string: "https://example.com/x")!
        func rel(_ names: [String]) -> GitHubRelease {
            GitHubRelease(tagName: "v9.0.0", name: nil, body: nil, htmlURL: u, draft: false, prerelease: false,
                          assets: names.map { .init(name: $0, browserDownloadURL: u.appendingPathComponent($0), size: nil) })
        }
        XCTAssertEqual(rel(["Waqti-Windows-x64.zip", "Waqti-macOS-arm64.zip"]).macAsset?.name, "Waqti-macOS-arm64.zip")
        XCTAssertNil(rel(["Waqti-Windows-x64.zip"]).macAsset)
        // No Mac file → nothing to offer.
        XCTAssertFalse(UpdateLogic.shouldOffer(rel(["Waqti-Windows-x64.zip"]), current: "0.1.0", skipped: nil))
    }

    func testPrereleaseIgnored() {
        let u = URL(string: "https://example.com/x")!
        let r = GitHubRelease(tagName: "v9.0.0", name: nil, body: nil, htmlURL: u, draft: false, prerelease: true,
                              assets: [.init(name: "Waqti-macOS.zip", browserDownloadURL: u, size: nil)])
        XCTAssertFalse(UpdateLogic.shouldOffer(r, current: "0.1.0", skipped: nil))
    }

    func testReplaceOnlyInApplications() {
        XCTAssertFalse(Updater.canReplace(URL(fileURLWithPath: "/tmp/Waqti.app")))
        XCTAssertFalse(Updater.canReplace(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/Waqti.app")))
        XCTAssertFalse(Updater.canReplace(URL(fileURLWithPath: "/Users/x/.build/debug")))
    }
    // MARK: Critical marker and «لاحقًا» / skip

    private func release(_ tag: String, body: String?) -> GitHubRelease {
        let u = URL(string: "https://example.com/x")!
        return GitHubRelease(tagName: tag, name: nil, body: body, htmlURL: u, draft: false, prerelease: false,
                             assets: [.init(name: GitHubRelease.macAssetName, browserDownloadURL: u, size: nil)])
    }

    func testCriticalMarkerParsing() {
        XCTAssertTrue(UpdateLogic.isCritical("<!-- critical -->\n## ✨ جديد\n- x"))
        XCTAssertTrue(UpdateLogic.isCritical("## ✨ جديد <!--critical-->\n- x"))
        XCTAssertTrue(UpdateLogic.isCritical("<!--   CRITICAL   -->"))
        XCTAssertFalse(UpdateLogic.isCritical("critical fixes"))
        XCTAssertFalse(UpdateLogic.isCritical("<!-- not critical yet -->"))
        XCTAssertFalse(UpdateLogic.isCritical(nil))
        // The marker never shows up as a note.
        let notes = ReleaseNotes.parse("## ✨ جديد <!-- critical -->\n<!-- critical -->\n- شيء جديد")
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.kind, .new)
        XCTAssertEqual(notes.first?.items, ["شيء جديد"])
    }

    func testCriticalIgnoresSkipAndLater() {
        let list = [release("v0.2.27", body: "## ✨ جديد <!-- critical -->\n- x"), release("v0.2.26", body: "- y")]
        let o = UpdateLogic.offer(list, current: "0.2.25", skipped: "0.2.27", manual: false)
        XCTAssertEqual(o?.release.version, "0.2.27")
        XCTAssertEqual(o?.critical, true)
        // An older critical release the user never installed still makes the newest one required.
        let older = [release("v0.2.28", body: "- z"), release("v0.2.27", body: "<!-- critical -->")]
        XCTAssertEqual(UpdateLogic.offer(older, current: "0.2.26", skipped: "0.2.28", manual: false)?.critical, true)
        // Already past the critical one: a normal, skippable update.
        XCTAssertNil(UpdateLogic.offer(older, current: "0.2.27", skipped: "0.2.28", manual: false))
        XCTAssertEqual(UpdateLogic.offer(older, current: "0.2.27", skipped: "0.2.28", manual: true)?.critical, false)
    }

    func testSkipLogicWithoutMarker() {
        let list = [release("v0.3.0", body: "- a")]
        XCTAssertNil(UpdateLogic.offer(list, current: "0.2.9", skipped: "0.3.0", manual: false))
        XCTAssertNotNil(UpdateLogic.offer(list, current: "0.2.9", skipped: nil, manual: false))
        XCTAssertNotNil(UpdateLogic.offer(list, current: "0.2.9", skipped: "0.3.0", manual: true))
        XCTAssertNil(UpdateLogic.offer(list, current: "0.3.0", skipped: nil, manual: true))
    }
}
