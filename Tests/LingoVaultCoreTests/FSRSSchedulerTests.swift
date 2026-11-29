import XCTest
@testable import LingoVaultCore

final class FSRSSchedulerTests: XCTestCase {
    func testFirstGoodReviewSchedulesFutureDateAndIncrementsCounts() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let item = makeItem(frontText: "ubiquitous")

        let updated = HeuristicSpacedRepetitionScheduler.review(
            item: item,
            rating: .good,
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(updated.reviewCount, 1)
        XCTAssertEqual(updated.lapseCount, 0)
        XCTAssertEqual(updated.lastReviewedAt, now)
        XCTAssertEqual(updated.elapsedDays, 0)
        XCTAssertEqual(updated.scheduledDays, 2)
        XCTAssertEqual(updated.stability, 2.3065)
        XCTAssertEqual(try XCTUnwrap(updated.difficulty), 2.118103970459016, accuracy: 1e-9)
        XCTAssertEqual(
            try XCTUnwrap(updated.dueAt),
            try XCTUnwrap(utcCalendar.date(byAdding: .day, value: 2, to: now))
        )
    }

    func testLegacyEntryPointUsesTheActiveScheduler() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let item = makeItem(frontText: "compatibility")

        let compatibilityResult = FSRSScheduler.review(
            item: item,
            rating: .easy,
            now: now,
            calendar: utcCalendar
        )
        let directResult = HeuristicSpacedRepetitionScheduler.review(
            item: item,
            rating: .easy,
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(compatibilityResult, directResult)
    }

    func testSuccessfulIntervalsAreOrderedByRatingAndBounded() {
        var item = makeItem(frontText: "ordered")
        item.reviewCount = 5
        item.stability = 8
        item.difficulty = 4
        item.scheduledDays = 10
        item.lastReviewedAt = Date(timeIntervalSince1970: 1_699_000_000)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let hard = review(item, rating: .hard, now: now)
        let good = review(item, rating: .good, now: now)
        let easy = review(item, rating: .easy, now: now)

        XCTAssertGreaterThanOrEqual(hard.scheduledDays, item.scheduledDays)
        XCTAssertLessThanOrEqual(hard.scheduledDays, good.scheduledDays)
        XCTAssertLessThanOrEqual(good.scheduledDays, easy.scheduledDays)
        for result in [hard, good, easy] {
            XCTAssertGreaterThanOrEqual(result.scheduledDays, 1)
            XCTAssertLessThanOrEqual(
                result.scheduledDays,
                HeuristicSpacedRepetitionScheduler.maximumIntervalDays
            )
        }
    }

    func testRepeatedGoodReviewsGrowMonotonicallyAcrossMultipleRounds() throws {
        var item = makeItem(frontText: "rounds")
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        var intervals: [Int] = []

        for _ in 0..<12 {
            item = review(item, rating: .good, now: now)
            intervals.append(item.scheduledDays)
            now = try XCTUnwrap(item.dueAt)
        }

        XCTAssertEqual(intervals.first, 2)
        XCTAssertTrue(zip(intervals, intervals.dropFirst()).allSatisfy(<=))
        XCTAssertLessThanOrEqual(
            intervals.last ?? Int.max,
            HeuristicSpacedRepetitionScheduler.maximumIntervalDays
        )
        XCTAssertEqual(item.reviewCount, 12)
    }

    func testIntervalCapAndInvalidPersistedValuesCannotOverflow() throws {
        var item = makeItem(frontText: "corrupt")
        item.reviewCount = Int.max
        item.lapseCount = -4
        item.stability = .infinity
        item.difficulty = .nan
        item.scheduledDays = Int.max
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let updated = review(item, rating: .easy, now: now)

        XCTAssertEqual(updated.reviewCount, Int.max)
        XCTAssertEqual(updated.lapseCount, 0)
        XCTAssertEqual(
            updated.scheduledDays,
            HeuristicSpacedRepetitionScheduler.maximumIntervalDays
        )
        XCTAssertTrue(try XCTUnwrap(updated.stability).isFinite)
        XCTAssertTrue(try XCTUnwrap(updated.difficulty).isFinite)
        XCTAssertGreaterThan(try XCTUnwrap(updated.dueAt), now)
    }

