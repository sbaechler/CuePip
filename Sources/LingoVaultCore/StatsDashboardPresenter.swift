import Foundation

public enum MemoryState: String, CaseIterable, Codable, Sendable {
    case new
    case reviewing
    case learning
    case mastered

    public var displayName: String {
        switch self {
        case .new: "未学习"
        case .reviewing: "复习中"
        case .learning: "学习中"
        case .mastered: "已掌握"
        }
    }
}

public struct CountBucket<Value: Hashable & Sendable>: Equatable, Sendable {
    public var key: Value
    public var count: Int

    public init(key: Value, count: Int) {
        self.key = key
        self.count = count
    }
}

public struct DailyNewItemsCount: Equatable, Sendable {
    public var date: Date
    public var count: Int

    public init(date: Date, count: Int) {
        self.date = date
        self.count = count
    }
}

public struct MemoryStateCount: Equatable, Sendable {
    public var state: MemoryState
    public var count: Int

    public init(state: MemoryState, count: Int) {
        self.state = state
        self.count = count
    }
}

public struct ReviewActivityDay: Identifiable, Equatable, Sendable {
    public var date: Date
    public var count: Int
    public var correctCount: Int

    public var id: Date { date }
    public var accuracy: Double? {
        count == 0 ? nil : Double(correctCount) / Double(count)
    }

    public init(date: Date, count: Int, correctCount: Int) {
        self.date = date
        self.count = count
        self.correctCount = correctCount
    }
}

public struct StatsDashboardSummary: Equatable, Sendable {
    public var weeklyNewItems: [DailyNewItemsCount]
    public var sourceBreakdown: [CountBucket<String>]
    public var cardKindBreakdown: [CountBucket<CardKind>]
    public var memoryStateBreakdown: [MemoryStateCount]
    public var reviewActivity: [ReviewActivityDay]
    public var exerciseModeBreakdown: [CountBucket<ExerciseMode>]
    public var difficultItems: [CountBucket<UUID>]
    public var totalReviews: Int
    public var todayReviews: Int
    public var currentStreak: Int
    public var longestStreak: Int
    public var accuracy: Double?

    public init(
        weeklyNewItems: [DailyNewItemsCount],
        sourceBreakdown: [CountBucket<String>],
        cardKindBreakdown: [CountBucket<CardKind>],
        memoryStateBreakdown: [MemoryStateCount],
        reviewActivity: [ReviewActivityDay] = [],
        exerciseModeBreakdown: [CountBucket<ExerciseMode>] = [],
        difficultItems: [CountBucket<UUID>] = [],
        totalReviews: Int = 0,
        todayReviews: Int = 0,
        currentStreak: Int = 0,
        longestStreak: Int = 0,
        accuracy: Double? = nil
    ) {
        self.weeklyNewItems = weeklyNewItems
        self.sourceBreakdown = sourceBreakdown
        self.cardKindBreakdown = cardKindBreakdown
        self.memoryStateBreakdown = memoryStateBreakdown
        self.reviewActivity = reviewActivity
        self.exerciseModeBreakdown = exerciseModeBreakdown
        self.difficultItems = difficultItems
        self.totalReviews = totalReviews
        self.todayReviews = todayReviews
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.accuracy = accuracy
    }
}

/// The event-derived half of the dashboard summary.
///
/// Split out so a caller that only shows activity, streaks and accuracy does not have to
/// materialise a snapshot of every card in the library to get them.
public struct ReviewActivitySummary: Equatable, Sendable {
    public var reviewActivity: [ReviewActivityDay]
    public var exerciseModeBreakdown: [CountBucket<ExerciseMode>]
    public var difficultItems: [CountBucket<UUID>]
    public var totalReviews: Int
    public var todayReviews: Int
    public var currentStreak: Int
    public var longestStreak: Int
    public var accuracy: Double?

