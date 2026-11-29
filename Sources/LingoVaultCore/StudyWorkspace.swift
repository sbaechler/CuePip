import Foundation

/// Stable tags travel with existing JSON/CSV backups; changing the interface
/// language never moves a card or requires a destructive store migration.
public enum StudyTrack: String, CaseIterable, Codable, Sendable {
    case all, english, japanese, everyday
    public var title: String {
        switch self { case .all: "全部学习"; case .english: "英语学习"; case .japanese: "日语学习"; case .everyday: "日常知识" }
    }
    public var language: String? { self == .english ? "en" : (self == .japanese ? "ja" : nil) }
    public var supportsKinds: Bool { language != nil }
}

public enum StudyKind: String, CaseIterable, Codable, Sendable {
    case all, vocabulary, grammar
    public var title: String {
        switch self { case .all: "全部类型"; case .vocabulary: "词汇"; case .grammar: "语法" }
    }
}

public enum StudyIndex {
    public static func classify(tags: [String], language: String?, domain: ContentDomain) -> (StudyTrack, StudyKind) {
        let paths = tags.map { TagPath.normalize($0).lowercased() }
        for path in paths {
            let parts = path.components(separatedBy: "/")
            if parts.count >= 2, parts[0] == "study", let track = StudyTrack(rawValue: parts[1]), track != .all {
                return (track, parts.count > 2 ? StudyKind(rawValue: parts[2]) ?? .all : .all)
            }
        }
        let parts = Set(paths.flatMap { $0.components(separatedBy: "/") })
        let kind: StudyKind = !parts.isDisjoint(with: ["grammar","语法","文法"]) ? .grammar : .vocabulary
        if domain == .knowledge { return (.everyday, .all) }
        let code = (language ?? "").lowercased().replacingOccurrences(of: "_", with: "-").components(separatedBy: "-").first
        if code == "ja" || !parts.isDisjoint(with: ["日本語","日语","日語","日文","japanese"]) { return (.japanese, kind) }
        if code == "en" || !parts.isDisjoint(with: ["英语","英文","英語","english"]) { return (.english, kind) }
        return (.all, .all) // Missing metadata is not evidence of an everyday-knowledge card.
    }

    public static func tags(_ tags: [String], track: StudyTrack, kind: StudyKind) -> [String] {
        guard track != .all else { return tags }
        let other = tags.filter { !TagPath.normalize($0).lowercased().hasPrefix("study/") }
        return other + ["Study/" + track.rawValue + (track.supportsKinds ? "/" + (kind == .all ? StudyKind.vocabulary.rawValue : kind.rawValue) : "")]
    }
}

public struct ProposedCard: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var front: String
    public var back: String
    public var track: StudyTrack
    public var kind: StudyKind
    public var topic: String
    public var source: String
    public var dictionaryEntry: MemoryItemDTO?
    public var included = true
    public init(front: String, back: String, track: StudyTrack, kind: StudyKind, topic: String, source: String) {
        self.front = front; self.back = back; self.track = track; self.kind = kind; self.topic = topic; self.source = source
    }
}

public enum ArticlePipeline {
    /// No sample-only extraction: the preview shows the number of chunks before
    /// sending them, and the caller either processes them all or reports failure.
    public static func chunks(_ source: String, limit: Int = 9000) -> [String] {
        chunks(source, limit: limit, checking: {})
    }
    public static func chunks(_ source: String, limit: Int = 9000, checking: () throws -> Void) rethrows -> [String] {
        guard limit > 0 else { return [] }
        var remaining = source[...], output = [String]()
        while !remaining.isEmpty {
            try checking()
            let cap = remaining.index(remaining.startIndex, offsetBy: limit, limitedBy: remaining.endIndex) ?? remaining.endIndex
            var end = cap
            if cap != remaining.endIndex {
                let tail = remaining[remaining.index(remaining.startIndex, offsetBy: limit/2)..<cap]
                if let cut = tail.lastIndex(where: { "\n。！？.!?".contains($0) }) { end = remaining.index(after: cut) }
            }
            let piece = remaining[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { output.append(piece) }
            remaining = remaining[end...]
        }
        return output
    }
    public static func key(_ front: String, track: StudyTrack) -> String {
        track.rawValue + ":" + front.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }
}

/// A saved collection is a predicate over existing cards, never another copy of a deck.
public struct StudyLens: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var track: StudyTrack
    public var kind: StudyKind
    public var tag: String
    public init(id: UUID = UUID(), name: String = "", track: StudyTrack = .all, kind: StudyKind = .all, tag: String = "") {
        self.id = id; self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.track = track; self.kind = track.supportsKinds ? kind : .all
        let explicit = TagPath.normalize(tag)
        self.tag = track == .all && explicit.isEmpty ? TagPath.normalize(self.name) : explicit
    }
}


