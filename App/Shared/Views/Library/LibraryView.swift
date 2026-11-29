import SwiftData
import SwiftUI

enum LibraryShelf: String, CaseIterable {
    case all = "全部", due = "到期", fresh = "新卡", favorite = "收藏"

    func includes(_ card: MemoryItem) -> Bool {
        switch self {
        case .all: true
        case .due: card.isDue
        case .fresh: card.isNewCard
        case .favorite: card.isFavorite
        }
    }
}

extension AppState {
    func filteredLibraryForExport(_ cards: [MemoryItem]) -> [MemoryItem] {
        let match = libraryFilter()
        return cards.filter { includes($0) && match($0) }
    }

    /// Shared by Library and filtered export; compile tags and trim search once.
    /// The track/lens predicate is intentionally separate so Library can show its total.
    func libraryFilter() -> (MemoryItem) -> Bool {
        let search = librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = TagSelection(selectedTagPaths, mode: tagMatchMode)
        let shelf = libraryShelf
        return { card in
            shelf.includes(card) && (tags.isEmpty || tags.includes(card.tagPaths)) &&
                (search.isEmpty || card.frontText.localizedCaseInsensitiveContains(search)
                 || card.backText.localizedCaseInsensitiveContains(search)
                 || (card.notes?.localizedCaseInsensitiveContains(search) ?? false))
        }
    }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    @Environment(SettingsStore.self) private var settingsStore
    @Query(sort: \MemoryItem.createdAt, order: .reverse) private var items: [MemoryItem]

    @State private var editingItem: MemoryItem?
    @State private var showingTagFilter = false
    @State private var showingBatchEditor = false
    @State private var pendingDeletion: [MemoryItem] = []
    @State private var selection: Set<UUID> = []
    @State private var undoableOperation: UndoableCardOperation?
    @State private var showingInspector = false
    @SceneStorage("folio.library.autoInspect") private var autoInspect = true
    private var shelf: LibraryShelf { appState.libraryShelf }

    /// Filters the live models directly. Mapping to snapshots and then resolving each
    /// one back with `items.first(where:)` was quadratic in the library size.
    private func filteredItems(in collection: [MemoryItem]) -> [MemoryItem] {
        let matching = collection.filter(appState.libraryFilter())
        // The @Query already orders by createdAt descending.
        return appState.librarySortOrder == .recentlyCreated ? matching : matching.sorted(by: sortComparator)
    }

    private func sortComparator(_ lhs: MemoryItem, _ rhs: MemoryItem) -> Bool {
        switch appState.librarySortOrder {
        case .recentlyCreated:
            lhs.createdAt > rhs.createdAt
        case .recentlyUpdated:
            lhs.updatedAt > rhs.updatedAt
        case .dueSoonest:
            // Cards with no due date are new and belong at the front — they are the ones
            // waiting to be started.
            (lhs.dueAt ?? .distantPast) < (rhs.dueAt ?? .distantPast)
        case .alphabetical:
            lhs.frontText.localizedStandardCompare(rhs.frontText) == .orderedAscending
        }
    }

