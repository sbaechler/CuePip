import XCTest
@testable import LingoVaultCore

final class ImportExportServiceTests: XCTestCase {
    func testJSONRoundTripPreservesSchedulingFields() throws {
        let item = MemoryItemDTO(
            frontText: "take into account",
            backText: "考虑到",
            cardKind: .term,
            contentDomain: .language,
            frontLanguageCode: "en",
            backLanguageCode: "zh-Hans",
            contextText: "We need to take into account the risks.",
            notes: "商务场景",
            phonetic: nil,
            tagPaths: ["语言/英语/商务"],
            source: "reading",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            isFavorite: true,
            dueAt: Date(timeIntervalSince1970: 1_700_100_000),
            stability: 5.5,
            difficulty: 4.1,
            scheduledDays: 8,
            elapsedDays: 2,
            reviewCount: 6,
            lapseCount: 1,
            lastReviewedAt: Date(timeIntervalSince1970: 1_700_050_000)
        )

        let data = try ImportExportService().exportToJSON(items: [item])
        let decoded = try ImportExportService().importFromJSON(data)

        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].frontText, item.frontText)
        XCTAssertEqual(decoded[0].scheduledDays, 8)
        XCTAssertEqual(decoded[0].difficulty, 4.1)
        XCTAssertEqual(decoded[0].tagPaths, ["语言/英语/商务"])
    }

    func testCSVRoundTripPreservesEveryMemoryItemField() throws {
        let item = MemoryItemDTO(
            id: try XCTUnwrap(UUID(uuidString: "79D7938A-CC8B-4C9B-8425-91DF2FA4C8BD")),
            frontText: "  take, \"into\"\r\naccount  ",
            backText: "考虑到\n并纳入判断",
            cardKind: .term,
            contentDomain: .language,
            frontLanguageCode: "en-US",
            backLanguageCode: "zh-Hans",
            contextText: "  A quoted context, with detail.\r\nSecond line.  ",
            notes: "He said \"keep this\".\nReview tomorrow.",
            phonetic: "/teɪk ˈɪntuː əˈkaʊnt/",
            tagPaths: ["语言/短语;重点", "Quotes/\"yes\", indeed"],
            source: "web, selection",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000.125),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_123.875),
            isFavorite: true,
            dueAt: Date(timeIntervalSince1970: 1_700_100_000.25),
            stability: 5.5,
            difficulty: 4.125,
            scheduledDays: 8,
            elapsedDays: 2,
            reviewCount: 6,
            lapseCount: 1,
            lastReviewedAt: Date(timeIntervalSince1970: 1_700_050_000.5)
        )
        let itemWithEmptySource = MemoryItemDTO(
            id: try XCTUnwrap(UUID(uuidString: "B2A8FD71-19D7-49CB-922C-5ED0FE8B25A1")),
            frontText: "minimal",
            backText: "",
            source: "",
            createdAt: Date(timeIntervalSince1970: 1_700_000_200),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_300)
        )

        let service = ImportExportService()
        let csv = service.exportToCSV(items: [item, itemWithEmptySource])
        let decoded = try service.importFromCSV(csv)

        XCTAssertEqual(
            csv.components(separatedBy: "\n").first,
            "id,front_text,back_text,card_kind,content_domain,front_language_code,back_language_code,context_text,notes,phonetic,tag_paths,source,created_at,updated_at,is_favorite,due_at,stability,difficulty,scheduled_days,elapsed_days,review_count,lapse_count,last_reviewed_at"
        )
        XCTAssertEqual(decoded, [item, itemWithEmptySource])
    }

    func testCSVImportParsesQuotedCommasQuotesCRLFAndEmbeddedNewlines() throws {
        let csv = "front_text,back_text,context_text,notes\r\n"
            + "\"hello, \"\"world\"\"\",\"first line\r\nsecond line\",\"alpha\nbeta\",\"a \"\"quoted\"\" note\"\r\n"

        let items = try ImportExportService().importFromCSV(csv)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].frontText, "hello, \"world\"")
        XCTAssertEqual(items[0].backText, "first line\r\nsecond line")
        XCTAssertEqual(items[0].contextText, "alpha\nbeta")
        XCTAssertEqual(items[0].notes, "a \"quoted\" note")
    }

    func testCSVImportRejectsUnterminatedQuotedField() {
        let csv = "front_text,back_text\r\n\"unfinished,value"

        XCTAssertThrowsError(try ImportExportService().importFromCSV(csv)) { error in
            guard let importError = error as? ImportError, case .invalidFormat = importError else {
                return XCTFail("Expected ImportError.invalidFormat, got \(error)")
            }
        }
    }

    func testCSVImportAcceptsFlexibleHeaders() throws {
        let csv = """
        english,chinese,tags,source
        ubiquitous,无处不在的,语言/英语/GRE;高频,reading
        """

        let items = try ImportExportService().importFromCSV(csv)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].frontText, "ubiquitous")
        XCTAssertEqual(items[0].backText, "无处不在的")
        XCTAssertEqual(items[0].tagPaths, ["语言/英语/GRE", "高频"])
        XCTAssertEqual(items[0].source, "reading")
    }

    func testCSVImportAcceptsLegacyExportHeaderAndByteOrderMark() throws {
        let csv = "\u{FEFF}\"front_text\",back_text,card_kind,content_domain,tags,source,created_at,due_at,review_count,lapse_count\r\n"
            + "legacy,旧释义,term,language,语言/英语;高频,reading,2023-11-14T22:13:20Z,2023-11-16T02:00:00Z,7,2\r\n"

        let items = try ImportExportService().importFromCSV(csv)

        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(item.frontText, "legacy")
        XCTAssertEqual(item.backText, "旧释义")
        XCTAssertEqual(item.cardKind, .term)
        XCTAssertEqual(item.contentDomain, .language)
        XCTAssertEqual(item.tagPaths, ["语言/英语", "高频"])
        XCTAssertEqual(item.source, "reading")
        XCTAssertEqual(item.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(item.updatedAt, item.createdAt)
        XCTAssertEqual(item.dueAt, Date(timeIntervalSince1970: 1_700_100_000))
        XCTAssertEqual(item.reviewCount, 7)
        XCTAssertEqual(item.lapseCount, 2)
    }

    func testAnkiImportUsesTabSeparatedFrontAndBack() throws {
        let text = "front\tback\nubiquitous\t无处不在的"

        let items = try ImportExportService().importFromAnki(text)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].frontText, "ubiquitous")
        XCTAssertEqual(items[0].backText, "无处不在的")
    }

    func testAnkiImportHandlesQuotedMultiLineFieldsAndTagColumn() throws {
        let text = "ubiquitous\t\"line one\nline two\"\tGRE 高频\n# comment row\n"

        let items = try ImportExportService().importFromAnki(text)

        XCTAssertEqual(items.count, 1, "A quoted embedded newline must not become a second bogus card.")
        XCTAssertEqual(items[0].frontText, "ubiquitous")
        XCTAssertEqual(items[0].backText, "line one\nline two")
        XCTAssertEqual(items[0].tagPaths, ["GRE", "高频"])
    }

    func testAnkiImportKeepsOrdinaryQuotationMarksInsideAField() throws {
        // Anki's TSV is not RFC 4180. Under strict CSV rules this is a syntax error that
        // aborts the whole import and names no offending row.
        let text = "resilient\tadj. \"有韧性的\"\ncomposure\t镇定"

        let items = try ImportExportService().importFromAnki(text)

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].backText, "adj. \"有韧性的\"")
        XCTAssertEqual(items[1].frontText, "composure")
    }

    func testCSVImportStillRejectsABareQuoteMidField() {
        let text = "front_text,back_text\napple,a\"b"

        XCTAssertThrowsError(try ImportExportService().importFromCSV(text)) { error in
            XCTAssertEqual(error as? ImportError, .invalidFormat)
        }
    }

    func testCSVImportClampsNegativeSchedulingCounters() throws {
        let text = """
        front_text,back_text,review_count,lapse_count,scheduled_days,elapsed_days
        apple,苹果,-1,-2,-3,-4
        """

        let items = try ImportExportService().importFromCSV(text)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].reviewCount, 0)
        XCTAssertEqual(items[0].lapseCount, 0)
        XCTAssertEqual(items[0].scheduledDays, 0)
        XCTAssertEqual(items[0].elapsedDays, 0)
    }

    func testOverwriteKeepsLocalSchedulingWhenIncomingCarriesNone() {
        let localID = UUID()
        let due = Date(timeIntervalSince1970: 1_700_100_000)
        let created = Date(timeIntervalSince1970: 1_600_000_000)
        let existing = MemoryItemDTO(
            id: localID,
            frontText: "apple",
            backText: "老释义",
            createdAt: created,
            dueAt: due,
            stability: 7.5,
            difficulty: 4.2,
            scheduledDays: 12,
            elapsedDays: 3,
            reviewCount: 9,
            lapseCount: 2,
            lastReviewedAt: Date(timeIntervalSince1970: 1_700_050_000)
        )
        // A two-column sheet: every scheduling column is absent, so it decodes to defaults.
        let incoming = MemoryItemDTO(frontText: "apple", backText: "新释义")

        let result = ImportMergeService.merge(
            existing: [existing],
            incoming: [incoming],
            strategy: .overwrite
        )

        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.items.count, 1)
        let merged = result.items[0]
        XCTAssertEqual(merged.id, localID)
        XCTAssertEqual(merged.backText, "新释义", "Authored content must still be replaced.")
        XCTAssertEqual(merged.reviewCount, 9, "Review history must survive a content-only overwrite.")
        XCTAssertEqual(merged.lapseCount, 2)
        XCTAssertEqual(merged.scheduledDays, 12)
        XCTAssertEqual(merged.elapsedDays, 3)
        XCTAssertEqual(merged.stability, 7.5)
        XCTAssertEqual(merged.difficulty, 4.2)
        XCTAssertEqual(merged.dueAt, due)
        XCTAssertEqual(merged.createdAt, created, "createdAt must not jump to the import date.")
    }

    func testOverwriteCountsDuplicateIncomingFrontTextAsSkipped() {
        let existing = MemoryItemDTO(frontText: "apple", backText: "老释义")
        let incoming = [
            MemoryItemDTO(frontText: "apple", backText: "苹果A"),
            MemoryItemDTO(frontText: "apple", backText: "苹果B"),
        ]

        let result = ImportMergeService.merge(
            existing: [existing],
            incoming: incoming,
            strategy: .overwrite
        )

        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items[0].backText, "苹果A", "First incoming row wins.")
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.skipped, 1, "The discarded duplicate must be reported, not counted as an update.")
        XCTAssertEqual(result.created, 0)
    }

    func testOverwriteKeepsFirstNewIncomingFrontAndSkipsLaterDuplicate() {
        let incoming = [
            MemoryItemDTO(frontText: "new card", backText: "首条释义"),
            MemoryItemDTO(frontText: "  NEW   CARD ", backText: "重复释义"),
        ]

        let result = ImportMergeService.merge(
            existing: [],
            incoming: incoming,
            strategy: .overwrite
        )

        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items[0].backText, "首条释义", "First incoming row wins for a new prompt.")
        XCTAssertEqual(result.created, 1)
        XCTAssertEqual(result.updated, 0)
        XCTAssertEqual(result.skipped, 1, "Later duplicate rows must be reported as skipped.")
    }

    func testMergeUsesTheSamePromptNormalizationAsInboxConversion() {
        let existing = MemoryItemDTO(frontText: "  Café   au lait ", backText: "咖啡")
        let incoming = MemoryItemDTO(frontText: "cafe au lait", backText: "coffee")

        let result = ImportMergeService.merge(
            existing: [existing],
            incoming: [incoming],
            strategy: .skipExisting
        )

        XCTAssertEqual(result.created, 0)
        XCTAssertEqual(result.updated, 0)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.items, [existing])
    }

    func testMergeSkipExistingKeepsOriginalAndReportsSkipped() {
        let existing = [
            MemoryItemDTO(frontText: "ubiquitous", backText: "老释义")
        ]
        let incoming = [
            MemoryItemDTO(frontText: "ubiquitous", backText: "新释义"),
            MemoryItemDTO(frontText: "consider", backText: "考虑")
        ]

        let result = ImportMergeService.merge(
            existing: existing,
            incoming: incoming,
            strategy: .skipExisting
        )

        XCTAssertEqual(result.items.count, 2)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.created, 1)
        XCTAssertEqual(result.updated, 0)
        XCTAssertEqual(
            result.items.first(where: { $0.frontText == "ubiquitous" })?.backText,
            "老释义"
        )
    }

    func testMergeKeepBothAssignsFreshIdentifierForDuplicateItem() {
        let sharedID = UUID()
        let existing = [
            MemoryItemDTO(id: sharedID, frontText: "ubiquitous", backText: "老释义")
        ]
        let incoming = [
            MemoryItemDTO(id: sharedID, frontText: "ubiquitous", backText: "新释义")
        ]

        let result = ImportMergeService.merge(
            existing: existing,
            incoming: incoming,
            strategy: .keepBoth
        )

        XCTAssertEqual(result.items.count, 2)
        XCTAssertEqual(Set(result.items.map(\.id)).count, 2)
        XCTAssertEqual(result.created, 1)
    }

    func testMergeOverwritePreservesLocalIdentifierAndReplacesAllContent() throws {
        let localID = try XCTUnwrap(UUID(uuidString: "D9D647A7-C117-46A9-8799-F6192C50D8EC"))
        let incomingID = try XCTUnwrap(UUID(uuidString: "0F7256B5-814F-4E51-B6D5-90C687BE3D7D"))
        let existing = MemoryItemDTO(
            id: localID,
            frontText: "  Ubiquitous ",
            backText: "老释义",
            frontLanguageCode: "en",
            source: "manual",
            reviewCount: 9
        )
        let incoming = MemoryItemDTO(
            id: incomingID,
            frontText: "ubiquitous",
            backText: "无处不在的",
            cardKind: .term,
            contentDomain: .language,
            frontLanguageCode: "en",
            backLanguageCode: "zh-Hans",
            contextText: "Mobile phones are ubiquitous.",
            notes: "正式用语",
            phonetic: "/juːˈbɪkwɪtəs/",
            tagPaths: ["语言/英语/GRE"],
            source: "reading",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            isFavorite: true,
            dueAt: Date(timeIntervalSince1970: 1_700_100_000),
            stability: 4.5,
            difficulty: 6.25,
            scheduledDays: 12,
            elapsedDays: 3,
            reviewCount: 4,
            lapseCount: 1,
            lastReviewedAt: Date(timeIntervalSince1970: 1_700_050_000)
        )

        let result = ImportMergeService.merge(
            existing: [existing],
            incoming: [incoming],
            strategy: .overwrite
        )

        var expected = incoming
        expected.id = localID
        XCTAssertEqual(result.items, [expected])
        XCTAssertEqual(result.created, 0)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.skipped, 0)
    }

    func testMergeKeepsIdentifiersUniqueAcrossLargeCollisionSet() {
        let sharedID = UUID()
        let existing = MemoryItemDTO(id: sharedID, frontText: "existing", backText: "old")
        let incoming = (0..<1_000).map { index in
            MemoryItemDTO(id: sharedID, frontText: "new-\(index)", backText: "value-\(index)")
        }

        let result = ImportMergeService.merge(
            existing: [existing],
            incoming: incoming,
            strategy: .keepBoth
        )

        XCTAssertEqual(result.items.count, 1_001)
        XCTAssertEqual(result.created, 1_000)
        XCTAssertEqual(Set(result.items.map(\.id)).count, 1_001)
    }
}
