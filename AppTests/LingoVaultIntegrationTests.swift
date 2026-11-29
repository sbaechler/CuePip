import ImageIO
import SwiftUI
import SwiftData
import XCTest
@testable import LingoVault

final class LingoVaultIntegrationTests: XCTestCase {
    func testPackagedAppHasAMacOSFileIcon() throws {
        let bundle = Bundle.main
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String, "AppIcon")
        let iconFile = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String)
        let stem = (iconFile as NSString).deletingPathExtension
        let url = try XCTUnwrap(bundle.url(forResource: stem, withExtension: "icns"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertGreaterThan(CGImageSourceGetCount(source), 1)
        XCTAssertNotNil(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    func testDelayedKeyLoadPreservesOtherUnsavedCredentials() {
        let baseline = AICredentialsDraft()
        var edited = baseline
        edited.baseURLText = "https://example.com/v1"
        edited.model = "edited-model"
        edited.customHeadersText = "X-Project: local"
        edited.mergeLoadedKey("stored-key", baseline: baseline)

        XCTAssertEqual(edited.apiKey, "stored-key")
        XCTAssertEqual(edited.baseURLText, "https://example.com/v1")
        XCTAssertEqual(edited.model, "edited-model")
        XCTAssertEqual(edited.customHeadersText, "X-Project: local")
    }

    func testDelayedKeyLoadDoesNotReplaceAKeyBeingEdited() {
        let baseline = AICredentialsDraft()
        var edited = baseline
        edited.apiKey = "new-key"
        edited.mergeLoadedKey("stored-key", baseline: baseline)

        XCTAssertEqual(edited.apiKey, "new-key")
    }

    func testEditorAssistPreservesParsedTranslationAndExistingFields() {
        var draft = MemoryItemDraft(
            captureText: "ubiquitous :: 无处不在的",
            contextText: "Existing context",
            notes: "My note",
            primaryRootTag: "语言"
        )
        let requestedDraft = draft
        let response = ItemAssistResponse(
            backText: "AI replacement",
            contextText: "AI context",
            notes: "AI note",
            phonetic: "/juːˈbɪkwɪtəs/"
        )

        XCTAssertTrue(draft.applyAssistResponse(response, requestedDraft: requestedDraft, isEditing: false))
        XCTAssertEqual(draft.effectiveBackText(isEditing: false), "无处不在的")
        XCTAssertEqual(draft.contextText, "Existing context")
        XCTAssertEqual(draft.notes, "My note")
        XCTAssertEqual(draft.phonetic, response.phonetic)
    }

    func testEditorAssistDiscardsResultsWhenThePromptOrTagChanged() {
        let requestedDraft = MemoryItemDraft(captureText: "old prompt", primaryRootTag: "语言")
        for changedField in ["prompt", "tag"] {
            var draft = requestedDraft
            if changedField == "prompt" { draft.captureText = "new prompt" }
            else { draft.primaryRootTag = "计算机" }
            let changed = draft

            XCTAssertFalse(draft.applyAssistResponse(
                ItemAssistResponse(backText: "outdated answer", notes: "outdated note"),
                requestedDraft: requestedDraft,
                isEditing: false
            ))
            XCTAssertEqual(draft, changed)
        }
    }

    func testEditorAssistFillsAnEmptyAnswer() {
        var draft = MemoryItemDraft(frontText: "question", primaryRootTag: "计算机")
        let requestedDraft = draft
        XCTAssertTrue(draft.applyAssistResponse(
            ItemAssistResponse(backText: "answer"), requestedDraft: requestedDraft, isEditing: true
        ))
        XCTAssertEqual(draft.backText, "answer")
    }

    @MainActor
    func testCancelledAIPreviewCannotFinishANewerGeneration() {
        XCTAssertFalse(
            AIPreviewTaskGate.shouldFinish(activeToken: 2, finishedToken: 1),
            "A stale cancellation must not clear the newer request's loading state."
        )
        XCTAssertTrue(
            AIPreviewTaskGate.shouldFinish(activeToken: 2, finishedToken: 2),
            "The current request must clear its loading state when it exits."
        )
    }

    func testReviewRevisionDetectsAnEqualSizedScopeSwapAndIgnoresInputOrder() {
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let shared = MemoryItemSnapshot(
            id: UUID(),
            frontText: "shared",
            backText: "shared answer",
            tagPaths: ["A", "B"],
            updatedAt: timestamp
        )
        let onlyA = MemoryItemSnapshot(
            id: UUID(),
            frontText: "only A",
            backText: "A answer",
            tagPaths: ["A"],
            updatedAt: timestamp.addingTimeInterval(-10)
        )
        let onlyB = MemoryItemSnapshot(
            id: UUID(),
            frontText: "only B",
            backText: "B answer",
            tagPaths: ["B"],
            updatedAt: timestamp.addingTimeInterval(-20)
        )

        let aScope = ReviewLibraryRevision(snapshots: [shared, onlyA])
        let reorderedAScope = ReviewLibraryRevision(snapshots: [onlyA, shared])
        let bScope = ReviewLibraryRevision(snapshots: [shared, onlyB])

        XCTAssertEqual(aScope, reorderedAScope, "Query ordering must not cause a spurious queue reset.")
        XCTAssertNotEqual(
            aScope,
            bScope,
            "Equal counts and a shared newest card must not hide a tag-scope membership change."
        )
    }

    func testReviewAsyncGateRejectsSameIDAfterContentOrSchedulingChanges() {
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let requested = MemoryItemSnapshot(
            id: UUID(),
            frontText: "prompt",
            backText: "old answer",
            updatedAt: timestamp,
            dueAt: timestamp,
            reviewCount: 2
        )
        var changedContent = requested
        changedContent.backText = "new answer"
        var changedSchedule = requested
        changedSchedule.reviewCount += 1

        XCTAssertTrue(ReviewAsyncResultGate.accepts(requested: requested, live: requested))
        XCTAssertFalse(
            ReviewAsyncResultGate.accepts(requested: requested, live: changedContent),
            "A preserved UUID and timestamp do not make an old AI result valid for new content."
        )
        XCTAssertFalse(ReviewAsyncResultGate.accepts(requested: requested, live: changedSchedule))
        XCTAssertFalse(ReviewAsyncResultGate.accepts(requested: requested, live: nil))
        XCTAssertFalse(ReviewQuestionUpdatePolicy.shouldRestartQuestion(
            requested: requested,
            live: requested,
            hasOutstandingWork: false
        ))
        XCTAssertTrue(ReviewQuestionUpdatePolicy.shouldRestartQuestion(
            requested: requested,
            live: requested,
            hasOutstandingWork: true
        ), "A scoped library transition must cancel and restart in-flight work.")
        XCTAssertTrue(ReviewQuestionUpdatePolicy.shouldRestartQuestion(
            requested: requested,
            live: changedContent,
            hasOutstandingWork: false
        ))
    }

    func testReviewFingerprintIsStableForIdenticalNaNRepresentations() {
        let nan = Double(bitPattern: 0x7ff8_0000_0000_0042)
        let first = MemoryItemSnapshot(frontText: "nan", backText: "value", stability: nan)
        let second = first

        XCTAssertEqual(ReviewItemFingerprint(first), ReviewItemFingerprint(second))
        XCTAssertEqual(
            ReviewLibraryRevision(snapshots: [first]),
            ReviewLibraryRevision(snapshots: [second]),
            "An imported NaN must not look like a fresh library edit on every render."
        )
    }

    @MainActor
    func testImportOverwriteInvalidatesPendingReviewSnapshotWithoutWritingAReview() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let item = MemoryItem(
            frontText: "same prompt",
            backText: "old expected answer",
            updatedAt: timestamp,
            reviewCount: 3
        )
        context.insert(item)
        try context.save()
        let requested = item.snapshot

        _ = try ImportCoordinator.applyImport(
            dtos: [
                MemoryItemDTO(
                    frontText: "same prompt",
                    backText: "new expected answer",
                    updatedAt: timestamp
                ),
            ],
            strategy: .overwrite,
            context: context
        )

        let live = try XCTUnwrap(context.fetch(FetchDescriptor<MemoryItem>()).first)
        XCTAssertEqual(live.id, requested.id, "Overwrite intentionally keeps the stored identity.")
        XCTAssertEqual(live.reviewCount, requested.reviewCount)
        XCTAssertFalse(ReviewAsyncResultGate.accepts(requested: requested, live: live.snapshot))
        XCTAssertTrue(try context.fetch(FetchDescriptor<ReviewEvent>()).isEmpty)
    }

    @MainActor
    func testOverwriteImportPreservesStoredObjectIDAndReviewHistory() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let localID = UUID()
        let item = MemoryItem(id: localID, frontText: "ubiquitous", backText: "旧释义")
        let event = ReviewEvent(
            itemID: localID,
            exerciseMode: .flashcard,
            rating: .good,
            isCorrect: true
        )
        context.insert(item)
        context.insert(event)
        try context.save()

        let result = try ImportCoordinator.applyImport(
            dtos: [
                MemoryItemDTO(
                    id: UUID(),
                    frontText: "ubiquitous",
                    backText: "新释义",
                    source: "backup"
                ),
            ],
            strategy: .overwrite,
            context: context
        )

        let storedItems = try context.fetch(FetchDescriptor<MemoryItem>())
        let storedEvents = try context.fetch(FetchDescriptor<ReviewEvent>())
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(storedItems.count, 1)
        XCTAssertTrue(storedItems[0] === item)
        XCTAssertEqual(storedItems[0].id, localID)
        XCTAssertEqual(storedItems[0].backText, "新释义")
        XCTAssertEqual(storedEvents.first?.itemID, localID)
    }

    @MainActor
    func testOverwriteImportKeepsFirstNewIncomingFrontAndSkipsLaterDuplicate() throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let result = try ImportCoordinator.applyImport(
            dtos: [
                MemoryItemDTO(frontText: "new card", backText: "first answer"),
                MemoryItemDTO(frontText: "  NEW   CARD ", backText: "later duplicate"),
            ],
            strategy: .overwrite,
            context: context
        )

        let storedItems = try context.fetch(FetchDescriptor<MemoryItem>())
        XCTAssertEqual(storedItems.count, 1)
        XCTAssertEqual(storedItems[0].backText, "first answer", "The preview and applied import must both keep the first incoming row.")
        XCTAssertEqual(result.created, 1)
        XCTAssertEqual(result.updated, 0)
        XCTAssertEqual(result.skipped, 1)
    }

    @MainActor
    func testInboxItemConvertsAndPersistsWithoutLosingSource() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let inbox = InboxItem(
            rawText: "take into account :: 考虑到",
            suggestedTemplate: .phrase,
            suggestedTagPaths: ["语言/英语"],
            sourceURL: "https://example.com/article"
        )
        context.insert(inbox)

        let dto = try XCTUnwrap(InboxCardConverter.makeCard(from: inbox.snapshot))
        let card = MemoryItem(from: dto)
        context.insert(card)
        inbox.status = .converted
        inbox.convertedItemID = card.id
        try context.save()

        let storedInbox = try XCTUnwrap(context.fetch(FetchDescriptor<InboxItem>()).first)
        let storedCard = try XCTUnwrap(context.fetch(FetchDescriptor<MemoryItem>()).first)
        XCTAssertEqual(storedInbox.status, .converted)
        XCTAssertEqual(storedInbox.convertedItemID, storedCard.id)
        XCTAssertEqual(storedCard.source, "https://example.com/article")
        XCTAssertEqual(storedCard.cardKind, .term)
        XCTAssertEqual(storedCard.contentDomain, .language)
    }

    @MainActor
    func testNewCardAndDueCardAreMutuallyExclusive() throws {
        let newCard = MemoryItem(frontText: "new")
        let dueCard = MemoryItem(
            frontText: "due",
            dueAt: Date(timeIntervalSinceNow: -60),
            reviewCount: 1
        )

        XCTAssertTrue(newCard.isNewCard)
        XCTAssertFalse(newCard.isDue)
        XCTAssertFalse(dueCard.isNewCard)
        XCTAssertTrue(dueCard.isDue)
    }

    @MainActor
    func testStudySessionRecorderAggregatesOneSessionPerDay() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        try StudySessionRecorder.recordAndSave(
            mode: .flashcard,
            isNewItem: true,
            context: context,
            now: now
        )
        try StudySessionRecorder.recordAndSave(
            mode: .typedRecall,
            isNewItem: false,
            context: context,
            now: now.addingTimeInterval(60)
        )

        let sessions = try context.fetch(FetchDescriptor<StudySession>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].reviewedCount, 2)
        XCTAssertEqual(sessions[0].newItemsCount, 1)
        XCTAssertEqual(Set(sessions[0].exerciseModeRaws), Set(["flashcard", "typedRecall"]))
    }

    @MainActor
    func testDeletingCardRemovesItsReviewEventsAndFreesTheInboxRow() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let card = MemoryItem(frontText: "ubiquitous", backText: "无处不在的")
        let survivor = MemoryItem(frontText: "serendipity", backText: "意外的幸运")
        context.insert(card)
        context.insert(survivor)
        context.insert(ReviewEvent(itemID: card.id, exerciseMode: .flashcard, isCorrect: true))
        context.insert(ReviewEvent(itemID: card.id, exerciseMode: .typedRecall, isCorrect: false))
        context.insert(ReviewEvent(itemID: survivor.id, exerciseMode: .flashcard, isCorrect: true))
        let capture = InboxItem(rawText: "ubiquitous - 无处不在的", status: .converted)
        capture.convertedItemID = card.id
        context.insert(capture)
        try context.save()

        try CardDeletionCoordinator.delete([card], context: context)

        let events = try context.fetch(FetchDescriptor<ReviewEvent>())
        XCTAssertEqual(try context.fetch(FetchDescriptor<MemoryItem>()).count, 1)
        XCTAssertEqual(
            events.count,
            1,
            "Orphaned events keep inflating every statistic on 统计 and 今天."
        )
        XCTAssertEqual(events.first?.itemID, survivor.id)

        let storedCapture = try XCTUnwrap(context.fetch(FetchDescriptor<InboxItem>()).first)
        XCTAssertEqual(
            storedCapture.status,
            .pending,
            "A capture whose card is gone must be convertible again, not frozen at 已转卡."
        )
        XCTAssertNil(storedCapture.convertedItemID)
        XCTAssertEqual(storedCapture.rawText, "ubiquitous - 无处不在的")
    }

    @MainActor
    func testUndoingADeletionRestoresTheCardItsHistoryAndTheInboxLink() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let card = MemoryItem(
            frontText: "ubiquitous",
            backText: "无处不在的",
            tagPaths: ["语言/英语"],
            scheduledDays: 12,
            reviewCount: 9,
            lapseCount: 2
        )
        context.insert(card)
        context.insert(ReviewEvent(itemID: card.id, exerciseMode: .flashcard, recallDelayRatio: 1.25, isCorrect: true))
        context.insert(ReviewEvent(itemID: card.id, exerciseMode: .typedRecall, isCorrect: false))
        let capture = InboxItem(rawText: "ubiquitous - 无处不在的", status: .converted)
        capture.convertedItemID = card.id
        context.insert(capture)
        try context.save()

        let record = try CardDeletionCoordinator.delete([card], context: context)
        XCTAssertTrue(try context.fetch(FetchDescriptor<MemoryItem>()).isEmpty)

        try CardDeletionCoordinator.restore(record, context: context)

        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<MemoryItem>()).first)
        XCTAssertEqual(restored.frontText, "ubiquitous")
        XCTAssertEqual(restored.tagPaths, ["语言/英语"])
        XCTAssertEqual(restored.reviewCount, 9, "Scheduling state must come back intact.")
        XCTAssertEqual(restored.lapseCount, 2)
        XCTAssertEqual(restored.scheduledDays, 12)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<ReviewEvent>()).count,
            2,
            "Review history is not reconstructible, so undo has to restore it."
        )

        XCTAssertEqual(try context.fetch(FetchDescriptor<ReviewEvent>()).compactMap(\.recallDelayRatio), [1.25])
        let restoredCapture = try XCTUnwrap(context.fetch(FetchDescriptor<InboxItem>()).first)
        XCTAssertEqual(restoredCapture.status, .converted)
        XCTAssertEqual(restoredCapture.convertedItemID, restored.id)
    }

    @MainActor
    func testBatchMutationOnlyRewritesCardsThatActuallyChange() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let tagged = MemoryItem(frontText: "a", backText: "A", tagPaths: ["语言/英语"], isFavorite: true)
        let untagged = MemoryItem(frontText: "b", backText: "B")
        context.insert(tagged)
        context.insert(untagged)
        try context.save()

        let mutation = CardBatchMutation(addTagPaths: ["语言/英语"], favorite: true)
        let taggedBefore = tagged.asDTO
        let untaggedBefore = untagged.asDTO

        XCTAssertEqual(
            mutation.applying(to: taggedBefore),
            taggedBefore,
            "A card already in the target state must not be rewritten, so updatedAt stays put."
        )
        let untaggedAfter = mutation.applying(to: untaggedBefore)
        XCTAssertNotEqual(untaggedAfter, untaggedBefore)
        XCTAssertEqual(untaggedAfter.tagPaths, ["语言/英语"])
        XCTAssertTrue(untaggedAfter.isFavorite)
    }

    @MainActor
    func testSettingsStoreDoesNotTouchTheKeychainDuringInit() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LingoVaultTests.settings"))
        defer { defaults.removePersistentDomain(forName: "LingoVaultTests.settings") }

        let store = SettingsStore(defaults: defaults)

        // Reading the keychain here blocks on securityd and can show a consent prompt,
        // which froze launch before any window existed.
        XCTAssertFalse(store.isAPIKeyLoaded)
        XCTAssertTrue(store.apiKey.isEmpty)
    }

    @MainActor
    func testSavingBeforeTheStoredKeyLoadsDoesNotClearIt() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LingoVaultTests.settings2"))
        defer { defaults.removePersistentDomain(forName: "LingoVaultTests.settings2") }

        let store = SettingsStore(defaults: defaults)
        store.model = "gpt-4.1-mini"
        XCTAssertFalse(store.isAPIKeyLoaded)

        // Must not throw and must not reach the keychain: an unloaded empty apiKey means
        // "not read yet", not "the user cleared it".
        XCTAssertNoThrow(try store.saveThrowing(defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "settings.ai.model"), "gpt-4.1-mini")
    }

    @MainActor
    func testStoredKeyLoadCannotOverrideAKeySavedWhileReadWasInFlight() {
        // A successful save clears apiKeyWasEdited, so the edit flag alone cannot
        // distinguish this case from a pristine load. The revision must still reject
        // the stale result captured before the save.
        XCTAssertFalse(
            SettingsStore.shouldAdoptLoadedAPIKey(
                loadRevision: 4,
                currentRevision: 5,
                wasEdited: false
            )
        )
        XCTAssertFalse(
            SettingsStore.shouldAdoptLoadedAPIKey(
                loadRevision: 5,
                currentRevision: 5,
                wasEdited: true
            )
        )
        XCTAssertTrue(
            SettingsStore.shouldAdoptLoadedAPIKey(
                loadRevision: 5,
                currentRevision: 5,
                wasEdited: false
            )
        )
    }

    @MainActor
    func testPlainHTTPIsAcceptedForLocalHostsAndRejectedForRemoteOnes() {
        // A self-hosted model server on the LAN is the whole reason http is allowed at
        // all; rejecting private ranges silently disabled every AI feature for those
        // users with no explanation.
        for host in ["localhost", "127.0.0.1", "192.168.1.42", "10.0.0.8", "172.16.5.1",
                     "mac-studio", "mac-studio.local", "::1"] {
            XCTAssertTrue(SettingsStore.isLocalHost(host), "\(host) should be reachable over http")
        }
        for host in ["api.openai.com", "8.8.8.8", "example.com", "172.32.0.1"] {
            XCTAssertFalse(SettingsStore.isLocalHost(host), "\(host) must require https")
        }
    }

    @MainActor
    func testRemoteHTTPEndpointReportsTheSchemeAsTheProblem() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LingoVaultTests.settings3"))
        defer { defaults.removePersistentDomain(forName: "LingoVaultTests.settings3") }

        let store = SettingsStore(defaults: defaults)
        store.baseURLText = "http://api.example.com/v1"
        store.model = "gpt-4.1-mini"
        store.apiKey = "sk-test"

        XCTAssertNil(store.configuration)
        XCTAssertEqual(
            store.configurationProblem,
            .insecureRemoteHost,
            "Reporting 'fields are empty' when all three are filled gives the user nothing to act on."
        )
    }

    @MainActor
    func testCalibrationLogsOnlyPreGradeCrossDayFlashcardObservations() throws {
        let container = try makeContainer(), context = container.mainContext
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let card = MemoryItem(frontText: "practice", backText: "answer")
        context.insert(card)
        func grade(_ mode: ExerciseMode, _ date: Date) throws {
            try ReviewPersistence.saveReview(item: card, mode: mode, rating: .good, isCorrect: true,
                                             responseText: nil, responseTime: nil, feedbackSummary: nil,
                                             context: context, now: date)
        }
        try grade(.flashcard, now)
        let firstS = try XCTUnwrap(card.stability)
        try grade(.flashcard, now.addingTimeInterval(3 * 86400))
        try grade(.flashcard, now.addingTimeInterval(3 * 86400 + 60))
        try grade(.typedRecall, now.addingTimeInterval(8 * 86400))
        let events = try context.fetch(FetchDescriptor<ReviewEvent>(sortBy: [SortDescriptor(\.createdAt)]))
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events.compactMap(\.recallDelayRatio).count, 1)
        XCTAssertEqual(try XCTUnwrap(events[1].recallDelayRatio), 3 / firstS, accuracy: 1e-9)
        XCTAssertEqual(card.reviewCount, 4)
    }

    func testReviewSchedulingUsesOnlySavedTuning() {
        let suite = "ReviewTuning-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let card = MemoryItemSnapshot(frontText: "a", backText: "b"), now = Date.now
        let base = ReviewTuning.schedule(card, .easy, now: now, defaults: defaults)
        XCTAssertEqual(base.scheduledDays, 8)
        defaults.set(95, forKey: ReviewTuning.targetKey)
        let shorter = ReviewTuning.schedule(card, .easy, now: now, defaults: defaults)
        XCTAssertLessThan(shorter.scheduledDays, base.scheduledDays)
        defaults.set(0.7, forKey: ReviewTuning.scaleKey)
        XCTAssertLessThan(ReviewTuning.schedule(card, .easy, now: now, defaults: defaults).scheduledDays, shorter.scheduledDays)
    }

    @MainActor
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            MemoryItem.self,
            InboxItem.self,
            ReviewEvent.self,
            StudySession.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

// Resolve the real SwiftUI tokens in both appearances. A light/dark swap on only
// one side of an ink pairing is almost invisible in a single-appearance review.
@MainActor
final class FolioAppearanceTests: XCTestCase {
    func testReadingAndActionInksHaveContrastAcrossAppearances() throws {
        for scheme in [ColorScheme.light, .dark] {
            let pairs: [(Color, Color)] = [
                (VaultPaper.ink, VaultPaper.sheet), (VaultPaper.onInk, VaultPaper.ink),
                (Folio.accent, Folio.wash), (Folio.accent, VaultPaper.canvas),
                (Folio.letter, Folio.cover), (Folio.coverInk, Folio.letter)
            ]
            for (foreground, background) in pairs {
                var values = EnvironmentValues()
                values.colorScheme = scheme
                func luminance(_ color: Color) -> Double {
                    let c = color.resolve(in: values)
                    return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
                }
                let x = luminance(foreground), y = luminance(background)
                XCTAssertGreaterThanOrEqual((max(x, y) + 0.05) / (min(x, y) + 0.05), 4.5, "Color scheme: \(scheme)")
            }
        }
    }
}
