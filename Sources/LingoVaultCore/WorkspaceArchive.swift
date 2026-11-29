import Foundation

/// An allowlist of learning data. Do not put settings dictionaries, keychain values,
/// client credentials, paths to executables, or security permissions in this format.
public struct ArchiveSession: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var durationMinutes: Int
    public var newItemsCount: Int
    public var reviewedCount: Int
    public var exerciseModes: [ExerciseMode]
}

public struct WorkspaceRows: Codable, Equatable, Sendable {
    public var cards: [MemoryItemDTO] = []
    public var events: [ReviewEventSnapshot] = []
    public var inbox: [InboxItemSnapshot] = []
    public var sessions: [ArchiveSession] = []
    public var views: [StudyLens] = []
    public var count: Int { cards.count + events.count + inbox.count + sessions.count + views.count }
    public init() {}
}

public enum WorkspaceArchiveError: LocalizedError {
    case version, duplicate, dangling, invalidView, count, changed, dirty
    public var errorDescription: String? {
        switch self {
        case .version: "不支持这个备份格式或版本。"
        case .duplicate: "数据包含重复的 UUID，未写入。"
        case .dangling: "记录引用了不存在的卡片，未写入。"
        case .invalidView: "视图名称冲突或视图条件无效，未写入。"
        case .count: "备份记录数量不匹配。"
        case .changed: "本地数据已变化，请刷新预览后再确认。"
        case .dirty: "请先保存当前编辑，再处理备份。"
        }
    }
}

public enum CardDateResolution: Sendable {
    case seconds, milliseconds
    /// Foundation's legacy JSON encoder drops fractions; its CSV formatter rounds to milliseconds.
    public func preservingLocalPrecision(incoming: MemoryItemDTO, local: MemoryItemDTO) -> MemoryItemDTO {
        func same(_ a: Date, _ b: Date) -> Bool {
            let x = a.timeIntervalSince1970, y = b.timeIntervalSince1970
            switch self {
            case .seconds: return floor(x) == floor(y)
            case .milliseconds: return (x * 1000).rounded() == (y * 1000).rounded()
            }
        }
        func preserve(_ a: Date?, _ b: Date?) -> Date? {
            if let a, let b, same(a,b) { return b }; return a
        }
        var row = incoming
        if same(row.createdAt, local.createdAt) { row.createdAt = local.createdAt }
        if same(row.updatedAt, local.updatedAt) { row.updatedAt = local.updatedAt }
        row.dueAt = preserve(row.dueAt, local.dueAt)
        row.lastReviewedAt = preserve(row.lastReviewedAt, local.lastReviewedAt)
        return row
    }
}
public enum LearningFile: Sendable {
    case workspace(WorkspaceRows)
    case nativeCards([MemoryItemDTO], CardDateResolution)
    case wordlist([MemoryItemDTO])

    public var rows: WorkspaceRows {
        switch self {
        case .workspace(let value): return value
        case .nativeCards(let cards, _), .wordlist(let cards):
            var result = WorkspaceRows(); result.cards = cards; return result
        }
    }
    public var isWorkspace: Bool { if case .workspace = self { true } else { false } }
    public var isWordlist: Bool { if case .wordlist = self { true } else { false } }
}

