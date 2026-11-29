import XCTest
@testable import LingoVaultCore

final class AppNavigationTests: XCTestCase {
    func testPrimaryNavigationTabsMatchDesktopWorkspaceAreas() {
        XCTAssertEqual(AppTab.allCases, [.dashboard, .inbox, .review, .library, .stats])
    }

    func testPrimaryNavigationTabsKeepStableLabelsAndSymbols() {
        XCTAssertEqual(AppTab.dashboard.title, "今天")
        XCTAssertEqual(AppTab.dashboard.systemImage, "sun.max")
        XCTAssertEqual(AppTab.inbox.title, "收件箱")
        XCTAssertEqual(AppTab.inbox.systemImage, "tray")
        XCTAssertEqual(AppTab.library.title, "词库")
        XCTAssertEqual(AppTab.review.title, "复习")
        XCTAssertEqual(AppTab.stats.title, "统计")
    }
}
