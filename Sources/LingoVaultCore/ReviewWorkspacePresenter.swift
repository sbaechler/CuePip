import Foundation

public struct ReviewWorkspaceSummary: Equatable, Sendable {
    public var totalCount: Int
    public var dueCount: Int
    public var newCount: Int
    public var selectedTagCount: Int
    public var filterSummary: String
    public var modeTitle: String
    public var modeSubtitle: String
    public var primaryActionTitle: String

    public init(
        totalCount: Int,
        dueCount: Int,
        newCount: Int,
        selectedTagCount: Int,
        filterSummary: String,
        modeTitle: String,
        modeSubtitle: String,
        primaryActionTitle: String
    ) {
        self.totalCount = totalCount
        self.dueCount = dueCount
        self.newCount = newCount
        self.selectedTagCount = selectedTagCount
        self.filterSummary = filterSummary
        self.modeTitle = modeTitle
        self.modeSubtitle = modeSubtitle
        self.primaryActionTitle = primaryActionTitle
    }
}

public enum ReviewWorkspacePresenter {
    public static func makeSummary(
        items: [MemoryItemSnapshot],
        selectedTagPaths: [String],
        matchMode: TagMatchMode,
        mode: ExerciseMode,
        now: Date = .now
    ) -> ReviewWorkspaceSummary {
        makeSummary(items: items, reviewCount: \.reviewCount, dueAt: \.dueAt, selectedTagPaths: selectedTagPaths,
                    matchMode: matchMode, mode: mode, now: now)
    }

    /// The review header needs two fields, not a copy of every card's text and normalized tags.
    public static func makeSummary<Items: Collection>(
        items: Items, reviewCount: KeyPath<Items.Element, Int>, dueAt: KeyPath<Items.Element, Date?>,
        selectedTagPaths: [String], matchMode: TagMatchMode, mode: ExerciseMode, now: Date = .now
    ) -> ReviewWorkspaceSummary {
        var due = 0, fresh = 0
        for item in items {
            // Match the session queue, including old records with a negative count or no due date.
            if item[keyPath: reviewCount] <= 0 { fresh += 1 }
            else if (item[keyPath: dueAt] ?? .distantPast) <= now { due += 1 }
        }
        let normalizedTags = selectedTagPaths.map(TagPath.normalize).filter { !$0.isEmpty }
        let metadata = metadata(for: mode)
        return ReviewWorkspaceSummary(
            totalCount: items.count,
            dueCount: due,
            newCount: fresh,
            selectedTagCount: normalizedTags.count,
            filterSummary: filterSummary(for: normalizedTags, matchMode: matchMode),
            modeTitle: metadata.title,
            modeSubtitle: metadata.subtitle,
            primaryActionTitle: metadata.primaryActionTitle
        )
    }

    private static func filterSummary(
        for normalizedTags: [String],
        matchMode: TagMatchMode
    ) -> String {
        guard !normalizedTags.isEmpty else { return "全部卡片" }
        let matchLabel: String = switch matchMode {
        case .any: "任一匹配"
        case .all: "全部匹配"
        }
        return "\(normalizedTags.count) 个标签 · \(matchLabel)"
    }

    private static func metadata(for mode: ExerciseMode) -> ReviewModeMetadata {
        switch mode {
        case .flashcard:
            ReviewModeMetadata(
                title: "闪卡模式",
                subtitle: "先过到期卡，再补新卡，快速完成一轮回忆。",
                primaryActionTitle: "显示答案"
            )
        case .typedRecall:
            ReviewModeMetadata(
                title: "输入回忆",
                subtitle: "看到提示后直接输入答案，适合强化主动提取。",
                primaryActionTitle: "检查答案"
            )
        case .contextFill:
            ReviewModeMetadata(
                title: "上下文填空",
                subtitle: "在上下文里补全关键内容，检查实际使用能力。",
                primaryActionTitle: "检查填空"
            )
        case .dictation:
            ReviewModeMetadata(
                title: "听写",
                subtitle: "先听后写，适合语言类内容的辨音与拼写训练。",
                primaryActionTitle: "检查听写"
            )
        case .freeResponse:
            ReviewModeMetadata(
                title: "自由表达",
                subtitle: "围绕卡片内容进行造句、释义或延展表达。",
                primaryActionTitle: "检查表达"
            )
        }
    }
}

private struct ReviewModeMetadata {
    var title: String
    var subtitle: String
    var primaryActionTitle: String
}
