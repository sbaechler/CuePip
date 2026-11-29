import AppKit
import SwiftData
import SwiftUI

struct InboxView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    @Query(sort: \InboxItem.createdAt, order: .reverse) private var items: [InboxItem]
    @Query(sort: \MemoryItem.updatedAt, order: .reverse) private var cards: [MemoryItem]

    @State private var searchText = ""
    @State private var statusFilter: InboxItemStatus?
    @State private var selection: Set<UUID> = []
    @State private var errorMessage: String?
    @State private var duplicateMessage: String?
    @State private var showingDeleteConfirmation = false

    private var filteredItems: [InboxItem] {
        items.filter { item in
            let matchesStatus = statusFilter == nil || item.status == statusFilter
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesSearch = query.isEmpty
                || item.rawText.localizedStandardContains(query)
                || item.suggestedTagPaths.contains { $0.localizedStandardContains(query) }
                || (item.sourceTitle?.localizedStandardContains(query) ?? false)
            return matchesStatus && matchesSearch
        }
    }

    /// Resolved against the *visible* list. Resolving against `items` let a destructive
    /// toolbar action target rows the current filter had hidden, so the confirmation
    /// dialog described a count the user could not see.
    private var selectedItems: [InboxItem] {
        let selectedIDs = selection
        return filteredItems.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        Group {
            if items.isEmpty {
                emptyDesk
            } else {
                HSplitView {
                    VStack(spacing: 0) {
                        filterBar
                        Divider()
                        inboxList
                    }
                    .frame(minWidth: 300, idealWidth: 390)
                    .background(VaultPageBackground())
                    detail.frame(minWidth: 320, idealWidth: 480)
                        .background(VaultPageBackground())
                }
            }
        }
        .onChange(of: filteredItems.map(\.id)) { _, visible in
            selection.formIntersection(Set(visible))
        }
        .navigationTitle(UI("收件箱"))
        .toolbar { toolbarContent }
        .sheet(isPresented: Binding(
            get: { appState.isInboxCapturePresented },
            set: { appState.isInboxCapturePresented = $0 }
        )) {
            InboxCaptureView()
        }
        .alert(UI("操作失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(UI("好"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? UI("未知错误"))
        }
        .alert(UI("已跳过重复内容"), isPresented: Binding(
            get: { duplicateMessage != nil },
            set: { if !$0 { duplicateMessage = nil } }
        )) {
            Button(UI("好"), role: .cancel) { duplicateMessage = nil }
        } message: {
            Text(duplicateMessage ?? UI("词库中已经有相同的卡片。"))
        }
        .confirmationDialog(
            UI("删除选中的 \(selectedItems.count) 条内容？"),
            isPresented: $showingDeleteConfirmation
        ) {
            Button(UI("删除"), role: .destructive, action: deleteSelection)
            Button(UI("取消"), role: .cancel) {}
        } message: {
            Text(UI("此操作不会删除已经生成的卡片。"))
        }
    }

    private var emptyDesk: some View {
        VStack(alignment: .leading, spacing: 0) {
            FolioHeading(title: UI("收集台"), detail: UI("收件箱 · 0 条内容"))
            Spacer()
            VStack(spacing: 15) {
                FolioPaperStack(word: nil, label: UI("待整理"), active: false)
                    .padding(.bottom, 10)
                Text(UI("记下第一条内容")).font(.system(size: 23, weight: .semibold))
                Text(UI("词、句子或一个想法，都可以先放在这里。"))
                    .font(LingoVaultType.body).foregroundStyle(.secondary)
                Button { appState.isInboxCapturePresented = true } label: {
                    Label(UI("记录内容"), systemImage: "square.and.pencil")
                }
                .buttonStyle(VaultGlassButtonStyle(prominent: true)).controlSize(.large)
                Text("⌘ ⇧ N").font(Folio.smallCaps).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity)
            Spacer()
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(VaultPageBackground())
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 14) {
            FolioHeading(title: UI("收集台"), detail: UI("当前范围 · \(filteredItems.count) 条"))
        HStack(spacing: 8) {
            TextField(UI("搜索收件箱"), text: $searchText)
                .textFieldStyle(.roundedBorder)
            Picker(UI("状态"), selection: $statusFilter) {
                Text(UI("全部")).tag(InboxItemStatus?.none)
                ForEach(InboxItemStatus.allCases, id: \.self) { status in
                    Text(L10n.key(status.displayName)).tag(Optional(status))
                }
            }
            .labelsHidden()
            .frame(width: 110)
        }
        }
        .padding(16)
        .background(VaultPaper.canvas)
    }

    @ViewBuilder
    private var inboxList: some View {
        if filteredItems.isEmpty {
            let isInboxEmpty = items.isEmpty
            ContentUnavailableView {
                Label(
                    isInboxEmpty ? UI("收件箱是空的") : UI("没有匹配内容"),
                    systemImage: isInboxEmpty ? "tray" : "line.3.horizontal.decrease.circle"
                )
            } description: {
                Text(isInboxEmpty ? UI("先记录下来，稍后再整理成卡片。") : UI("调整搜索词或状态筛选。"))
            } actions: {
                if isInboxEmpty {
                    Button(UI("记录内容")) { appState.isInboxCapturePresented = true }
                } else {
                    Button(UI("清除筛选"), action: clearFilters)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(filteredItems, selection: $selection) { item in
                InboxRow(item: item)
                    .tag(item.id)
                    .contextMenu {
                        Button(UI("转成卡片")) { convert([item]) }
                            .disabled(item.status == .converted)
                        Button(item.status == .ignored ? UI("恢复待整理") : UI("忽略")) {
                            setStatus(item.status == .ignored ? .pending : .ignored, for: [item])
                        }
                    }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)

        }
    }

    private func clearFilters() {
        searchText = ""
        statusFilter = nil
    }

    @ViewBuilder
    private var detail: some View {
        if selectedItems.count == 1, let item = selectedItems.first {
            InboxDetailView(item: item) { convert([item]) }
                .id(item.id)
        } else if selectedItems.count > 1 {
            VStack(alignment: .leading, spacing: 16) {
                Text(UI("已选择 \(selectedItems.count) 条"))
                    .font(LingoVaultType.pageTitle)
                Text(UI("批量操作只影响当前选择。"))
                    .font(LingoVaultType.body)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(UI("全部转成卡片")) { convert(selectedItems) }
                        .buttonStyle(VaultGlassButtonStyle(prominent: true))
                    Menu(UI("套用模板")) {
                        ForEach(CardTemplate.allCases) { template in
                            Button(L10n.key(template.displayName)) { setTemplate(template, for: selectedItems) }
                        }
                    }
                    Button(UI("忽略")) { setStatus(.ignored, for: selectedItems) }
                }
                Spacer()
            }
            .padding(LingoVaultSpacing.pageInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                FolioHeading(title: UI("整理概况"), detail: UI("收件箱 · \(items.count) 条内容"))
                Divider()
                ForEach(InboxItemStatus.allCases, id: \.self) { status in
                    Button {
                        searchText = ""
                        statusFilter = status
                    } label: {
                        HStack(spacing: 12) {
                            FolioLedgerLine(title: L10n.key(status.displayName), value: items.lazy.filter { $0.status == status }.count.formatted())
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(UI("显示\(L10n.key(status.displayName))的内容"))
                }
                Text(UI("选择左侧的一条内容，查看原文并整理成卡片。"))
                    .font(LingoVaultType.metadata).foregroundStyle(.secondary).padding(.top, 8)
            }
            .padding(28).frame(maxWidth: 450)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                captureClipboard()
            } label: {
                Label(UI("粘贴到收件箱"), systemImage: "doc.on.clipboard")
            }
            .help(UI("把剪贴板文本保存到收件箱"))

            if !selectedItems.isEmpty {
                Button { convert(selectedItems) } label: {
                    Label(UI("转成卡片"), systemImage: "arrow.right.square")
                }
                .disabled(selectedItems.allSatisfy { $0.status == .converted })
                .help(UI("把选中的内容转成卡片"))

                Button(role: .destructive) { showingDeleteConfirmation = true } label: {
                    Label(UI("删除"), systemImage: "trash")
                }
                .help(UI("删除选中的收件箱内容"))
            }
        }
    }

    private func captureClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            errorMessage = UI("剪贴板中没有可导入的文本。")
            return
        }
        let sourceURL = URL(string: text).flatMap { $0.scheme == "http" || $0.scheme == "https" ? $0.absoluteString : nil }
        modelContext.insert(InboxItem(rawText: text, sourceURL: sourceURL))
        save()
    }

    private func convert(_ candidates: [InboxItem]) {
        var convertedIDs: [UUID] = []
        var duplicateFronts: [String] = []
        let track = appState.track
        var occupiedFronts = CardFrontIndex(cards.lazy.filter {
            track == .all || StudyIndex.classify(tags: $0.tagPaths, language: $0.frontLanguageCode, domain: $0.contentDomain).0 == track
        }.map(\.frontText))

        for inboxItem in candidates where inboxItem.status != .converted {
            guard let dto = InboxCardConverter.makeCard(from: inboxItem.snapshot) else { continue }

            if let existingFront = occupiedFronts.reserve(dto.frontText) {
                duplicateFronts.append(UI("\(dto.frontText)（已有：\(existingFront)）"))
                continue
            }

            let card = MemoryItem(from: dto)
            appState.classifyNewCard(card)
            modelContext.insert(card)
            inboxItem.status = .converted
            inboxItem.convertedItemID = card.id
            inboxItem.updatedAt = .now
            convertedIDs.append(inboxItem.id)
        }

        // Selection is deliberately kept: the rows still exist, and DESIGN.md requires
        // preserving selection after a mutation whenever the object survives.
        let didPersist = convertedIDs.isEmpty ? true : save()
        if didPersist, !duplicateFronts.isEmpty {
            duplicateMessage = duplicateNotice(for: duplicateFronts)
        }
    }

    private func duplicateNotice(for fronts: [String]) -> String {
        let preview = fronts.prefix(3).joined(separator: "、")
        let suffix = fronts.count > 3 ? UI(" 等") : ""
        return UI("已跳过 \(fronts.count) 条内容，词库中已有相同正面：\(preview)\(suffix)。修改收件箱内容后可以再次转换。")
    }

    private func setTemplate(_ template: CardTemplate, for candidates: [InboxItem]) {
        for item in candidates {
            item.suggestedTemplate = template
            item.updatedAt = .now
        }
        save()
    }

    /// `.converted` is not terminal. Skipping converted rows here left any row whose
    /// generated card had since been deleted permanently stuck: it could be neither
    /// re-converted nor ignored, only destroyed along with its captured text.
    private func setStatus(_ status: InboxItemStatus, for candidates: [InboxItem]) {
        for item in candidates {
            item.status = status
            if status != .converted {
                item.convertedItemID = nil
            }
            item.updatedAt = .now
        }
        save()
    }

    private func deleteSelection() {
        for item in selectedItems { modelContext.delete(item) }
        if save() { selection.removeAll() }
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            modelContext.rollback()
            errorMessage = L10n.key(error.localizedDescription)
            return false
        }
    }
}

