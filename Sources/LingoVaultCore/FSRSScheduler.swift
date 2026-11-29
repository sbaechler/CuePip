import Foundation

/// FSRS-6 memory equations with the published default weights. The app owns learning
/// steps (10/20 minutes), local-day boundaries, and protection against same-day regrading.
/// No random fuzz: the interval shown before a grade is the interval that will be saved.
public enum FSRSScheduler {
    public static let maximumIntervalDays = 36_500
    public static let defaultRetention = 0.90
    private static let w = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001,
        1.8722, 0.1666, 0.796, 1.4835, 0.0614, 0.2629, 1.6483,
        0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542
    ]
    private static let factor = expm1(log(0.9) / -w[20])

    static func bounded(_ x: Double?, _ fallback: Double, _ bounds: ClosedRange<Double>) -> Double {
        min(bounds.upperBound, max(bounds.lowerBound, x.flatMap { $0.isFinite ? $0 : nil } ?? fallback))
    }

    /// R(t,S) using elapsed days divided by stability. External calibration scales time,
    /// not the learned S/D states, so observations stay comparable across target changes.
    public static func recallProbability(delayRatio: Double, scale: Double = 1) -> Double {
        let ratio = bounded(delayRatio, 0, 0...1e12) / bounded(scale, 1, 0.7...1.3)
        return exp(-w[20] * log1p(factor * ratio))
    }

    public static func review(item: MemoryItemSnapshot, rating: FlashcardRating, now: Date = .now,
                              calendar: Calendar = .current, retention: Double = defaultRetention,
                              intervalScale: Double = 1) -> MemoryItemSnapshot {
        var next = item
        let first = item.reviewCount <= 0
        let grade = Double(rating.rawValue)
        let elapsed = first ? 0 : elapsedDays(since: item.lastReviewedAt, at: now, calendar: calendar)
        next.elapsedDays = elapsed
        next.updatedAt = now
        next.reviewCount = item.reviewCount == Int.max ? Int.max : max(0, item.reviewCount) + 1
        next.lapseCount = max(0, item.lapseCount)
        next.lastReviewedAt = now

        let oldS = bounded(item.stability, Double(max(1, item.scheduledDays)), 0.001...Double(maximumIntervalDays))
        let oldD = bounded(item.difficulty, 5, 1...10)
        let initialD: (Double) -> Double = { w[4] + 1 - exp(w[5] * ($0 - 1)) }
        let s: Double, d: Double
        if first {
            s = w[rating.rawValue - 1]; d = initialD(grade)
        } else if elapsed == 0, let last = item.lastReviewedAt, calendar.isDate(last, inSameDayAs: now),
                  item.scheduledDays > 0, let due = item.dueAt, due > now, rating != .again {
            // Multiple exercise modes can grade one card on the same day. Count the
            // attempt without rewarding a massed repeat or moving the existing due date.
            next.stability = oldS; next.difficulty = oldD
            next.scheduledDays = min(maximumIntervalDays, item.scheduledDays)
            return next
        } else {
            d = w[7] * initialD(4) + (1 - w[7]) * (oldD - w[6] * (grade - 3) * (10 - oldD) / 9)
            if elapsed == 0 && item.lastReviewedAt != nil {
                let gain = exp(w[17] * (grade - 3 + w[18])) * pow(oldS, -w[19])
                s = oldS * (rating == .again ? gain : max(1, gain))
            } else {
                // A legacy/imported card can have a count without a date. Use the
                // reference retention once, without inventing a calibration observation.
                let r = item.lastReviewedAt == nil ? defaultRetention : recallProbability(delayRatio: Double(elapsed) / oldS)
                if rating == .again {
                    s = min(oldS / exp(w[17] * w[18]),
                            w[11] * pow(oldD, -w[12]) * expm1(w[13] * log1p(oldS)) * exp(w[14] * (1 - r)))
                } else {
                    let bonus = rating == .hard ? w[15] : (rating == .easy ? w[16] : 1)
                    s = oldS * (1 + exp(w[8]) * (11 - oldD) * pow(oldS, -w[9]) * expm1(w[10] * (1 - r)) * bonus)
                }
            }
        }

        let stability = bounded(s, oldS, 0.001...Double(maximumIntervalDays))
        next.stability = stability; next.difficulty = bounded(d, oldD, 1...10)
        if rating == .again {
            if next.lapseCount < Int.max { next.lapseCount += 1 }
            next.scheduledDays = 0
            next.dueAt = now.addingTimeInterval(first ? 600 : 1200)
        } else {
            let target = bounded(retention, defaultRetention, 0.80...0.95)
            let scale = bounded(intervalScale, 1, 0.7...1.3)
            let days = stability * scale * expm1(log(target) / -w[20]) / factor
            next.scheduledDays = Int(bounded(days.rounded(.toNearestOrEven), 1, 1...Double(maximumIntervalDays)))
            next.dueAt = calendar.date(byAdding: .day, value: next.scheduledDays, to: now)
                ?? now.addingTimeInterval(Double(next.scheduledDays) * 86400)
        }
        return next
    }

    /// Only positive-delay observations using a known, finite pre-answer stability
    /// can teach a forgetting curve. Never use the newly graded state as a feature.
    public static func observationRatio(for item: MemoryItemSnapshot, at now: Date, calendar: Calendar = .current) -> Double? {
        guard item.reviewCount > 0, let s = item.stability, s.isFinite, s > 0 else { return nil }
        let days = elapsedDays(since: item.lastReviewedAt, at: now, calendar: calendar)
        return days > 0 ? Double(days) / s : nil
    }

    private static func elapsedDays(since last: Date?, at now: Date, calendar: Calendar) -> Int {
        guard let last, last <= now else { return 0 }
        return max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: last),
                                              to: calendar.startOfDay(for: now)).day ?? 0)
    }
}

