import Foundation
import SwiftData
import XCTest
@testable import LingoVault

@MainActor final class WorkspaceRestoreTests: XCTestCase {
    private var schema: Schema { Schema([MemoryItem.self, ReviewEvent.self, InboxItem.self, StudySession.self, RestoreViewReceipt.self]) }

    private func fixture() throws -> (ModelContainer, AppState) {
        let model = schema
        let container = try ModelContainer(for: model, configurations: [ModelConfiguration(schema: model, isStoredInMemoryOnly: true)])
        return (container, AppState(defaults: UserDefaults(suiteName: "lv.tests.restore." + UUID().uuidString)!))
    }

    func testFullArchiveRoundTripsIntoEmptyStoreThenBecomesNoOp() throws {
        let (origin, state) = try fixture(), (dest, newState) = try fixture()
        let c = origin.mainContext
        let preciseTime = Date(timeIntervalSinceReferenceDate: 123_456_789.1234567)
        let en = MemoryItem(frontText: "AI", backText: "artificial intelligence", frontLanguageCode: "en", createdAt: preciseTime)
        let ja = MemoryItem(frontText: "AI", backText: "エーアイ", frontLanguageCode: "ja")
        let e = ReviewEvent(itemID: en.id, exerciseMode: .flashcard, rating: .good, recallDelayRatio: 0.9, isCorrect: true)
        let note = InboxItem(rawText: "source", status: .converted, convertedItemID: en.id)
        let sess = StudySession(durationMinutes: 3, reviewedCount: 1, exerciseModes: [.flashcard])
        try c.transaction { c.insert(en); c.insert(ja); c.insert(e); c.insert(note); c.insert(sess) }
        state.saveView(StudyLens(name: "N2", track: .japanese, kind: .grammar, tag: "JLPT/N2"))
        let snapshot = try WorkspaceRestore.snapshot(c, state, full: true)
        let bytes = try WorkspaceCodec.encode(snapshot)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(Set(try XCTUnwrap(object["records"] as? [String: Any]).keys), ["cards", "events", "inbox", "sessions", "views"])
        let file = try WorkspaceCodec.readJSON(bytes)
        var plan = try WorkspaceRestore.plan(file: file, strategy: .skipExisting, local: WorkspaceRestore.snapshot(dest.mainContext, newState, full: true))
        XCTAssertEqual(plan.created, 6)
        try WorkspaceRestore.apply(plan, context: dest.mainContext, state: newState)
        XCTAssertEqual(try WorkspaceRestore.snapshot(dest.mainContext, newState, full: true), snapshot)
        XCTAssertTrue(try dest.mainContext.fetch(FetchDescriptor<RestoreViewReceipt>()).isEmpty)
        plan = try WorkspaceRestore.plan(file: file, strategy: .overwrite, local: snapshot)
        XCTAssertEqual(plan.writes.count, 0)
        XCTAssertEqual(plan.skipped, 6)
    }

    func testLegacyNativeJSONAndNativeCSVMatchByIDNotPrompt() throws {
        let (store, state) = try fixture()
        let renamed = MemoryItemDTO(frontText: "renamed", backText: "new", frontLanguageCode: "en")
        try store.mainContext.transaction { store.mainContext.insert(MemoryItem(id: renamed.id, frontText: "original", backText: "old")) }
        let second = MemoryItemDTO(frontText: "renamed", backText: "other", frontLanguageCode: "ja")
        let service = ImportExportService()
        let legacy = try WorkspaceCodec.readJSON(service.exportToJSON(items: [renamed, second]))
        let csv = try service.readCSV(service.exportToCSV(items: [renamed, second]))
        XCTAssertFalse(csv.isWordlist)
        for source in [legacy, csv] {
            let rows = try WorkspaceRestore.snapshot(store.mainContext, state, full: false)
            let p = try WorkspaceRestore.plan(file: source, strategy: .overwrite, local: rows)
            XCTAssertEqual(p.updated, 1); XCTAssertEqual(p.created, 1); XCTAssertEqual(p.conflicts, 1)
        }
        let local = try WorkspaceRestore.snapshot(store.mainContext, state, full: false)
        try WorkspaceRestore.apply(WorkspaceRestore.plan(file: legacy, strategy: .overwrite, local: local), context: store.mainContext, state: state)
        XCTAssertEqual(Set(try store.mainContext.fetch(FetchDescriptor<MemoryItem>()).map(\.id)), Set([renamed.id, second.id]))
    }