private struct InboxRow: View {
    let item: InboxItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VaultSymbolTile(
                symbol: item.suggestedTemplate.systemImage,
                tint: item.status == .converted ? LingoVaultTheme.accentGreen : VaultPaper.ink,
                size: 32
            )
        VStack(alignment: .leading, spacing: 8) {
            Text(item.rawText.replacingOccurrences(of: "\n", with: " "))
                .font(LingoVaultType.body)
                .lineLimit(2)
            HStack(spacing: 8) {
                Label(L10n.key(item.suggestedTemplate.displayName), systemImage: item.suggestedTemplate.systemImage)
                Text(L10n.key(item.status.displayName))
                Text(item.createdAt, style: .relative)
            }
            .font(LingoVaultType.metadata)
            .foregroundStyle(.secondary)
        }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Everything the detail pane edits lives in this draft, never bound straight to the
/// persisted model. `ModelContext.save()` is global: a live binding meant that abandoning
/// an edit here and then performing any unrelated action elsewhere — ignoring another
/// row, converting a card — silently committed the abandoned text, with no confirmation
/// and no way back.
private struct InboxDraft: Equatable {
    var rawText: String
    var templateRaw: String
    var tagsText: String
    var sourceTitle: String
    var sourceURL: String

    init(item: InboxItem) {
        rawText = item.rawText
        templateRaw = item.suggestedTemplateRaw
        tagsText = item.suggestedTagPaths.joined(separator: ", ")
        sourceTitle = item.sourceTitle ?? ""
        sourceURL = item.sourceURL ?? ""
    }