    func testElapsedDaysUsesCalendarBoundariesInsteadOfWhole24HourPeriods() throws {
        let calendar = losAngelesCalendar
        let lastReview = try date(
            year: 2024,
            month: 3,
            day: 9,
            hour: 23,
            minute: 55,
            calendar: calendar
        )
        let now = try date(
            year: 2024,
            month: 3,
            day: 10,
            hour: 0,
            minute: 5,
            calendar: calendar
        )
        var item = makeItem(frontText: "boundary")
        item.reviewCount = 1
        item.stability = 2.4
        item.difficulty = 4.8
        item.scheduledDays = 3
        item.lastReviewedAt = lastReview

        let updated = HeuristicSpacedRepetitionScheduler.review(
            item: item,
            rating: .good,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(updated.elapsedDays, 1)
    }

    func testCalendarDaySchedulingPreservesLocalTimeAcrossDST() throws {
        let calendar = losAngelesCalendar
        let now = try date(
            year: 2024,
            month: 3,
            day: 9,
            hour: 12,
            minute: 0,
            calendar: calendar
        )

        let updated = HeuristicSpacedRepetitionScheduler.review(
            item: makeItem(frontText: "DST"),
            rating: .hard,
            now: now,
            calendar: calendar
        )
        let dueAt = try XCTUnwrap(updated.dueAt)
        let components = calendar.dateComponents([.year, .month, .day, .hour], from: dueAt)

        XCTAssertEqual(updated.scheduledDays, 1)
        XCTAssertEqual(components.year, 2024)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 10)
        XCTAssertEqual(components.hour, 12)
        XCTAssertEqual(dueAt.timeIntervalSince(now), 23 * 60 * 60, accuracy: 0.001)
    }

    func testSameDayLapseResetsIntervalWithoutProducingNegativeElapsedDays() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var item = makeItem(frontText: "lapse")
        item.reviewCount = 4
        item.lapseCount = 1
        item.stability = 8
        item.difficulty = 4.2
        item.scheduledDays = 12
        item.lastReviewedAt = now.addingTimeInterval(-60)

        let firstLapse = review(item, rating: .again, now: now)
        let secondNow = now.addingTimeInterval(5 * 60)
        let secondLapse = review(firstLapse, rating: .again, now: secondNow)