    func testWordlistDoesNotOverwriteAcrossLanguageOrKind() throws {
        let service = ImportExportService()
        let input = try service.readCSV("front,back,front_lang,tags\nAI,日语词,ja,Study/japanese/vocabulary")
        XCTAssertTrue(input.isWordlist)
        var local = WorkspaceRows()
        local.cards = [MemoryItemDTO(frontText: "AI", backText: "English", frontLanguageCode: "en"),
                       MemoryItemDTO(frontText: "AI", backText: "grammar", tagPaths: ["Study/japanese/grammar"])]
        let p = try WorkspaceRestore.plan(file: input, strategy: .overwrite, local: local)
        XCTAssertEqual(p.created, 1); XCTAssertEqual(p.updated, 0)
        local.cards = input.rows.cards
        var same = local.cards[0]
        same.id = UUID(); same.updatedAt = same.updatedAt.addingTimeInterval(30)
        let repeatPlan = try WorkspaceRestore.plan(file: .wordlist([same]), strategy: .overwrite, local: local)
        XCTAssertEqual(repeatPlan.updated, 0); XCTAssertEqual(repeatPlan.writes.count, 0); XCTAssertEqual(repeatPlan.skipped, 1)
    }

    func testLegacyStorageResolutionPreventsFalseConflictsAndPrecisionLoss() throws {
        let t = Date(timeIntervalSince1970: 1_725_000_000.9999)
        let card = MemoryItemDTO(frontText: "time", backText: "answer", createdAt: t, updatedAt: t, dueAt: t, lastReviewedAt: t)
        var local = WorkspaceRows(); local.cards = [card]
        let service = ImportExportService()
        for file in [try WorkspaceCodec.readJSON(service.exportToJSON(items: [card])),
                     try service.readCSV(service.exportToCSV(items: [card]))] {
            let p = try WorkspaceRestore.plan(file: file, strategy: .overwrite, local: local)
            XCTAssertEqual(p.conflicts, 0); XCTAssertEqual(p.updated, 0); XCTAssertEqual(p.skipped, 1)
        }
        var edited = card; edited.frontText = "renamed"
        let file = try WorkspaceCodec.readJSON(service.exportToJSON(items: [edited]))
        let plan = try WorkspaceRestore.plan(file: file, strategy: .overwrite, local: local)
        XCTAssertEqual(plan.writes.cards.first?.dueAt, t)
    }