    private func cardList(_ visible: [MemoryItem]) -> some View {
        List(selection: $selection) {
            if !appState.selectedTagPaths.isEmpty {
                Section(UI("当前筛选")) {
                    HStack {
                        Text(appState.tagMatchMode == .any ? UI("任一命中") : UI("全部命中"))
                            .font(LingoVaultType.metadata)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(UI("清空")) { appState.clearFilters() }
                    }
                    FlowTagList(tags: appState.selectedTagPaths) { tag in
                        appState.selectedTagPaths.removeAll { $0 == tag }
                    }
                }
            }

            ForEach(visible, id: \.id) { item in
                MemoryItemRow(item: item)
                    .tag(item.id)
                    .contentShape(Rectangle())
            }
        }
        // Native list primary actions preserve click/Shift-click/Command-click
        // selection. A row-level double-tap gesture consumes the first click on macOS.
        .contextMenu(forSelectionType: UUID.self) { ids in
            let scope = visible.filter { ids.contains($0.id) }
            if scope.count > 1 {
                Button(UI("编辑这 \(scope.count) 张…")) { showingBatchEditor = true }
                Button(UI("收藏")) { setFavorite(true, for: scope) }
                Button(UI("取消收藏")) { setFavorite(false, for: scope) }
            } else if let item = scope.first {
                Button(UI("编辑")) { editingItem = item }
                Button(item.isFavorite ? UI("取消收藏") : UI("收藏")) { toggleFavorite(item) }
            }
            if !scope.isEmpty {
                Divider()
                Button(UI("删除"), role: .destructive) { pendingDeletion = scope }
            }
        } primaryAction: { ids in
            guard ids.count == 1, let id = ids.first,
                  let item = visible.first(where: { $0.id == id }) else { return }
            editingItem = item
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }

    private func indexHeader(count: Int, collectionCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                FolioHeading(title: UI("词条索引"), detail: isFiltered ? UI("匹配 \(count) 张 / 共 \(collectionCount) 张") : UI("馆藏 · \(collectionCount) 张卡片"))
                Spacer()
                if !selection.isEmpty {
                    Text(UI("已选 \(selection.count) 张")).font(Folio.smallCaps).foregroundStyle(Folio.accent)
                }
            }
            Picker(UI("显示卡片"), selection: Bindable(appState).libraryShelf) {
                ForEach(LibraryShelf.allCases, id: \.self) { item in Text(L10n.key(item.rawValue)).tag(item) }
            }
            .pickerStyle(.segmented).labelsHidden().tint(Folio.accent)
            .frame(maxWidth: 310)
            Divider()
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 4)
    }

    private var allTags: [String] {
        Array(Set(items.flatMap(\.normalizedTags))).sorted()
    }

    private var isFiltered: Bool {
        shelf != .all || !appState.selectedTagPaths.isEmpty
            || !appState.librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sortBinding: Binding<LibrarySortOrder> {
        Binding(
            get: { appState.librarySortOrder },
            set: { appState.librarySortOrder = $0 }
        )
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { appState.librarySearchText },
            set: { appState.librarySearchText = $0 }
        )
    }

    /// The new-card sheet is bound to shared state so the ⌘N menu command and the
    /// command palette can open it. A view-local flag left both of those dead.
    private var editorPresentedBinding: Binding<Bool> {
        Binding(
            get: { appState.isLibraryEditorPresented },
            set: { appState.isLibraryEditorPresented = $0 }
        )
    }

    var body: some View {
        // Bound once. As a computed property this ran a full localized search over every
        // card on each of several references per body pass, on every keystroke.
        let collection = items.filter { appState.includes($0) }
        let visible = filteredItems(in: collection)
        let selectedCards = selection.isEmpty ? [] : visible.filter { selection.contains($0.id) }

        return VStack(alignment: .leading, spacing: 0) {
            indexHeader(count: visible.count, collectionCount: collection.count)
            cardList(visible)
                .overlay { emptyState(isEmpty: visible.isEmpty) }
        }
        .background(VaultPageBackground())
        .onChange(of: selection.isEmpty) { _, empty in
            if empty { showingInspector = false } else if autoInspect { showingInspector = true }
        }

        // Selection must not outlive visibility, or a batch action would silently target
        // rows the user can no longer see.
        .onChange(of: visible.map(\.id)) { _, ids in
            selection.formIntersection(Set(ids))
        }
        .safeAreaInset(edge: .bottom) { undoBar }
        .navigationTitle(UI("词库"))
        .searchable(text: searchTextBinding, prompt: UI("搜索正面、背面或备注"))
        .toolbar {
            ToolbarItem {
                Button {
                    showingInspector.toggle()
                    autoInspect = showingInspector
                } label: {
                    Label(UI("卡片详情"), systemImage: "sidebar.right")
                }
                .disabled(selection.isEmpty)
                .help(selection.isEmpty ? UI("先选择一张卡片") : (showingInspector ? UI("隐藏卡片详情") : UI("显示卡片详情")))
                .accessibilityValue(showingInspector ? UI("已显示") : UI("已隐藏"))
            }
            ToolbarItem {
                Button {
                    showingTagFilter = true
                } label: {
                    Label(UI("标签筛选"), systemImage: "line.3.horizontal.decrease.circle")
                }
                .help(UI("按标签筛选卡片"))
            }

            ToolbarItem {
                Picker(UI("排序"), selection: sortBinding) {
                    ForEach(LibrarySortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.menu)
                .help(UI("调整列表顺序"))
            }

            ToolbarItem {
                Button {
                    if let card = selectedCards.first { editingItem = card }
                } label: {
                    Label(UI("编辑"), systemImage: "pencil")
                }
                // Command-E rather than Return: a bare Return shortcut here would be
                // swallowed from the search field in the same window.
                .keyboardShortcut("e", modifiers: .command)
                .disabled(selectedCards.count != 1)
                .help(UI("编辑选中的卡片 (Command-E)"))
            }

            if !selectedCards.isEmpty {
                ToolbarItemGroup {
                    Text(UI("已选 \(selectedCards.count)"))
                        .font(LingoVaultType.metadata)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    Button {
                        showingBatchEditor = true
                    } label: {
                        Label(UI("批量编辑"), systemImage: "square.and.pencil")
                    }
                    .help(UI("为选中的卡片统一修改标签、收藏和类型"))

                    Button(role: .destructive) {
                        pendingDeletion = selectedCards
                    } label: {
                        Label(UI("删除"), systemImage: "trash")
                    }
                    .help(UI("删除选中的卡片"))
                }
            }
        }
        .inspector(isPresented: $showingInspector) {
            LibraryInspector(cards: selectedCards) { card in editingItem = card }
                .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
        .sheet(isPresented: editorPresentedBinding) {
            NavigationStack {
                MemoryItemEditorView(item: nil, allTags: allTags)
                    .environment(settingsStore)
            }
        }
        .sheet(item: $editingItem) { item in
            NavigationStack {
                MemoryItemEditorView(item: item, allTags: allTags)
                    .environment(settingsStore)
            }
        }
        .sheet(isPresented: $showingTagFilter) {
            NavigationStack {
                TagFilterSheet(allTags: allTags)
            }
        }
        .sheet(isPresented: $showingBatchEditor) {
            NavigationStack {
                BatchEditSheet(
                    cards: selectedCards.map(\.snapshot),
                    allTags: allTags,
                    apply: { mutation in applyBatch(mutation, to: liveSelection()) }
                )
            }
        }
        .confirmationDialog(
            UI("删除 \(pendingDeletion.count) 张卡片？"),
            isPresented: Binding(
                get: { !pendingDeletion.isEmpty },
                set: { if !$0 { pendingDeletion = [] } }
            )
        ) {
            Button(UI("删除"), role: .destructive) { confirmDeletion() }
            Button(UI("取消"), role: .cancel) { pendingDeletion = [] }
        } message: {
            Text(UI("这会同时删除这些卡片的复习历史，并把由它们生成的收件箱条目恢复为待整理。"))
        }
    }

    /// Stays until dismissed or superseded rather than fading on a timer — a card delete
    /// destroys review history, and a five-second window is not a real chance to undo it.
    @ViewBuilder
    private var undoBar: some View {
        if let undoableOperation {
            HStack(spacing: 12) {
                Text(undoableOperation.message)
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
                Button(UI("撤销")) { undoLastOperation() }
                Spacer()
                Button {
                    self.undoableOperation = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(UI("关闭"))
            }
            .padding(.horizontal, LingoVaultSpacing.compactInset)
            .padding(.vertical, 8)
            .vaultGlassSurface(elevated: true)
            .padding(12)
        }
    }

    /// Keyed on what is actually rendered, and distinguishes an empty library from a
    /// filter that matched nothing — DESIGN.md forbids leaving either surface blank.
    @ViewBuilder
    private func emptyState(isEmpty: Bool) -> some View {
        if isEmpty {
            if isFiltered {
                ContentUnavailableView {
                    Label(UI("没有匹配的卡片"), systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text(UI("切换卡片范围，或调整搜索词与标签。"))
                } actions: {
                    Button(UI("清除筛选")) {
                        appState.libraryShelf = .all
                        appState.librarySearchText = ""
                        appState.clearFilters()
                    }
                }
            } else if appState.track != .all || appState.currentView != nil {
                ContentUnavailableView {
                    Label(UI("这个视图还没有卡片"), systemImage: "rectangle.stack")
                } description: { Text(UI("新卡将采用当前分类。")) } actions: {
                    Button(UI("新建卡片")) { appState.isLibraryEditorPresented = true }
                    Button(UI("返回全部")) { appState.select(.all) }
                }
            } else {
                ContentUnavailableView {
                    Label(UI("还没有卡片"), systemImage: "tray")
                } description: {
                    Text(UI("先添加几张卡片，之后就可以按标签复习和练习。"))
                } actions: {
                    Button(UI("新建卡片")) { appState.isLibraryEditorPresented = true }
                }
            }
        }
    }

    private func toggleFavorite(_ item: MemoryItem) {
        setFavorite(!item.isFavorite, for: [item])
    }

    private func setFavorite(_ isFavorite: Bool, for cards: [MemoryItem]) {
        applyBatch(CardBatchMutation(favorite: isFavorite), to: cards)
    }

    // Revalidate scope at commit as another window/MCP may have changed the list
    // since the sheet opened. Rendering its toolbar uses the bound selection instead.
    private func liveSelection() -> [MemoryItem] {
        filteredItems(in: items.filter { selection.contains($0.id) && appState.includes($0) })
    }

    /// All batch edits funnel through `CardBatchMutation`, so the rules for which fields
    /// a bulk change may touch live in one tested place rather than per call site.
    private func applyBatch(_ mutation: CardBatchMutation, to cards: [MemoryItem]) {
        guard !cards.isEmpty else { return }
        var previousStates: [MemoryItemDTO] = []
        for card in cards {
            let current = card.asDTO
            let updated = mutation.applying(to: current)
            guard updated != current else { continue }
            previousStates.append(current)
            card.apply(dto: updated)
        }
        guard !previousStates.isEmpty else { return }
        if persist() {
            undoableOperation = .edit(previousStates, count: previousStates.count)
        }
    }

    private func confirmDeletion() {
        let targets = pendingDeletion
        pendingDeletion = []
        guard !targets.isEmpty else { return }
        do {
            let record = try CardDeletionCoordinator.delete(targets, context: modelContext)
            selection.subtract(record.cards.map(\.id))
            undoableOperation = .deletion(record, count: record.cards.count)
        } catch {
            modelContext.rollback()
            appState.globalErrorMessage = L10n.key(error.localizedDescription)
        }
    }

    private func undoLastOperation() {
        guard let operation = undoableOperation else { return }
        do {
            switch operation {
            case let .deletion(record, _):
                try CardDeletionCoordinator.restore(record, context: modelContext)
            case let .edit(previousStates, _):
                let byID = Dictionary(uniqueKeysWithValues: previousStates.map { ($0.id, $0) })
                for card in items where byID[card.id] != nil {
                    card.apply(dto: byID[card.id]!)
                }
                try modelContext.save()
            }
            // Retain the record until the write succeeds so a failed undo can retry.
            undoableOperation = nil
        } catch {
            modelContext.rollback()
            appState.globalErrorMessage = L10n.key(error.localizedDescription)
        }
    }

    /// Every mutation happens before the save, so `rollback()` is enough to undo it.
    /// Reporting through `globalErrorMessage` keeps the failure on screen until the
    /// user dismisses it, instead of silently contradicting what the list shows.
    @discardableResult
    private func persist() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            appState.globalErrorMessage = L10n.key(error.localizedDescription)
            return false
        }
    }
}

/// One step of undo for the operations that destroy or bulk-rewrite user data.
///
/// Deliberately not wired into the Edit menu: replacing the standard Undo command would
/// take Command-Z away from every text field in the app, so this is a scoped, explicit
/// affordance instead.
private enum UndoableCardOperation {
    case deletion(DeletedCardRecord, count: Int)
    case edit([MemoryItemDTO], count: Int)

    var message: String {
        switch self {
        case let .deletion(_, count): UI("已删除 \(count) 张卡片")
        case let .edit(_, count): UI("已修改 \(count) 张卡片")
        }
    }
}

private struct MemoryItemRow: View {
    let item: MemoryItem

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                term.frame(maxWidth: .infinity, alignment: .leading)
                definition.frame(maxWidth: .infinity, alignment: .leading)
                status.frame(width: 70, alignment: .trailing)
            }
            .frame(minWidth: 460)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    term
                    definition
                }
                Spacer(minLength: 0)
                status
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .help(item.normalizedTags.joined(separator: " · "))
    }

    private var term: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(item.frontText)
                .font(.system(size: 18, weight: .medium, design: .serif))
                .lineLimit(2)
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .font(LingoVaultType.caption)
                    .accessibilityLabel(UI("已收藏"))
            }
        }
    }

    private var definition: some View {
        Text(item.backText.isEmpty ? UI("尚未填写背面") : item.backText)
            .font(LingoVaultType.body)
            .foregroundStyle(.secondary)
            .lineLimit(2)
    }

    private var status: some View {
        Label(
            item.isNewCard ? UI("新卡") : (item.isDue ? UI("待复习") : L10n.key(item.cardKind.displayName)),
            systemImage: item.isNewCard ? "circle.dashed" : (item.isDue ? "clock" : "rectangle.stack")
        )
        .font(LingoVaultType.metadata)
        .foregroundStyle(.secondary)
        .fixedSize()
    }
}

