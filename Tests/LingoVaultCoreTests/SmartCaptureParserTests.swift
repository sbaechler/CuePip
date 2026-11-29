import XCTest
@testable import LingoVaultCore

final class SmartCaptureParserTests: XCTestCase {
    func testParsesInlineTermAndMeaningSeparatedByDash() {
        let parsed = SmartCaptureParser.parse("ubiquitous - 无处不在的")

        XCTAssertEqual(parsed.frontText, "ubiquitous")
        XCTAssertEqual(parsed.backText, "无处不在的")
        XCTAssertEqual(parsed.cardKind, .term)
        XCTAssertEqual(parsed.contentDomain, .language)
    }

    func testParsesQuestionAnswerFromTwoLines() {
        let parsed = SmartCaptureParser.parse("""
        What is GDP?
        Gross Domestic Product
        """)

        XCTAssertEqual(parsed.frontText, "What is GDP?")
        XCTAssertEqual(parsed.backText, "Gross Domestic Product")
        XCTAssertEqual(parsed.cardKind, .qa)
        XCTAssertEqual(parsed.contentDomain, .knowledge)
    }

    func testMultiLineCaptureSplitsOnLinesEvenWhenALineContainsAColon() {
        let parsed = SmartCaptureParser.parse("""
        ephemeral
        短暂的；瞬息的：常用于文学语境
        """)

        XCTAssertEqual(parsed.frontText, "ephemeral")
        XCTAssertEqual(parsed.backText, "短暂的；瞬息的：常用于文学语境")
    }

    func testSingleLineURLIsNotSplitOnItsSchemeColon() {
        let parsed = SmartCaptureParser.parse("https://en.wikipedia.org/wiki/Monad")

        XCTAssertEqual(parsed.frontText, "https://en.wikipedia.org/wiki/Monad")
        XCTAssertEqual(parsed.backText, "")
    }

    func testSingleLineClockTimeIsNotSplitOnItsColon() {
        let parsed = SmartCaptureParser.parse("9:30")

        XCTAssertEqual(parsed.frontText, "9:30")
        XCTAssertEqual(parsed.backText, "")
    }

    func testHourMinuteSecondTimestampIsNotSplit() {
        let parsed = SmartCaptureParser.parse("1:23:45")

        XCTAssertEqual(parsed.frontText, "1:23:45")
        XCTAssertEqual(parsed.backText, "")
    }

    func testScopeResolutionOperatorInsideATermIsNotASeparator() {
        let parsed = SmartCaptureParser.parse("std::vector")

        XCTAssertEqual(parsed.frontText, "std::vector")
        XCTAssertEqual(parsed.backText, "")
    }

    func testSpacedDoubleColonStillSeparatesATermContainingOne() {
        let parsed = SmartCaptureParser.parse("std::vector :: C++ 动态数组")

        XCTAssertEqual(parsed.frontText, "std::vector")
        XCTAssertEqual(parsed.backText, "C++ 动态数组")
    }

    func testStrongSeparatorInTheFirstLineWinsOverLineSplitting() {
        let parsed = SmartCaptureParser.parse("""
        ubiquitous - 无处不在的
        常见于学术写作
        """)

        XCTAssertEqual(
            parsed.frontText,
            "ubiquitous",
            "A trailing note must not push the meaning onto the question face."
        )
        XCTAssertEqual(parsed.backText, "无处不在的\n常见于学术写作")
    }

    func testAmbiguousColonInAFirstLineStillFallsBackToLineSplitting() {
        let parsed = SmartCaptureParser.parse("""
        Note: something
        details
        """)

        XCTAssertEqual(parsed.frontText, "Note: something")
        XCTAssertEqual(parsed.backText, "details")
    }

    func testFallsBackToSingleSidedCaptureWhenOnlyOneChunkExists() {
        let parsed = SmartCaptureParser.parse("take into account")

        XCTAssertEqual(parsed.frontText, "take into account")
        XCTAssertEqual(parsed.backText, "")
        XCTAssertEqual(parsed.cardKind, .term)
        XCTAssertEqual(parsed.contentDomain, .language)
    }
}