    func testUnidentifiedJSONWordlistIsScopedAndMalformedNativeIDIsNotRegenerated() throws {
        let json = Data(#"[{"front":"AI","back":"English","track":"english"},{"frontText":"AI","backText":"日本語","track":"japanese"}]"#.utf8)
        let file = try WorkspaceCodec.readJSON(json)
        XCTAssertTrue(file.isWordlist)
        XCTAssertEqual(try WorkspaceRestore.plan(file: file, strategy: .skipExisting, local: WorkspaceRows()).created, 2)
        XCTAssertThrowsError(try WorkspaceCodec.readJSON(Data(#"[{"id":"broken","front":"AI","back":"incorrect"}]"#.utf8)))
        XCTAssertThrowsError(try ImportExportService().readCSV("id,front,back\nbroken,AI,incorrect"))
    }

    func testMalformedDanglingDuplicateUnknownArchiveAndStaleStateNeverWrite() throws {
        let (store, state) = try fixture()
        let c = store.mainContext, card = MemoryItemDTO(frontText: "abc", backText: "xyz")
        func plan(_ r: WorkspaceRows) throws -> RestorePreview {
            try WorkspaceRestore.plan(file: .workspace(r), strategy: .overwrite, local: WorkspaceRestore.snapshot(c, state, full: true))
        }
        var rows = WorkspaceRows(); rows.cards = [card, card]; XCTAssertThrowsError(try plan(rows))
        rows.cards = [card]; rows.events = [ReviewEventSnapshot(itemID: UUID(), exerciseMode: .flashcard, isCorrect: false)]
        XCTAssertThrowsError(try plan(rows))
        rows.events = []; rows.inbox = [InboxItemSnapshot(rawText: "unrelated", convertedItemID: UUID())]
        XCTAssertThrowsError(try plan(rows)); rows.inbox = []
        XCTAssertThrowsError(try WorkspaceCodec.readJSON(Data("{\"format\":\"lingovault.workspace\",\"schemaVersion\":999}".utf8)))
        let original = try plan(rows)
        let localEdit = MemoryItem(frontText: "in progress")
        c.insert(localEdit)
        XCTAssertThrowsError(try WorkspaceRestore.apply(original, context: c, state: state))
        XCTAssertTrue(c.hasChanges)
        try c.save()
        XCTAssertThrowsError(try WorkspaceRestore.apply(original, context: c, state: state))
        XCTAssertEqual(try c.fetch(FetchDescriptor<MemoryItem>()).map(\.id), [localEdit.id])
    }

    func testViewReceiptReplayAfterCommitAndAdditiveMigrationFromPriorDiskSchema() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("workspace.store")
        let oldID = UUID()
        try autoreleasepool {
            let prior = Schema([MemoryItem.self, InboxItem.self, ReviewEvent.self, StudySession.self])
            let db = try ModelContainer(for: prior, configurations: [ModelConfiguration(schema: prior, url: url, cloudKitDatabase: .none)])
            let c = ModelContext(db)
            try c.transaction { c.insert(MemoryItem(id: oldID, frontText: "before", backText: "upgrade")) }
        }
        let db = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        XCTAssertEqual(try db.mainContext.fetch(FetchDescriptor<MemoryItem>()).first?.id, oldID)
        let lens = StudyLens(name: "Research", track: .all)
        let state = AppState(defaults: UserDefaults(suiteName: "lv.tests.restore." + UUID().uuidString)!)
        try db.mainContext.transaction { db.mainContext.insert(RestoreViewReceipt(views: try JSONEncoder().encode([lens]))) }
        state.replayViewRestore(in: db.mainContext)
        state.replayViewRestore(in: db.mainContext)
        XCTAssertEqual(state.views, [lens]); XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<RestoreViewReceipt>()), 0)
    }

    func testLibraryFilterUsesSameTrackTagsSearchAndShelfForExport() throws {
        let (_, state) = try fixture()
        state.select(.japanese)
        state.selectedTagPaths = ["N2"]; state.librarySearchText = "target"; state.libraryShelf = .favorite
        let cards = [MemoryItem(frontText: "A target", frontLanguageCode: "ja", tagPaths: ["N2/p"], isFavorite: true),
                     MemoryItem(frontText: "B target", frontLanguageCode: "ja", tagPaths: ["N2/p"]),
                     MemoryItem(frontText: "C target", frontLanguageCode: "en", tagPaths: ["N2"], isFavorite: true),
                     MemoryItem(frontText: "D", frontLanguageCode: "ja", tagPaths: ["N2"], isFavorite: true),
                     MemoryItem(frontText: "E target", frontLanguageCode: "ja", isFavorite: true)]
        XCTAssertEqual(state.filteredLibraryForExport(cards).map(\.frontText), ["A target"])
    }
}
