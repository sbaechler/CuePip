// A negative-only shortcut for large MCP searches. Never a second writer or an index.
import CoreData
import Foundation
import SwiftData

enum MCPTextMissProbe {
    // macOS 14/15 expose the static type-list bridge but not the static Schema bridge.
    // If a future/foreign store has additional types, decline the probe rather than
    // construct an incomplete Core Data model or attempt any migration.
    static func projectionModel(for schema: Schema) -> NSManagedObjectModel? {
        if #available(macOS 26, *) { return NSManagedObjectModel.makeManagedObjectModel(for: schema) }
        let known: [any PersistentModel.Type] = [MemoryItem.self, InboxItem.self, ReviewEvent.self, StudySession.self, RestoreViewReceipt.self]
        let names = Set(schema.entities.map(\.name))
        let members = known.filter { names.contains(String(describing: $0)) }
        guard members.count == names.count else { return nil }
        return NSManagedObjectModel.makeManagedObjectModel(for: members)
    }

    /// Match only a real, single local store backing the caller's already-fetched card.
    /// Any mismatch, unavailable projection, or store error means "unknown": continue
    /// the original ordered SwiftData search, never turn an error into an empty page.
    static func provesMiss(container: ModelContainer, storeID: String?, request: MCPCardSearchRequest) throws -> Bool {
        guard !request.query.isEmpty, let storeID,
              container.configurations.count == 1, let config = container.configurations.first,
              !config.isStoredInMemoryOnly, config.url.isFileURL,
              FileManager.default.fileExists(atPath: config.url.path) else { return false }
        try Task.checkCancellation()
        do {
            guard let model = projectionModel(for: container.schema) else { return false }
            let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
            let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil,
                at: config.url, options: [NSReadOnlyPersistentStoreOption: true,
                                          NSMigratePersistentStoresAutomaticallyOption: false,
                                          NSInferMappingModelAutomaticallyOption: false])
            guard store.identifier == storeID else { return false }
            let read = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            read.persistentStoreCoordinator = coordinator
            let absent = try read.performAndWait {
                let fields = NSFetchRequest<NSDictionary>(entityName: String(describing: MemoryItem.self))
                fields.resultType = .dictionaryResultType
                fields.includesPendingChanges = false
                fields.fetchBatchSize = 512
                // Core Data requires the object ID in a dictionary projection for batching.
                // Preserve the lazy NSArray proxy instead of copying it into a Swift array.
                let id = NSExpressionDescription()
                id.name = "objectID"; id.expression = .expressionForEvaluatedObject(); id.expressionResultType = .objectIDAttributeType
                fields.propertiesToFetch = [id, "frontText", "backText"]
                let rows = try read.fetch(fields) as NSArray
                for i in 0..<rows.count {
                    if i.isMultiple(of: 128) { try Task.checkCancellation() }
                    guard let pair = rows[i] as? NSDictionary, let front = pair["frontText"] as? String,
                          let back = pair["backText"] as? String else { return false }
                    // Store-level substring predicates are NOT equivalent on decomposed kana.
                    if request.acceptsText(front: front, back: back) { return false }
                }
                try Task.checkCancellation()
                return true
            }
            try Task.checkCancellation()
            return absent
        } catch is CancellationError { throw CancellationError() }
        catch { return false }
    }
}
