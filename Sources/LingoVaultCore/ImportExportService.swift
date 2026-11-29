import Foundation

public enum ImportStrategy: String, Codable, CaseIterable, Sendable {
    case skipExisting
    case overwrite
    case keepBoth
}

public struct ImportMergeResult: Equatable, Sendable {
    public var items: [MemoryItemDTO]
    public var created: Int
    public var updated: Int
    public var skipped: Int

    public init(items: [MemoryItemDTO], created: Int, updated: Int, skipped: Int) {
        self.items = items
        self.created = created
        self.updated = updated
        self.skipped = skipped
    }
}

public enum ImportError: LocalizedError {
    case emptyFile
    case missingFrontTextColumn
    case invalidFormat
    case unsupportedTextEncoding

    public var errorDescription: String? {
        switch self {
        case .emptyFile: "文件为空"
        case .missingFrontTextColumn: "找不到正面内容列"
        case .invalidFormat: "文件格式无法识别"
        case .unsupportedTextEncoding: "文件不是 UTF-8 编码，请另存为 UTF-8 后重试"
        }
    }
}

extension MemoryItemDTO {
    /// Whether this record actually carries review scheduling, as opposed to having
    /// decoded every scheduling column to its default because the source did not
    /// contain them (a two-column sheet, an Anki export).
    public var carriesSchedulingState: Bool {
        reviewCount > 0
            || lapseCount > 0
            || scheduledDays > 0
            || elapsedDays > 0
            || dueAt != nil
            || stability != nil
            || difficulty != nil
            || lastReviewedAt != nil
    }
}

/// The single definition of what `.overwrite` means, shared by the merge preview and
/// the SwiftData write so the counts the user approves are the counts they get.
public enum ImportOverwritePolicy {
    /// Replaces authored content while keeping the local identity and — when the
    /// incoming record carries no scheduling of its own — the local review history.
    /// Content-only imports must not silently reset a deck to "new".
    public static func merging(
        incoming: MemoryItemDTO,
        onto existing: MemoryItemDTO
    ) -> MemoryItemDTO {
        var merged = incoming
        merged.id = existing.id
        guard !incoming.carriesSchedulingState else { return merged }

        merged.createdAt = existing.createdAt
        merged.dueAt = existing.dueAt
        merged.stability = existing.stability
        merged.difficulty = existing.difficulty
        merged.scheduledDays = existing.scheduledDays
        merged.elapsedDays = existing.elapsedDays
        merged.reviewCount = existing.reviewCount
        merged.lapseCount = existing.lapseCount
        merged.lastReviewedAt = existing.lastReviewedAt
        // Word lists synthesize an import timestamp. Re-importing the same content
        // must not turn that timestamp alone into a promised or actual update.
        var contentComparison = merged
        contentComparison.updatedAt = existing.updatedAt
        return contentComparison == existing ? existing : merged
    }
}

public struct ImportExportService: Sendable {
    private static let csvHeaders = [
        "id",
        "front_text",
        "back_text",
        "card_kind",
        "content_domain",
        "front_language_code",
        "back_language_code",
        "context_text",
        "notes",
        "phonetic",
        "tag_paths",
        "source",
        "created_at",
        "updated_at",
        "is_favorite",
        "due_at",
        "stability",
        "difficulty",
        "scheduled_days",
        "elapsed_days",
        "review_count",
        "lapse_count",
        "last_reviewed_at",
    ]

    public init() {}

    public func exportToJSON(items: [MemoryItemDTO]) throws -> Data {
        let package = ExportPackage(itemCount: items.count, items: items)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(package)
    }

    public func importFromJSON(_ data: Data) throws -> [MemoryItemDTO] {
        try WorkspaceCodec.readJSON(data).rows.cards
    }

    public func exportToCSV(items: [MemoryItemDTO]) -> String {
        let formatter = makeDateFormatter(includingFractionalSeconds: true)
        let tagEncoder = JSONEncoder()
        let rows = items.map { item in
            [
                item.id.uuidString,
                item.frontText,
                item.backText,
                item.cardKind.rawValue,
                item.contentDomain.rawValue,
                item.frontLanguageCode ?? "",
                item.backLanguageCode ?? "",
                item.contextText ?? "",
                item.notes ?? "",
                item.phonetic ?? "",
                encodeTagPaths(item.tagPaths, using: tagEncoder),
                item.source,
                formatter.string(from: item.createdAt),
                formatter.string(from: item.updatedAt),
                String(item.isFavorite),
                item.dueAt.map(formatter.string(from:)) ?? "",
                item.stability.map { String($0) } ?? "",
                item.difficulty.map { String($0) } ?? "",
                String(item.scheduledDays),
                String(item.elapsedDays),
                String(item.reviewCount),
                String(item.lapseCount),
                item.lastReviewedAt.map(formatter.string(from:)) ?? "",
            ]
            .map(csvEscape)
            .joined(separator: ",")
        }
        return ([Self.csvHeaders.joined(separator: ",")] + rows).joined(separator: "\n")
    }

