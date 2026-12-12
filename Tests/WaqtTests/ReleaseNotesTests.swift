import XCTest
@testable import Waqt

/// Release notes sorted into جديد / إصلاحات / تحسينات / تغييرات (+ ملاحظات), the Arabic/English split,
/// and the notes of several skipped releases merged.
final class ReleaseNotesTests: XCTestCase {
    let body = """
    ## ✨ جديد
    - شاشة «ما الجديد».
    - ملخص ملوّن.
    ## 🛠️ إصلاحات
    - إصلاح الإشعار.
    ## ⚡ تحسينات
    * فتح أسرع.
    ---
    ## ✨ New
    - A What's new screen.
    - A coloured summary.
    ## 🛠️ Fixes
    - Fixed the notice.
    ## ⚡ Improvements
    - Opens faster.
    """

    func testSplitPicksTheLanguage() {
        XCTAssertEqual(ReleaseNotes.parts(body).count, 2)
        let ar = ReleaseNotes.parse(ReleaseNotes.localizedPart(body, languageCode: "ar"))
        XCTAssertEqual(ar.map(\.kind), [.new, .fixes, .improvements])
        XCTAssertEqual(ar[0].items, ["شاشة «ما الجديد».", "ملخص ملوّن."])
        XCTAssertEqual(ar[2].items, ["فتح أسرع."])
        for code in ["en", "fr", "es"] {
            let en = ReleaseNotes.parse(ReleaseNotes.localizedPart(body, languageCode: code))
            XCTAssertEqual(en.map(\.kind), [.new, .fixes, .improvements])
            XCTAssertEqual(en[1].items, ["Fixed the notice."])
        }
    }

    func testEnglishFirstStillPicksArabicForArabic() {
        let b = "## Changes\n- Moved a button.\n\n***\n\n## تغييرات\n- نقل زر."
        XCTAssertEqual(ReleaseNotes.parse(ReleaseNotes.localizedPart(b, languageCode: "ar")), [NoteSection(kind: .changes, items: ["نقل زر."])])
        XCTAssertEqual(ReleaseNotes.parse(ReleaseNotes.localizedPart(b, languageCode: "en")), [NoteSection(kind: .changes, items: ["Moved a button."])])
    }

    func testFallbackWhenOnlyOneLanguage() {
        let onlyAr = "## 🛠️ إصلاحات\n- إصلاح."
        XCTAssertEqual(ReleaseNotes.parse(ReleaseNotes.localizedPart(onlyAr, languageCode: "en")).first?.kind, .fixes)
        let onlyEn = "## Fixes\n- Fixed."
        XCTAssertEqual(ReleaseNotes.parse(ReleaseNotes.localizedPart(onlyEn, languageCode: "ar")).first?.items, ["Fixed."])
        // A rule with nothing after it.
        XCTAssertEqual(ReleaseNotes.parse(ReleaseNotes.localizedPart("## جديد\n- أ\n---\n", languageCode: "en")).first?.items, ["أ"])
        XCTAssertEqual(ReleaseNotes.localizedPart("", languageCode: "ar"), "")
    }

    func testHeadingsWithoutEmojiOrHamza() {
        XCTAssertEqual(ReleaseNotes.kind(of: " الإصلاحات"), .fixes)
        XCTAssertEqual(ReleaseNotes.kind(of: " اصلاحات"), .fixes)
        XCTAssertEqual(ReleaseNotes.kind(of: " Bug fixes"), .fixes)
        XCTAssertEqual(ReleaseNotes.kind(of: " What’s New"), .new)
        XCTAssertEqual(ReleaseNotes.kind(of: " الجديد"), .new)
        XCTAssertEqual(ReleaseNotes.kind(of: " Improvements"), .improvements)
        XCTAssertEqual(ReleaseNotes.kind(of: " التغييرات"), .changes)
        XCTAssertEqual(ReleaseNotes.kind(of: " 🔁"), .changes)
        XCTAssertNil(ReleaseNotes.kind(of: " Thanks"))
        // Old bold-only headings still work; bold text inside a line does not become a heading.
        XCTAssertEqual(ReleaseNotes.heading("**الجديد**"), .new)
        XCTAssertNil(ReleaseNotes.heading("**Improvements** to the Prayer screen."))
        XCTAssertNil(ReleaseNotes.heading("#hashtag"))
    }

    func testMissingSectionsAndUnknownHeadings() {
        let b = """
        Some intro line.
        ## Thanks
        - Everyone who tested.
        ## 🔁 Changes
        ## ✨ New
        - One thing.
        """
        let s = ReleaseNotes.parse(b)
        // Empty «Changes» dropped; intro and «Thanks» go to notes, which come last.
        XCTAssertEqual(s.map(\.kind), [.new, .notes])
        XCTAssertEqual(s[1].items, ["Some intro line.", "Everyone who tested."])
        XCTAssertTrue(ReleaseNotes.parse("").isEmpty)
        XCTAssertTrue(ReleaseNotes.parse("# وقتي 0.2.9\n\n").isEmpty)
    }

