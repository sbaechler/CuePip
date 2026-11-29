import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case json, csv
    var id: Self { self }
    var title: String { rawValue.uppercased() }
}

enum ImportExportMode: String, Identifiable {
    case importing, exporting
    var id: Self { self }
    var title: String { self == .importing ? UI("导入") : UI("导出") }
}

private enum ExportScope: CaseIterable {
    case workspace, cards, filtered
    var title: String {
        switch self {
        case .workspace: UI("完整学习备份")
        case .cards: UI("全部卡片")
        case .filtered: UI("当前词库范围")
        }
    }
}

struct ImportExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    @Query(sort: \MemoryItem.createdAt, order: .reverse) private var items: [MemoryItem]
    @State private var selectedMode: ImportExportMode
    @State private var exportScope: ExportScope = .workspace
    @State private var exportFormat = ExportFormat.json
    @State private var importStrategy = ImportStrategy.skipExisting
    @State private var exportDocument = ExportDocument()
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var incoming: LearningFile?
    @State private var preview: RestorePreview?
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var job: Task<Void, Never>?
    @State private var busy = false

    init(mode: ImportExportMode = .importing) { _selectedMode = State(initialValue: mode) }

    private var filteredItems: [MemoryItem] {
        appState.filteredLibraryForExport(items)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                FolioHeading(title: UI("数据交换"), detail: UI("本地词库"))
                Spacer()
                Picker(UI("操作"), selection: $selectedMode) {
                    Text(UI("导入")).tag(ImportExportMode.importing)
                    Text(UI("导出")).tag(ImportExportMode.exporting)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
            }.padding(20)
            Divider()
            if selectedMode == .importing { importContent } else { exportContent }
        }
        .frame(minWidth: 680, minHeight: 500)
        .background(VaultPageBackground()).tint(Folio.accent)
        .navigationTitle(selectedMode.title + UI("卡片"))
        .disabled(busy)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(UI("关闭")) { dismiss() } }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json, .commaSeparatedText, .tabSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): prepareImport(url)
            case .failure(let error): if (error as NSError).code != NSUserCancelledError { failure(error) }
            }
        }
        .fileExporter(isPresented: $showingExporter, document: exportDocument, contentType: exportDocument.contentType,
                      defaultFilename: exportScope == .workspace ? "cuepip-workspace" :
                          (exportScope == .filtered ? "cuepip-selection" : "cuepip-cards")) { result in
            switch result {
            case .success: statusMessage = UI("文件已导出。"); statusIsError = false
            case .failure(let error): if (error as NSError).code != NSUserCancelledError { failure(error) }
            }
        }
        .onDisappear { job?.cancel() }
    }

    private var importContent: some View {
        VStack(spacing: 0) {
            Form {
                Section(UI("文件")) {
                    LabeledContent(UI("支持格式"), value: UI("学习备份 JSON、卡片 JSON / CSV、Anki 文本"))
                    Button { showingImporter = true } label: {
                        Label(incoming == nil ? UI("选择文件") : UI("重新选择文件"), systemImage: "doc.badge.plus")
                    }
                }
                if let incoming {
                    Section(UI("重复内容")) {
                        Picker(UI("处理方式"), selection: Binding(get: { importStrategy }, set: {
                            importStrategy = $0; prepareImport(nil)
                        })) {
                            Text(UI("跳过已有")).tag(ImportStrategy.skipExisting)
                            Text(UI("覆盖已有")).tag(ImportStrategy.overwrite)
                            if incoming.isWordlist { Text(UI("保留两份")).tag(ImportStrategy.keepBoth) }
                        }.pickerStyle(.segmented)
                        Text(incoming.isWordlist
                             ? UI("普通词表按分类、类型和正面去重；没有分类的词条属于未分类。")
                             : UI("原生文件按 UUID 合并，不删除本地独有记录。同正面的不同卡片保留各自历史。"))
                        .font(LingoVaultType.metadata).foregroundStyle(.secondary)
                    }
                    if let preview {
                        let rows = incoming.rows
                        Section(UI("写入预览")) {
                            if incoming.isWorkspace {
                                Text(UI("卡片 \(rows.cards.count) · 复习记录 \(rows.events.count) · 收件箱 \(rows.inbox.count) · 学习日记 \(rows.sessions.count) · 视图 \(rows.views.count)"))
                            }
                            LabeledContent(UI("新增"), value: preview.created.formatted())
                            LabeledContent(UI("更新"), value: preview.updated.formatted())
                            LabeledContent(UI("跳过"), value: preview.skipped.formatted())
                            if preview.conflicts > 0 {
                                LabeledContent(UI("相同 ID、内容不同"), value: preview.conflicts.formatted())
                                Text(preview.conflictExamples.joined(separator: " · ")).lineLimit(3).font(.caption)
                            }
                            if !rows.cards.isEmpty {
                                if rows.cards.count > 50 { Text(UI("仅预览前 50 张，共 \(rows.cards.count) 张；确认后将处理全部内容。")).font(.caption) }
                                List(Array(rows.cards.prefix(50).enumerated()), id: \.offset) { _, item in
                                    VStack(alignment: .leading) {
                                        Text(item.frontText).lineLimit(1)
                                        Text(item.backText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }.frame(minHeight: 130, maxHeight: 200)
                            }
                        }
                    }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            bottomBar {
                if incoming != nil { Button(UI("刷新预览")) { prepareImport(nil) } }
                Button(UI("确认写入")) { applyImport() }
                    .buttonStyle(VaultGlassButtonStyle(prominent: true))
                    .disabled((preview?.writes.count ?? 0) == 0)
            }
        }
    }

    private var exportContent: some View {
        let cards = exportScope == .filtered ? filteredItems : items
        return VStack(spacing: 0) {
            Form {
                Section(UI("备份范围")) {
                    Picker(UI("范围"), selection: $exportScope) {
                        ForEach(ExportScope.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    LabeledContent(UI("卡片"), value: UI("\(cards.count) 张"))
                    if exportScope == .workspace {
                        Text(UI("包含卡片、复习记录、收件箱、学习日记和自定义视图。不包含 AI 密钥、服务配置或设备偏好。"))
                    } else if exportScope == .filtered {
                        Text(UI("仅导出词库当前分类、视图、标签、搜索和卡架共同匹配的卡片，不含学习历史。"))
                    } else {
                        Text(UI("仅导出卡片和卡片调度字段，不含收件箱、视图或逐次复习记录。"))
                    }
                }
                if exportScope != .workspace {
                    Section(UI("文件格式")) {
                        Picker(UI("格式"), selection: $exportFormat) {
                            ForEach(ExportFormat.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            bottomBar {
                Button { prepareExport(cards) } label: {
                    Label(exportScope == .workspace ? UI("导出完整备份") : UI("导出卡片"), systemImage: "square.and.arrow.up")
                }.buttonStyle(VaultGlassButtonStyle(prominent: true)).disabled(exportScope != .workspace && cards.isEmpty)
            }
        }
    }

    private func bottomBar<Content: View>(@ViewBuilder action: () -> Content) -> some View {
        HStack {
            if busy { ProgressView().controlSize(.small) }
            if let statusMessage {
                Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(LingoVaultType.metadata).foregroundStyle(statusIsError ? Color.red : Color.secondary)
            }
            Spacer(); action()
        }.padding(16).vaultGlassSurface(elevated: true).padding(12)
    }

    private func prepareImport(_ url: URL?) {
        guard !busy else { return }
        if url != nil { incoming = nil; importStrategy = .skipExisting }
        preview = nil; statusMessage = nil
        guard !modelContext.hasChanges else { failure(WorkspaceArchiveError.dirty); return }
        let previous = incoming, strategy = importStrategy, container = modelContext.container, views = appState.views
        busy = true
        job = Task {
            defer { busy = false }
            do {
                let file: LearningFile
                if let url { file = try await Task.detached(priority: .userInitiated) { try ImportCoordinator.readLearningFile(from: url) }.value }
                else if let previous { file = previous } else { return }
                try Task.checkCancellation()
                incoming = file
                let plan = try await Task.detached(priority: .userInitiated) {
                    let local = try WorkspaceRestore.readRows(in: ModelContext(container), views: views, full: file.isWorkspace)
                    return try WorkspaceRestore.plan(file: file, strategy: strategy, local: local)
                }.value
                try Task.checkCancellation()
                preview = plan
                if plan.writes.count == 0 { statusMessage = UI("没有需要写入的记录。"); statusIsError = false }
            } catch is CancellationError {} catch { failure(error) }
        }
    }

    private func applyImport() {
        guard let preview else { return }
        do {
            try WorkspaceRestore.apply(preview, context: modelContext, state: appState)
            statusMessage = UI("已新增 \(preview.created)，更新 \(preview.updated)，跳过 \(preview.skipped)。")
            statusIsError = false; self.preview = nil; incoming = nil
        } catch { self.preview = nil; failure(error) }
    }

    private func prepareExport(_ cards: [MemoryItem]) {
        guard !busy else { return }
        guard !modelContext.hasChanges else { failure(WorkspaceArchiveError.dirty); return }
        let full = exportScope == .workspace, format = exportFormat, views = appState.views, container = modelContext.container
        let records = full ? [] : cards.map(\.asDTO)
        busy = true; statusMessage = nil
        job = Task {
            defer { busy = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    if full { return try WorkspaceCodec.encode(WorkspaceRestore.readRows(in: ModelContext(container), views: views, full: true)) }
                    if format == .json { return try ImportExportService().exportToJSON(items: records) }
                    return Data(ImportExportService().exportToCSV(items: records).utf8)
                }.value
                try Task.checkCancellation()
                exportDocument = ExportDocument(data: data, contentType: full || format == .json ? .json : .commaSeparatedText)
                showingExporter = true
            } catch is CancellationError {} catch { failure(error) }
        }
    }

    private func failure(_ error: Error) { statusIsError = true; statusMessage = L10n.key(error.localizedDescription) }
}
