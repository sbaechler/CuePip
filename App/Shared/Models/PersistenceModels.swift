import Foundation
import SwiftData

@Model
final class MemoryItem: Identifiable {
    var id: UUID
    var frontText: String
    var backText: String
    var cardKindRaw: String
    var contentDomainRaw: String
    var frontLanguageCode: String?
    var backLanguageCode: String?
    var contextText: String?
    var notes: String?
    var phonetic: String?
    var tagPaths: [String]
    var source: String
    var isFavorite: Bool
    var createdAt: Date
    var updatedAt: Date
    var dueAt: Date?
    var stability: Double?
    var difficulty: Double?
    var scheduledDays: Int
    var elapsedDays: Int
    var reviewCount: Int
    var lapseCount: Int
    var lastReviewedAt: Date?

    init(
        id: UUID = UUID(),
        frontText: String = "",
        backText: String = "",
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
        self.cardKindRaw = cardKind.rawValue
        self.contentDomainRaw = contentDomain.rawValue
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

    var cardKind: CardKind {
        get { CardKind(rawValue: cardKindRaw) ?? .term }
        set { cardKindRaw = newValue.rawValue }
    }

    var contentDomain: ContentDomain {
        get { ContentDomain(rawValue: contentDomainRaw) ?? .mixed }
        set { contentDomainRaw = newValue.rawValue }
    }

    var normalizedTags: [String] {
        tagPaths.map(TagPath.normalize).filter { !$0.isEmpty }
    }

    var isNewCard: Bool {
        reviewCount <= 0
    }

    var isDue: Bool {
        reviewCount > 0 && (dueAt == nil || dueAt.map { $0 <= .now } == true)
    }

    var snapshot: MemoryItemSnapshot {
        MemoryItemSnapshot(
            id: id,
            frontText: frontText,
            backText: backText,
            cardKind: cardKind,
            contentDomain: contentDomain,
            frontLanguageCode: frontLanguageCode,
            backLanguageCode: backLanguageCode,
            contextText: contextText,
            notes: notes,
            phonetic: phonetic,
            tagPaths: tagPaths,
            source: source,
            isFavorite: isFavorite,
            createdAt: createdAt,
            updatedAt: updatedAt,
            dueAt: dueAt,
            stability: stability,
            difficulty: difficulty,
            scheduledDays: scheduledDays,
            elapsedDays: elapsedDays,
            reviewCount: reviewCount,
            lapseCount: lapseCount,
            lastReviewedAt: lastReviewedAt
        )
    }

    func apply(snapshot: MemoryItemSnapshot) {
        id = snapshot.id
        frontText = snapshot.frontText
        backText = snapshot.backText
        cardKind = snapshot.cardKind
        contentDomain = snapshot.contentDomain
        frontLanguageCode = snapshot.frontLanguageCode
        backLanguageCode = snapshot.backLanguageCode
        contextText = snapshot.contextText
        notes = snapshot.notes
        phonetic = snapshot.phonetic
        tagPaths = snapshot.tagPaths.map(TagPath.normalize).filter { !$0.isEmpty }
        source = snapshot.source
        isFavorite = snapshot.isFavorite
        createdAt = snapshot.createdAt
        updatedAt = snapshot.updatedAt
        dueAt = snapshot.dueAt
        stability = snapshot.stability
        difficulty = snapshot.difficulty
        scheduledDays = snapshot.scheduledDays
        elapsedDays = snapshot.elapsedDays
        reviewCount = snapshot.reviewCount
        lapseCount = snapshot.lapseCount
        lastReviewedAt = snapshot.lastReviewedAt
    }

    func apply(dto: MemoryItemDTO) {
        apply(snapshot: MemoryItemSnapshot(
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
        ))
    }

    var asDTO: MemoryItemDTO {
        MemoryItemDTO(
            id: id,
            frontText: frontText,
            backText: backText,
            cardKind: cardKind,
            contentDomain: contentDomain,
            frontLanguageCode: frontLanguageCode,
            backLanguageCode: backLanguageCode,
            contextText: contextText,
            notes: notes,
            phonetic: phonetic,
            tagPaths: normalizedTags,
            source: source,
            createdAt: createdAt,
            updatedAt: updatedAt,
            isFavorite: isFavorite,
            dueAt: dueAt,
            stability: stability,
            difficulty: difficulty,
            scheduledDays: scheduledDays,
            elapsedDays: elapsedDays,
            reviewCount: reviewCount,
            lapseCount: lapseCount,
            lastReviewedAt: lastReviewedAt
        )
    }
}

@Model
final class InboxItem: Identifiable {
    var id: UUID
    var rawText: String
    var statusRaw: String
    var suggestedTemplateRaw: String
    var suggestedTagPaths: [String]
    var sourceTitle: String?
    var sourceURL: String?
    var createdAt: Date
    var updatedAt: Date
    var convertedItemID: UUID?

