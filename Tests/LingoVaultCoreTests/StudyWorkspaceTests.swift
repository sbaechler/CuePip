import XCTest
@testable import LingoVaultCore

final class StudyWorkspaceTests: XCTestCase {
    func testExplicitClassificationSurvivesLanguageAndTagChanges() {
        let tags = StudyIndex.tags(["Study/english/vocabulary", "JLPT/N3"], track: .japanese, kind: .grammar)
        XCTAssertEqual(tags, ["JLPT/N3", "Study/japanese/grammar"])
        let result = StudyIndex.classify(tags: tags, language: "en-US", domain: .knowledge)
        XCTAssertEqual(result.0, .japanese); XCTAssertEqual(result.1, .grammar)
    }
    func testLegacyCardsAndUnclassifiedDecks() {
        XCTAssertEqual(StudyIndex.classify(tags: [], language: "ja_JP", domain: .mixed).0, .japanese)
        XCTAssertEqual(StudyIndex.classify(tags: ["语言/英语/语法"], language: nil, domain: .language).1, .grammar)
        XCTAssertEqual(StudyIndex.classify(tags: [], language: nil, domain: .mixed).0, .all)
        XCTAssertEqual(StudyIndex.classify(tags: [], language: "en", domain: .knowledge).0, .everyday)
    }
    func testChapterChunkingKeepsAllTextIncludingUnicode() {
        let text = String(repeating: "英語と日本語。Café👨‍👩‍👧‍👦！", count: 300)
        let chunks = ArticlePipeline.chunks(text, limit: 31)
        XCTAssertTrue(chunks.count > 1); XCTAssertTrue(chunks.allSatisfy { $0.count <= 31 })
        XCTAssertEqual(chunks.joined(), text)
        XCTAssertEqual(ArticlePipeline.chunks("  \n"), [])
        XCTAssertEqual(ArticlePipeline.chunks("abc", limit: 1), ["a","b","c"])
    }
    func testDuplicateKeysAreCollectionSpecificAndNormalized() {
        XCTAssertEqual(ArticlePipeline.key(" CAFÉ ", track: .english), ArticlePipeline.key("cafe\u{301}", track: .english))
        XCTAssertNotEqual(ArticlePipeline.key("A", track: .english), ArticlePipeline.key("A", track: .japanese))
    }
    func testBilingualDictionaryColumns() throws {
        let parser = ImportExportService()
        for header in ["正面,背面", "単語,意味"] {
            let cards = try parser.importFromCSV(header + "\nまなぶ,学习")
            XCTAssertEqual(cards.first?.frontText, "まなぶ"); XCTAssertEqual(cards.first?.backText, "学习")
        }
    }
}

extension StudyWorkspaceTests {
    func testNameOnlyCreatesARealTagCollectionRatherThanAnAliasOfAll() {
        let lens = StudyLens(name:" 科研 ")
        XCTAssertEqual(lens.tag,"科研"); XCTAssertEqual(lens.kind,.all)
        XCTAssertEqual(StudyLens(name:"JLPT",track:.japanese,kind:.grammar).tag,"")
    }
}
