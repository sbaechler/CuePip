import XCTest
@testable import LingoVaultCore

final class AppWindowLayoutTests: XCTestCase {
    func testRecommendedMacDefaultWindowSizeIsWideEnoughForWorkspaceLayout() {
        XCTAssertEqual(AppWindowLayout.macDefault.width, 1360)
        XCTAssertEqual(AppWindowLayout.macDefault.height, 860)
    }

    func testRecommendedMacMinimumWindowSizeStaysAboveCompactBreakpoint() {
        XCTAssertEqual(AppWindowLayout.macMinimum.width, 1024)
        XCTAssertEqual(AppWindowLayout.macMinimum.height, 720)
        XCTAssertGreaterThan(AppWindowLayout.macDefault.width, AppWindowLayout.macMinimum.width)
        XCTAssertGreaterThan(AppWindowLayout.macDefault.height, AppWindowLayout.macMinimum.height)
    }

    func testEditorWindowLayoutAllowsSingleWindowEditingWithoutOversizingSplitScreen() {
        XCTAssertEqual(AppWindowLayout.editorIdeal.width, 1080)
        XCTAssertEqual(AppWindowLayout.editorIdeal.height, 820)
        XCTAssertEqual(AppWindowLayout.editorMinimum.width, 920)
        XCTAssertEqual(AppWindowLayout.editorMinimum.height, 720)
        XCTAssertGreaterThanOrEqual(AppWindowLayout.editorIdeal.width, AppWindowLayout.editorMinimum.width)
        XCTAssertGreaterThanOrEqual(AppWindowLayout.editorIdeal.height, AppWindowLayout.editorMinimum.height)
    }
}
