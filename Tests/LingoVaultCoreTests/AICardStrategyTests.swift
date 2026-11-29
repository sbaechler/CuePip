import XCTest
@testable import LingoVaultCore

final class AICardStrategyTests: XCTestCase {
    func testCancelledGenerationDoesNotFinishItsReplacement() {
        var state = AIGenerationState()
        let cancelled = state.begin()
        state.cancel()
        let current = state.begin()

        XCTAssertFalse(state.finish(cancelled))
        XCTAssertTrue(state.isRunning)
        XCTAssertTrue(state.isCurrent(current))
        XCTAssertTrue(state.finish(current))
        XCTAssertFalse(state.isRunning)
    }

    func testCancellationInvalidatesAResponseEvenWithoutAReplacement() {
        var state = AIGenerationState()
        let token = state.begin()
        state.cancel()

        XCTAssertFalse(state.isCurrent(token))
        XCTAssertFalse(state.finish(token))
        XCTAssertFalse(state.isRunning)
    }

    func testLanguagePrimaryTagUsesLanguageStrategy() {
        let strategy = AICardStrategy.resolve(
            tagPaths: ["语言/英语", "语言/英语/IELTS"],
            fallbackDomain: .mixed
        )

        XCTAssertEqual(strategy.primaryTagPath, "语言/英语")
        XCTAssertEqual(strategy.secondaryTagPaths, ["语言/英语/IELTS"])
        XCTAssertEqual(strategy.kind, .language)
    }

    func testNonLanguagePrimaryTagUsesGeneralStrategy() {
        let strategy = AICardStrategy.resolve(
            tagPaths: ["计算机/LLM", "计算机/LLM/RAG"],
            fallbackDomain: .mixed
        )

        XCTAssertEqual(strategy.primaryTagPath, "计算机/LLM")
        XCTAssertEqual(strategy.secondaryTagPaths, ["计算机/LLM/RAG"])
        XCTAssertEqual(strategy.kind, .general)
    }

    func testPrimaryTagPrefersLanguageFamilyOverShallowerUnrelatedTag() {
        let strategy = AICardStrategy.resolve(
            tagPaths: ["语言/英语/GRE", "高频"],
            fallbackDomain: .mixed
        )

        XCTAssertEqual(strategy.primaryTagPath, "语言/英语/GRE")
        XCTAssertEqual(strategy.secondaryTagPaths, ["高频"])
        XCTAssertEqual(strategy.kind, .language)
    }

    func testLanguageFallbackDomainStillWorksWithoutTags() {
        let strategy = AICardStrategy.resolve(
            tagPaths: [],
            fallbackDomain: .language
        )

        XCTAssertNil(strategy.primaryTagPath)
        XCTAssertEqual(strategy.secondaryTagPaths, [])
        XCTAssertEqual(strategy.kind, .language)
    }
}