// Source compatibility with older clients. App code uses the actual algorithm name.
public typealias HeuristicSpacedRepetitionScheduler = FSRSScheduler

public struct RecallObservation: Sendable {
    public let cardID: UUID
    public let delayRatio: Double
    public let recalled: Bool
    public let date: Date
    public init(cardID: UUID, delayRatio: Double, recalled: Bool, date: Date) {
        self.cardID = cardID; self.delayRatio = delayRatio; self.recalled = recalled; self.date = date
    }
}

public enum RecallCalibration {
    public static let minimumSamples = 80
    public enum Result: Equatable { case insufficient(Int), unchanged, candidate(Double) }

    /// One bounded parameter, fitted by binary log loss; keep the latest quarter
    /// entirely out of fitting and compare against both the current and stock model.
    public static func fit(_ observations: [RecallObservation], current: Double) -> Result {
        let rows = observations.filter { $0.delayRatio.isFinite && $0.delayRatio > 0 }
            .sorted { $0.date < $1.date }
        guard rows.count >= minimumSamples, Set(rows.map(\.cardID)).count >= 10 else { return .insufficient(rows.count) }
        let split = rows.count * 3 / 4
        let training = rows[..<split], heldOut = rows[split...]
        let recalled = training.filter(\.recalled).count
        guard recalled >= 4, training.count - recalled >= 4,
              heldOut.contains(where: \.recalled), heldOut.contains(where: { !$0.recalled }) else { return .insufficient(rows.count) }
        func loss(_ data: ArraySlice<RecallObservation>, _ scale: Double) -> Double {
            data.reduce(0) { sum, row in
                let p = min(1 - 1e-9, max(1e-9, FSRSScheduler.recallProbability(delayRatio: row.delayRatio, scale: scale)))
                return sum - (row.recalled ? log(p) : log1p(-p))
            } / Double(data.count)
        }
        func score(_ scale: Double) -> Double { loss(training, scale) + pow(log(scale), 2) / Double(training.count) }
        let candidate = (0...24).map { 0.7 + Double($0) * 0.025 }.min { score($0) < score($1) } ?? 1
        // Allow a return to stock if the user's past calibration no longer holds.
        let baseline = loss(heldOut, current), stock = loss(heldOut, 1)
        if loss(heldOut, candidate) + 0.002 < min(baseline, stock) { return .candidate(candidate) }
        if stock + 0.002 < baseline { return .candidate(1) }
        return .unchanged
    }
}

public enum FlashcardQueueBuilder {
    public static func makeQueue(
        from items: [MemoryItemSnapshot],
        now: Date = .now,
        selectedTagPaths: [String],
        matchMode: TagMatchMode
    ) -> [MemoryItemSnapshot] {
        let filtered = TagFilter.filter(items, selectedTagPaths: selectedTagPaths, matchMode: matchMode)
        var dueItems: [MemoryItemSnapshot] = []
        var newCards: [MemoryItemSnapshot] = []
        dueItems.reserveCapacity(filtered.count)
        newCards.reserveCapacity(filtered.count)

        for item in filtered {
            if item.reviewCount <= 0 {
                newCards.append(item)
            } else if isDue(item, now: now) {
                dueItems.append(item)
            }
        }

        dueItems.sort(by: dueItemPrecedes)
        newCards.sort(by: newCardPrecedes)
        return dueItems + newCards
    }

    private static func isDue(_ item: MemoryItemSnapshot, now: Date) -> Bool {
        guard let dueAt = item.dueAt else { return true }
        return dueAt <= now
    }

    private static func dueItemPrecedes(
        _ lhs: MemoryItemSnapshot,
        _ rhs: MemoryItemSnapshot
    ) -> Bool {
        switch (lhs.dueAt, rhs.dueAt) {
        case (nil, .some):
            return true
        case (.some, nil):
            return false
        case let (.some(lhsDue), .some(rhsDue)) where lhsDue != rhsDue:
            return lhsDue < rhsDue
        default:
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func newCardPrecedes(
        _ lhs: MemoryItemSnapshot,
        _ rhs: MemoryItemSnapshot
    ) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
