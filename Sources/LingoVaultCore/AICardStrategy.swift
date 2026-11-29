import Foundation

/// Request identity and loading state move together: finishing a cancelled request
/// must never hide the progress of a newer request.
public struct AIGenerationState: Equatable, Sendable {
    private var activeToken: UUID?

    public init() {}

    public var isRunning: Bool { activeToken != nil }

    public mutating func begin() -> UUID {
        let token = UUID()
        activeToken = token
        return token
    }

    public func isCurrent(_ token: UUID) -> Bool { activeToken == token }

    @discardableResult
    public mutating func finish(_ token: UUID) -> Bool {
        guard isCurrent(token) else { return false }
        activeToken = nil
        return true
    }

    public mutating func cancel() { activeToken = nil }
}

public enum AICardStrategyKind: String, Equatable, Sendable {
    case language
    case general
}

public struct AICardStrategyContext: Equatable, Sendable {
    public var primaryTagPath: String?
    public var secondaryTagPaths: [String]
    public var kind: AICardStrategyKind

    public init(
        primaryTagPath: String?,
        secondaryTagPaths: [String],
        kind: AICardStrategyKind
    ) {
        self.primaryTagPath = primaryTagPath
        self.secondaryTagPaths = secondaryTagPaths
        self.kind = kind
    }
}

public enum AICardStrategy {
    private static let languageRoot = "语言"

    public static func resolve(
        tagPaths: [String],
        fallbackDomain: ContentDomain
    ) -> AICardStrategyContext {
        let normalized = tagPaths
            .map(TagPath.normalize)
            .filter { !$0.isEmpty }

        // Decide the strategy from the whole tag set first. Picking the shallowest
        // path outright would let an unrelated flat hint tag such as "高频" outrank
        // "语言/英语/GRE" and send a language card through the general prompt.
        let hasLanguageFamily = normalized.contains { TagPath.root(of: $0) == languageRoot }
        let kind: AICardStrategyKind = hasLanguageFamily || fallbackDomain == .language
            ? .language
            : .general

        // Then name the primary tag from inside the winning family, so the prompt's
        // "Primary tag" line describes the subject the strategy was chosen for.
        let candidates = hasLanguageFamily
            ? normalized.filter { TagPath.root(of: $0) == languageRoot }
            : normalized
        let primary = candidates
            .sorted {
                let lhsDepth = $0.split(separator: "/").count
                let rhsDepth = $1.split(separator: "/").count
                if lhsDepth != rhsDepth { return lhsDepth < rhsDepth }
                return $0.localizedStandardCompare($1) == .orderedAscending
            }
            .first

        let secondary = normalized.filter { $0 != primary }

        return AICardStrategyContext(
            primaryTagPath: primary,
            secondaryTagPaths: secondary,
            kind: kind
        )
    }
}
