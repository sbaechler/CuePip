import Foundation

public enum InboxItemStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case converted
    case ignored

    public var displayName: String {
        switch self {
        case .pending: "待整理"
        case .converted: "已转卡"
        case .ignored: "已忽略"
        }
    }
}

public enum CardTemplate: String, Codable, CaseIterable, Identifiable, Sendable {
    case vocabulary
    case phrase
    case sentence
    case questionAnswer
    case knowledge

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vocabulary: "词汇"
        case .phrase: "短语"
        case .sentence: "句子"
        case .questionAnswer: "问答"
        case .knowledge: "零散知识"
        }
    }

    public var systemImage: String {
        switch self {
        case .vocabulary: "character.book.closed"
        case .phrase: "text.quote"
        case .sentence: "text.alignleft"
        case .questionAnswer: "questionmark.bubble"
        case .knowledge: "lightbulb"
        }
    }

    public var cardKind: CardKind {
        switch self {
        case .questionAnswer: .qa
        case .knowledge: .freeform
        case .vocabulary, .phrase, .sentence: .term
        }
    }

    public var contentDomain: ContentDomain {
        switch self {
        case .vocabulary, .phrase, .sentence: .language
        case .questionAnswer, .knowledge: .knowledge
        }
    }

    public static func infer(from text: String) -> CardTemplate {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = SmartCaptureParser.parse(trimmed)
        if parsed.cardKind == .qa || trimmed.hasSuffix("?") || trimmed.hasSuffix("？") {
            return .questionAnswer
        }
        let containsLatin = trimmed.range(of: "[A-Za-z]", options: .regularExpression) != nil
        let containsHan = trimmed.range(of: "\\p{Han}", options: .regularExpression) != nil
        let hasSentenceTerminator = trimmed.range(of: "[。！？；]", options: .regularExpression) != nil
        if containsHan, !containsLatin, hasSentenceTerminator {
            return .knowledge
        }
        guard parsed.contentDomain == .language else { return .knowledge }

        let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        let wordCount = firstLine.split(whereSeparator: \.isWhitespace).count
        if wordCount <= 1 { return .vocabulary }
        if wordCount <= 5, !firstLine.contains("。"), !firstLine.contains(".") { return .phrase }
        return .sentence
    }
}

public struct InboxItemSnapshot: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var rawText: String
    public var status: InboxItemStatus
    public var suggestedTemplate: CardTemplate
    public var suggestedTagPaths: [String]
    public var sourceTitle: String?
    public var sourceURL: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var convertedItemID: UUID?

    public init(
        id: UUID = UUID(),
        rawText: String,
        status: InboxItemStatus = .pending,
        suggestedTemplate: CardTemplate? = nil,
        suggestedTagPaths: [String] = [],
        sourceTitle: String? = nil,
        sourceURL: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        convertedItemID: UUID? = nil
    ) {
        self.id = id
        self.rawText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.status = status
        self.suggestedTemplate = suggestedTemplate ?? CardTemplate.infer(from: rawText)
        self.suggestedTagPaths = Array(Set(suggestedTagPaths.map(TagPath.normalize).filter { !$0.isEmpty })).sorted()
        self.sourceTitle = sourceTitle?.nilIfBlank
        self.sourceURL = sourceURL?.nilIfBlank
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.convertedItemID = convertedItemID
    }
}

/// Finds cards that represent the same prompt before a capture is converted.
///
/// Inbox captures are intentionally cheap to create, so duplicates are expected (for
/// example, the same article may be pasted twice). Conversion is the point at which a
/// duplicate becomes costly: it creates a second scheduling history and makes the
/// review queue ambiguous. Keep the matching rule in Core so import and UI conversion
/// paths cannot quietly drift apart.
public enum CardDuplicateMatcher {
    /// A stable comparison key for a card's prompt. Case and diacritic differences are
    /// ignored, and runs of whitespace collapse to one space. Punctuation is retained:
    /// "what?" and "what" can be intentionally different prompts.
    public static func normalizedFront(_ text: String) -> String {
        let collapsed = text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: nil
        ).lowercased()
    }

    /// Returns the first matching card in the caller's stable ordering.
    public static func firstMatch(
        for item: MemoryItemDTO,
        in existing: [MemoryItemSnapshot]
    ) -> MemoryItemSnapshot? {
        firstMatch(frontText: item.frontText, in: existing)
    }

    /// Returns the first matching card in the caller's stable ordering.
    public static func firstMatch(
        frontText: String,
        in existing: [MemoryItemSnapshot]
    ) -> MemoryItemSnapshot? {
        let key = normalizedFront(frontText)
        guard !key.isEmpty else { return nil }
        return existing.first { normalizedFront($0.frontText) == key }
    }
}