    init(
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
        let snapshot = InboxItemSnapshot(
            id: id,
            rawText: rawText,
            status: status,
            suggestedTemplate: suggestedTemplate,
            suggestedTagPaths: suggestedTagPaths,
            sourceTitle: sourceTitle,
            sourceURL: sourceURL,
            createdAt: createdAt,
            updatedAt: updatedAt,
            convertedItemID: convertedItemID
        )
        self.id = snapshot.id
        self.rawText = snapshot.rawText
        self.statusRaw = snapshot.status.rawValue
        self.suggestedTemplateRaw = snapshot.suggestedTemplate.rawValue
        self.suggestedTagPaths = snapshot.suggestedTagPaths
        self.sourceTitle = snapshot.sourceTitle
        self.sourceURL = snapshot.sourceURL
        self.createdAt = snapshot.createdAt
        self.updatedAt = snapshot.updatedAt
        self.convertedItemID = snapshot.convertedItemID
    }

    var status: InboxItemStatus {
        get { InboxItemStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    var suggestedTemplate: CardTemplate {
        get { CardTemplate(rawValue: suggestedTemplateRaw) ?? .knowledge }
        set { suggestedTemplateRaw = newValue.rawValue }
    }

    var snapshot: InboxItemSnapshot {
        InboxItemSnapshot(
            id: id,
            rawText: rawText,
            status: status,
            suggestedTemplate: suggestedTemplate,
            suggestedTagPaths: suggestedTagPaths,
            sourceTitle: sourceTitle,
            sourceURL: sourceURL,
            createdAt: createdAt,
            updatedAt: updatedAt,
            convertedItemID: convertedItemID
        )
    }
}

@Model
final class ReviewEvent: Identifiable {
    var id: UUID
    var itemID: UUID
    var exerciseModeRaw: String
    // Optional for lightweight migration; historical answers without the pre-grade
    // state must not be reverse-engineered into training examples.
    var recallDelayRatio: Double?
    var ratingRaw: Int?
    var isCorrect: Bool
    var responseText: String?
    var responseTime: Double?
    var aiFeedbackSummary: String?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        itemID: UUID,
        exerciseMode: ExerciseMode,
        rating: FlashcardRating? = nil,
        recallDelayRatio: Double? = nil,
        isCorrect: Bool = false,
        responseText: String? = nil,
        responseTime: Double? = nil,
        aiFeedbackSummary: String? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.itemID = itemID
        self.exerciseModeRaw = exerciseMode.rawValue
        self.ratingRaw = rating?.rawValue
        self.recallDelayRatio = recallDelayRatio
        self.isCorrect = isCorrect
        self.responseText = responseText
        self.responseTime = responseTime
        self.aiFeedbackSummary = aiFeedbackSummary
        self.createdAt = createdAt
    }

    var exerciseMode: ExerciseMode {
        get { ExerciseMode(rawValue: exerciseModeRaw) ?? .flashcard }
        set { exerciseModeRaw = newValue.rawValue }
    }

    var rating: FlashcardRating? {
        get { ratingRaw.flatMap(FlashcardRating.init(rawValue:)) }
        set { ratingRaw = newValue?.rawValue }
    }

    var snapshot: ReviewEventSnapshot {
        ReviewEventSnapshot(
            id: id,
            itemID: itemID,
            exerciseMode: exerciseMode,
            rating: rating,
            recallDelayRatio: recallDelayRatio,
            isCorrect: isCorrect,
            responseText: responseText,
            responseTime: responseTime,
            aiFeedbackSummary: aiFeedbackSummary,
            createdAt: createdAt
        )
    }
}

@Model
final class StudySession: Identifiable {
    var id: UUID
    var date: Date
    var durationMinutes: Int
    var newItemsCount: Int
    var reviewedCount: Int
    var exerciseModeRaws: [String]

    init(
        id: UUID = UUID(),
        date: Date = .now,
        durationMinutes: Int = 0,
        newItemsCount: Int = 0,
        reviewedCount: Int = 0,
        exerciseModes: [ExerciseMode] = []
    ) {
        self.id = id
        self.date = date
        self.durationMinutes = durationMinutes
        self.newItemsCount = newItemsCount
        self.reviewedCount = reviewedCount
        self.exerciseModeRaws = exerciseModes.map(\.rawValue)
    }

    var exerciseModes: [ExerciseMode] {
        get { exerciseModeRaws.compactMap(ExerciseMode.init(rawValue:)) }
        set { exerciseModeRaws = newValue.map(\.rawValue) }
    }
}

/// A tiny durable outbox bridges the database restore and the existing UserDefaults
/// view store. It never contains cards, text from the inbox, or application credentials.
@Model
final class RestoreViewReceipt {
    var id: UUID = UUID()
    var createdAt: Date = Date.now
    var views: Data = Data()
    init(views: Data) { self.views = views }
}
