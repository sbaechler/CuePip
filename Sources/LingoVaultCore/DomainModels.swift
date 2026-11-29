import Foundation

public enum CardKind: String, Codable, CaseIterable, Sendable {
    case term
    case qa
    case cloze
    case freeform

    public var displayName: String {
        switch self {
        case .term: "术语"
        case .qa: "问答"
        case .cloze: "填空"
        case .freeform: "自由卡片"
        }
    }
}

public enum ContentDomain: String, Codable, CaseIterable, Sendable {
    case language
    case knowledge
    case mixed

    public var displayName: String {
        switch self {
        case .language: "语言"
        case .knowledge: "学科"
        case .mixed: "混合"
        }
    }
}

public enum ExerciseMode: String, Codable, CaseIterable, Sendable {
    case flashcard
    case typedRecall
    case contextFill
    case dictation
    case freeResponse

    public var displayName: String {
        switch self {
        case .flashcard: "闪卡"
        case .typedRecall: "输入回忆"
        case .contextFill: "上下文填空"
        case .dictation: "听写"
        case .freeResponse: "自由表达"
        }
    }
}

public enum TagMatchMode: String, Codable, CaseIterable, Sendable {
    case any
    case all
}

public enum FlashcardRating: Int, Codable, CaseIterable, Sendable {
    case again = 1
    case hard = 2
    case good = 3
    case easy = 4

    public var displayName: String {
        switch self {
        case .again: "重来"
        case .hard: "困难"
        case .good: "记住"
        case .easy: "轻松"
        }
    }
}

public struct MemoryItemSnapshot: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var frontText: String
    public var backText: String
    public var cardKind: CardKind
    public var contentDomain: ContentDomain
    public var frontLanguageCode: String?
    public var backLanguageCode: String?
    public var contextText: String?
    public var notes: String?
    public var phonetic: String?
    public var tagPaths: [String]
    public var source: String
    public var isFavorite: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var dueAt: Date?
    public var stability: Double?
    public var difficulty: Double?
    public var scheduledDays: Int
    public var elapsedDays: Int
    public var reviewCount: Int
    public var lapseCount: Int
    public var lastReviewedAt: Date?

    public init(
        id: UUID = UUID(),
        frontText: String,
        backText: String,
        cardKind: CardKind = .term,
        contentDomain: ContentDomain = .mixed,
        frontLanguageCode: String? = nil,
        backLanguageCode: String? = nil,
        contextText: String? = nil,
        notes: String? = nil,
        phonetic: String? = nil,
        tagPaths: [String] = [],
        source: String = "manual",
        isFavorite: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        dueAt: Date? = nil,
        stability: Double? = nil,
        difficulty: Double? = nil,
        scheduledDays: Int = 0,
        elapsedDays: Int = 0,
        reviewCount: Int = 0,
        lapseCount: Int = 0,
        lastReviewedAt: Date? = nil
    ) {
        self.id = id
        self.frontText = frontText
        self.backText = backText
        self.cardKind = cardKind
        self.contentDomain = contentDomain
        self.frontLanguageCode = frontLanguageCode
        self.backLanguageCode = backLanguageCode
        self.contextText = contextText
        self.notes = notes
        self.phonetic = phonetic
        self.tagPaths = tagPaths.map(TagPath.normalize).filter { !$0.isEmpty }
        self.source = source
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.dueAt = dueAt
        self.stability = stability
        self.difficulty = difficulty
        self.scheduledDays = scheduledDays
        self.elapsedDays = elapsedDays
        self.reviewCount = reviewCount
        self.lapseCount = lapseCount
        self.lastReviewedAt = lastReviewedAt
    }
}

public struct ReviewEventSnapshot: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var itemID: UUID
    public var exerciseMode: ExerciseMode
    public var rating: FlashcardRating?
    public var recallDelayRatio: Double?
    public var isCorrect: Bool
    public var responseText: String?
    public var responseTime: TimeInterval?
    public var aiFeedbackSummary: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        itemID: UUID,
        exerciseMode: ExerciseMode,
        rating: FlashcardRating? = nil,
        recallDelayRatio: Double? = nil,
        isCorrect: Bool = false,
        responseText: String? = nil,
        responseTime: TimeInterval? = nil,
        aiFeedbackSummary: String? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.itemID = itemID
        self.exerciseMode = exerciseMode
        self.rating = rating
        self.recallDelayRatio = recallDelayRatio
        self.isCorrect = isCorrect
        self.responseText = responseText
        self.responseTime = responseTime
        self.aiFeedbackSummary = aiFeedbackSummary
        self.createdAt = createdAt
    }
}

public struct MemoryItemDTO: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var frontText: String
    public var backText: String
    public var cardKind: CardKind
    public var contentDomain: ContentDomain
    public var frontLanguageCode: String?
    public var backLanguageCode: String?
    public var contextText: String?
    public var notes: String?
    public var phonetic: String?
    public var tagPaths: [String]
    public var source: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isFavorite: Bool
    public var dueAt: Date?
    public var stability: Double?
    public var difficulty: Double?
    public var scheduledDays: Int
    public var elapsedDays: Int
    public var reviewCount: Int
    public var lapseCount: Int
    public var lastReviewedAt: Date?

    public init(
        id: UUID = UUID(),
        frontText: String,
        backText: String,
        cardKind: CardKind = .term,
        contentDomain: ContentDomain = .mixed,
        frontLanguageCode: String? = nil,
        backLanguageCode: String? = nil,
        contextText: String? = nil,
        notes: String? = nil,
        phonetic: String? = nil,
        tagPaths: [String] = [],
        source: String = "manual",
        createdAt: Date = .now,
        updatedAt: Date = .now,
        isFavorite: Bool = false,
        dueAt: Date? = nil,
        stability: Double? = nil,
        difficulty: Double? = nil,
        scheduledDays: Int = 0,
        elapsedDays: Int = 0,
        reviewCount: Int = 0,
        lapseCount: Int = 0,
        lastReviewedAt: Date? = nil
    ) {
        self.id = id
        self.frontText = frontText
        self.backText = backText
        self.cardKind = cardKind
        self.contentDomain = contentDomain
        self.frontLanguageCode = frontLanguageCode
        self.backLanguageCode = backLanguageCode
        self.contextText = contextText
        self.notes = notes
        self.phonetic = phonetic
        self.tagPaths = tagPaths.map(TagPath.normalize).filter { !$0.isEmpty }
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isFavorite = isFavorite
        self.dueAt = dueAt
        self.stability = stability
        self.difficulty = difficulty
        self.scheduledDays = scheduledDays
        self.elapsedDays = elapsedDays
        self.reviewCount = reviewCount
        self.lapseCount = lapseCount
        self.lastReviewedAt = lastReviewedAt
    }
}

public struct ExportPackage: Codable, Equatable, Sendable {
    public var appVersion: String
    public var exportDate: Date
    public var itemCount: Int
    public var items: [MemoryItemDTO]

    public init(
        appVersion: String = "1.0",
        exportDate: Date = .now,
        itemCount: Int,
        items: [MemoryItemDTO]
    ) {
        self.appVersion = appVersion
        self.exportDate = exportDate
        self.itemCount = itemCount
        self.items = items
    }
}