private struct LibraryInspector: View {
    let cards: [MemoryItem]
    let edit: (MemoryItem) -> Void

    var body: some View {
        Group {
            if cards.count == 1, let card = cards.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        HStack {
                            Label(UI("卡片详情"), systemImage: "doc.text.magnifyingglass")
                                .font(LingoVaultType.metadata)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if card.isFavorite {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(LingoVaultTheme.accentOrange)
                                    .accessibilityLabel(UI("已收藏"))
                            }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            Text(card.frontText)
                                .font(.system(size: 28, weight: .medium, design: .serif))
                            if let phonetic = card.phonetic, !phonetic.isEmpty {
                                Text(phonetic).foregroundStyle(.secondary)
                            }
                            Text(card.backText.isEmpty ? UI("尚未填写背面") : card.backText)
                                .font(.system(size: 15))
                                .foregroundStyle(card.backText.isEmpty ? .secondary : .primary)
                        }
                        Divider()
                        if let context = card.contextText, !context.isEmpty {
                            detailSection(UI("上下文"), text: context)
                        }
                        if let notes = card.notes, !notes.isEmpty {
                            detailSection(UI("笔记"), text: notes)
                        }
                        if !card.normalizedTags.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(UI("标签")).font(LingoVaultType.metadata).foregroundStyle(.secondary)
                                FlowTagList(tags: card.normalizedTags)
                            }
                        }
                        VStack(spacing: 12) {
                            LabeledContent(UI("复习次数"), value: UI("\(max(0, card.reviewCount)) 次"))
                            LabeledContent(UI("下次复习")) {
                                if card.isNewCard { Text(UI("尚未开始")) }
                                else if card.isDue { Text(UI("已到期")).foregroundStyle(LingoVaultTheme.accentOrange) }
                                else if let due = card.dueAt { Text(due, style: .date) }
                            }
                            LabeledContent(UI("创建日期")) { Text(card.createdAt, style: .date) }
                        }
                        .font(LingoVaultType.metadata)
                        .foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .safeAreaInset(edge: .bottom) {
                    Button { edit(card) } label: {
                        Label(UI("编辑卡片"), systemImage: "pencil")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(VaultGlassButtonStyle())
                    .controlSize(.large)
                    .padding(16)
                }
            } else {
                VStack(spacing: 14) {
                    VaultSymbolTile(symbol: cards.isEmpty ? "rectangle.and.text.magnifyingglass" : "square.stack", tint: .secondary, size: 44)
                    Text(cards.isEmpty ? UI("选择卡片") : UI("已选择 \(cards.count) 张卡片"))
                        .font(LingoVaultType.sectionTitle)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(VaultPageBackground())
    }

    private func detailSection(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(LingoVaultType.metadata).foregroundStyle(.secondary)
            Text(text).font(LingoVaultType.body).lineSpacing(4)
        }
    }
}