    public init(
        reviewActivity: [ReviewActivityDay],
        exerciseModeBreakdown: [CountBucket<ExerciseMode>],
        difficultItems: [CountBucket<UUID>],
        totalReviews: Int,
        todayReviews: Int,
        currentStreak: Int,
        longestStreak: Int,
        accuracy: Double?
    ) {
        self.reviewActivity = reviewActivity
        self.exerciseModeBreakdown = exerciseModeBreakdown
        self.difficultItems = difficultItems
        self.totalReviews = totalReviews
        self.todayReviews = todayReviews
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.accuracy = accuracy
    }
}

/// Only the series displayed on Today. No rankings or access to stored answers.
public struct ReviewTimeline: Equatable, Sendable {
    public var reviewActivity: [ReviewActivityDay]
    public var totalReviews, todayReviews, currentStreak, longestStreak: Int
    public var accuracy: Double?
}

public enum StatsDashboardPresenter {
    /// Everything derivable from review events alone. Prefer this over `makeSummary`
    /// when the card breakdowns are not rendered.
    public static func makeReviewSummary(
        events: [ReviewEventSnapshot],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> ReviewActivitySummary {
        var days = DailyTotals(), modes: [ExerciseMode: Int] = [:], missed: [UUID: Int] = [:]
        for event in events {
            days.add(event.createdAt, correct: event.isCorrect, calendar: calendar)
            modes[event.exerciseMode, default: 0] += 1
            if !event.isCorrect { missed[event.itemID, default: 0] += 1 }
        }
        let timeline = days.summary(now: now, calendar: calendar)
        return ReviewActivitySummary(reviewActivity: timeline.reviewActivity,
            exerciseModeBreakdown: modes.map { CountBucket(key: $0.key, count: $0.value) }.sorted {
                $0.count != $1.count ? $0.count > $1.count : $0.key.rawValue < $1.key.rawValue
            },
            difficultItems: missed.map { CountBucket(key: $0.key, count: $0.value) }.sorted {
                $0.count != $1.count ? $0.count > $1.count : $0.key.uuidString < $1.key.uuidString
            },
            totalReviews: timeline.totalReviews, todayReviews: timeline.todayReviews,
            currentStreak: timeline.currentStreak, longestStreak: timeline.longestStreak, accuracy: timeline.accuracy)
    }

    public static func makeTimeline<C: Sequence>(events: C, date: (C.Element) -> Date,
            correct: (C.Element) -> Bool, now: Date = .now, calendar: Calendar = .current) -> ReviewTimeline {
        var days = DailyTotals()
        for event in events { days.add(date(event), correct: correct(event), calendar: calendar) }
        return days.summary(now: now, calendar: calendar)
    }

    private struct DailyTotals {
        var counts: [Date: (total: Int, correct: Int)] = [:]
        var total = 0, correct = 0

        mutating func add(_ date: Date, correct recalled: Bool, calendar: Calendar) {
            let day = calendar.startOfDay(for: date)
            var bucket = counts[day] ?? (0, 0)
            bucket.total += 1; total += 1
            if recalled { bucket.correct += 1; correct += 1 }
            counts[day] = bucket
        }

        func summary(now: Date, calendar: Calendar) -> ReviewTimeline {
            let today = calendar.startOfDay(for: now)
            let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
            let start = calendar.date(byAdding: .weekOfYear, value: -11, to: week) ?? week
            let activity = (0..<84).map { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: start) ?? start
                let value = counts[date] ?? (0, 0)
                return ReviewActivityDay(date: date, count: value.total, correctCount: value.correct)
            }
            let active = Set(counts.keys)
            return ReviewTimeline(reviewActivity: activity, totalReviews: total, todayReviews: counts[today]?.total ?? 0,
                currentStreak: currentStreak(activeDays: active, now: now, calendar: calendar),
                longestStreak: longestStreak(activeDays: active, calendar: calendar),
                accuracy: total == 0 ? nil : Double(correct) / Double(total))
        }
    }