    func matches(_ item: InboxItem) -> Bool {
        rawText == item.rawText
            && templateRaw == item.suggestedTemplateRaw
            && tagsText == item.suggestedTagPaths.joined(separator: ", ")
            && sourceTitle == (item.sourceTitle ?? "")
            && sourceURL == (item.sourceURL ?? "")
    }
}

/// A cancelled request may finish after the next request has started. Only the
/// latest generation is allowed to clear the loading state or task reference.
enum AIPreviewTaskGate {
    static func accepts(input: InboxItemSnapshot, live: InboxItemSnapshot, draftMatches: Bool) -> Bool {
        draftMatches && live.status != .converted && live == input
    }

    static func shouldFinish(activeToken: Int, finishedToken: Int) -> Bool {
        activeToken == finishedToken
    }
}

private struct InboxDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(SettingsStore.self) private var settingsStore
    let item: InboxItem
    let convert: () -> Void

    @State private var draft: InboxDraft
    @State private var aiPreview: ItemAssistResponse?
    // Input captured only after committing the draft. Both completion and apply must
    // compare to this exact source; the same UUID can be edited in another window.
    @State private var previewInput: InboxItemSnapshot?
    @State private var isGeneratingPreview = false
    @State private var errorMessage: String?
    @State private var aiTask: Task<Void, Never>?
    @State private var aiGenerationToken = 0
    private let aiService = AIService()