struct MemoryItemDraft: Equatable {
    /// Only used when creating a card, where the whole point is one fast paste that
    /// `SmartCaptureParser` splits. Editing binds `frontText`/`backText` directly.
    var captureText: String = ""
    var frontText: String = ""
    var backText: String = ""
    var frontLanguageCode: String = ""
    var backLanguageCode: String = ""
    var contextText: String = ""
    var notes: String = ""
    var phonetic: String = ""
    var primaryRootTag: String?
    var secondaryTagPaths: [String] = []
    var preservedTagPaths: [String] = []
    /// Tags belonging to a different root than the one the editor inferred. The editor
    /// cannot show them (it is single-root by design) but must not delete them either.
    var foreignTagPaths: [String] = []
    var source: String = "manual"
    var storedContentDomain: ContentDomain = .mixed
    var storedCardKind: CardKind = .term

    func effectiveBackText(isEditing: Bool) -> String {
        let explicit = backText.trimmingCharacters(in: .whitespacesAndNewlines)
        if isEditing { return explicit }
        return explicit.isEmpty
            ? SmartCaptureParser.parse(captureText).backText.trimmingCharacters(in: .whitespacesAndNewlines)
            : explicit
    }

    /// A response belongs to the exact draft that requested it, not a newly typed
    /// prompt or tag. Existing content, including parsed bilingual input, wins.
    mutating func applyAssistResponse(
        _ response: ItemAssistResponse,
        requestedDraft: Self,
        isEditing: Bool
    ) -> Bool {
        guard self == requestedDraft else { return false }
        if effectiveBackText(isEditing: isEditing).isEmpty { backText = response.backText }
        if contextText.isEmpty { contextText = response.contextText ?? "" }
        if notes.isEmpty { notes = response.notes ?? "" }
        if phonetic.isEmpty { phonetic = response.phonetic ?? "" }
        return true
    }
}

struct MemoryItemEditorView: View {
    @Environment(AppState.self) private var workspace
    @State private var studyTrack: StudyTrack = .all
    @State private var studyKind: StudyKind = .vocabulary
    @State private var seededTrack = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(SettingsStore.self) private var settingsStore
    @Query(sort: \MemoryItem.createdAt, order: .reverse) private var existingCards: [MemoryItem]

    let item: MemoryItem?
    let allTags: [String]

    @State private var draft: MemoryItemDraft
    @State private var newPrimaryTagName = ""
    @State private var newSecondaryTagName = ""
    @State private var generation = AIGenerationState()
    private var isGenerating: Bool { generation.isRunning }
    @State private var aiTask: Task<Void, Never>?
    @State private var aiErrorMessage: String?
    @State private var saveErrorMessage: String?
    @State private var duplicateMessage: String?

    private let aiService = AIService()
    private let recommendedRoots = ["语言", "计算机"]
    private let recommendedChildren: [String: [String]] = [
        "语言": ["语言/英语"],
        "计算机": ["计算机/LLM"],
    ]

    private var isEditingExistingCard: Bool { item != nil }

    private var parsedCapture: SmartCaptureResult {
        SmartCaptureParser.parse(draft.captureText)
    }

    private var effectiveFrontText: String {
        let explicit = draft.frontText.trimmingCharacters(in: .whitespacesAndNewlines)
        if isEditingExistingCard { return explicit }
        return explicit.isEmpty
            ? parsedCapture.frontText.trimmingCharacters(in: .whitespacesAndNewlines)
            : explicit
    }

    private var effectiveBackText: String {
        draft.effectiveBackText(isEditing: isEditingExistingCard)
    }

    private var isSaveDisabled: Bool {
        effectiveFrontText.isEmpty || (draft.primaryRootTag == nil && studyTrack == .all)
    }

    init(item: MemoryItem?, allTags: [String]) {
        let normalizedTags = (item?.normalizedTags ?? []).filter { !$0.lowercased().hasPrefix("study/") }
        let inferredRoot = normalizedTags
            .compactMap(TagPath.root(of:))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .first
        let immediateSecondary: Set<String> = Set(
            normalizedTags.compactMap { tag -> String? in
                guard let root = inferredRoot,
                      let child = TagPath.immediateChildName(of: tag, under: root)
                else { return nil }
                return "\(root)/\(child)"
            }
        )
        let preservedTagPaths = normalizedTags.filter { tag in
            guard let root = inferredRoot else { return false }
            let normalized = TagPath.normalize(tag)
            let secondary = immediateSecondary.contains(normalized)
            return TagPath.root(of: normalized) == root && normalized != root && !secondary
        }
        let foreignTagPaths = normalizedTags.filter { TagPath.root(of: $0) != inferredRoot }

        self.item = item
        self.allTags = allTags.filter { !$0.lowercased().hasPrefix("study/") }
        _draft = State(initialValue: MemoryItemDraft(
            captureText: "",
            frontText: item?.frontText ?? "",
            backText: item?.backText ?? "",
            frontLanguageCode: item?.frontLanguageCode ?? "",
            backLanguageCode: item?.backLanguageCode ?? "",
            contextText: item?.contextText ?? "",
            notes: item?.notes ?? "",
            phonetic: item?.phonetic ?? "",
            primaryRootTag: inferredRoot,
            secondaryTagPaths: Array(immediateSecondary).sorted(),
            preservedTagPaths: preservedTagPaths,
            foreignTagPaths: foreignTagPaths,
            source: item?.source ?? "manual",
            storedContentDomain: item?.contentDomain ?? .mixed,
            storedCardKind: item?.cardKind ?? .term
        ))
    }

