import Foundation
import SwiftData

/// The single owner of the per-day `StudySession` aggregate.
///
/// The review flow previously reimplemented this resolve-increment-rollback logic inline,
/// so the same practice could be counted two different ways depending on which path ran.
/// Everything that records practice goes through here.
@MainActor
enum StudySessionRecorder {
    private struct DayBoundaryError: LocalizedError {
        let date: Date

        var errorDescription: String? {
            UI("无法计算 \(date.formatted(date: .numeric, time: .omitted)) 的学习记录日期范围。")
        }
    }

    /// An increment applied to today's session but not yet saved, carrying everything
    /// needed to undo it if the caller's save throws.
    struct StagedSession {
        let session: StudySession
        let isNew: Bool
        private let reviewedCount: Int
        private let newItemsCount: Int
        private let exerciseModeCount: Int

        init(session: StudySession, isNew: Bool) {
            self.session = session
            self.isNew = isNew
            reviewedCount = session.reviewedCount
            newItemsCount = session.newItemsCount
            exerciseModeCount = session.exerciseModeRaws.count
        }

        func rollback(context: ModelContext) {
            guard !isNew else {
                context.delete(session)
                return
            }
            session.reviewedCount = reviewedCount
            session.newItemsCount = newItemsCount
            if session.exerciseModeRaws.count > exerciseModeCount {
                session.exerciseModeRaws.removeLast(session.exerciseModeRaws.count - exerciseModeCount)
            }
        }
    }

    /// Applies the increment without saving. The caller owns the save and must call
    /// `rollback(context:)` on the result if that save fails.
    static func stage(
        mode: ExerciseMode,
        isNewItem: Bool,
        context: ModelContext,
        now: Date = .now
    ) throws -> StagedSession {
        let staged = try todaySession(context: context, now: now)
        if staged.isNew {
            context.insert(staged.session)
        }

        staged.session.reviewedCount += 1
        if isNewItem {
            staged.session.newItemsCount += 1
        }
        if !staged.session.exerciseModeRaws.contains(mode.rawValue) {
            staged.session.exerciseModeRaws.append(mode.rawValue)
        }
        return staged
    }

    /// Stages and commits in one transaction, for callers with nothing else to write.
    static func recordAndSave(
        mode: ExerciseMode,
        isNewItem: Bool,
        context: ModelContext,
        now: Date = .now
    ) throws {
        try context.transaction {
            _ = try stage(mode: mode, isNewItem: isNewItem, context: context, now: now)
        }
    }

    private static func todaySession(context: ModelContext, now: Date) throws -> StagedSession {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            throw DayBoundaryError(date: now)
        }

        let predicate = #Predicate<StudySession> { session in
            session.date >= dayStart && session.date < nextDay
        }
        var descriptor = FetchDescriptor<StudySession>(predicate: predicate)
        descriptor.fetchLimit = 1

        if let existing = try context.fetch(descriptor).first {
            return StagedSession(session: existing, isNew: false)
        }
        return StagedSession(session: StudySession(date: dayStart), isNew: true)
    }
}

/// Read verified preferences at grade time, never from an uncommitted Settings draft.
enum ReviewTuning {
    static let targetKey = "settings.review.targetPercent"
    static let scaleKey = "settings.review.intervalScale.v1"
    static func schedule(_ item: MemoryItemSnapshot, _ rating: FlashcardRating, now: Date,
                         defaults: UserDefaults = .standard) -> MemoryItemSnapshot {
        let target = defaults.object(forKey: targetKey) as? Int ?? 90
        let scale = defaults.object(forKey: scaleKey) as? Double ?? 1
        return FSRSScheduler.review(item: item, rating: rating, now: now,
                                    retention: Double(target) / 100, intervalScale: scale)
    }
}