    public func importFromCSV(_ text: String) throws -> [MemoryItemDTO] {
        try readCSV(text).rows.cards
    }

    /// Only explicit, valid UUIDs make a CSV an identity-preserving card export.
    public func readCSV(_ text: String) throws -> LearningFile {
        let records = try parseCSV(text)
        guard let headerRecordIndex = records.firstIndex(where: { !isBlankRecord($0) }) else {
            throw ImportError.emptyFile
        }

        let headers = records[headerRecordIndex].enumerated().map { index, header in
            normalizeHeader(header, removeByteOrderMark: index == 0)
        }
        guard let frontIndex = headers.firstIndex(where: isFrontHeader) else {
            throw ImportError.missingFrontTextColumn
        }
        let backIndex = headers.firstIndex(where: isBackHeader)
        var headerIndices: [String: Int] = [:]
        for (index, header) in headers.enumerated() where headerIndices[header] == nil {
            headerIndices[header] = index
        }

        let fractionalDateFormatter = makeDateFormatter(includingFractionalSeconds: true)
        let legacyDateFormatter = makeDateFormatter(includingFractionalSeconds: false)
        let tagDecoder = JSONDecoder()

        let idIndex = headerIndices["id"] ?? headerIndices["uuid"]
        var identified = 0
        let cards: [MemoryItemDTO] = try records.dropFirst(headerRecordIndex + 1).compactMap { columns in
            guard columns.indices.contains(frontIndex) else { return nil }

            let frontText = columns[frontIndex]
            guard !frontText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

            if let idIndex, columns.indices.contains(idIndex) {
                let raw = columns[idIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    guard UUID(uuidString: raw) != nil else { throw ImportError.invalidFormat }
                    identified += 1
                }
            }
            let backText = backIndex.flatMap { columns.indices.contains($0) ? columns[$0] : nil } ?? ""
            let cardKind = normalizedValue(
                for: ["card_kind", "type", "kind"],
                headerIndices: headerIndices,
                columns: columns
            )
                .flatMap(CardKind.init(rawValue:))
                ?? .term
            let contentDomain = normalizedValue(
                for: ["content_domain", "domain"],
                headerIndices: headerIndices,
                columns: columns
            )
                .flatMap(ContentDomain.init(rawValue:))
                ?? .mixed
            let createdAt = parseDate(
                value(for: ["created_at"], headerIndices: headerIndices, columns: columns),
                fractionalFormatter: fractionalDateFormatter,
                legacyFormatter: legacyDateFormatter
            ) ?? Date()
            let updatedAt = parseDate(
                value(for: ["updated_at"], headerIndices: headerIndices, columns: columns),
                fractionalFormatter: fractionalDateFormatter,
                legacyFormatter: legacyDateFormatter
            ) ?? createdAt

            return MemoryItemDTO(
                id: normalizedValue(for: ["id", "uuid"], headerIndices: headerIndices, columns: columns)
                    .flatMap(UUID.init(uuidString:)) ?? UUID(),
                frontText: frontText,
                backText: backText,
                cardKind: cardKind,
                contentDomain: contentDomain,
                frontLanguageCode: value(
                    for: ["front_language_code", "front_lang"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                backLanguageCode: value(
                    for: ["back_language_code", "back_lang"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                contextText: value(
                    for: ["context_text", "context", "example"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                notes: value(
                    for: ["notes", "note", "remark"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                phonetic: value(
                    for: ["phonetic", "ipa"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                tagPaths: parseTagPaths(
                    value(
                        for: ["tag_paths", "tags", "tag", "labels", "标签"],
                        headerIndices: headerIndices,
                        columns: columns
                    ),
                    using: tagDecoder
                ),
                source: rawValue(for: ["source"], headerIndices: headerIndices, columns: columns) ?? "manual",
                createdAt: createdAt,
                updatedAt: updatedAt,
                isFavorite: parseBool(
                    normalizedValue(
                        for: ["is_favorite", "favorite"],
                        headerIndices: headerIndices,
                        columns: columns
                    )
                ) ?? false,
                dueAt: parseDate(
                    value(for: ["due_at"], headerIndices: headerIndices, columns: columns),
                    fractionalFormatter: fractionalDateFormatter,
                    legacyFormatter: legacyDateFormatter
                ),
                stability: normalizedValue(
                    for: ["stability"],
                    headerIndices: headerIndices,
                    columns: columns
                ).flatMap(Double.init),
                difficulty: normalizedValue(
                    for: ["difficulty"],
                    headerIndices: headerIndices,
                    columns: columns
                ).flatMap(Double.init),
                // Clamped at ingest: a negative counter would be queued as a new card
                // by FlashcardQueueBuilder while the header counters ignored it.
                scheduledDays: nonNegativeInteger(
                    for: ["scheduled_days"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                elapsedDays: nonNegativeInteger(
                    for: ["elapsed_days"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                reviewCount: nonNegativeInteger(
                    for: ["review_count"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                lapseCount: nonNegativeInteger(
                    for: ["lapse_count"],
                    headerIndices: headerIndices,
                    columns: columns
                ),
                lastReviewedAt: parseDate(
                    value(for: ["last_reviewed_at"], headerIndices: headerIndices, columns: columns),
                    fractionalFormatter: fractionalDateFormatter,
                    legacyFormatter: legacyDateFormatter
                )
            )
        }
        guard identified > 0 else { return .wordlist(cards) }
        guard identified == cards.count else { throw ImportError.invalidFormat }
        try WorkspaceCodec.unique(cards.map(\.id))
        return .nativeCards(cards, .milliseconds)
    }

    public func importFromAnki(_ text: String) throws -> [MemoryItemDTO] {
        // Anki's export is tab-separated but otherwise uses the same quoting rules as
        // CSV, so reuse the real parser. Splitting on raw newlines would cut a quoted
        // multi-line field in half and turn its tail into a bogus extra card.
        let records = try parseDelimited(text, delimiter: ankiFieldDelimiter, toleratesBareQuotes: true)
        guard !records.isEmpty else { throw ImportError.emptyFile }

        let body = records.first.map { first in
            first.count >= 2
                && first[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "front"
                && first[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "back"
                ? Array(records.dropFirst())
                : records
        } ?? records

        return body.compactMap { columns in
            guard columns.count >= 2 else { return nil }
            let front = columns[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let back = columns[1].trimmingCharacters(in: .whitespacesAndNewlines)
            // Anki writes directives and comments as leading-"#" rows.
            guard !front.isEmpty, !front.hasPrefix("#") else { return nil }
            let tagPaths = columns.count >= 3 ? parseAnkiTags(columns[2]) : []
            return MemoryItemDTO(
                frontText: front,
                backText: back,
                cardKind: .term,
                contentDomain: .mixed,
                tagPaths: tagPaths,
                source: "anki"
            )
        }
    }

    /// Anki separates a note's tags with spaces, unlike the app's own `;`-joined column.
    private func parseAnkiTags(_ value: String) -> [String] {
        value
            .split(whereSeparator: { $0.isWhitespace || $0 == ";" })
            .map { TagPath.normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    private func csvEscape(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private func encodeTagPaths(_ tagPaths: [String], using encoder: JSONEncoder) -> String {
        guard
            let data = try? encoder.encode(tagPaths),
            let value = String(data: data, encoding: .utf8)
        else {
            return "[]"
        }
        return value
    }

    private var csvFieldDelimiter: Unicode.Scalar { "," }
    private var ankiFieldDelimiter: Unicode.Scalar { "\t" }

    private func parseCSV(_ text: String) throws -> [[String]] {
        try parseDelimited(text, delimiter: csvFieldDelimiter, toleratesBareQuotes: false)
    }

    /// `toleratesBareQuotes` keeps quoting for fields that genuinely open with `"` — so a
    /// quoted multi-line Anki field still parses — while treating a quote that appears
    /// mid-field as ordinary data.
    ///
    /// Anki's tab-separated export is not RFC 4180: a field may contain an everyday
    /// quotation mark (`adj. "有韧性的"`), which under strict CSV rules is a syntax error
    /// that aborts the entire import and names no offending row.
    private func parseDelimited(
        _ text: String,
        delimiter: Unicode.Scalar,
        toleratesBareQuotes: Bool
    ) throws -> [[String]] {
        enum State {
            case unquoted
            case quoted
            case afterClosingQuote
        }

        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var state = State.unquoted
        var skipLineFeed = false
        var endedWithRecordSeparator = false
        var isFirstScalar = true

        func finishField() {
            record.append(field)
            field.removeAll(keepingCapacity: true)
        }

        func finishRecord() {
            finishField()
            records.append(record)
            record.removeAll(keepingCapacity: true)
        }

        for scalar in text.unicodeScalars {
            if isFirstScalar {
                isFirstScalar = false
                if scalar.value == 0xFEFF {
                    continue
                }
            }

            if skipLineFeed {
                skipLineFeed = false
                if scalar.value == 10 {
                    continue
                }
            }

            switch state {
            case .quoted:
                if scalar.value == 34 {
                    state = .afterClosingQuote
                } else {
                    field.unicodeScalars.append(scalar)
                }
                endedWithRecordSeparator = false

            case .afterClosingQuote:
                switch scalar.value {
                case 34:
                    field.unicodeScalars.append(scalar)
                    state = .quoted
                    endedWithRecordSeparator = false
                // Must precede the whitespace case below: in a TSV the delimiter
                // *is* a tab, and swallowing it would merge two fields into one.
                case delimiter.value:
                    finishField()
                    state = .unquoted
                    endedWithRecordSeparator = false
                case 10:
                    finishRecord()
                    state = .unquoted
                    endedWithRecordSeparator = true
                case 13:
                    finishRecord()
                    state = .unquoted
                    skipLineFeed = true
                    endedWithRecordSeparator = true
                case 9, 32:
                    continue
                default:
                    guard toleratesBareQuotes else { throw ImportError.invalidFormat }
                    field.unicodeScalars.append(scalar)
                    state = .unquoted
                    endedWithRecordSeparator = false
                }

            case .unquoted:
                switch scalar.value {
                case delimiter.value:
                    finishField()
                    endedWithRecordSeparator = false
                case 10:
                    finishRecord()
                    endedWithRecordSeparator = true
                case 13:
                    finishRecord()
                    skipLineFeed = true
                    endedWithRecordSeparator = true
                case 34:
                    if field.isEmpty {
                        state = .quoted
                    } else if toleratesBareQuotes {
                        field.unicodeScalars.append(scalar)
                    } else {
                        throw ImportError.invalidFormat
                    }
                    endedWithRecordSeparator = false
                default:
                    field.unicodeScalars.append(scalar)
                    endedWithRecordSeparator = false
                }
            }
        }

        guard state != .quoted else { throw ImportError.invalidFormat }
        if !text.isEmpty, !endedWithRecordSeparator {
            finishRecord()
        }
        return records
    }

    private func isBlankRecord(_ record: [String]) -> Bool {
        record.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func normalizeHeader(_ header: String, removeByteOrderMark: Bool) -> String {
        var normalized = header
        if removeByteOrderMark, normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func rawValue(
        for candidates: [String],
        headerIndices: [String: Int],
        columns: [String]
    ) -> String? {
        for candidate in candidates {
            guard let index = headerIndices[candidate], columns.indices.contains(index) else { continue }
            return columns[index]
        }
        return nil
    }

    private func value(
        for candidates: [String],
        headerIndices: [String: Int],
        columns: [String]
    ) -> String? {
        guard let raw = rawValue(for: candidates, headerIndices: headerIndices, columns: columns) else {
            return nil
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : raw
    }

    private func normalizedValue(
        for candidates: [String],
        headerIndices: [String: Int],
        columns: [String]
    ) -> String? {
        value(for: candidates, headerIndices: headerIndices, columns: columns)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func nonNegativeInteger(
        for candidates: [String],
        headerIndices: [String: Int],
        columns: [String]
    ) -> Int {
        let parsed = normalizedValue(for: candidates, headerIndices: headerIndices, columns: columns)
            .flatMap(Int.init) ?? 0
        return max(0, parsed)
    }

    private func parseTagPaths(_ value: String?, using decoder: JSONDecoder) -> [String] {
        guard let value else { return [] }

        if
            let data = value.data(using: .utf8),
            let decoded = try? decoder.decode([String].self, from: data)
        {
            return decoded.map(TagPath.normalize).filter { !$0.isEmpty }
        }

        return value
            .split(separator: ";")
            .map { TagPath.normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    private func parseBool(_ value: String?) -> Bool? {
        switch value?.lowercased() {
        case "true", "1", "yes", "y": true
        case "false", "0", "no", "n": false
        default: nil
        }
    }

    private func makeDateFormatter(includingFractionalSeconds: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if includingFractionalSeconds {
            formatter.formatOptions.insert(.withFractionalSeconds)
        }
        return formatter
    }

    private func parseDate(
        _ value: String?,
        fractionalFormatter: ISO8601DateFormatter,
        legacyFormatter: ISO8601DateFormatter
    ) -> Date? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return fractionalFormatter.date(from: normalized) ?? legacyFormatter.date(from: normalized)
    }

    private func isFrontHeader(_ header: String) -> Bool {
        ["front_text", "front", "content", "word", "english", "question", "term", "正面", "单词", "词条", "単語", "表"].contains(header)
    }

    private func isBackHeader(_ header: String) -> Bool {
        ["back_text", "back", "meaning", "definition", "chinese", "answer", "中文", "背面", "释义", "解释", "意味", "裏"].contains(header)
    }
}

public enum ImportMergeService {
    public static func merge(
        existing: [MemoryItemDTO],
        incoming: [MemoryItemDTO],
        strategy: ImportStrategy
    ) -> ImportMergeResult {
        var merged = existing
        var usedIDs = Set(existing.map(\.id))
        var firstIndexByKey: [String: Int] = [:]
        firstIndexByKey.reserveCapacity(existing.count + incoming.count)
        for (index, item) in existing.enumerated() {
            let key = normalizedKey(for: item)
            guard !key.isEmpty else { continue }
            if firstIndexByKey[key] == nil {
                firstIndexByKey[key] = index
            }
        }

        var created = 0
        var updated = 0
        var skipped = 0
        var overwrittenKeys: Set<String> = []

        for item in incoming {
            let key = normalizedKey(for: item)
            // Blank prompts are invalid as a duplicate key, but keeping them as
            // independent rows preserves the import service's historical behaviour and
            // avoids treating every malformed row as the same card.
            if key.isEmpty {
                merged.append(itemWithUniqueID(item, avoiding: &usedIDs))
                created += 1
                continue
            }
            if let index = firstIndexByKey[key] {
                switch strategy {
                case .skipExisting:
                    skipped += 1
                case .overwrite:
                    // Two incoming rows can share a front text. Only the first can
                    // win; report the rest as skipped rather than counting writes
                    // that are immediately discarded.
                    guard overwrittenKeys.insert(key).inserted else {
                        skipped += 1
                        continue
                    }
                    let replacement = ImportOverwritePolicy.merging(incoming: item, onto: merged[index])
                    if replacement == merged[index] { skipped += 1 }
                    else { merged[index] = replacement; updated += 1 }
                case .keepBoth:
                    merged.append(itemWithUniqueID(item, avoiding: &usedIDs))
                    created += 1
                }
            } else {
                firstIndexByKey[key] = merged.count
                merged.append(itemWithUniqueID(item, avoiding: &usedIDs))
                created += 1
                // In overwrite mode the first incoming row wins even when the
                // local collection has no matching card yet. Mark the key as
                // handled so later duplicate rows are reported as skipped
                // rather than replacing the newly-created row.
                if strategy == .overwrite {
                    overwrittenKeys.insert(key)
                }
            }
        }

        return ImportMergeResult(items: merged, created: created, updated: updated, skipped: skipped)
    }

    private static func normalizedKey(for item: MemoryItemDTO) -> String {
        let front = CardDuplicateMatcher.normalizedFront(item.frontText)
        guard !front.isEmpty else { return "" }
        let scope = StudyIndex.classify(tags: item.tagPaths, language: item.frontLanguageCode, domain: item.contentDomain)
        let language = item.frontLanguageCode?.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").first
        let category = scope.0 == .all ? "unclassified/" + String(language ?? "") : scope.0.rawValue
        return category + "/" + scope.1.rawValue + ":" + front
    }

    private static func itemWithUniqueID(
        _ item: MemoryItemDTO,
        avoiding existingIDs: inout Set<UUID>
    ) -> MemoryItemDTO {
        var copy = item
        while existingIDs.contains(copy.id) {
            copy.id = UUID()
        }
        existingIDs.insert(copy.id)
        return copy
    }
}