    init(item: InboxItem, convert: @escaping () -> Void) {
        self.item = item
        self.convert = convert
        _draft = State(initialValue: InboxDraft(item: item))
    }

    private var hasUnsavedChanges: Bool { !draft.matches(item) }

    private var livePreviewInput: InboxItemSnapshot? {
        guard !item.isDeleted, item.modelContext != nil else { return nil }
        return item.snapshot
    }

    private var previewIsCurrent: Bool {
        guard let previewInput, let livePreviewInput else { return false }
        return AIPreviewTaskGate.accepts(input: previewInput, live: livePreviewInput, draftMatches: !hasUnsavedChanges)
    }

    var body: some View {
        Form {
            Section(UI("内容")) {
                TextEditor(text: $draft.rawText)
                    .font(LingoVaultType.body)
                    .frame(minHeight: 120)
            }
            Section(UI("整理")) {
                Picker(UI("模板"), selection: $draft.templateRaw) {
                    ForEach(CardTemplate.allCases) { template in
                        Label(L10n.key(template.displayName), systemImage: template.systemImage)
                            .tag(template.rawValue)
                    }
                }
                TextField(UI("标签，以逗号分隔"), text: $draft.tagsText)
            }
            Section(UI("来源（可选）")) {
                TextField(UI("来源标题"), text: $draft.sourceTitle)
                TextField(UI("网页地址"), text: $draft.sourceURL)
            }
            if hasUnsavedChanges {
                Section {
                    LabeledContent(UI("尚未保存")) {
                        HStack(spacing: 8) {
                            Button(UI("保存")) { save() }
                            Button(UI("放弃更改")) { draft = InboxDraft(item: item) }
                        }
                    }
                }
            }
            if let aiPreview, let previewInput, previewIsCurrent {
                Section(UI("AI 整理预览")) {
                    LabeledContent(UI("背面"), value: aiPreview.backText)
                    if let context = aiPreview.contextText, !context.isEmpty {
                        LabeledContent(UI("上下文"), value: context)
                    }
                    if !aiPreview.suggestedTags.isEmpty {
                        LabeledContent(UI("建议标签"), value: aiPreview.suggestedTags.joined(separator: "、"))
                    }
                    Button(UI("应用预览并生成卡片")) {
                        convertUsingPreview(aiPreview, from: previewInput)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(item.status == .converted)
                }
            }
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .toolbar {
            ToolbarItemGroup {
                Button(UI("保存")) { save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!hasUnsavedChanges)
                Button {
                    generateAIPreview()
                } label: {
                    Label(isGeneratingPreview ? UI("正在整理") : UI("AI 整理"), systemImage: "sparkles")
                }
                .disabled(isGeneratingPreview || item.status == .converted || settingsStore.backend == nil || trimmedRawText.isEmpty)
                .help(settingsStore.backend == nil ? UI("请先在设置中配置 AI 服务。") : UI("为当前条目生成整理预览"))
                // Commits the draft first, so the generated card uses the tags and text
                // on screen rather than a stale copy from the store.
                Button(UI("转成卡片")) {
                    guard commitDraftIfNeeded() else { return }
                    convert()
                }
                .buttonStyle(VaultGlassButtonStyle(prominent: true))
                .disabled(item.status == .converted || trimmedRawText.isEmpty)
            }
        }
        .onChange(of: item.id) { _, _ in
            invalidatePreview()
            draft = InboxDraft(item: item)
            errorMessage = nil
        }
        .onChange(of: draft) { _, _ in if previewInput != nil && !previewIsCurrent { invalidatePreview() } }
        .onChange(of: livePreviewInput) { _, _ in if previewInput != nil && !previewIsCurrent { invalidatePreview() } }
        .onDisappear { invalidatePreview() }
    }

    private func invalidatePreview() {
        aiTask?.cancel()
        aiTask = nil
        aiGenerationToken &+= 1
        isGeneratingPreview = false
        previewInput = nil
        aiPreview = nil
    }

    private var trimmedRawText: String {
        draft.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var draftTagPaths: [String] {
        draft.tagsText
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0.isNewline })
            .map { TagPath.normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    @discardableResult
    private func commitDraftIfNeeded() -> Bool {
        guard hasUnsavedChanges else { return true }
        return save()
    }

    @discardableResult
    private func save() -> Bool {
        item.rawText = trimmedRawText
        item.suggestedTemplateRaw = draft.templateRaw
        item.suggestedTagPaths = draftTagPaths
        item.sourceTitle = draft.sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        item.sourceURL = draft.sourceURL.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        item.updatedAt = .now
        do {
            try modelContext.save()
            draft = InboxDraft(item: item)
            errorMessage = nil
            return true
        } catch {
            // Deliberately does NOT re-seed the draft: rollback restores the old model
            // values, so copying them back would wipe the text the user just typed at the
            // exact moment they are told the save failed. Their work stays on screen and
            // 保存 stays enabled for a retry.
            modelContext.rollback()
            errorMessage = L10n.key(error.localizedDescription)
            return false
        }
    }

    private func generateAIPreview() {
        guard let configuration = settingsStore.backend else { return }
        // The request must describe what is on screen, so commit the draft first and
        // abandon the request if that write fails.
        guard commitDraftIfNeeded() else { return }
        let snapshot = item.snapshot
        let parsed = SmartCaptureParser.parse(snapshot.rawText)
        invalidatePreview()
        guard snapshot.status != .converted else { return }
        previewInput = snapshot
        let generationToken = aiGenerationToken
        isGeneratingPreview = true
        errorMessage = nil
        aiTask = Task {
            defer {
                if AIPreviewTaskGate.shouldFinish(
                    activeToken: aiGenerationToken,
                    finishedToken: generationToken
                ) {
                    isGeneratingPreview = false
                    aiTask = nil
                }
            }

            do {
                let result = try await aiService.completeItem(
                    frontText: parsed.frontText,
                    backText: parsed.backText,
                    contextText: "",
                    notesText: "",
                    strategy: AICardStrategy.resolve(
                        tagPaths: snapshot.suggestedTagPaths,
                        fallbackDomain: snapshot.suggestedTemplate.contentDomain
                    ),
                    configuration: configuration
                )
                try Task.checkCancellation()
                guard
                    previewIsCurrent,
                    AIPreviewTaskGate.shouldFinish(
                        activeToken: aiGenerationToken,
                        finishedToken: generationToken
                    )
                else {
                    return
                }
                aiPreview = result
            } catch is CancellationError {
                return
            } catch {
                guard previewIsCurrent, AIPreviewTaskGate.shouldFinish(
                    activeToken: aiGenerationToken,
                    finishedToken: generationToken
                ) else {
                    return
                }
                errorMessage = L10n.key(error.localizedDescription)
            }
        }
    }

    private func convertUsingPreview(_ preview: ItemAssistResponse, from input: InboxItemSnapshot) {
        guard input == previewInput, previewIsCurrent else { return }
        guard var dto = InboxCardConverter.makeCard(from: input) else { return }
        dto.backText = preview.backText
        dto.contextText = preview.contextText
        dto.notes = preview.notes
        dto.phonetic = preview.phonetic
        dto.tagPaths = Array(Set(dto.tagPaths + preview.suggestedTags.map(TagPath.normalize))).filter { !$0.isEmpty }.sorted()

        do {
            let existing = try modelContext.fetch(FetchDescriptor<MemoryItem>())
            if let duplicate = CardDuplicateMatcher.firstMatch(
                for: dto,
                in: existing.filter { appState.track == .all || StudyIndex.classify(tags: $0.tagPaths, language: $0.frontLanguageCode, domain: $0.contentDomain).0 == appState.track }.map(\.snapshot)
            ) {
                errorMessage = UI("词库中已有“\(duplicate.frontText)”这张卡片，未生成重复卡片。修改正面内容后可以再次转换。")
                return
            }
        } catch {
            errorMessage = UI("检查重复内容失败：\(error.localizedDescription)")
            return
        }

        let card = MemoryItem(from: dto)
        appState.classifyNewCard(card)
        modelContext.insert(card)
        item.status = .converted
        item.convertedItemID = card.id
        item.updatedAt = .now
        do {
            try modelContext.save()
            aiPreview = nil
            errorMessage = nil
        } catch {
            modelContext.rollback()
            errorMessage = L10n.key(error.localizedDescription)
        }
    }
}

struct InboxCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var rawText = ""
    @State private var sourceTitle = ""
    @State private var sourceURL = ""
    @State private var selectedTemplate = CardTemplate.knowledge
    @State private var didChooseTemplate = false
    @State private var errorMessage: String?
    @FocusState private var isCaptureFocused: Bool

    /// Only a real interaction with the Picker counts as choosing a template. Watching
    /// `selectedTemplate` with `onChange` also fired for the app's own inference, so the
    /// first keystroke looked like a user choice and latched inference off for the rest
    /// of the capture.
    private var templateSelection: Binding<CardTemplate> {
        Binding(
            get: { selectedTemplate },
            set: { newValue in
                selectedTemplate = newValue
                didChooseTemplate = true
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                FolioHeading(title: UI("记录内容"), detail: UI("存入收件箱"))
                Spacer()
                Button(action: paste) {
                    Image(systemName: "doc.on.clipboard")
                }
                .buttonStyle(VaultGlassButtonStyle())
                .help(UI("从剪贴板粘贴"))
            }
            TextEditor(text: $rawText)
                .focused($isCaptureFocused)
                .accessibilityLabel(UI("记录内容"))
                .scrollContentBackground(.hidden)
                .font(.system(size: 16))
                .frame(minHeight: 180)
                .padding(8)
                .background(VaultPaper.sheet, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
                .dropDestination(for: String.self) { strings, _ in
                    rawText = strings.joined(separator: "\n")
                    inferTemplate()
                    return true
                }
            Picker(UI("建议模板"), selection: templateSelection) {
                ForEach(CardTemplate.allCases) { template in
                    Label(L10n.key(template.displayName), systemImage: template.systemImage).tag(template)
                }
            }
            DisclosureGroup(UI("来源信息")) {
                TextField(UI("来源标题"), text: $sourceTitle)
                TextField(UI("网页地址"), text: $sourceURL)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(LingoVaultTheme.accentRed)
            }
            HStack {
                Spacer()
                Button(UI("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(UI("保存")) { save() }
                    .buttonStyle(VaultGlassButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(minWidth: 560, idealWidth: 580, minHeight: 430)
        .background(.regularMaterial)
        .onAppear { isCaptureFocused = true }
        .onChange(of: rawText) { _, _ in
            if !didChooseTemplate { inferTemplate() }
        }
    }

    private func paste() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        rawText = text
        if let url = URL(string: text), url.scheme == "http" || url.scheme == "https" {
            sourceURL = url.absoluteString
        }
        inferTemplate()
    }

    private func inferTemplate() {
        selectedTemplate = CardTemplate.infer(from: rawText)
    }

    private func save() {
        let inboxItem = InboxItem(
            rawText: rawText,
            suggestedTemplate: selectedTemplate,
            sourceTitle: sourceTitle,
            sourceURL: sourceURL
        )
        modelContext.insert(inboxItem)
        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            errorMessage = L10n.key(error.localizedDescription)
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        isEmpty ? nil : self
    }
}
