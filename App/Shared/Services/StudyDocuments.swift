import AppKit
import PDFKit
import SwiftData
import UniformTypeIdentifiers

struct StudySource: Sendable {
    let name: String
    let text: String
}
enum LoadedStudyDocument: Sendable {
    case article(StudySource)
    case dictionary([MemoryItemDTO])
}

enum StudyDocuments {
    static let suffixes = ["pdf", "txt", "md", "rtf", "docx", "csv", "tsv", "json"]
    static let types = suffixes.compactMap { UTType(filenameExtension: $0) }
    static let maxCharacters = 1_200_000
    static func load(_ url: URL) throws -> LoadedStudyDocument {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, info.isRegularFile == true, (info.fileSize ?? Int.max) <= 32_000_000 else { throw StudioError(UI("请选择小于 32 MB 的普通文件。")) }
        let ext = url.pathExtension.lowercased(), text: String
        guard suffixes.contains(ext) else { throw StudioError(UI("不支持此文件类型。")) }
        switch ext {
        case "csv", "json", "tsv":
            return .dictionary(try ImportCoordinator.parseItems(from: url))
        case "pdf":
            guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount <= 1500 else { throw StudioError(UI("PDF 已加密、损坏或超过 1500 页。")) }
            var body = ""
            for page in 0..<pdf.pageCount {
                try Task.checkCancellation()
                body += (pdf.page(at: page)?.string ?? "") + "\n\n"
                guard body.utf8.count <= maxCharacters * 4 else { throw StudioError(UI("文件太长，请分章节导入。")) }
            }
            text = body
        case "rtf", "docx":
            text = try NSAttributedString(url: url, options: [.documentType: ext == "rtf" ? NSAttributedString.DocumentType.rtf : .officeOpenXML], documentAttributes: nil).string
        default:
            text = try String(contentsOf: url, encoding: .utf8)
            if ext == "txt" {
                let lines = text.split(whereSeparator: \.isNewline)
                if !lines.isEmpty && lines.allSatisfy({ $0.contains("\t") || $0.hasPrefix("#") }) {
                    return .dictionary(try ImportExportService().importFromAnki(text))
                }
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StudioError(UI("没有可提取的文字；扫描版 PDF 请先做 OCR。")) }
        guard trimmed.count <= maxCharacters else { throw StudioError(UI("文件太长，请分章节导入。")) }
        return .article(.init(name: url.lastPathComponent, text: trimmed))
    }
}

@MainActor
enum StudioCommit {
    static func apply(_ drafts: [ProposedCard], in context: ModelContext, lens: StudyLens? = nil, preview: Bool = false) throws -> (inserted: Int, skipped: Int) {
        guard !context.hasChanges else { throw StudioError(UI("请先保存当前编辑，再导入。")) }
        let existing = try context.fetch(FetchDescriptor<MemoryItem>())
        var keys = Set(existing.map { item in
            let track = StudyIndex.classify(tags: item.tagPaths, language: item.frontLanguageCode, domain: item.contentDomain).0
            return ArticlePipeline.key(item.frontText, track: track)
        })
        var added = 0, skipped = 0
        for draft in drafts where draft.included {
            let front = draft.front.trimmingCharacters(in: .whitespacesAndNewlines)
            let back = draft.back.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !front.isEmpty, !back.isEmpty, draft.track != .all, keys.insert(ArticlePipeline.key(front, track: draft.track)).inserted else { skipped += 1; continue }
            let topic = TagPath.normalize(draft.topic)
            let original = draft.dictionaryEntry
            var otherTags = original?.tagPaths.filter { !$0.lowercased().hasPrefix("study/") } ?? []
            if !otherTags.isEmpty { otherTags.removeFirst() } // edited in the topic field
            if !topic.isEmpty, !topic.lowercased().hasPrefix("study/"), !otherTags.contains(topic) { otherTags.append(topic) }
            if let lens, !lens.tag.isEmpty, (lens.track == .all || lens.track == draft.track), !otherTags.contains(lens.tag) { otherTags.append(lens.tag) }
            let tags = StudyIndex.tags(otherTags, track: draft.track, kind: draft.kind)
            added += 1
            if preview { continue }
            context.insert(MemoryItem(frontText: front, backText: back,
                cardKind: original?.cardKind ?? (draft.track == .everyday || draft.kind == .grammar ? .qa : .term),
                contentDomain: draft.track == .everyday ? .knowledge : .language,
                frontLanguageCode: draft.track.language ?? original?.frontLanguageCode,
                backLanguageCode: original?.backLanguageCode, contextText: original?.contextText,
                notes: original?.notes, phonetic: original?.phonetic, tagPaths: tags, source: draft.source,
                isFavorite: original?.isFavorite ?? false))
        }
        if preview || added == 0 { return (added, skipped) }
        do { try context.save() } catch { context.rollback(); throw error }
        return (added, skipped)
    }
}
