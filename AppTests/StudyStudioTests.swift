import XCTest
import SwiftData
import AppKit
@testable import LingoVault

private final class CardStubProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let rows = [
            ["front":"〜ながら", "back":"同时做两件事", "track":"japanese", "kind":"grammar", "topic":"N4"],
            ["front":"ながい", "back":"长", "track":"japanese", "kind":"vocabulary", "topic":"N5"],
            ["front":"while", "back":"当……时", "track":"english", "kind":"grammar", "topic":"Time"]
        ]
        let inner = try! JSONSerialization.data(withJSONObject: ["cards":rows])
        let data = try! JSONSerialization.data(withJSONObject: ["choices":[["message":["content":String(decoding: inner, as: UTF8.self)]]]])
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class StudyStudioTests: XCTestCase {
    @MainActor
    func testStudyingJapaneseGrammarRejectsOutOfScopeModelResults() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CardStubProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let service = AIService(session: session)
        let cards = try await service.extract("sample", source:"lesson", track:.japanese, kind:.grammar, language:"zh-Hans",
            backend:.api(.init(baseURL: URL(string:"https://fixture.invalid/v1")!, apiKey:"fixture", model:"offline")))
        XCTAssertEqual(cards.map(\.front), ["〜ながら"]); XCTAssertEqual(cards.first?.source, "lesson")
    }

    @MainActor
    func testCommitIsSelectiveRepeatableAndKeepsDictionaryNotes() throws {
        let schema = Schema([MemoryItem.self, InboxItem.self, ReviewEvent.self, StudySession.self])
        let db = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema:schema, isStoredInMemoryOnly: true)])
        let ctx = db.mainContext
        var j = ProposedCard(front:"  A ",back:"answer", track:.japanese, kind:.grammar, topic:"N4", source:"test.tsv")
        j.dictionaryEntry = MemoryItemDTO(frontText:"A", backText:"answer", notes:"remember", tagPaths:["old", "context"])
        var off = j; off.front = "ignored"; off.included = false
        var e = j; e.track = .english
        let first = try StudioCommit.apply([j,off,e,j], in:ctx); XCTAssertEqual(first.inserted,2); XCTAssertEqual(first.skipped,1)
        XCTAssertEqual(try StudioCommit.apply([j,e], in:ctx).inserted,0)
        let cards = try ctx.fetch(FetchDescriptor<MemoryItem>())
        XCTAssertEqual(cards.count,2)
        let japanese = try XCTUnwrap(cards.first { $0.frontLanguageCode == "ja" })
        XCTAssertEqual(Set(japanese.tagPaths), ["N4", "context", "Study/japanese/grammar"])
        XCTAssertEqual(japanese.notes,"remember"); XCTAssertEqual(japanese.source,"test.tsv")
    }

    func testTextAndDeckParsingRemainLocal() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let article = dir.appendingPathComponent("lesson.md"), deck = dir.appendingPathComponent("words.tsv")
        try "まなぶ。".write(to:article, atomically:true, encoding:.utf8)
        try "front\tback\nまなぶ\t学习".write(to:deck, atomically:true, encoding:.utf8)
        guard case let .article(s) = try StudyDocuments.load(article), case let .dictionary(cards) = try StudyDocuments.load(deck) else { return XCTFail("Wrong file route") }
        XCTAssertEqual(s.text,"まなぶ。"); XCTAssertEqual(cards.first?.backText,"学习")
    }

    @MainActor
    func testNativeServiceSelectorAndAppLanguages() {
        XCTAssertTrue(StudyServices.shared.responds(to:NSSelectorFromString("collectStudyMaterial:userData:error:")))
        XCTAssertEqual(L10n.key("制卡工作室", language:.english), "Card Studio")
        XCTAssertEqual(L10n.key("制卡工作室", language:.japanese), "カードスタジオ")
        XCTAssertEqual(L10n.key("制卡工作室", language:.chinese), "制卡工作室")
        XCTAssertEqual(UI("literal \("{1}") — \("ok")"),"literal {1} — ok")
    }

    @MainActor
    func testCLIBridgesReadStdinAndExtractFinalAnswerWithoutNetwork() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        for p in [AIProvider.codex,.claude,.agy] {
            let script = dir.appendingPathComponent(p.rawValue)
            let body = switch p {
            case .codex: #"while [ "$#" -gt 0 ]; do if [ "$1" = "-o" ]; then cat > "$2"; exit 0; fi; shift; done; exit 1"#
            case .claude: #"cat"#
            case .agy: #"grep -q '"event":"user"' && echo '{"event":"result","result":{"status":"SUCCESS","response":"answer"}}'"#
            case .api: ""
            }
            try ("#!/bin/sh\n" + body + "\n").write(to:script, atomically:true, encoding:.utf8)
            try FileManager.default.setAttributes([.posixPermissions:0o700], ofItemAtPath:script.path)
            let value = try await LocalCLI.generate(provider:p, prompt:"answer", executableOverride:script)
            XCTAssertEqual(value.trimmingCharacters(in:.whitespacesAndNewlines), "answer")
        }
    }
}

