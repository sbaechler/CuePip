import XCTest
@testable import LingoVaultCore

final class WorkspaceFeaturesTests: XCTestCase {
    func testCardDuplicateMatcherNormalizesCaseDiacriticsAndWhitespace() {
        let existing = [
            MemoryItemSnapshot(
                frontText: "  Café   au   lait ",
                backText: "咖啡"
            ),
        ]
        let incoming = MemoryItemDTO(
            frontText: "cafe au lait",
            backText: "coffee"
        )

        XCTAssertEqual(
            CardDuplicateMatcher.firstMatch(for: incoming, in: existing)?.frontText,
            "  Café   au   lait ",
            "Equivalent prompts should resolve to the existing card rather than create a second schedule."
        )
    }

    func testCardDuplicateMatcherKeepsPunctuationSignificantAndIgnoresBlankPrompts() {
        let existing = [MemoryItemSnapshot(frontText: "what?", backText: "什么")]

        XCTAssertNil(
            CardDuplicateMatcher.firstMatch(
                frontText: "what",
                in: existing
            ),
            "Punctuation can change a question into a different prompt."
        )
        XCTAssertNil(
            CardDuplicateMatcher.firstMatch(frontText: " \n\t ", in: existing),
            "Blank captures must not match every blank or be treated as duplicates."
        )
    }

    func testTemplateInferenceCoversCommonCaptureShapes() {
        XCTAssertEqual(CardTemplate.infer(from: "ubiquitous"), .vocabulary)
        XCTAssertEqual(CardTemplate.infer(from: "take into account"), .phrase)
        XCTAssertEqual(CardTemplate.infer(from: "What is spaced repetition?"), .questionAnswer)
        XCTAssertEqual(CardTemplate.infer(from: "间隔重复通过安排复习来强化记忆。"), .knowledge)
    }

    func testSentenceTemplateDoesNotCopyFrontTextIntoContext() throws {
        let inbox = InboxItemSnapshot(
            rawText: "The plane took off at noon.",
            suggestedTemplate: .sentence
        )

        let card = try XCTUnwrap(InboxCardConverter.makeCard(from: inbox))

        XCTAssertEqual(card.frontText, "The plane took off at noon.")
        XCTAssertNil(
            card.contextText,
            "A context identical to the front carries no extra information and makes 上下文填空 unanswerable."
        )
    }

    func testSentenceTemplateAdoptsContextOnlyWhenItContainsTheFrontText() throws {
        let inbox = InboxItemSnapshot(
            rawText: "take off :: Planes take off from this runway.",
            suggestedTemplate: .sentence
        )

        let card = try XCTUnwrap(InboxCardConverter.makeCard(from: inbox))

        XCTAssertEqual(card.frontText, "take off")
        XCTAssertEqual(
            card.contextText,
            "Planes take off from this runway.",
            "The back text demonstrably exemplifies the front, so it is a real context."
        )
    }

    func testSentenceTemplateFailsClosedForAnInflectedExample() throws {
        // "took off" does not literally contain "take off", so the rule cannot prove this
        // is an example rather than a translation. Dropping an optional context field is
        // far cheaper than rendering the expected answer beside the prompt.
        let inbox = InboxItemSnapshot(
            rawText: "take off :: The plane took off at noon.",
            suggestedTemplate: .sentence
        )

        let card = try XCTUnwrap(InboxCardConverter.makeCard(from: inbox))

        XCTAssertEqual(card.frontText, "take off")
        XCTAssertNil(card.contextText)
    }

    func testSentenceTemplateDoesNotAdoptATranslationAsContext() throws {
        // The overwhelmingly common bilingual capture. The back text is the answer, and
        // the review views render context beside the prompt, so adopting it here would
        // display the expected answer before the user attempts the card.
        let inbox = InboxItemSnapshot(
            rawText: "She managed to keep her composure.\n她设法保持镇定。",
            suggestedTemplate: .sentence
        )

        let card = try XCTUnwrap(InboxCardConverter.makeCard(from: inbox))

        XCTAssertEqual(card.frontText, "She managed to keep her composure.")
        XCTAssertEqual(card.backText, "她设法保持镇定。")
        XCTAssertNil(card.contextText)
    }

    func testInboxConversionPreservesSourceAndTags() throws {
        let inbox = InboxItemSnapshot(
            rawText: "ubiquitous :: 无处不在的",
            suggestedTagPaths: [" 语言 / 英语 ", "高频"],
            sourceTitle: "Article",
            sourceURL: "https://example.com/page"
        )

        let card = try XCTUnwrap(InboxCardConverter.makeCard(from: inbox))

        XCTAssertEqual(card.frontText, "ubiquitous")
        XCTAssertEqual(card.backText, "无处不在的")
        XCTAssertEqual(card.tagPaths, ["语言/英语", "高频"])
        XCTAssertEqual(card.source, "https://example.com/page")
    }

    func testBatchMutationChangesOnlyRequestedFields() {
        let original = MemoryItemDTO(
            frontText: "Question",
            backText: "Answer",
            cardKind: .qa,
            contentDomain: .knowledge,
            tagPaths: ["旧标签", "保留"],
            source: "reading",
            isFavorite: false
        )
        let mutation = CardBatchMutation(
            addTagPaths: ["新增"],
            removeTagPaths: ["旧标签"],
            favorite: true
        )

        let updated = mutation.applying(to: original, now: Date(timeIntervalSince1970: 10))

        XCTAssertEqual(updated.tagPaths, ["保留", "新增"])
        XCTAssertTrue(updated.isFavorite)
        XCTAssertEqual(updated.cardKind, original.cardKind)
        XCTAssertEqual(updated.contentDomain, original.contentDomain)
        XCTAssertEqual(updated.source, original.source)
        XCTAssertEqual(updated.frontText, original.frontText)
    }
}
