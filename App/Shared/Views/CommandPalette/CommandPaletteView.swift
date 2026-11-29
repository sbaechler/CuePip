import SwiftData
import SwiftUI

struct CommandPaletteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @Environment(AppState.self) private var appState
    @Query(sort: \MemoryItem.updatedAt, order: .reverse) private var items: [MemoryItem]

    @State private var query = ""
    @State private var selection: PaletteAction?
    /// Snapshotted at presentation. Rebuilding it inside `commands` re-derived the tag set
    /// over every card several times per keystroke, in the one surface whose entire value
    /// is instant response. The palette is modal and short-lived, so a snapshot is correct.
    @State private var tagCommands: [PaletteCommand] = []
    @FocusState private var isSearchFocused: Bool

    private var commands: [PaletteCommand] {
        let base: [PaletteCommand] = [
            .init(action: .navigate(.dashboard), title: UI("打开今天"), detail: UI("查看今日目标与复习进度"), systemImage: "sun.max", keywords: "today dashboard 总览"),
            .init(action: .navigate(.inbox), title: UI("打开收件箱"), detail: UI("整理刚刚记录的内容"), systemImage: "tray", keywords: "inbox capture 收集"),
            .init(action: .captureInbox, title: UI("记录到收件箱"), detail: UI("先保存，稍后再整理"), systemImage: "square.and.pencil", keywords: "new capture paste 新建"),
            .init(action: .openStudio, title: UI("制卡工作室"), detail: UI("从文章、文件或词库制卡"), systemImage: "rectangle.stack.badge.plus", keywords: "制卡工作室 导入词库 导入文件 card studio import deck article CSV TSV カードスタジオ 単語帳 インポート"),
            .init(action: .newCard, title: UI("新建卡片"), detail: UI("在词库中创建完整卡片"), systemImage: "plus.rectangle.on.folder", keywords: "card library 新建"),
            .init(action: .startReview(.flashcard), title: UI("开始闪卡复习"), detail: UI("进入今日复习队列"), systemImage: "rectangle.on.rectangle", keywords: "review flashcard 复习"),
            .init(action: .startReview(.typedRecall), title: UI("开始输入回忆"), detail: UI("通过键盘主动回忆"), systemImage: "keyboard", keywords: "review type 复习"),
            .init(action: .navigate(.library), title: UI("打开词库"), detail: UI("搜索、筛选和批量维护"), systemImage: "books.vertical", keywords: "library cards 词库"),
            .init(action: .navigate(.stats), title: UI("打开统计"), detail: UI("查看趋势与连续记录"), systemImage: "chart.bar", keywords: "stats heatmap 统计"),
            .init(action: .settings, title: UI("打开设置"), detail: UI("AI、朗读和外观"), systemImage: "gearshape", keywords: "preferences api settings 设置"),
        ]
        return base + tagCommands
    }

    private func makeTagCommands() -> [PaletteCommand] {
        Array(Set(items.flatMap(\.normalizedTags))).sorted().map { tag in
            PaletteCommand(
                action: .openTag(tag),
                title: UI("打开标签：\(tag)"),
                detail: UI("在词库中显示该范围"),
                systemImage: "tag",
                keywords: "tag 标签 \(tag)"
            )
        }
    }

    private var filteredCommands: [PaletteCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return commands }
        let terms = trimmed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return commands.filter { command in
            let haystack = "\(command.title) \(command.detail) \(command.keywords)".lowercased()
            return terms.allSatisfy(haystack.contains)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(UI("输入命令或标签"), text: $query)
                    .textFieldStyle(.plain)
                    .font(LingoVaultType.bodyEmphasized)
                    .focused($isSearchFocused)
                    .onSubmit(executeSelection)
                    // Text fields consume arrow keys for cursor movement before a parent
                    // move command can see them. Handle the physical keys at the focused
                    // control so the footer's keyboard contract remains true.
                    .onKeyPress(.downArrow) {
                        moveSelection(.down)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        moveSelection(.up)
                        return .handled
                    }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help(UI("清除"))
                }
            }
            .padding(16)
            .background(.bar)
            Divider()

            if filteredCommands.isEmpty {
                ContentUnavailableView(UI("没有匹配的命令或标签"), systemImage: "magnifyingglass",
                                       description: Text(UI("请换个关键词，再试一次。")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selection) {
                        ForEach(filteredCommands) { command in
                            Button { execute(command.action) } label: {
                                row(for: command)
                            }
                            .buttonStyle(.plain)
                            .tag(command.action)
                            .id(command.action)
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .onChange(of: selection) { _, newValue in
                        guard let newValue else { return }
                        proxy.scrollTo(newValue)
                    }
                }
            }

            Divider()
            HStack(spacing: 16) {
                Text(UI("↑↓  选择"))
                Text(UI("↩  执行"))
                Spacer()
                Text(UI("esc  关闭"))
            }
            .font(LingoVaultType.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(.bar)
        }
        .frame(width: 600, height: 460)
        .background(VaultPageBackground())
        .onAppear {
            tagCommands = makeTagCommands()
            selection = filteredCommands.first?.action
            isSearchFocused = true
        }
        .onChange(of: query) { _, _ in selection = filteredCommands.first?.action }
        // Preserve native move commands when focus reaches another control. The search
        // field handles its arrow keys directly above because it otherwise consumes them.
        .onMoveCommand { direction in moveSelection(direction) }
        .onExitCommand { dismiss() }
    }

    private func row(for command: PaletteCommand) -> some View {
        let isSelected = command.action == selection
        return HStack(spacing: 12) {
            Image(systemName: command.systemImage)
                .frame(width: 22)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(command.title)
                    .font(isSelected ? LingoVaultType.bodyEmphasized : LingoVaultType.body)
                Text(command.detail)
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isSelected {
                Image(systemName: "return")
                    .font(LingoVaultType.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? VaultPaper.ink.opacity(0.14) : .clear)
                .padding(.horizontal, -6)
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        let commands = filteredCommands
        guard !commands.isEmpty else { return }
        let currentIndex = selection.flatMap { current in
            commands.firstIndex { $0.action == current }
        }

        let nextIndex: Int
        switch direction {
        case .down:
            nextIndex = min((currentIndex ?? -1) + 1, commands.count - 1)
        case .up:
            nextIndex = max((currentIndex ?? 0) - 1, 0)
        default:
            return
        }
        selection = commands[nextIndex].action
    }

    private func executeSelection() {
        if let selection { execute(selection) }
        else if let first = filteredCommands.first { execute(first.action) }
    }

    private func execute(_ action: PaletteAction) {
        switch action {
        case let .navigate(tab):
            appState.navigate(to: tab)
        case .captureInbox:
            appState.navigate(to: .inbox)
            appState.isInboxCapturePresented = true
        case .newCard:
            appState.navigate(to: .library)
            appState.isLibraryEditorPresented = true
        case let .startReview(mode):
            appState.preferredExerciseMode = mode
            appState.navigate(to: .review)
        case let .openTag(tag):
            appState.select(.all)
            appState.selectedTagPaths = [tag]
            appState.tagMatchMode = .any
            appState.navigate(to: .library)
        case .openStudio:
            dismiss()
            StudyServices.shared.show()
            return
        case .settings:
            openSettings()
        }
        dismiss()
    }
}

private struct PaletteCommand: Identifiable {
    let action: PaletteAction
    let title: String
    let detail: String
    let systemImage: String
    let keywords: String
    var id: PaletteAction { action }
}

private enum PaletteAction: Hashable {
    case navigate(AppTab)
    case captureInbox
    case openStudio
    case newCard
    case startReview(ExerciseMode)
    case openTag(String)
    case settings
}
