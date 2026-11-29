import XCTest
@testable import LingoVaultCore

final class ReviewWorkspacePresenterTests: XCTestCase {
    func testSummaryCountsDueAndNewCardsForFilteredItems() {
        let now = Date(timeIntervalSince1970: 1_773_600_000)
        let items = [
            makeItem(reviewCount: 3, dueAt: now.addingTimeInterval(-300)),
            makeItem(reviewCount: 4, dueAt: now.addingTimeInterval(7_200)),
            makeItem(reviewCount: 0, dueAt: nil),
        ]

        let summary = ReviewWorkspacePresenter.makeSummary(
            items: items,
            selectedTagPaths: [],
            matchMode: .any,
            mode: .flashcard,
            now: now
        )

        XCTAssertEqual(summary.totalCount, 3)
        XCTAssertEqual(summary.dueCount, 1)
        XCTAssertEqual(summary.newCount, 1)
        XCTAssertEqual(summary.filterSummary, "全部卡片")
    }

    func testSummaryWithoutSnapshotsIncludesMissingAndExactlyDueDates() {
        struct Row { let count: Int; let date: Date? }
        let now = Date(timeIntervalSince1970: 1_773_600_000)
        let rows = [Row(count: 2, date: nil), Row(count: 1, date: now),
                    Row(count: 1, date: now.addingTimeInterval(1)), Row(count: -2, date: now)]
        let summary = ReviewWorkspacePresenter.makeSummary(items: rows, reviewCount: \.count, dueAt: \.date,
            selectedTagPaths: [], matchMode: .any, mode: .flashcard, now: now)
        XCTAssertEqual([summary.totalCount, summary.dueCount, summary.newCount], [4, 2, 1])
    }

    func testNonPositiveReviewCountIsCountedAsANewCard() {
        let now = Date(timeIntervalSince1970: 1_773_600_000)

        let summary = ReviewWorkspacePresenter.makeSummary(
            items: [makeItem(reviewCount: -1, dueAt: nil)],
            selectedTagPaths: [],
            matchMode: .any,
            mode: .flashcard,
            now: now
        )

        XCTAssertEqual(summary.totalCount, 1)
        XCTAssertEqual(summary.dueCount, 0)
        XCTAssertEqual(
            summary.newCount,
            1,
            "FlashcardQueueBuilder queues reviewCount <= 0 as new, so the header must agree."
        )
    }

    func testSummaryBuildsFilterDescriptionFromSelectedTags() {
        let summary = ReviewWorkspacePresenter.makeSummary(
            items: [makeItem()],
            selectedTagPaths: ["语言/英语", "考试/IELTS"],
            matchMode: .all,
            mode: .typedRecall,
            now: Date(timeIntervalSince1970: 1_773_600_000)
        )

        XCTAssertEqual(summary.selectedTagCount, 2)
        XCTAssertEqual(summary.filterSummary, "2 个标签 · 全部匹配")
    }

    func testModeMetadataMatchesReviewExperience() {
        let summary = ReviewWorkspacePresenter.makeSummary(
            items: [],
            selectedTagPaths: [],
            matchMode: .any,
            mode: .freeResponse,
            now: Date(timeIntervalSince1970: 1_773_600_000)
        )

        XCTAssertEqual(summary.modeTitle, "自由表达")
        XCTAssertEqual(summary.modeSubtitle, "围绕卡片内容进行造句、释义或延展表达。")
        XCTAssertEqual(summary.primaryActionTitle, "检查表达")
    }

    private func makeItem(
        reviewCount: Int = 0,
        dueAt: Date? = nil
    ) -> MemoryItemSnapshot {
        MemoryItemSnapshot(
            frontText: "front",
            backText: "back",
            cardKind: .term,
            contentDomain: .language,
            tagPaths: ["语言/英语"],
            source: "manual",
            dueAt: dueAt,
            reviewCount: reviewCount
        )
    }
}