/// One index for persisted cards and newly reserved fronts in the same batch.
/// Never overwrite the first spelling: the duplicate notice must match firstMatch.
public struct CardFrontIndex {
    private var firstByKey: [String: String] = [:]

    public init(_ fronts: some Sequence<String>) {
        for front in fronts { _ = reserve(front) }
    }

    /// Returns the first original spelling if occupied; otherwise reserves the new front.
    @discardableResult public mutating func reserve(_ front: String) -> String? {
        let key = CardDuplicateMatcher.normalizedFront(front)
        guard !key.isEmpty else { return nil }
        if let existing = firstByKey[key] { return existing }
        firstByKey[key] = front
        return nil
    }
}

public enum InboxCardConverter {
    private static func contextCandidate(
        template: CardTemplate,
        parsed: SmartCaptureResult
    ) -> String? {
        guard template == .sentence else { return nil }
        let front = parsed.frontText.trimmingCharacters(in: .whitespacesAndNewlines)
        let back = parsed.backText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !front.isEmpty, !back.isEmpty, back != front else { return nil }
        guard back.localizedCaseInsensitiveContains(front) else { return nil }
        return back
    }

    public static func makeCard(
        from inboxItem: InboxItemSnapshot,
        template: CardTemplate? = nil,
        now: Date = .now
    ) -> MemoryItemDTO? {
        let parsed = SmartCaptureParser.parse(inboxItem.rawText)
        guard !parsed.frontText.isEmpty else { return nil }
        let resolvedTemplate = template ?? inboxItem.suggestedTemplate
        let source = inboxItem.sourceURL ?? inboxItem.sourceTitle ?? "inbox"

        // Context is only adopted when it demonstrably *contains* the front text, i.e. it
        // really is an example sentence for the prompt. The back text of a bilingual
        // capture is the translation — that is the answer, and the review views render
        // context next to the prompt, so copying it there would show the answer before
        // the user attempts the card.
        let contextText = contextCandidate(template: resolvedTemplate, parsed: parsed)

        return MemoryItemDTO(
            frontText: parsed.frontText,
            backText: parsed.backText,
            cardKind: resolvedTemplate.cardKind,
            contentDomain: resolvedTemplate.contentDomain,
            contextText: contextText,
            tagPaths: inboxItem.suggestedTagPaths,
            source: source,
            createdAt: now,
            updatedAt: now
        )
    }
}

public struct CardBatchMutation: Equatable, Sendable {
    public var addTagPaths: [String]
    public var removeTagPaths: [String]
    public var template: CardTemplate?
    public var favorite: Bool?

    public init(
        addTagPaths: [String] = [],
        removeTagPaths: [String] = [],
        template: CardTemplate? = nil,
        favorite: Bool? = nil
    ) {
        self.addTagPaths = addTagPaths
        self.removeTagPaths = removeTagPaths
        self.template = template
        self.favorite = favorite
    }

    public func applying(to item: MemoryItemDTO, now: Date = .now) -> MemoryItemDTO {
        var updated = item
        let removed = Set(removeTagPaths.map(TagPath.normalize))
        let retained = item.tagPaths.map(TagPath.normalize).filter { !removed.contains($0) }
        updated.tagPaths = Array(Set(retained + addTagPaths.map(TagPath.normalize)).filter { !$0.isEmpty }).sorted()
        if let template {
            updated.cardKind = template.cardKind
            updated.contentDomain = template.contentDomain
        }
        if let favorite { updated.isFavorite = favorite }
        if updated != item { updated.updatedAt = now }
        return updated
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