    public static func makeSummary(
        items: [MemoryItemSnapshot],
        events: [ReviewEventSnapshot],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> StatsDashboardSummary {
        let reviews = makeReviewSummary(events: events, now: now, calendar: calendar)
        return StatsDashboardSummary(
            weeklyNewItems: weeklyNewItems(items: items, now: now, calendar: calendar),
            sourceBreakdown: sourceBreakdown(items: items),
            cardKindBreakdown: cardKindBreakdown(items: items),
            memoryStateBreakdown: memoryStateBreakdown(items: items),
            reviewActivity: reviews.reviewActivity,
            exerciseModeBreakdown: reviews.exerciseModeBreakdown,
            difficultItems: reviews.difficultItems,
            totalReviews: reviews.totalReviews,
            todayReviews: reviews.todayReviews,
            currentStreak: reviews.currentStreak,
            longestStreak: reviews.longestStreak,
            accuracy: reviews.accuracy
        )
    }

    // These four only need counts, so they reduce into a counter dictionary rather than
    // `Dictionary(grouping:)`, which copies every snapshot into a throwaway bucket array.

    private static func weeklyNewItems(
        items: [MemoryItemSnapshot],
        now: Date,
        calendar: Calendar
    ) -> [DailyNewItemsCount] {
        let today = calendar.startOfDay(for: now)
        var counts: [Date: Int] = [:]
        for item in items {
            counts[calendar.startOfDay(for: item.createdAt), default: 0] += 1
        }

        return (0..<7).map { offset in
            let date = calendar.date(byAdding: .day, value: offset - 6, to: today) ?? today
            return DailyNewItemsCount(date: date, count: counts[date] ?? 0)
        }
    }

    private static func sourceBreakdown(items: [MemoryItemSnapshot]) -> [CountBucket<String>] {
        items
            .reduce(into: [String: Int]()) { counts, item in
                counts[normalizedSource(item.source), default: 0] += 1
            }
            .map { CountBucket(key: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.key < $1.key
            }
    }

    private static func cardKindBreakdown(items: [MemoryItemSnapshot]) -> [CountBucket<CardKind>] {
        items
            .reduce(into: [CardKind: Int]()) { counts, item in
                counts[item.cardKind, default: 0] += 1
            }
            .map { CountBucket(key: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.key.rawValue < $1.key.rawValue
            }
    }

    private static func memoryStateBreakdown(items: [MemoryItemSnapshot]) -> [MemoryStateCount] {
        let counts = items.reduce(into: [MemoryState: Int]()) { counts, item in
            counts[memoryState(for: item), default: 0] += 1
        }
        return MemoryState.allCases.map { state in
            MemoryStateCount(state: state, count: counts[state] ?? 0)
        }
    }

    private static func currentStreak(
        activeDays: Set<Date>,
        now: Date,
        calendar: Calendar
    ) -> Int {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        var cursor: Date
        if activeDays.contains(today) {
            cursor = today
        } else if activeDays.contains(yesterday) {
            cursor = yesterday
        } else {
            return 0
        }

        var count = 0
        while activeDays.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }

    private static func longestStreak(activeDays: Set<Date>, calendar: Calendar) -> Int {
        let sortedDays = activeDays.sorted()
        guard var previous = sortedDays.first else { return 0 }
        var longest = 1
        var current = 1
        for day in sortedDays.dropFirst() {
            let expected = calendar.date(byAdding: .day, value: 1, to: previous)
            if expected == day {
                current += 1
                longest = max(longest, current)
            } else {
                current = 1
            }
            previous = day
        }
        return longest
    }

    private static func memoryState(for item: MemoryItemSnapshot) -> MemoryState {
        if item.reviewCount == 0 { return .new }
        if item.scheduledDays >= 21 { return .mastered }
        if item.scheduledDays >= 7 { return .learning }
        return .reviewing
    }

    private static func normalizedSource(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "manual" : trimmed
    }
}
