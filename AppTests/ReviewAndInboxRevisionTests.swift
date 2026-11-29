import XCTest
@testable import LingoVault

final class ReviewAndInboxRevisionTests: XCTestCase {
    func testReusedRevisionPreservesExactEqualityAcrossExternalEdits() {
        let card = MemoryItemSnapshot(frontText: "prompt", backText: "old")
        let session = ReviewLibraryRevision(snapshots: [card])
        let retained = session
        XCTAssertTrue(session === retained)
        var edited = card
        edited.backText = "new" // external replacement preserved the UUID and timestamp
        XCTAssertNotEqual(session, ReviewLibraryRevision(snapshots: [edited]))
        XCTAssertNotEqual(session, ReviewLibraryRevision(snapshots: [card, card]))
    }

    func testInboxPreviewRequiresBothOriginalCaptureAndUnchangedDraft() {
        let input = InboxItemSnapshot(rawText: "raw")
        XCTAssertTrue(AIPreviewTaskGate.accepts(input: input, live: input, draftMatches: true))
        XCTAssertFalse(AIPreviewTaskGate.accepts(input: input, live: input, draftMatches: false))
        var live = input
        live.rawText = "edit under the same UUID"
        XCTAssertFalse(AIPreviewTaskGate.accepts(input: input, live: live, draftMatches: true))
        live = input; live.suggestedTagPaths = ["different"]
        XCTAssertFalse(AIPreviewTaskGate.accepts(input: input, live: live, draftMatches: true))
        live = input; live.sourceTitle = "new source"
        XCTAssertFalse(AIPreviewTaskGate.accepts(input: input, live: live, draftMatches: true))
        live = input; live.status = .converted
        XCTAssertFalse(AIPreviewTaskGate.accepts(input: input, live: live, draftMatches: true))
    }

    func testBatchIndexKeepsFirstSpellingAndReservesNewPromptsImmediately() {
        var index = CardFrontIndex(["  CÁFÉ ", "cafe"])
        XCTAssertEqual(index.reserve(" café"), "  CÁFÉ ")
        XCTAssertNil(index.reserve(" NEW word"))
        XCTAssertEqual(index.reserve("new   word"), " NEW word")
        XCTAssertNil(index.reserve("new word?")) // punctuation is significant
    }
}
