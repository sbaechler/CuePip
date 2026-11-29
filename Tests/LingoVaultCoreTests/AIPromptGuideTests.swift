import XCTest
@testable import LingoVaultCore

final class AIPromptGuideTests: XCTestCase {
    func testLanguageGuideUsesChineseMeaningAndOriginalLanguageContext() {
        let guide = AIPromptGuide.make(
            strategy: AICardStrategyContext(
                primaryTagPath: "语言",
                secondaryTagPaths: ["语言/英语"],
                kind: .language
            )
        )

        XCTAssertTrue(guide.completionRules.contains { $0.contains("中文") && $0.contains("释义") })
        XCTAssertTrue(guide.completionRules.contains { $0.contains("原始语言") || $0.contains("原语言") })
        XCTAssertTrue(guide.completionRules.contains { $0.contains("音标") || $0.contains("phonetic") })
        XCTAssertTrue(guide.tagGuidance.contains("弱提示"))
        XCTAssertEqual(guide.freeResponseFocus, "表达是否正确、自然、贴合目标语言。")
    }

    func testGeneralGuideUsesChineseExplanationAndOptionalDomainHints() {
        let guide = AIPromptGuide.make(
            strategy: AICardStrategyContext(
                primaryTagPath: "计算机",
                secondaryTagPaths: ["计算机/LLM"],
                kind: .general
            )
        )

        XCTAssertTrue(guide.completionRules.contains { $0.contains("中文") && ($0.contains("定义") || $0.contains("解释")) })
        XCTAssertTrue(guide.completionRules.contains { $0.contains("原文") || $0.contains("例子") })
        XCTAssertTrue(guide.completionRules.contains { $0.contains("音标通常留空") || $0.contains("phonetic should usually be empty") })
        XCTAssertTrue(guide.tagGuidance.contains("可选的领域提示"))
        XCTAssertEqual(guide.freeResponseFocus, "概念是否准确、完整、清晰。")
    }
}
