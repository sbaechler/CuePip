import Foundation
import SwiftData

/// Deletes cards together with the loose references that point at them.
///
/// `ReviewEvent.itemID` and `InboxItem.convertedItemID` are plain `UUID`s rather than
/// SwiftData relationships, so there is no `deleteRule` to fall back on. Without this,
/// deleting a card leaves review events that keep inflating every statistic on 统计 and
/// 今天 forever, and freezes the originating Inbox row at 已转卡 pointing at a card that
/// no longer exists — unconvertible and unrecoverable except by destroying the capture.
/// Everything a deletion removed, in enough detail to put it back.
struct DeletedCardRecord: Sendable {
    var cards: [MemoryItemDTO] = []
    var events: [ReviewEventSnapshot] = []
    /// Inbox rows that pointed at a deleted card, with the link that was cleared.
    var relinkedCaptures: [(captureID: UUID, cardID: UUID)] = []

    var isEmpty: Bool { cards.isEmpty }
}

@MainActor
enum CardDeletionCoordinator {
    @discardableResult
    static func delete(
        _ items: [MemoryItem],
        context: ModelContext,
        now: Date = .now
    ) throws -> DeletedCardRecord {
        guard !items.isEmpty else { return DeletedCardRecord() }
        let identifiers = items.map(\.id)
        var record = DeletedCardRecord(cards: items.map(\.asDTO))

        try context.transaction {
            for identifier in identifiers {
                let eventDescriptor = FetchDescriptor<ReviewEvent>(
                    predicate: #Predicate { $0.itemID == identifier }
                )
                for event in try context.fetch(eventDescriptor) {
                    record.events.append(event.snapshot)
                    context.delete(event)
                }

                let captureDescriptor = FetchDescriptor<InboxItem>(
                    predicate: #Predicate { $0.convertedItemID == identifier }
                )
                for capture in try context.fetch(captureDescriptor) {
                    record.relinkedCaptures.append((captureID: capture.id, cardID: identifier))
                    capture.convertedItemID = nil
                    capture.status = .pending
                    capture.updatedAt = now
                }
            }

            for item in items {
                context.delete(item)
            }
        }
        return record
    }

    /// Puts back exactly what `delete` removed: the cards, their review history, and the
    /// Inbox links that were cleared. Deleting a card destroys review history that cannot
    /// be reconstructed, so the operation has to be reversible.
    static func restore(_ record: DeletedCardRecord, context: ModelContext) throws {
        guard !record.isEmpty else { return }

        try context.transaction {
            // Skip anything already present: restoring on top of an existing row would
            // create two cards sharing a UUID, which several id-keyed lookups treat as
            // impossible.
            let existingIDs = Set(try context.fetch(FetchDescriptor<MemoryItem>()).map(\.id))
            for dto in record.cards where !existingIDs.contains(dto.id) {
                context.insert(MemoryItem(from: dto))
            }
            for snapshot in record.events {
                context.insert(
                    ReviewEvent(
                        id: snapshot.id,
                        itemID: snapshot.itemID,
                        exerciseMode: snapshot.exerciseMode,
                        rating: snapshot.rating,
                        recallDelayRatio: snapshot.recallDelayRatio,
                        isCorrect: snapshot.isCorrect,
                        responseText: snapshot.responseText,
                        responseTime: snapshot.responseTime,
                        aiFeedbackSummary: snapshot.aiFeedbackSummary,
                        createdAt: snapshot.createdAt
                    )
                )
            }
            for link in record.relinkedCaptures {
                let captureID = link.captureID
                let descriptor = FetchDescriptor<InboxItem>(
                    predicate: #Predicate<InboxItem> { $0.id == captureID }
                )
                guard let capture = try context.fetch(descriptor).first else { continue }
                capture.convertedItemID = link.cardID
                capture.status = .converted
            }
        }
    }
}