public enum WorkspaceCodec {
    private struct Header: Decodable { let format: String?; let schemaVersion: Int? }
    private struct Shape: Decodable {
        let declaresVersion: Bool
        enum Keys: String, CodingKey { case format, schemaVersion }
        init(from decoder: Decoder) throws {
            let root = try? decoder.container(keyedBy: Keys.self)
            declaresVersion = root?.contains(.format) == true || root?.contains(.schemaVersion) == true
        }
    }
    /// Plain word lists can be JSON arrays without UUIDs; an invalid or incomplete
    /// native record is never silently reinterpreted as a newly identified card.
    private struct Word: Decodable {
        let dto: MemoryItemDTO
        enum Keys: String, CodingKey { case id, uuid, front, back, frontText, backText, frontLanguageCode, tagPaths, track, kind, contentDomain }
        init(from decoder: Decoder) throws {
            let r = try decoder.container(keyedBy: Keys.self)
            guard !r.contains(.id), !r.contains(.uuid) else { throw ImportError.invalidFormat }
            let front = try r.decodeIfPresent(String.self, forKey: .front) ?? r.decode(String.self, forKey: .frontText)
            let back = try r.decodeIfPresent(String.self, forKey: .back) ?? r.decode(String.self, forKey: .backText)
            guard !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.invalidFormat }
            let track = try r.decodeIfPresent(StudyTrack.self, forKey: .track) ?? .all
            let kind = try r.decodeIfPresent(StudyKind.self, forKey: .kind) ?? .all
            let tags = try r.decodeIfPresent([String].self, forKey: .tagPaths) ?? []
            let lang = try r.decodeIfPresent(String.self, forKey: .frontLanguageCode)
            let domain = try r.decodeIfPresent(ContentDomain.self, forKey: .contentDomain) ?? .mixed
            dto = MemoryItemDTO(frontText: front, backText: back,
                contentDomain: track == .everyday ? .knowledge : (track.supportsKinds ? .language : domain),
                frontLanguageCode: track.language ?? lang, tagPaths: StudyIndex.tags(tags, track: track, kind: kind))
        }
    }
    private struct Envelope: Codable {
        var format: String
        var schemaVersion: Int
        var exportedAt: Date
        var records: WorkspaceRows
    }
    /// Native v2 dates use Foundation's lossless reference-date Double, not rounded ISO seconds.
    public static func encode(_ value: WorkspaceRows) throws -> Data {
        try validate(value)
        return try JSONEncoder().encode(Envelope(format: "lingovault.workspace", schemaVersion: 2,
                                                  exportedAt: .now, records: value))
    }

    public static func readJSON(_ data: Data) throws -> LearningFile {
        let decoder = JSONDecoder()
        if try decoder.decode(Shape.self, from: data).declaresVersion {
            let h = try decoder.decode(Header.self, from: data)
            guard h.format == "lingovault.workspace", h.schemaVersion == 2 else { throw WorkspaceArchiveError.version }
            let value = try decoder.decode(Envelope.self, from: data).records
            try validate(value)
            return .workspace(value)
        }
        decoder.dateDecodingStrategy = .iso8601
        let cards: [MemoryItemDTO]
        if let old = try? decoder.decode(ExportPackage.self, from: data) {
            guard old.appVersion == "1.0" else { throw WorkspaceArchiveError.version }
            guard old.itemCount == old.items.count else { throw WorkspaceArchiveError.count }
            cards = old.items
        } else if let array = try? decoder.decode([MemoryItemDTO].self, from: data) {
            cards = array
        } else {
            return .wordlist(try decoder.decode([Word].self, from: data).map(\.dto))
        }
        try unique(cards.map(\.id))
        return .nativeCards(cards, .seconds)
    }

    static func unique(_ ids: [UUID]) throws {
        guard Set(ids).count == ids.count else { throw WorkspaceArchiveError.duplicate }
    }
    public static func validate(_ v: WorkspaceRows) throws {
        try unique(v.cards.map(\.id)); try unique(v.events.map(\.id)); try unique(v.inbox.map(\.id))
        try unique(v.sessions.map(\.id)); try unique(v.views.map(\.id))
        let ids = Set(v.cards.map(\.id))
        guard v.events.allSatisfy({ ids.contains($0.itemID) }),
              v.inbox.allSatisfy({ $0.convertedItemID.map(ids.contains) ?? true })
        else { throw WorkspaceArchiveError.dangling }
        try validateViews(v.views)
    }

    public static func validateViews(_ views: [StudyLens]) throws {
        var names = Set<String>()
        for view in views {
            let name = view.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let tag = TagPath.normalize(view.tag)
            guard !name.isEmpty, names.insert(name.lowercased()).inserted,
                  !tag.lowercased().hasPrefix("study/"), view.track.supportsKinds || view.kind == .all,
                  view.track != .all || !tag.isEmpty else { throw WorkspaceArchiveError.invalidView }
        }
    }
}