    func testMixedBulletsAndContinuations() {
        let b = """
        ## إصلاحات
        - أول
        * ثاني
        + ثالث
        • رابع
        1. خامس
        2) سادس
          تكملة السادس
        -
        ## إصلاحات
        - سابع
        """
        let s = ReleaseNotes.parse(b)
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].items, ["أول", "ثاني", "ثالث", "رابع", "خامس", "سادس تكملة السادس", "سابع"])
    }

    func testCounts() {
        let e = ReleaseNotes.entry(version: "0.2.9", body: body, languageCode: "ar")
        let c = ReleaseNotes.counts([e])
        XCTAssertEqual(c.map(\.kind), [.new, .fixes, .improvements])
        XCTAssertEqual(c.map(\.count), [2, 1, 1])
    }

    // MARK: Several releases

    func rel(_ tag: String, _ body: String?, draft: Bool = false, pre: Bool = false, mac: Bool = true) -> GitHubRelease {
        let u = URL(string: "https://example.com/\(tag)")!
        return GitHubRelease(tagName: tag, name: nil, body: body, htmlURL: u, draft: draft, prerelease: pre,
                             assets: mac ? [.init(name: "Waqti-macOS.zip", browserDownloadURL: u, size: nil)] : [])
    }

    func testMergesSkippedReleasesNewestFirst() {
        let list = [
            rel("v0.2.8", "## ✨ جديد\n- قديم"),
            rel("v0.3.1", "## 🛠️ إصلاحات\n- أ\n- ب\n---\n## 🛠️ Fixes\n- A\n- B"),
            rel("v0.3.2-beta", "## ✨ جديد\n- تجريبي", pre: true),
            rel("v0.2.10", "## ✨ جديد\n- عشرة\n---\n## ✨ New\n- Ten"),
            rel("v0.3.0", "## ⚡ تحسينات\n- ت\n---\n## ⚡ Improvements\n- I"),
            rel("v0.3.3", "## ✨ جديد\n- مسودة", draft: true),
            rel("v0.2.11", nil),
        ]
        XCTAssertEqual(UpdateLogic.newest(list)?.version, "0.3.1")
        let newer = UpdateLogic.newer(list, than: "0.2.9")
        XCTAssertEqual(newer.map(\.version), ["0.3.1", "0.3.0", "0.2.11", "0.2.10"])
        let entries = ReleaseNotes.entries(newer, languageCode: "en")
        // The release without notes is left out.
        XCTAssertEqual(entries.map(\.version), ["0.3.1", "0.3.0", "0.2.10"])
        XCTAssertEqual(entries[0].sections, [NoteSection(kind: .fixes, items: ["A", "B"])])
        let c = ReleaseNotes.counts(entries)
        XCTAssertEqual(c.map(\.kind), [.new, .fixes, .improvements])
        XCTAssertEqual(c.map(\.count), [1, 2, 1])
        XCTAssertEqual(UpdateLogic.release(list, version: "0.3.0")?.tagName, "v0.3.0")
        XCTAssertNil(UpdateLogic.release(list, version: "0.3.3"))   // draft
    }

    func testNewestNeedsAMacZip() {
        let list = [rel("v0.4.0", nil, mac: false), rel("v0.3.0", nil)]
        XCTAssertEqual(UpdateLogic.newest(list)?.version, "0.3.0")
        XCTAssertNil(UpdateLogic.newest([]))
    }

    func testDecodesTheReleaseList() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "github-release-latest", withExtension: "json", subdirectory: "Fixtures"))
        let one = try Data(contentsOf: url)
        var list = Data("[".utf8); list.append(one); list.append(Data("]".utf8))
        XCTAssertEqual(try GitHubRelease.decodeList(list).map(\.version), ["0.2.6"])
    }

    func testWhatsNewOncePerVersion() {
        XCTAssertTrue(UpdateLogic.shouldShowWhatsNew(seen: "0.2.8", current: "0.2.9", onboarded: true))
        XCTAssertFalse(UpdateLogic.shouldShowWhatsNew(seen: "0.2.9", current: "0.2.9", onboarded: true))
        XCTAssertFalse(UpdateLogic.shouldShowWhatsNew(seen: "0.3.0", current: "0.2.9", onboarded: true))
        // Installed before this setting existed (already onboarded) = an update; a fresh install = nothing.
        XCTAssertTrue(UpdateLogic.shouldShowWhatsNew(seen: nil, current: "0.2.9", onboarded: true))
        XCTAssertFalse(UpdateLogic.shouldShowWhatsNew(seen: nil, current: "0.2.9", onboarded: false))
    }
}
