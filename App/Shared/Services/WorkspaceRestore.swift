import Foundation
import SwiftData

/// A preview freezes the input and the observed local baseline. The writer checks
/// the baseline again; it never writes an import different from the one approved.
struct RestorePreview: Sendable {
    var baseline: WorkspaceRows
    var writes = WorkspaceRows()
    var workspace: Bool
    var created = 0, updated = 0, skipped = 0, conflicts = 0
    var conflictExamples: [String] = []
    var viewResult: [StudyLens]?
}

enum WorkspaceRestore {
    @MainActor static func snapshot(_ context: ModelContext, _ state: AppState, full: Bool) throws -> WorkspaceRows {
        guard !context.hasChanges else { throw WorkspaceArchiveError.dirty }
        return try readRows(in: context, views: state.views, full: full)
    }

    static func readRows(in context: ModelContext, views: [StudyLens], full: Bool) throws -> WorkspaceRows {
        var data = WorkspaceRows()
        data.cards = try context.fetch(FetchDescriptor<MemoryItem>(sortBy: [SortDescriptor(\.id)])).map(\.asDTO)
        if full {
            data.events = try context.fetch(FetchDescriptor<ReviewEvent>(sortBy: [SortDescriptor(\.id)])).map(\.snapshot)
            data.inbox = try context.fetch(FetchDescriptor<InboxItem>(sortBy: [SortDescriptor(\.id)])).map(\.snapshot)
            data.sessions = try context.fetch(FetchDescriptor<StudySession>(sortBy: [SortDescriptor(\.id)])).map {
                ArchiveSession(id: $0.id, date: $0.date, durationMinutes: $0.durationMinutes,
                               newItemsCount: $0.newItemsCount, reviewedCount: $0.reviewedCount, exerciseModes: $0.exerciseModes)
            }
            data.views = views
        }
        try WorkspaceCodec.validate(data)
        return data
    }

    static func plan(file: LearningFile, strategy: ImportStrategy, local: WorkspaceRows) throws -> RestorePreview {
        let incoming = file.rows
        try WorkspaceCodec.validate(local)
        var plan = RestorePreview(baseline: local, workspace: file.isWorkspace)
        if file.isWordlist {
            let result = ImportMergeService.merge(existing: local.cards, incoming: incoming.cards, strategy: strategy)
            let byID = Dictionary(uniqueKeysWithValues: local.cards.map { ($0.id, $0) })
            plan.writes.cards = result.items.filter { byID[$0.id] != $0 }
            plan.created = result.created; plan.updated = result.updated; plan.skipped = result.skipped
            return plan
        }
        try WorkspaceCodec.validate(incoming)
        guard strategy != .keepBoth else { throw WorkspaceArchiveError.version }
        func changes<T: Identifiable & Equatable>(_ incoming: [T], _ existing: [T],
                  _ label: (T) -> String) -> [T] where T.ID == UUID {
            let known = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
            return incoming.filter { row in
                guard let old = known[row.id] else { plan.created += 1; return true }
                guard old != row else { plan.skipped += 1; return false }
                plan.conflicts += 1
                if plan.conflictExamples.count < 5 { plan.conflictExamples.append(label(row)) }
                if strategy == .overwrite { plan.updated += 1; return true }
                plan.skipped += 1; return false
            }
        }
        var cards = incoming.cards
        if case .nativeCards(_, let precision) = file {
            let byID = Dictionary(uniqueKeysWithValues: local.cards.map { ($0.id, $0) })
            for i in cards.indices {
                if let old = byID[cards[i].id] { cards[i] = precision.preservingLocalPrecision(incoming: cards[i], local: old) }
            }
        }
        plan.writes.cards = changes(cards, local.cards) { $0.frontText }
        plan.writes.events = changes(incoming.events, local.events) { $0.id.uuidString }
        plan.writes.inbox = changes(incoming.inbox, local.inbox) { String($0.rawText.prefix(60)) }
        plan.writes.sessions = changes(incoming.sessions, local.sessions) { $0.id.uuidString }
        plan.writes.views = changes(incoming.views, local.views) { $0.name }
        if !plan.writes.views.isEmpty {
            var result = local.views
            let index = Dictionary(uniqueKeysWithValues: result.enumerated().map { ($0.element.id, $0.offset) })
            for view in plan.writes.views {
                if let i = index[view.id] { result[i] = view } else { result.append(view) }
            }
            try WorkspaceCodec.validateViews(result)
            plan.viewResult = result
        }
        return plan
    }

    @MainActor static func apply(_ plan: RestorePreview, context: ModelContext, state: AppState) throws {
        let current = try snapshot(context, state, full: plan.workspace)
        guard current == plan.baseline else { throw WorkspaceArchiveError.changed }
        let viewBytes = try plan.viewResult.map { try JSONEncoder().encode($0) }
        func existing<T: PersistentModel & Identifiable>(_ type: T.Type, ifNeeded rows: Int) throws -> [UUID: T] where T.ID == UUID {
            guard rows > 0 else { return [:] }
            // Duplicate IDs were rejected while taking the baseline.
            return try Dictionary(uniqueKeysWithValues: context.fetch(FetchDescriptor<T>()).map { ($0.id, $0) })
        }
        let rows = plan.writes
        let cards = try existing(MemoryItem.self, ifNeeded: rows.cards.count)
        let events = try existing(ReviewEvent.self, ifNeeded: rows.events.count)
        let inbox = try existing(InboxItem.self, ifNeeded: rows.inbox.count)
        let sessions = try existing(StudySession.self, ifNeeded: rows.sessions.count)
        do {
            try context.transaction {
                for dto in rows.cards {
                    if let c = cards[dto.id] { c.apply(dto: dto) } else { context.insert(MemoryItem(from: dto)) }
                }
                for row in rows.events {
                    let e = events[row.id] ?? ReviewEvent(id: row.id, itemID: row.itemID, exerciseMode: row.exerciseMode)
                    e.itemID = row.itemID; e.exerciseMode = row.exerciseMode; e.rating = row.rating
                    e.recallDelayRatio = row.recallDelayRatio; e.isCorrect = row.isCorrect
                    e.responseText = row.responseText; e.responseTime = row.responseTime
                    e.aiFeedbackSummary = row.aiFeedbackSummary; e.createdAt = row.createdAt
                    if events[row.id] == nil { context.insert(e) }
                }
                for row in rows.inbox {
                    let n = inbox[row.id] ?? InboxItem(id: row.id, rawText: row.rawText)
                    n.rawText = row.rawText; n.status = row.status; n.suggestedTemplate = row.suggestedTemplate
                    n.suggestedTagPaths = row.suggestedTagPaths; n.sourceTitle = row.sourceTitle
                    n.sourceURL = row.sourceURL; n.createdAt = row.createdAt; n.updatedAt = row.updatedAt
                    n.convertedItemID = row.convertedItemID
                    if inbox[row.id] == nil { context.insert(n) }
                }
                for row in rows.sessions {
                    let s = sessions[row.id] ?? StudySession(id: row.id)
                    s.date = row.date; s.durationMinutes = row.durationMinutes; s.newItemsCount = row.newItemsCount
                    s.reviewedCount = row.reviewedCount; s.exerciseModes = row.exerciseModes
                    if sessions[row.id] == nil { context.insert(s) }
                }
                if let viewBytes { context.insert(RestoreViewReceipt(views: viewBytes)) }
            }
        } catch { context.rollback(); throw error }
        if viewBytes != nil { state.replayViewRestore(in: context) }
    }
}
