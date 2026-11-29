import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText, .plainText]

    var data: Data
    var contentType: UTType

    init(data: Data = Data(), contentType: UTType = .json) {
        self.data = data
        self.contentType = contentType
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        contentType = configuration.contentType
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

enum ImportCoordinator {
    static func loadData(from url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try Data(contentsOf: url)
    }

    static func parseItems(from url: URL) throws -> [MemoryItemDTO] {
        let file = try readLearningFile(from: url)
        guard !file.isWorkspace else { throw StudioError(UI("完整学习备份请在设置的数据页恢复，以保留复习历史和视图。")) }
        return file.rows.cards
    }

    static func readLearningFile(from url: URL) throws -> LearningFile {
        let data = try loadData(from: url)
        let service = ImportExportService()
        switch url.pathExtension.lowercased() {
        case "json": return try WorkspaceCodec.readJSON(data)
        case "csv": return try service.readCSV(decodeUTF8(data))
        case "txt", "tsv": return .wordlist(try service.importFromAnki(decodeUTF8(data)))
        default: throw ImportError.invalidFormat
        }
    }

    /// Strict on purpose. `String(decoding:as:UTF8.self)` substitutes U+FFFD for every
    /// invalid byte, so a GB18030 or Big5 export would import as replacement characters
    /// and permanently overwrite good cards without ever reporting a problem.
    private static func decodeUTF8(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else {
            throw ImportError.unsupportedTextEncoding
        }
        return text
    }

    @MainActor
    static func applyImport(
        dtos: [MemoryItemDTO],
        strategy: ImportStrategy,
        context: ModelContext
    ) throws -> ImportMergeResult {
        guard !context.hasChanges else { throw WorkspaceArchiveError.dirty }
        let local = try context.fetch(FetchDescriptor<MemoryItem>(sortBy: [SortDescriptor(\.id)]))
        try WorkspaceCodec.unique(local.map(\.id))
        let result = ImportMergeService.merge(existing: local.map(\.asDTO), incoming: dtos, strategy: strategy)
        let indexed = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        try context.transaction {
            for dto in result.items {
                if let item = indexed[dto.id] {
                    if item.asDTO != dto { item.apply(dto: dto) }
                } else { context.insert(MemoryItem(from: dto)) }
            }
        }
        return result
    }
}

extension MemoryItem {
    convenience init(from dto: MemoryItemDTO) {
        self.init(
            id: dto.id,
            frontText: dto.frontText,
            backText: dto.backText,
            cardKind: dto.cardKind,
            contentDomain: dto.contentDomain,
            frontLanguageCode: dto.frontLanguageCode,
            backLanguageCode: dto.backLanguageCode,
            contextText: dto.contextText,
            notes: dto.notes,
            phonetic: dto.phonetic,
            tagPaths: dto.tagPaths,
            source: dto.source,
            isFavorite: dto.isFavorite,
            createdAt: dto.createdAt,
            updatedAt: dto.updatedAt,
            dueAt: dto.dueAt,
            stability: dto.stability,
            difficulty: dto.difficulty,
            scheduledDays: dto.scheduledDays,
            elapsedDays: dto.elapsedDays,
            reviewCount: dto.reviewCount,
            lapseCount: dto.lapseCount,
            lastReviewedAt: dto.lastReviewedAt
        )
    }
}