    var body: some View {
        Form {
            Section(UI("学习分类")) {
                Picker(UI("学习范围"), selection: $studyTrack) {
                    ForEach(StudyTrack.allCases, id: \.self) { t in Text(L10n.key(t == .all ? UI("自动识别") : t.title)).tag(t) }
                }
                if studyTrack.supportsKinds {
                    Picker(UI("内容类型"), selection: $studyKind) {
                        ForEach([StudyKind.vocabulary, .grammar], id: \.self) { k in Text(L10n.key(k.title)).tag(k) }
                    }
                }
            }
            .onAppear {
                guard !seededTrack else { return }; seededTrack = true
                if let item, item.tagPaths.contains(where: { $0.lowercased().hasPrefix("study/") }) {
                    let result = StudyIndex.classify(tags: item.tagPaths, language: item.frontLanguageCode, domain: item.contentDomain)
                    studyTrack = result.0; studyKind = result.1 == .grammar ? .grammar : .vocabulary
                } else if item == nil {
                    studyTrack = workspace.track; studyKind = workspace.kind == .grammar ? .grammar : .vocabulary
                    if let tag = workspace.currentView?.tag, let root = TagPath.root(of: tag) {
                        draft.primaryRootTag = root
                        if tag != root { draft.preservedTagPaths = [tag] }
                    }
                }
            }
            tagSection
            contentSection
            supplementSection
            assistSection
            scheduleSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(.regularMaterial)
        .navigationTitle(isEditingExistingCard ? UI("编辑卡片") : UI("新建卡片"))
        .frame(
            minWidth: CGFloat(AppWindowLayout.editorMinimum.width),
            idealWidth: CGFloat(AppWindowLayout.editorIdeal.width),
            minHeight: CGFloat(AppWindowLayout.editorMinimum.height)
        )
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(UI("关闭")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isEditingExistingCard ? UI("保存更改") : UI("添加到词库")) { save() }
                    .buttonStyle(VaultGlassButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaveDisabled)
                    .help(isSaveDisabled ? UI("需要填写记忆内容并选择主标签") : UI("保存卡片"))
            }
        }
        .alert(
            UI("无法保存卡片"),
            isPresented: Binding(
                get: { saveErrorMessage != nil },
                set: { if !$0 { saveErrorMessage = nil } }
            )
        ) {
            Button(UI("好"), role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "")
        }
        .alert(
            UI("发现重复卡片"),
            isPresented: Binding(
                get: { duplicateMessage != nil },
                set: { if !$0 { duplicateMessage = nil } }
            )
        ) {
            Button(UI("好"), role: .cancel) { duplicateMessage = nil }
        } message: {
            Text(duplicateMessage ?? UI("词库中已有相同正面内容。"))
        }
        .onDisappear { cancelGeneration() }
    }

    @ViewBuilder
    private var contentSection: some View {
        if isEditingExistingCard {
            Section(UI("内容")) {
                TextField(UI("正面"), text: $draft.frontText, axis: .vertical)
                    .lineLimit(1...4)
                TextField(UI("背面"), text: $draft.backText, axis: .vertical)
                    .lineLimit(1...6)
            }
        } else {
            Section(UI("记忆内容")) {
                TextField(
                    UI("记忆内容"),
                    text: $draft.captureText,
                    prompt: Text(UI("输入一个单词、短语、问题，或写成“正面 - 背面”")),
                    axis: .vertical
                )
                .lineLimit(2...6)
                .labelsHidden()

                LabeledContent(UI("正面"), value: effectiveFrontText.isEmpty ? UI("等待输入") : effectiveFrontText)
                LabeledContent(UI("背面"), value: effectiveBackText.isEmpty ? UI("可留空或用 AI 补全") : effectiveBackText)
            }
        }
    }

    private var supplementSection: some View {
        Section(UI("补充")) {
            TextField(UI("例句 / 上下文"), text: $draft.contextText, axis: .vertical)
                .lineLimit(1...5)
            TextField(UI("笔记"), text: $draft.notes, axis: .vertical)
                .lineLimit(1...5)
            TextField(UI("音标"), text: $draft.phonetic)
        }
    }

    private var assistSection: some View {
        Section(UI("AI 补全")) {
            Button {
                startGeneration()
            } label: {
                if isGenerating {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(UI("正在生成"))
                    }
                } else {
                    Label(UI("按主标签补全背面、例句和笔记"), systemImage: "sparkles")
                }
            }
            .disabled(draft.primaryRootTag == nil || effectiveFrontText.isEmpty || isGenerating)

            if isGenerating {
                Button(UI("取消生成")) { cancelGeneration() }
            }

            Text(assistHintText)
                .font(LingoVaultType.metadata)
                .foregroundStyle(.secondary)

            if let aiErrorMessage {
                Label(aiErrorMessage, systemImage: "exclamationmark.triangle")
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(LingoVaultTheme.accentRed)
            }
        }
    }

    /// Read-only, and only for a saved card. The scheduler drives everything the user
    /// sees on 今天 and 复习, but its state was invisible everywhere — so a card that had
    /// silently drifted to a 10-year interval looked identical to a healthy one.
    @ViewBuilder
    private var scheduleSection: some View {
        if let item {
            Section(UI("复习状态")) {
                LabeledContent(UI("下次复习"), value: Self.dueDescription(for: item))
                LabeledContent(UI("当前间隔"), value: item.scheduledDays > 0 ? UI("\(item.scheduledDays) 天") : UI("未安排"))
                LabeledContent(UI("复习次数"), value: UI("\(max(0, item.reviewCount)) 次"))
                LabeledContent(UI("遗忘次数"), value: UI("\(max(0, item.lapseCount)) 次"))
                if let lastReviewedAt = item.lastReviewedAt {
                    LabeledContent(UI("上次复习")) {
                        Text(lastReviewedAt, format: .dateTime.year().month().day())
                    }
                }
                LabeledContent(UI("来源"), value: draft.source)
            }
        }
    }

    private static func dueDescription(for item: MemoryItem) -> String {
        guard item.reviewCount > 0 else { return UI("新卡，尚未开始") }
        guard let dueAt = item.dueAt else { return UI("待复习") }
        if dueAt <= .now { return UI("已到期") }
        return dueAt.formatted(date: .abbreviated, time: .shortened)
    }

    private var assistHintText: String {
        if draft.primaryRootTag == nil { return UI("先选主标签后才能使用 AI 补全。") }
        if settingsStore.backend == nil { return UI("请先在设置中配置 AI 服务。") }
        return strategyHintText
    }

    private func startGeneration() {
        cancelGeneration()
        guard let configuration = settingsStore.backend else {
            aiErrorMessage = UI("请先在设置中配置 AI 服务。")
            return
        }
        guard draft.primaryRootTag != nil else {
            aiErrorMessage = UI("请先选择一个主标签，再使用 AI 补全。")
            return
        }

        let token = generation.begin()
        let requestedDraft = draft
        let frontText = effectiveFrontText
        let backText = effectiveBackText
        let strategy = strategyContext
        aiErrorMessage = nil
        aiTask = Task { @MainActor in
            defer {
                if generation.finish(token) { aiTask = nil }
            }
            do {
                let response = try await aiService.completeItem(
                    frontText: frontText,
                    backText: backText,
                    contextText: requestedDraft.contextText,
                    notesText: requestedDraft.notes,
                    strategy: strategy,
                    configuration: configuration
                )
                try Task.checkCancellation()
                guard generation.isCurrent(token) else { return }
                guard draft.applyAssistResponse(
                    response,
                    requestedDraft: requestedDraft,
                    isEditing: isEditingExistingCard
                ) else {
                    aiErrorMessage = UI("内容已变更，本次结果未应用。请重新生成。")
                    return
                }
                for tag in response.suggestedTags.map(TagPath.normalize)
                where shouldAcceptSuggestedTag(tag) {
                    if tag.split(separator: "/").count <= 2 { addSecondaryTagPath(tag) }
                }
            } catch {
                guard !Task.isCancelled, generation.isCurrent(token) else { return }
                aiErrorMessage = L10n.key(error.localizedDescription)
            }
        }
    }

    private func cancelGeneration() {
        generation.cancel()
        aiTask?.cancel()
        aiTask = nil
    }

    private func save() {
        let candidateFront = effectiveFrontText
        let otherCards = existingCards
            .filter { $0.id != item?.id && (studyTrack == .all || StudyIndex.classify(tags: $0.tagPaths, language: $0.frontLanguageCode, domain: $0.contentDomain).0 == studyTrack) }
            .map(\.snapshot)
        if let duplicate = CardDuplicateMatcher.firstMatch(
            frontText: candidateFront,
            in: otherCards
        ) {
            duplicateMessage = UI("词库中已有“\(duplicate.frontText)”这张卡片。请修改正面内容，或在词库中编辑已有卡片。")
            return
        }

        let target = item ?? MemoryItem()
        target.frontText = candidateFront
        target.backText = effectiveBackText
        // Editing must not silently reclassify a card: only a fresh capture derives its
        // kind from the parser.
        target.cardKind = isEditingExistingCard ? draft.storedCardKind : parsedCapture.cardKind
        target.contentDomain = resolvedContentDomain
        target.frontLanguageCode = draft.frontLanguageCode.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        target.backLanguageCode = draft.backLanguageCode.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        target.contextText = draft.contextText.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        target.notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        target.phonetic = draft.phonetic.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        // Provenance is not editable here, so an edit must not overwrite it with "manual".
        target.source = draft.source
        var ordinary = persistedTagPaths.filter { !$0.lowercased().hasPrefix("study/") }
        if !isEditingExistingCard, let lens = workspace.currentView, !lens.tag.isEmpty,
           (lens.track == .all || lens.track == studyTrack), !ordinary.contains(lens.tag) { ordinary.append(lens.tag) }
        target.tagPaths = StudyIndex.tags(ordinary, track: studyTrack, kind: studyKind)
        if studyTrack != .all {
            target.contentDomain = studyTrack.supportsKinds ? .language : .knowledge
            if let code = studyTrack.language { target.frontLanguageCode = code }
        }
        target.updatedAt = .now
        if !isEditingExistingCard {
            target.createdAt = .now
            modelContext.insert(target)
        }

        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            saveErrorMessage = L10n.key(error.localizedDescription)
        }
    }

    /// Keeps a meaningful stored domain rather than collapsing it to the tag-derived
    /// guess every time the card is opened.
    private var resolvedContentDomain: ContentDomain {
        let derived: ContentDomain = strategyContext.kind == .language ? .language : .knowledge
        // An explicit stored classification survives an unrelated edit, but retagging the
        // card re-derives it — otherwise moving a card from 语言 to 计算机 left the domain
        // pinned to "language" forever, and Review kept using the stale value.
        if isEditingExistingCard,
           draft.storedContentDomain != .mixed,
           Set(item?.normalizedTags ?? []) == Set(persistedTagPaths) {
            return draft.storedContentDomain
        }
        return derived
    }

    private var primaryRootOptions: [String] {
        Array(Set(recommendedRoots + allTags.compactMap(TagPath.root(of:)) + [draft.primaryRootTag].compactMap { $0 }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// What the editor's own controls describe. Drives the AI strategy, so it must stay
    /// single-root.
    private var selectedTagPaths: [String] {
        var tags: [String] = []
        if let root = draft.primaryRootTag {
            tags.append(root)
        }
        tags.append(contentsOf: draft.secondaryTagPaths)
        tags.append(contentsOf: draft.preservedTagPaths.filter { path in
            guard let root = draft.primaryRootTag else { return false }
            return TagPath.root(of: path) == root
        })
        return Array(Set(tags.map(TagPath.normalize).filter { !$0.isEmpty }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// What actually gets written: the editor's tags plus the other-root tags it cannot
    /// display. Saving used to drop those, silently removing the card from every filter
    /// on the tags it did not show.
    private var persistedTagPaths: [String] {
        Array(Set(selectedTagPaths + draft.foreignTagPaths.map(TagPath.normalize).filter { !$0.isEmpty }))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var strategyContext: AICardStrategyContext {
        let fallback: ContentDomain = draft.primaryRootTag == "语言" ? .language : .mixed
        return AICardStrategy.resolve(tagPaths: selectedTagPaths, fallbackDomain: fallback)
    }

    private var strategyHintText: String {
        switch strategyContext.kind {
        case .language:
            UI("语言类会优先生成中文释义，并保留原语言例句。")
        case .general:
            UI("非语言类会优先生成中文概念解释，并保留原文例子或关键句。")
        }
    }

    private var tagSection: some View {
        Section(UI("标签")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(UI("主标签（必选）"))
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
                TagFlowLayout(spacing: 8) {
                    ForEach(primaryRootOptions, id: \.self) { root in
                        VaultChoiceChip(title: root, isSelected: draft.primaryRootTag == root) {
                            selectPrimaryRoot(root)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                TextField(UI("新建主标签"), text: $newPrimaryTagName, prompt: Text(UI("例如：哲学")))
                    .onSubmit(addPrimaryRoot)
                Button(UI("添加")) { addPrimaryRoot() }
                    .disabled(newPrimaryTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let root = draft.primaryRootTag {
                if !secondaryOptions(for: root).isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(UI("二级标签（可选）"))
                            .font(LingoVaultType.metadata)
                            .foregroundStyle(.secondary)
                        TagFlowLayout(spacing: 8) {
                            ForEach(secondaryOptions(for: root), id: \.self) { tag in
                                VaultChoiceChip(
                                    title: tag.components(separatedBy: "/").last ?? tag,
                                    isSelected: draft.secondaryTagPaths.contains(tag)
                                ) {
                                    toggleSecondaryTag(tag)
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField(UI("新建二级标签"), text: $newSecondaryTagName, prompt: Text(UI("例如：英语 或 LLM")))
                        .onSubmit(addSecondaryTag)
                    Button(UI("添加")) { addSecondaryTag() }
                        .disabled(newSecondaryTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if !selectedTagPaths.isEmpty {
                LabeledContent(UI("将保存")) {
                    FlowTagList(tags: selectedTagPaths) { tag in removeTag(tag) }
                }
            }

            if !draft.foreignTagPaths.isEmpty {
                LabeledContent(UI("其他标签（保留）")) {
                    FlowTagList(tags: draft.foreignTagPaths)
                }
            }
        }
    }

    private func selectPrimaryRoot(_ root: String) {
        let normalized = TagPath.normalize(root)
        guard !normalized.isEmpty, draft.primaryRootTag != normalized else { return }

        preserveCurrentRootTags(beforeSwitchingTo: normalized)

        // Exactly one list owns each path. Paths under the newly chosen root move out of
        // the read-only "foreign" set into the editable ones — otherwise their chips
        // rendered as unselected, could not be removed, and were silently re-added on
        // save from the foreign list.
        let reclaimed = draft.foreignTagPaths.filter { TagPath.root(of: $0) == normalized }
        draft.foreignTagPaths.removeAll { TagPath.root(of: $0) == normalized }

        draft.primaryRootTag = normalized
        draft.secondaryTagPaths = (draft.secondaryTagPaths + reclaimed.filter { $0.split(separator: "/").count == 2 })
            .filter { TagPath.root(of: $0) == normalized }
            .uniquedAndSorted()
        draft.preservedTagPaths = (draft.preservedTagPaths + reclaimed.filter { $0.split(separator: "/").count > 2 })
            .filter { TagPath.root(of: $0) == normalized }
            .uniquedAndSorted()
    }

    private func addPrimaryRoot() {
        let normalized = TagPath.normalize(newPrimaryTagName)
        guard !normalized.isEmpty else { return }
        // A newly typed root follows the same switch path as a suggested root. This
        // preserves the old root and also reclaims any existing children under the new
        // root, so the two entry points cannot drift into different data-loss behaviour.
        selectPrimaryRoot(normalized)
        newPrimaryTagName = ""
    }

    /// The editor exposes one root at a time, but a card may legitimately carry tags from
    /// several roots. Moving the currently visible root to `foreignTagPaths` before a
    /// switch keeps those paths attached to the card and makes the preservation explicit
    /// in the UI. Without this, choosing another root looked harmless but deleted the old
    /// root and every child on the next save.
    private func preserveCurrentRootTags(beforeSwitchingTo newRoot: String) {
        guard let currentRoot = draft.primaryRootTag, currentRoot != newRoot else { return }
        let currentTags = selectedTagPaths
        draft.foreignTagPaths = Array(
            Set(draft.foreignTagPaths + currentTags)
        )
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func secondaryOptions(for root: String) -> [String] {
        let recommended = recommendedChildren[root] ?? []
        let existing = allTags.compactMap { tag -> String? in
            guard let child = TagPath.immediateChildName(of: tag, under: root) else { return nil }
            return "\(root)/\(child)"
        }
        let selected = draft.secondaryTagPaths.filter { TagPath.root(of: $0) == root }
        return Array(Set(recommended + existing + selected))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func toggleSecondaryTag(_ tag: String) {
        if draft.secondaryTagPaths.contains(tag) {
            draft.secondaryTagPaths.removeAll { $0 == tag }
        } else {
            addSecondaryTagPath(tag)
        }
    }

    private func addSecondaryTag() {
        guard let root = draft.primaryRootTag else { return }
        let child = TagPath.normalize(newSecondaryTagName)
        guard !child.isEmpty else { return }
        addSecondaryTagPath("\(root)/\(child)")
        newSecondaryTagName = ""
    }

    private func addSecondaryTagPath(_ path: String) {
        let normalized = TagPath.normalize(path)
        guard !normalized.isEmpty else { return }
        guard let root = draft.primaryRootTag, TagPath.root(of: normalized) == root else { return }
        // The bare root is already the primary tag; accepting it as a secondary would
        // render the same chip twice with a meaningless toggle.
        guard normalized != root else { return }
        if !draft.secondaryTagPaths.contains(normalized) {
            draft.secondaryTagPaths.append(normalized)
            draft.secondaryTagPaths.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    private func removeTag(_ tag: String) {
        let normalized = TagPath.normalize(tag)
        if draft.primaryRootTag == normalized {
            draft.primaryRootTag = nil
            draft.secondaryTagPaths = []
            draft.preservedTagPaths = []
            return
        }
        draft.secondaryTagPaths.removeAll { $0 == normalized }
        draft.preservedTagPaths.removeAll { $0 == normalized }
    }

    private func shouldAcceptSuggestedTag(_ tag: String) -> Bool {
        guard !tag.isEmpty, let root = draft.primaryRootTag else { return false }
        return TagPath.root(of: tag) == root
    }
}

/// Bulk edit for a selection of cards.
///
/// Every control starts at "不变" so the sheet can only ever do what the user explicitly
/// asked for, and the footer states the affected count before anything is committed —
/// DESIGN.md requires showing batch scope and count before a destructive or bulk change.
private struct BatchEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    let cards: [MemoryItemSnapshot]
    let allTags: [String]
    let apply: (CardBatchMutation) -> Void

    @State private var tagsToAdd: Set<String> = []
    @State private var tagsToRemove: Set<String> = []
    @State private var newTagText = ""
    @State private var favorite: Bool?
    @State private var template: CardTemplate?

    /// Tags actually present in the selection — the only ones worth offering to remove.
    private var removableTags: [String] {
        Array(Set(cards.flatMap(\.tagPaths))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var addableTags: [String] {
        Array(Set(allTags).union(tagsToAdd))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var mutation: CardBatchMutation {
        CardBatchMutation(
            addTagPaths: Array(tagsToAdd),
            removeTagPaths: Array(tagsToRemove),
            template: template,
            favorite: favorite
        )
    }

    /// Computed against the real mutation, so the count reflects cards that actually
    /// change rather than cards that merely happen to be selected.
    private var affectedCount: Int {
        cards.reduce(into: 0) { total, snapshot in
            let dto = MemoryItemDTO(
                id: snapshot.id,
                frontText: snapshot.frontText,
                backText: snapshot.backText,
                cardKind: snapshot.cardKind,
                contentDomain: snapshot.contentDomain,
                tagPaths: snapshot.tagPaths,
                source: snapshot.source,
                isFavorite: snapshot.isFavorite
            )
            if mutation.applying(to: dto) != dto { total += 1 }
        }
    }

    private var hasChanges: Bool {
        !tagsToAdd.isEmpty || !tagsToRemove.isEmpty || favorite != nil || template != nil
    }

    var body: some View {
        Form {
            Section(UI("添加标签")) {
                if addableTags.isEmpty {
                    Text(UI("还没有可用的标签。"))
                        .font(LingoVaultType.metadata)
                        .foregroundStyle(.secondary)
                } else {
                    TagFlowLayout(spacing: 8) {
                        ForEach(addableTags, id: \.self) { tag in
                            VaultChoiceChip(title: tag, isSelected: tagsToAdd.contains(tag)) {
                                toggle(tag, in: &tagsToAdd, opposing: &tagsToRemove)
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    TextField(UI("新建标签"), text: $newTagText, prompt: Text(UI("例如：语言/英语")))
                        .onSubmit(addTypedTag)
                    Button(UI("添加")) { addTypedTag() }
                        .disabled(TagPath.normalize(newTagText).isEmpty)
                }
            }

            if !removableTags.isEmpty {
                Section(UI("移除标签")) {
                    TagFlowLayout(spacing: 8) {
                        ForEach(removableTags, id: \.self) { tag in
                            VaultChoiceChip(title: tag, isSelected: tagsToRemove.contains(tag)) {
                                toggle(tag, in: &tagsToRemove, opposing: &tagsToAdd)
                            }
                        }
                    }
                }
            }

            Section(UI("其他")) {
                Picker(UI("收藏"), selection: $favorite) {
                    Text(UI("不变")).tag(Bool?.none)
                    Text(UI("收藏")).tag(Bool?.some(true))
                    Text(UI("取消收藏")).tag(Bool?.some(false))
                }
                .pickerStyle(.segmented)

                Picker(UI("卡片类型"), selection: $template) {
                    Text(UI("不变")).tag(CardTemplate?.none)
                    ForEach(CardTemplate.allCases) { option in
                        Text(L10n.key(option.displayName)).tag(CardTemplate?.some(option))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(UI("批量编辑 \(cards.count) 张卡片"))
        .frame(minWidth: 520, minHeight: 460)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Text(scopeSummary)
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, LingoVaultSpacing.compactInset)
            .padding(.vertical, 8)
            .background(LingoVaultTheme.panelFill)
            .overlay(alignment: .top) { Divider() }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(UI("取消")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(UI("应用")) {
                    apply(mutation)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!hasChanges || affectedCount == 0)
            }
        }
    }

    private var scopeSummary: String {
        guard hasChanges else { return UI("选择要统一修改的内容。") }
        guard affectedCount > 0 else { return UI("所选卡片已经是这个状态，不会有任何改动。") }
        return UI("将修改 \(affectedCount) / \(cards.count) 张卡片。其余卡片已经是目标状态。")
    }

    /// Adding and removing the same tag would cancel out, so selecting one clears the other.
    private func toggle(_ tag: String, in set: inout Set<String>, opposing: inout Set<String>) {
        if set.contains(tag) {
            set.remove(tag)
        } else {
            set.insert(tag)
            opposing.remove(tag)
        }
    }

    private func addTypedTag() {
        let normalized = TagPath.normalize(newTagText)
        guard !normalized.isEmpty else { return }
        tagsToAdd.insert(normalized)
        tagsToRemove.remove(normalized)
        newTagText = ""
    }
}

struct TagFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    let allTags: [String]

    private var flattenedTree: [(path: String, depth: Int)] {
        flatten(nodes: TagTreeBuilder.build(from: allTags))
    }

    private var matchModeBinding: Binding<TagMatchMode> {
        Binding(
            get: { appState.tagMatchMode },
            set: { appState.tagMatchMode = $0 }
        )
    }

    var body: some View {
        Form {
            Section(UI("匹配逻辑")) {
                Picker(UI("逻辑"), selection: matchModeBinding) {
                    Text(UI("任一匹配")).tag(TagMatchMode.any)
                    Text(UI("全部匹配")).tag(TagMatchMode.all)
                }
                .pickerStyle(.segmented)
            }

            Section(UI("标签")) {
                if flattenedTree.isEmpty {
                    ContentUnavailableView(
                        UI("还没有标签"),
                        systemImage: "tag",
                        description: Text(UI("给卡片加上主标签后就能在这里筛选。"))
                    )
                } else {
                    ForEach(flattenedTree, id: \.path) { node in
                        tagRow(path: node.path, depth: node.depth)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(UI("标签筛选"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(UI("关闭")) { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(UI("清空")) { appState.clearFilters() }
                    .disabled(appState.selectedTagPaths.isEmpty)
            }
        }
    }

    private func tagRow(path: String, depth: Int) -> some View {
        let isSelected = appState.selectedTagPaths.contains(path)
        return Button {
            toggle(path)
        } label: {
            HStack {
                Text(path.components(separatedBy: "/").last ?? path)
                    .padding(.leading, CGFloat(depth) * 12)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isSelected ? UI("已选择") : UI("未选择"))
    }

    private func toggle(_ tag: String) {
        if appState.selectedTagPaths.contains(tag) {
            appState.selectedTagPaths.removeAll { $0 == tag }
        } else {
            appState.selectedTagPaths.append(tag)
            appState.selectedTagPaths.sort()
        }
    }

    private func flatten(nodes: [TagTreeNode], depth: Int = 0) -> [(path: String, depth: Int)] {
        nodes.flatMap { node in
            [(node.path, depth)] + flatten(nodes: node.children, depth: depth + 1)
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

private extension Array where Element == String {
    func uniquedAndSorted() -> [String] {
        Array(Set(self)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
