import Foundation
import XCTest
@testable import LingoVault

@MainActor final class DeskWorkflowFixTests: XCTestCase {
    func testReviewNavigationUsesExactlyTheDashboardTagCollectionAndKind() throws {
        let name = "tests.scope." + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let state = AppState(defaults: defaults)
        state.saveView(StudyLens(name: "Course", track: .english, kind: .grammar, tag: "Class/A"))
        let included = MemoryItem(frontText: "Subject", tagPaths: ["Study/english/grammar", "Class/A", "Lesson/2/part1"])
        let excluded = [MemoryItem(tagPaths: ["Study/english/grammar", "Class/A", "Lesson/1"]),
                        MemoryItem(tagPaths: ["Study/japanese/grammar", "Class/A", "Lesson/2"]),
                        MemoryItem(tagPaths: ["Study/english/vocabulary", "Class/A", "Lesson/2"]),
                        MemoryItem(tagPaths: ["Study/english/grammar", "Class/B", "Lesson/2"])]
        state.selectedTagPaths = ["Lesson/2", "Class/A"]; state.tagMatchMode = .all
        let matching = ([included] + excluded).filter(state.reviewScopeFilter())
        XCTAssertEqual(matching.map(\.id), [included.id])
        let queue = FlashcardQueueBuilder.makeQueue(from: matching.map(\.snapshot), selectedTagPaths: [], matchMode: .any)
        XCTAssertEqual(queue.map(\.id), [included.id])
        state.selectedTagPaths = ["Lesson/3"]
        XCTAssertTrue(([included] + excluded).filter(state.reviewScopeFilter()).isEmpty)
    }

    func testFailedProbeUsesOnlyDraftAndDoesNotPersistOtherSettings() async throws {
        let name = "tests.ai-draft." + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(25, forKey:"settings.review.dailyGoal")
        defaults.set("saved", forKey:"settings.ai.model")
        let saved = SettingsStore(defaults: defaults)
        var draft = AICredentialsDraft(store: saved)
        draft.baseURLText = "http://127.0.0.1:9876/v1"
        draft.model = "preview"; draft.apiKey = "fixture"; draft.customHeadersText = "X-Client: local"
        let request = ConnectionTestDraft(provider: .api, credentials: draft, preference: .init(effort: .high))
        var called = false
        do {
            _ = try await request.test { backend in
                called = true
                guard case let .api(config) = backend else { XCTFail("not an API probe"); return "" }
                XCTAssertEqual(config.model, "preview"); XCTAssertEqual(config.reasoningEffort, "high")
                XCTAssertEqual(config.customHeaders["X-Client"], "local")
                throw URLError(.cannotConnectToHost)
            }
            XCTFail("Transport failed")
        } catch { XCTAssertTrue(called) }
        XCTAssertEqual(saved.model, "saved"); XCTAssertEqual(saved.apiKey, "")
        XCTAssertEqual(defaults.string(forKey:"settings.ai.model"), "saved")
        XCTAssertEqual(defaults.integer(forKey:"settings.review.dailyGoal"), 25)
        draft.baseURLText = "http://example.org"
        do {
            _ = try await ConnectionTestDraft(provider: .api, credentials: draft, preference: .init())
                .test { _ in XCTFail("Invalid network address must not be used"); return "" }
            XCTFail("Invalid configuration accepted")
        } catch {}
    }
}
