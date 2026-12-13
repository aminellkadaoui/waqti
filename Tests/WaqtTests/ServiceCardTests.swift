import XCTest
@testable import Waqt

/// «فعّل الحظر في كل المتصفحات»: when the card shows, and when the service counts as older than the app.
final class ServiceCardTests: XCTestCase {
    func testCardKinds() {
        XCTAssertNil(ServiceCardLogic.card(installed: false, outdated: false, onboarded: false, never: false))
        XCTAssertEqual(ServiceCardLogic.card(installed: false, outdated: false, onboarded: true, never: false), .install)
        XCTAssertNil(ServiceCardLogic.card(installed: false, outdated: false, onboarded: true, never: true))
        XCTAssertNil(ServiceCardLogic.card(installed: true, outdated: false, onboarded: true, never: false))
        // An update is always asked (one password prompt), even after «لا تسألني مرة أخرى».
        XCTAssertEqual(ServiceCardLogic.card(installed: true, outdated: true, onboarded: true, never: true), .update)
    }

    func testServiceOlderThanApp() {
        let d = BlockerService.daemonVersion
        XCTAssertFalse(BlockerService.isOutdated(daemon: d, app: "0.2.27", currentApp: "0.2.27"))
        XCTAssertFalse(BlockerService.isOutdated(daemon: d, app: "0.2.26", currentApp: "0.2.27"))  // app update alone: no password
        XCTAssertFalse(BlockerService.isOutdated(daemon: d, app: "0.2.29", currentApp: "0.2.31"))
        XCTAssertTrue(BlockerService.isOutdated(daemon: d, app: nil, currentApp: "0.2.27"))      // installed by 0.2.26 or older
        XCTAssertTrue(BlockerService.isOutdated(daemon: d - 1, app: "0.2.27", currentApp: "0.2.27"))
        XCTAssertFalse(BlockerService.isOutdated(daemon: d, app: "0.2.28", currentApp: "0.2.27")) // a newer service is fine
    }
}