        XCTAssertEqual(firstLapse.elapsedDays, 0)
        XCTAssertEqual(secondLapse.elapsedDays, 0)
        XCTAssertEqual(secondLapse.reviewCount, 6)
        XCTAssertEqual(secondLapse.lapseCount, 3)
        XCTAssertEqual(secondLapse.scheduledDays, 0)
        XCTAssertLessThan(try XCTUnwrap(secondLapse.stability), try XCTUnwrap(firstLapse.stability))
        XCTAssertEqual(try XCTUnwrap(secondLapse.dueAt), secondNow.addingTimeInterval(20 * 60))
    }

    func testSameDaySuccessfulRepeatDoesNotGrowTheInterval() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var item = makeItem(frontText: "regraded")
        item.reviewCount = 4
        item.stability = 8
        item.difficulty = 4.2
        item.scheduledDays = 12
        item.lastReviewedAt = now.addingTimeInterval(-60)
        item.dueAt = now.addingTimeInterval(11 * 86_400)

        let regraded = review(item, rating: .good, now: now)

        XCTAssertEqual(regraded.elapsedDays, 0)
        XCTAssertEqual(
            regraded.scheduledDays,
            12,
            "Grading the same card twice in one day must not multiply the interval."
        )
        XCTAssertEqual(regraded.dueAt, item.dueAt)
        XCTAssertEqual(regraded.reviewCount, 5, "The attempt is still recorded.")
    }

    func testImportedCardWithNoLastReviewDateIsStillScheduledForward() throws {
        // A CSV from another tool can carry review_count and scheduled_days but no
        // last_reviewed_at. Treating that as "already reviewed today" would freeze the
        // schedule and leave the card permanently due.
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var item = makeItem(frontText: "imported")
        item.reviewCount = 5
        item.scheduledDays = 10
        item.dueAt = now.addingTimeInterval(-86_400)
        item.lastReviewedAt = nil

        let reviewed = review(item, rating: .good, now: now)

        XCTAssertGreaterThan(reviewed.scheduledDays, 0)
        XCTAssertGreaterThan(try XCTUnwrap(reviewed.dueAt), now)
    }

    func testFutureLastReviewClampsElapsedDaysToZero() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var item = makeItem(frontText: "clock skew")
        item.reviewCount = 2
        item.stability = 3
        item.difficulty = 5
        item.scheduledDays = 4
        item.lastReviewedAt = now.addingTimeInterval(86_400)

        let updated = review(item, rating: .good, now: now)

        XCTAssertEqual(updated.elapsedDays, 0)
    }

    func testQueueOrdersDueCardsBeforeNewAndExcludesFutureCards() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var missingDue = makeItem(frontText: "missing due", createdAt: now.addingTimeInterval(-400))
        missingDue.reviewCount = 2
        missingDue.dueAt = nil

        var olderDue = makeItem(frontText: "older due", createdAt: now.addingTimeInterval(-300))
        olderDue.reviewCount = 2
        olderDue.dueAt = now.addingTimeInterval(-120)

        var boundaryDue = makeItem(frontText: "boundary due", createdAt: now.addingTimeInterval(-200))
        boundaryDue.reviewCount = 1
        boundaryDue.dueAt = now

        let newCard = makeItem(frontText: "new", createdAt: now.addingTimeInterval(-100))

        var future = makeItem(frontText: "future", createdAt: now)
        future.reviewCount = 3
        future.dueAt = now.addingTimeInterval(1)

        let queue = makeQueue(from: [future, newCard, boundaryDue, olderDue, missingDue], now: now)

        XCTAssertEqual(queue.map(\.frontText), ["missing due", "older due", "boundary due", "new"])
    }

    func testNewCardWithPastDueDateAppearsExactlyOnceAsNew() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var newCard = makeItem(frontText: "new with stale due")
        newCard.reviewCount = 0
        newCard.dueAt = now.addingTimeInterval(-86_400)

        var dueCard = makeItem(frontText: "reviewed due")
        dueCard.reviewCount = 1
        dueCard.dueAt = now.addingTimeInterval(-60)

        let queue = makeQueue(from: [newCard, dueCard], now: now)

        XCTAssertEqual(queue.map(\.frontText), ["reviewed due", "new with stale due"])
        XCTAssertEqual(queue.filter { $0.id == newCard.id }.count, 1)
    }

    func testQueueAppliesTagFilteringWithoutChangingDueFirstOrdering() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var dueEnglish = makeItem(frontText: "due English", tags: ["Language/English"])
        dueEnglish.reviewCount = 1
        dueEnglish.dueAt = now

        let newEnglish = makeItem(frontText: "new English", tags: ["Language/English"])

        var dueJapanese = makeItem(frontText: "due Japanese", tags: ["Language/Japanese"])
        dueJapanese.reviewCount = 1
        dueJapanese.dueAt = now.addingTimeInterval(-60)

        let queue = FlashcardQueueBuilder.makeQueue(
            from: [newEnglish, dueJapanese, dueEnglish],
            now: now,
            selectedTagPaths: ["Language/English"],
            matchMode: .any
        )

        XCTAssertEqual(queue.map(\.frontText), ["due English", "new English"])
    }

    func testMatchesPyFSRS630ForAnOverdueMatureCard() throws {
        // Independent vectors: py-fsrs 6.3.0, S=8, D=4, delay=12 days; learning
        // steps and fuzz disabled there. Here Again has the app's 20-minute step.
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var card = makeItem(frontText: "reference")
        card.reviewCount = 3; card.stability = 8; card.difficulty = 4
        card.lastReviewedAt = now.addingTimeInterval(-12 * 86_400)
        let values = [(1.3201642169172967, 8.013069169296836, 0),
                      (24.90897485920975, 6.002148769296838, 25),
                      (36.11602071700989, 3.9912283692968384, 36),
                      (60.65849520088782, 1.9803079692968384, 61)]
        for (rating, expected) in zip(FlashcardRating.allCases, values) {
            let next = review(card, rating: rating, now: now)
            XCTAssertEqual(try XCTUnwrap(next.stability), expected.0, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(next.difficulty), expected.1, accuracy: 1e-9)
            XCTAssertEqual(next.scheduledDays, expected.2)
        }
    }

    func testForgettingCurveAndTargetDoNotAlterMemoryState() throws {
        XCTAssertEqual(FSRSScheduler.recallProbability(delayRatio: 0), 1)
        XCTAssertEqual(FSRSScheduler.recallProbability(delayRatio: 1), 0.9, accuracy: 1e-12)
        XCTAssertLessThan(FSRSScheduler.recallProbability(delayRatio: 3), 0.9)
        var card = makeItem(frontText: "test"), now = Date(timeIntervalSince1970: 1_700_000_000)
        card.reviewCount = 3; card.stability = 8; card.difficulty = 5
        card.lastReviewedAt = now.addingTimeInterval(-8 * 86_400)
        let normal = review(card, rating: .good, now: now)
        let intense = FSRSScheduler.review(item: card, rating: .good, now: now, calendar: utcCalendar, retention: 0.95)
        XCTAssertEqual(normal.stability, intense.stability)
        XCTAssertLessThan(intense.scheduledDays, normal.scheduledDays)
        XCTAssertEqual(FSRSScheduler.observationRatio(for: card, at: now, calendar: utcCalendar), 1)
        now = try XCTUnwrap(card.lastReviewedAt)
        XCTAssertNil(FSRSScheduler.observationRatio(for: card, at: now, calendar: utcCalendar))
        XCTAssertNil(FSRSScheduler.observationRatio(for: makeItem(frontText: "new"), at: now))
    }

    func testPersonalCalibrationNeedsEvidenceAndMustGeneralizeToLaterAnswers() {
        let ids = (0..<10).map { _ in UUID() }
        func sample(_ n: Int, validated: Bool) -> [RecallObservation] {
            (0..<n).map { i in
                // An intentionally difficult fixture: 50% recall in training and in
                // the agreeing test block; a conflicting holdout has 95% recall.
                let ok = i < n * 3 / 4 || validated ? i % 2 == 0 : i % 20 != 0
                return RecallObservation(cardID: ids[i % 10], delayRatio: 1, recalled: ok,
                                         date: Date(timeIntervalSince1970: Double(i)))
            }
        }
        XCTAssertEqual(RecallCalibration.fit(sample(79, validated: true), current: 1), .insufficient(79))
        XCTAssertEqual(RecallCalibration.fit(sample(120, validated: false).reversed(), current: 1), .unchanged)
        guard case let .candidate(scale) = RecallCalibration.fit(sample(120, validated: true), current: 1)
        else { return XCTFail("Consistent underprediction of forgetting should shorten the interval") }
        XCTAssertGreaterThanOrEqual(scale, 0.7); XCTAssertLessThan(scale, 1)
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    private var losAngelesCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return calendar
    }

    private func review(
        _ item: MemoryItemSnapshot,
        rating: FlashcardRating,
        now: Date
    ) -> MemoryItemSnapshot {
        HeuristicSpacedRepetitionScheduler.review(
            item: item,
            rating: rating,
            now: now,
            calendar: utcCalendar
        )
    }

    private func makeQueue(
        from items: [MemoryItemSnapshot],
        now: Date
    ) -> [MemoryItemSnapshot] {
        FlashcardQueueBuilder.makeQueue(
            from: items,
            now: now,
            selectedTagPaths: [],
            matchMode: .any
        )
    }

    private func makeItem(
        frontText: String,
        createdAt: Date = Date(timeIntervalSince1970: 1_690_000_000),
        tags: [String] = ["Language/English"]
    ) -> MemoryItemSnapshot {
        MemoryItemSnapshot(
            frontText: frontText,
            backText: "definition",
            cardKind: .term,
            contentDomain: .language,
            tagPaths: tags,
            createdAt: createdAt,
            updatedAt: createdAt
        )
    }

    private func date(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        calendar: Calendar
    ) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )))
    }
}
