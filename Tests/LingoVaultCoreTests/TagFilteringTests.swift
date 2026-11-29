import XCTest
@testable import LingoVaultCore

final class TagFilteringTests: XCTestCase {
    func testAnyModeMatchesNestedPath() {
        let items = [
            MemoryItemSnapshot(
                frontText: "ubiquitous",
                backText: "无处不在",
                cardKind: .term,
                contentDomain: .language,
                tagPaths: ["语言/英语/IELTS"]
            ),
            MemoryItemSnapshot(
                frontText: "Cold War",
                backText: "冷战",
                cardKind: .qa,
                contentDomain: .knowledge,
                tagPaths: ["学科/历史/现代史"]
            ),
        ]

        let filtered = TagFilter.filter(
            items,
            selectedTagPaths: ["语言/英语"],
            matchMode: .any
        )

        XCTAssertEqual(filtered.map(\.frontText), ["ubiquitous"])
    }

    func testAllModeRequiresAllSelectedTagsToBePresent() {
        let items = [
            MemoryItemSnapshot(
                frontText: "Item A",
                backText: "A",
                cardKind: .term,
                contentDomain: .mixed,
                tagPaths: ["语言/英语/IELTS", "场景/商务"]
            ),
            MemoryItemSnapshot(
                frontText: "Item B",
                backText: "B",
                cardKind: .term,
                contentDomain: .mixed,
                tagPaths: ["语言/英语/IELTS"]
            ),
        ]

        let filtered = TagFilter.filter(
            items,
            selectedTagPaths: ["语言/英语", "场景/商务"],
            matchMode: .all
        )

        XCTAssertEqual(filtered.map(\.frontText), ["Item A"])
    }

    func testTreeBuildIncludesIntermediateNodes() {
        let tree = TagTreeBuilder.build(from: [
            "语言/英语/IELTS",
            "语言/英语/商务",
            "学科/历史/现代史",
        ])

        XCTAssertEqual(tree.count, 2)
        XCTAssertEqual(tree.first?.path, "学科")
        XCTAssertEqual(tree.last?.children.first?.children.map(\.path), ["语言/英语/IELTS", "语言/英语/商务"])
    }
}
