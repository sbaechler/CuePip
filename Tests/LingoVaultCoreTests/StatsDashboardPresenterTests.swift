import XCTest
@testable import LingoVaultCore

final class StatsDashboardPresenterTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    func testWeeklyNewItemsAlwaysReturnsSevenDaysEndingToday() {
        let now = Date(timeIntervalSince1970: 1_773_187_200) // 2026-03-06 00:00:00 UTC
        let items = [
            makeItem(createdAt: daysBefore(0, from: now)),
            makeItem(createdAt: daysBefore(0, from: now)),
            makeItem(createdAt: daysBefore(2, from: now)),
            makeItem(createdAt: daysBefore(6, from: now)),
            makeItem(createdAt: daysBefore(10, from: now)),
        ]

        let summary = StatsDashboardPresenter.makeSummary(items: items, events: [], now: now, calendar: calendar)

        XCTAssertEqual(summary.weeklyNewItems.count, 7)
        XCTAssertEqual(summary.weeklyNewItems.last?.count, 2)
        XCTAssertEqual(summary.weeklyNewItems[4].count, 1)
        XCTAssertEqual(summary.weeklyNewItems.first?.count, 1)
    }

    func testSourceBreakdownSortsByCountDescending() {
        let items = [
            makeItem(source: "reading"),
            makeItem(source: "reading"),
            makeItem(source: "lecture"),
            makeItem(source: "manual"),
            makeItem(source: "manual"),
            makeItem(source: "manual"),
        ]

        let summary = StatsDashboardPresenter.makeSummary(items: items, events: [])

        XCTAssertEqual(summary.sourceBreakdown.map(\.key), ["manual", "reading", "lecture"])
        XCTAssertEqual(summary.sourceBreakdown.map(\.count), [3, 2, 1])
    }

    func testCardKindBreakdownCountsDisplayBuckets() {
        let items = [
            makeItem(cardKind: .term),
            makeItem(cardKind: .term),
            makeItem(cardKind: .qa),
            makeItem(cardKind: .cloze),
        ]

        let summary = StatsDashboardPresenter.makeSummary(items: items, events: [])

        XCTAssertEqual(summary.cardKindBreakdown.count, 3)
        XCTAssertEqual(summary.cardKindBreakdown.first(where: { $0.key == .term })?.count, 2)
        XCTAssertEqual(summary.cardKindBreakdown.first(where: { $0.key == .qa })?.count, 1)
        XCTAssertEqual(summary.cardKindBreakdown.first(where: { $0.key == .cloze })?.count, 1)
    }

    func testMemoryStateBreakdownBucketsBySchedulingProgress() {
        let items = [
            makeItem(reviewCount: 0, scheduledDays: 0),
            makeItem(reviewCount: 3, scheduledDays: 2),
            makeItem(reviewCount: 5, scheduledDays: 9),
            makeItem(reviewCount: 7, scheduledDays: 28),
            makeItem(reviewCount: 4, scheduledDays: 0),
        ]

        let summary = StatsDashboardPresenter.makeSummary(items: items, events: [])

        XCTAssertEqual(summary.memoryStateBreakdown.first(where: { $0.state == .new })?.count, 1)
        XCTAssertEqual(summary.memoryStateBreakdown.first(where: { $0.state == .reviewing })?.count, 2)
        XCTAssertEqual(summary.memoryStateBreakdown.first(where: { $0.state == .learning })?.count, 1)
        XCTAssertEqual(summary.memoryStateBreakdown.first(where: { $0.state == .mastered })?.count, 1)
    }

    func testReviewEventsDriveAccuracyActivityAndModeBreakdown() throws {
        let now = Date(timeIntervalSince1970: 1_773_187_200)
        let itemID = UUID()
        let events = [
            makeEvent(itemID: itemID, mode: .flashcard, isCorrect: true, createdAt: now),
            makeEvent(itemID: itemID, mode: .typedRecall, isCorrect: false, createdAt: now),
            makeEvent(itemID: UUID(), mode: .flashcard, isCorrect: true, createdAt: daysBefore(1, from: now)),
        ]

        let summary = StatsDashboardPresenter.makeSummary(items: [], events: events, now: now, calendar: calendar)

        XCTAssertEqual(summary.totalReviews, 3)
        XCTAssertEqual(summary.todayReviews, 2)
        XCTAssertEqual(try XCTUnwrap(summary.accuracy), 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(summary.exerciseModeBreakdown.first?.key, .flashcard)
        XCTAssertEqual(summary.exerciseModeBreakdown.first?.count, 2)
        XCTAssertEqual(summary.reviewActivity.reduce(0) { $0 + $1.count }, 3)
        XCTAssertEqual(summary.difficultItems, [CountBucket(key: itemID, count: 1)])
    }

    func testStreakUsesTodayOrYesterdayAndTracksLongestRun() {
        let now = Date(timeIntervalSince1970: 1_773_187_200)
        let events = [0, 1, 2, 5, 6, 7, 8].map { offset in
            makeEvent(itemID: UUID(), createdAt: daysBefore(offset, from: now))
        }

        let summary = StatsDashboardPresenter.makeSummary(items: [], events: events, now: now, calendar: calendar)

        XCTAssertEqual(summary.currentStreak, 3)
        XCTAssertEqual(summary.longestStreak, 4)
        XCTAssertEqual(summary.reviewActivity.count, 84)
    }

    func testReviewSummaryMatchesTheEventDerivedHalfOfTheFullSummary() {
        let now = Date(timeIntervalSince1970: 1_773_187_200)
        let items = (0..<20).map { _ in makeItem(createdAt: daysBefore(1, from: now)) }
        let hard = UUID()
        let easy = UUID()
        let events = [
            makeEvent(itemID: hard, mode: .flashcard, isCorrect: false, createdAt: daysBefore(0, from: now)),
            makeEvent(itemID: easy, mode: .typedRecall, isCorrect: true, createdAt: daysBefore(0, from: now)),
            makeEvent(itemID: hard, mode: .flashcard, isCorrect: false, createdAt: daysBefore(1, from: now)),
            makeEvent(itemID: easy, mode: .dictation, isCorrect: true, createdAt: daysBefore(3, from: now)),
        ]

        let full = StatsDashboardPresenter.makeSummary(items: items, events: events, now: now, calendar: calendar)
        let reviews = StatsDashboardPresenter.makeReviewSummary(events: events, now: now, calendar: calendar)

        let timeline = StatsDashboardPresenter.makeTimeline(events: events.reversed(), date: \.createdAt, correct: \.isCorrect, now: now, calendar: calendar)
        XCTAssertEqual(timeline.reviewActivity, reviews.reviewActivity)
        XCTAssertEqual(timeline.currentStreak, reviews.currentStreak)
        XCTAssertEqual(timeline.longestStreak, reviews.longestStreak)
        XCTAssertEqual(timeline.todayReviews, reviews.todayReviews)
        XCTAssertEqual(timeline.accuracy, reviews.accuracy)

        // The cheap summary skips the card breakdowns; everything it does report must be
        // byte-identical to the full one, or Today and 统计 would disagree.
        XCTAssertEqual(reviews.totalReviews, full.totalReviews)
        XCTAssertEqual(reviews.todayReviews, full.todayReviews)
        XCTAssertEqual(reviews.currentStreak, full.currentStreak)
        XCTAssertEqual(reviews.longestStreak, full.longestStreak)
        XCTAssertEqual(reviews.accuracy, full.accuracy)
        XCTAssertEqual(reviews.reviewActivity, full.reviewActivity)
        XCTAssertEqual(reviews.exerciseModeBreakdown, full.exerciseModeBreakdown)
        XCTAssertEqual(reviews.difficultItems, full.difficultItems)
    }

    private func makeItem(
        createdAt: Date = Date(timeIntervalSince1970: 1_773_187_200),
        source: String = "manual",
        cardKind: CardKind = .term,
        reviewCount: Int = 0,
        scheduledDays: Int = 0
    ) -> MemoryItemSnapshot {
        MemoryItemSnapshot(
            frontText: UUID().uuidString,
            backText: "back",
            cardKind: cardKind,
            contentDomain: .language,
            source: source,
            createdAt: createdAt,
            updatedAt: createdAt,
            scheduledDays: scheduledDays,
            reviewCount: reviewCount
        )
    }

    private func daysBefore(_ days: Int, from date: Date) -> Date {
        calendar.date(byAdding: .day, value: -days, to: date) ?? date
    }

    private func makeEvent(
        itemID: UUID,
        mode: ExerciseMode = .flashcard,
        isCorrect: Bool = true,
        createdAt: Date
    ) -> ReviewEventSnapshot {
        ReviewEventSnapshot(
            itemID: itemID,
            exerciseMode: mode,
            isCorrect: isCorrect,
            createdAt: createdAt
        )
    }
}