extension StudyStudioTests {
    func testBulkClassifiesOnlySelectedUnassignedAndNavigatesMissingFields() throws {
        let dictionary = try ImportExportService().importFromCSV("front,back\n" + (0..<500).map { "word\($0),answer" }.joined(separator: "\n"))
        let cards = dictionary.map { entry in
            let (track, kind) = StudyIndex.classify(tags: entry.tagPaths, language: entry.frontLanguageCode, domain: entry.contentDomain)
            return ProposedCard(front: entry.frontText, back: entry.backText, track: track, kind: kind, topic: "", source: "table")
        }
        var draft = StudioExtractionDraft<Int>()
        draft.begin(1, dictionary: cards, track: .all, kind: .all)
        XCTAssertEqual(draft.selected, 500); XCTAssertEqual(draft.unclassified, 500); XCTAssertFalse(draft.canSave)
        var off = draft.cards[2]; off.included = false; draft.update(off, at: 2)
        var edited = draft.cards[17]; edited.back = " "; edited.topic = "My notes"; draft.update(edited, at: 17)
        var classified = draft.cards[19]; classified.track = .english; classified.kind = .grammar; draft.update(classified, at: 19)
        draft.classifySelectedUnassigned(as: .japanese, kind: .grammar)
        XCTAssertEqual(draft.selected, 499); XCTAssertEqual(draft.unclassified, 0); XCTAssertEqual(draft.missingText, 1)
        XCTAssertEqual(draft.cards[2], off); XCTAssertEqual(draft.cards[19], classified)
        XCTAssertEqual(draft.cards[17].topic, "My notes"); XCTAssertEqual(draft.cards[17].kind, .grammar)
        XCTAssertEqual(draft.nextProblem(after: nil), edited.id); XCTAssertEqual(draft.nextProblem(after: edited.id), edited.id)
        var repaired = draft.cards[17]; repaired.back = "OK"; draft.update(repaired, at: 17)
        XCTAssertTrue(draft.canSave); XCTAssertNil(draft.nextProblem(after: nil))
        draft.selectAll(false); XCTAssertFalse(draft.canSave); XCTAssertEqual(draft.selected, 0)
    }

    func testRetryStartsAtFirstUnfinishedSegmentAndDoesNotClobberManualEdits() {
        func card(_ front: String) -> ProposedCard {
            ProposedCard(front: front, back: "answer", track: .english, kind: .vocabulary, topic: "", source: "chapter")
        }
        var draft = StudioExtractionDraft<String>()
        draft.begin("v1", dictionary: [], track: .all, kind: .all)
        XCTAssertTrue(draft.accept([card("first")], segment: 0, for: "v1"))
        XCTAssertTrue(draft.accept([], segment: 1, for: "v1")) // Empty is still a paid, completed segment.
        // Simulate failure before segment 2 commits, then inspect/edit and retry.
        var edited = draft.cards[0]; edited.front = "reworded"; edited.included = false; draft.update(edited, at: 0)
        draft.begin("v1", dictionary: [], track: .all, kind: .all)
        XCTAssertEqual(draft.completed, 2)
        XCTAssertFalse(draft.accept([card("late")], segment: 1, for: "v1"))
        XCTAssertTrue(draft.accept([card("first"), card("second")], segment: 2, for: "v1"))
        XCTAssertEqual(draft.cards.map(\.front), ["reworded", "second"])
        XCTAssertFalse(draft.cards[0].included)
        draft.begin("new-model-or-material", dictionary: [], track: .all, kind: .all)
        XCTAssertEqual(draft.completed, 0); XCTAssertTrue(draft.cards.isEmpty)
        XCTAssertFalse(draft.accept([card("stale")], segment: 0, for: "v1"))
    }

    func testMaterialPlanLimitsCombinedSizeAndPreservesSource() throws {
        let sources = [StudySource(name: "chapter", text: "日本語日本語")]
        let parts = try StudioMaterialPlan.prepare(sources, paste: "abc", pasteName: "paste", maximum: 9, chunkSize: 3)
        XCTAssertEqual(parts.map(\.name), ["chapter","chapter","paste"])
        XCTAssertEqual(parts.map(\.text), ["日本語","日本語","abc"])
        XCTAssertThrowsError(try StudioMaterialPlan.prepare(sources, paste: "abcd", pasteName: "paste", maximum: 9))
        XCTAssertEqual(try StudioMaterialPlan.prepare([], paste: "\n", pasteName: "paste", maximum: 9), [])
    }
}

extension StudyStudioTests {
    @MainActor func testWorkerResumesWithoutSendingAcknowledgedOrStaleSegments() async throws {
        let parts = ["A","B","C"].map { StudioPart(name: "test", text: $0) }
        var draft = StudioExtractionDraft<Int>()
        draft.begin(1, dictionary: [], track: .all, kind: .all)
        var sent = [String]()
        func pass(_ fail: Bool) async throws {
            try await StudioMaterialPlan.run(parts, from: draft.completed, current: { true }, progress: { _ in },
                extract: { p in
                    sent.append(p.text)
                    if fail && p.text == "C" { throw URLError(.timedOut) }
                    return []
                }, accept: { i, rows in draft.accept(rows, segment: i, for: 1) })
        }
        do { try await pass(true); XCTFail("Expected failure") } catch is URLError {}
        XCTAssertEqual(draft.completed, 2)
        try await pass(false)
        XCTAssertEqual(sent, ["A","B","C","C"])
        var current = true
        do {
            try await StudioMaterialPlan.run(parts, from: 2, current: { current }, progress: { _ in },
                extract: { _ in current = false; return [] },
                accept: { _, _ in XCTFail("Stale result accepted"); return true })
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
