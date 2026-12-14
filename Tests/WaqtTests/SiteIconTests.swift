import XCTest
@testable import Waqt

final class SiteIconTests: XCTestCase {
    func testHostNeverCrashesOnOddNames() {
        XCTAssertEqual(FaviconCache.host("YouTube.com"), "youtube.com")
        XCTAssertEqual(FaviconCache.host("https://www.example.com/watch?v=1"), "www.example.com")
        XCTAssertEqual(FaviconCache.host("youtube.com/shorts"), "youtube.com")
        XCTAssertEqual(FaviconCache.host("example.com:8080"), "example.com")
        XCTAssertEqual(FaviconCache.host("my site.com"), "")
        XCTAssertEqual(FaviconCache.host("موقع.com"), "")
        XCTAssertEqual(FaviconCache.host(""), "")
        XCTAssertEqual(FaviconCache.host("a%zz.com"), "")
    }
}