/// Window-local progress only: a successful empty segment is complete too. Original
/// deduplication keys are kept apart from editable fields so a retry cannot overwrite edits.
struct StudioExtractionDraft<Key: Equatable & Sendable>: Sendable {
    private(set) var key: Key?
    private(set) var cards: [ProposedCard] = []
    private(set) var completed = 0
    private(set) var selected = 0
    private(set) var unclassified = 0
    private(set) var missingText = 0
    private var problems = Set<UUID>()
    private var seen = Set<String>()

    var canSave: Bool { selected > 0 && problems.isEmpty }
    var hasProblems: Bool { !problems.isEmpty }
    func isProblem(_ id: UUID) -> Bool { problems.contains(id) }
    mutating func begin(_ newKey: Key, dictionary: [ProposedCard], track: StudyTrack, kind: StudyKind) {
        begin(newKey, dictionary: dictionary, track: track, kind: kind, checking: {})
    }
    mutating func begin(_ newKey: Key, dictionary: [ProposedCard], track: StudyTrack, kind: StudyKind,
                        checking: () throws -> Void) rethrows {
        guard key != newKey else { return }
        self = Self()
        key = newKey
        for (index, original) in dictionary.enumerated() {
            if index.isMultiple(of: 128) { try checking() }
            var card = original
            if track != .all {
                card.track = track
                card.kind = track.supportsKinds ? (kind == .all ? (card.kind == .grammar ? .grammar : .vocabulary) : kind) : .all
            }
            insert(card)
        }
    }

    @discardableResult mutating func accept(_ batch: [ProposedCard], segment: Int, for expected: Key) -> Bool {
        guard key == expected, completed == segment else { return false }
        for card in batch { insert(card) }
        completed += 1
        return true
    }
    private mutating func insert(_ card: ProposedCard) {
        guard seen.insert(ArticlePipeline.key(card.front, track: card.track)).inserted else { return }
        cards.append(card)
        count(card, delta: 1)
    }
    private mutating func count(_ card: ProposedCard, delta: Int) {
        guard card.included else { return }
        selected += delta
        let missing = !card.front.contains { !$0.isWhitespace } || !card.back.contains { !$0.isWhitespace }
        if missing { missingText += delta }
        if card.track == .all { unclassified += delta }
        if missing || card.track == .all {
            if delta > 0 { problems.insert(card.id) } else { problems.remove(card.id) }
        }
    }
    mutating func update(_ card: ProposedCard, at i: Int) {
        guard cards.indices.contains(i), cards[i].id == card.id else { return }
        count(cards[i], delta: -1); cards[i] = card; count(card, delta: 1)
    }
    mutating func selectAll(_ value: Bool) {
        for i in cards.indices where cards[i].included != value {
            var card = cards[i]; card.included = value; update(card, at: i)
        }
    }
    mutating func classifySelectedUnassigned(as track: StudyTrack, kind: StudyKind = .vocabulary) {
        guard track != .all else { return }
        for i in cards.indices where cards[i].included && cards[i].track == .all {
            var card = cards[i]; card.track = track
            card.kind = track.supportsKinds ? (kind == .grammar ? .grammar : .vocabulary) : .all
            update(card, at: i)
        }
    }
    func nextProblem(after id: UUID?) -> UUID? {
        guard !problems.isEmpty else { return nil }
        let start = id.flatMap { id in cards.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        for card in cards[start...] where problems.contains(card.id) { return card.id }
        return cards[..<start].first { problems.contains($0.id) }?.id
    }
}
