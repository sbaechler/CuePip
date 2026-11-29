import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// Never persisted or logged; if an active provider, prompt, or scope changes, a
// completion from the previous request is no longer allowed to update the checkpoint.
private enum StudioServiceID: Equatable, Sendable {
    case api(String, String, String, String, ThoughtLevel), cli(AIProvider, AIModelPreference)
}
private struct StudioRunID: Equatable, Sendable {
    let material: UInt64, track: StudyTrack, kind: StudyKind, language: String, service: StudioServiceID
}
struct StudioPart: Equatable, Sendable { let name: String, text: String }
enum StudioMaterialPlan {
    nonisolated static func prepare(_ sources: [StudySource], paste: String, pasteName: String,
                                    maximum: Int, chunkSize: Int = 9000) throws -> [StudioPart] {
        var size = 0, parts = [StudioPart]()
        for source in sources + [StudySource(name: pasteName, text: paste)] {
            try Task.checkCancellation()
            size += source.text.count
            guard size <= maximum else { throw StudioError(UI("文件太长，请分章节导入。")) }
            parts += try ArticlePipeline.chunks(source.text, limit: chunkSize, checking: { try Task.checkCancellation() })
                .map { StudioPart(name: source.name, text: $0) }
        }
        return parts
    }

    /// The caller supplies an in-memory checkpoint and one explicit user-approved run.
    /// A segment is acknowledged only after a non-stale, non-cancelled response.
    @MainActor static func run(_ parts: [StudioPart], from start: Int, current: () -> Bool,
                               progress: (Int) -> Void, extract: (StudioPart) async throws -> [ProposedCard],
                               accept: (Int, [ProposedCard]) -> Bool) async throws {
        guard start >= 0, start <= parts.count else { throw CancellationError() }
        for i in start..<parts.count {
            try Task.checkCancellation()
            guard current() else { throw CancellationError() }
            progress(i)
            let result = try await extract(parts[i])
            try Task.checkCancellation()
            guard current(), accept(i, result) else { throw CancellationError() }
        }
    }
}

struct StudioWindow: View {
    let lens: StudyLens?
    let seed: StudioSeed
    @Environment(SettingsStore.self) private var settings
    @Environment(\.modelContext) private var context
    @Environment(\.openSettings) private var openSettings
    @State private var track: StudyTrack
    @State private var kind: StudyKind
    @State private var pasted = ""
    @State private var sources: [StudySource] = []
    @State private var draft = StudioExtractionDraft<StudioRunID>()
    @State private var materialRevision: UInt64 = 0
    @State private var parts: [StudioPart]?
    @State private var planError = ""
    @State private var lastProblem: UUID?
    @State private var activeJob = UUID()
    @State private var analyzing = false
    @State private var available = false
    @State private var preview = false
    @State private var busy = false
    @State private var chooser = false
    @State private var progress = ""
    @State private var message = ""
    @State private var finished = false
    @State private var job: Task<Void, Never>?
    @State private var dictionary: [ProposedCard] = []
    @State private var started = false
    init(seed: StudioSeed, track: StudyTrack, kind: StudyKind, lens: StudyLens? = nil) {
        self.lens = lens
        self.seed = seed; _track = State(initialValue: track); _kind = State(initialValue: kind)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FolioHeading(title: L10n.key("制卡工作室"), detail: L10n.key(preview ? UI("检查与归类") : UI("从材料到闪卡")))
            if finished {
                Spacer(); Label(message, systemImage: "checkmark.seal").font(.title3)
                if partial {
                    checkpointStatus
                    Button(UI("返回材料")) { draft.selectAll(false); finished = false; preview = false; message = "" }
                }
                Button(UI("继续导入")) { dictionary = []; sources = []; pasted = ""; finished = false; resetMaterial() }; Spacer()
            } else if preview {
                candidateReview
                if partial { checkpointStatus }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                HStack {
                    Button(UI("返回材料")) { preview = false }
                    Spacer()
                    Button(partial ? UI("仅保存已预览的卡片") : UI("保存选中的卡片")) { commit() }
                        .buttonStyle(VaultGlassButtonStyle(prominent: true))
                        .accessibilityLabel(partial ? UI("仅保存已预览的卡片") : UI("保存选中的卡片"))
                        .disabled(!draft.canSave || draft.key != runID || busy)
                }
            } else {
                HStack {
                    Picker(UI("学习范围"), selection: $track) {
                        ForEach(StudyTrack.allCases, id: \.self) { t in Text(L10n.key(t.title)).tag(t) }
                    }
                    if track.supportsKinds {
                        Picker(UI("内容类型"), selection: $kind) {
                            ForEach(StudyKind.allCases, id: \.self) { k in Text(L10n.key(k.title)).tag(k) }
                        }
                    }
                    Spacer()
                }.disabled(busy)
                Text(UI("粘贴选中文本，或把文章和词库拖到这里。"))
                TextEditor(text: Binding(get: { pasted }, set: { if pasted != $0 { pasted = $0; resetMaterial() } })).font(.body).frame(minHeight: 85)
                    .scrollContentBackground(.hidden).padding(8).vaultStudySheet().disabled(busy)
                HStack {
                    Button(UI("选择文件…")) { chooser = true }.disabled(busy)
                    Text("PDF · DOCX · RTF · TXT · MD · CSV · TSV · JSON").font(.caption)
                    Spacer()
                    if !sources.isEmpty || !dictionary.isEmpty {
                        Button(UI("清除文件")) { sources = []; dictionary = []; resetMaterial() }.disabled(busy)
                    }
                }
                if !sources.isEmpty { Text(sources.map(\.name).joined(separator: " · ")).lineLimit(3) }
                if !dictionary.isEmpty { Text(UI("已载入 \(dictionary.count) 条词库记录；无需 AI。")) }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
                Divider()
                if !planError.isEmpty { Text(planError).foregroundStyle(.secondary) }
                if let parts, !parts.isEmpty {
                    let sent = draft.key == runID ? draft.completed : 0
                    Text(UI("将向 \(settings.provider.title) 发送 \(parts.count - sent) 段正文。CLI 也可能使用云端和账号额度。"))
                        .font(.caption).foregroundStyle(.secondary)
                } else if parts == nil && planError.isEmpty {
                    Text(UI("正在准备材料…")).font(.caption).foregroundStyle(.secondary)
                }
                if partial { checkpointStatus }
                HStack {
                    if busy {
                        ProgressView().controlSize(.small); Text(progress).font(.caption)
                        Button(UI("取消")) { job?.cancel() }
                    } else if !available, let parts, draft.completed < parts.count {
                        Button(UI("配置 AI 服务")) { openSettings() }
                    }
                    Spacer()
                    if partial, !busy, draft.completed > 0 || !draft.cards.isEmpty {
                        Button(UI("预览已完成部分")) { preview = true }
                    }
                    Button(actionTitle) { analyze() }
                        .buttonStyle(VaultGlassButtonStyle(prominent: true))
                        .disabled(!canStart)
                }
            }
        }
        .padding(22).frame(minWidth: 610, minHeight: 460)
        .background(VaultPageBackground()).tint(Folio.accent)
        .preferredColorScheme(settings.themePreference.colorScheme)
        .environment(\.locale, settings.interfaceLanguage.locale)
        .dropDestination(for: URL.self) { urls, _ in guard !busy, !preview, !finished else { return false }; load(urls); return true }
        .fileImporter(isPresented: $chooser, allowedContentTypes: StudyDocuments.types, allowsMultipleSelection: true) { result in
            switch result { case let .success(urls): load(urls); case let .failure(e): message = L10n.key(e.localizedDescription) }
        }
        .onAppear {
            guard !started else { return }; started = true
            switch seed { case .blank: break; case .text(let text): pasted = text; resetMaterial(); case .files(let urls): load(urls) }
        }
        .task(id: materialRevision) { await prepareMaterial(revision: materialRevision) }
        .onChange(of: runID.service, initial: true) { _, _ in available = settings.backend != nil }
        .onChange(of: runID) { _, new in
            if let old = draft.key, old != new {
                discardAnalysis()
                if !finished { message = UI("材料或分析设置已更改，请重新预览。") }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            available = settings.backend != nil
        }
        .onDisappear { activeJob = UUID(); job?.cancel() }
    }
    private var runID: StudioRunID {
        let pref = settings.modelProfiles[settings.provider.rawValue] ?? .init()
        let service: StudioServiceID = settings.provider == .api
            ? .api(settings.model, settings.baseURLText, settings.apiKey, settings.customHeadersText, pref.effort)
            : .cli(settings.provider, pref)
        return .init(material: materialRevision, track: track, kind: track.supportsKinds ? kind : .all,
                     language: settings.interfaceLanguage.code, service: service)
    }
    private var partial: Bool {
        guard let parts, draft.key == runID, draft.completed < parts.count else { return false }
        return true
    }
    private var checkpointStatus: some View {
        Text(UI("已完成 \(draft.completed) / \(parts?.count ?? 0) 段，现有 \(draft.cards.count) 张候选。"))
            .font(.caption).foregroundStyle(.secondary)
    }
    private var actionTitle: String {
        if let parts, draft.key == runID, draft.completed == parts.count { return UI("查看预览") }
        if partial { return UI("继续分析剩余段落") }
        return parts?.isEmpty == true ? UI("预览词库") : UI("分析并预览")
    }
    private var canStart: Bool {
        guard !busy, let parts, !parts.isEmpty || !dictionary.isEmpty else { return false }
        return available || parts.isEmpty || (draft.key == runID && draft.completed == parts.count)
    }

    private func discardAnalysis() {
        if analyzing { activeJob = UUID(); job?.cancel(); analyzing = false; busy = false }
        draft = .init(); lastProblem = nil; preview = false
    }
    private func resetMaterial() {
        materialRevision &+= 1; parts = nil; planError = ""; message = ""
        discardAnalysis()
    }
    private func prepareMaterial(revision: UInt64) async {
        let files = sources, paste = pasted, name = UI("选中文本")
        do {
            if !paste.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
            let limit = StudyDocuments.maxCharacters
            let worker = Task.detached(priority: .userInitiated) {
                try StudioMaterialPlan.prepare(files, paste: paste, pasteName: name, maximum: limit)
            }
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            guard revision == materialRevision else { return }
            parts = result; planError = ""
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, revision == materialRevision else { return }
            parts = nil; planError = error.localizedDescription
        }
    }
    @ViewBuilder private var candidateReview: some View {
        if draft.cards.isEmpty {
            ContentUnavailableView(UI("没有适合的卡片"), systemImage: "text.magnifyingglass",
                                   description: Text(UI("可以更换材料，或调整学习范围。")))
        } else {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(UI("已选 \(draft.selected) / \(draft.cards.count) 张"))
                        Spacer()
                        Button(UI("全选")) { draft.selectAll(true) }
                            .accessibilityLabel(UI("全选"))
                        Button(UI("全不选")) { draft.selectAll(false) }
                            .accessibilityLabel(UI("全不选"))
                    }
                    if draft.hasProblems {
                        HStack {
                            Text(UI("待归类 \(draft.unclassified) 张 · 缺正面或背面 \(draft.missingText) 张")).font(.caption)
                            Spacer()
                            if draft.unclassified > 0 {
                                Menu(UI("归类选中未分类项")) {
                                    ForEach(StudyTrack.allCases.filter { $0 != .all }, id: \.self) { track in
                                        if track.supportsKinds {
                                            Menu(L10n.key(track.title)) {
                                                ForEach([StudyKind.vocabulary, .grammar], id: \.self) { kind in
                                                    Button(L10n.key(kind.title)) { draft.classifySelectedUnassigned(as: track, kind: kind) }
                                                }
                                            }
                                        } else {
                                            Button(L10n.key(track.title)) { draft.classifySelectedUnassigned(as: track) }
                                        }
                                    }
                                }.fixedSize()
                            }
                            Button(UI("定位问题行")) {
                                if let id = draft.nextProblem(after: lastProblem), let index = draft.cards.firstIndex(where: { $0.id == id }) {
                                    lastProblem = id; proxy.scrollTo(index, anchor: .center)
                                }
                            }.accessibilityLabel(UI("定位问题行"))
                        }
                    }
                    List {
                        ForEach(draft.cards.indices, id: \.self) { i in
                            let row = draft.cards[i]
                            StudioCandidateRow(card: Binding(
                                get: { draft.cards.indices.contains(i) && draft.cards[i].id == row.id ? draft.cards[i] : row },
                                set: { draft.update($0, at: i) }
                            ), lens: lens)
                            .listRowBackground(lastProblem == row.id && draft.isProblem(row.id) ? Folio.wash : Color.clear)
                        }
                    }.scrollContentBackground(.hidden)
                }
            }
        }
    }
    private func load(_ urls: [URL]) {
        guard !busy else { return }
        guard urls.count <= 16 else { message = L10n.key("每次最多选择 16 个文件。"); return }
        let token = UUID(); activeJob = token
        busy = true; progress = L10n.key("正在读取文件"); message = ""
        let prior = sources, previousCards = dictionary.count
        job = Task {
            defer { if activeJob == token { busy = false; job = nil } }
            do {
                // Parse AND classify the incoming deck away from the main actor. Publish
                // once: cancellation or one bad file must not append half a batch.
                let worker = Task.detached(priority: .userInitiated) {
                    var size = prior.reduce(0) { $0 + $1.text.count }
                    var articles = [StudySource](), cards = [ProposedCard]()
                    for url in urls {
                        try Task.checkCancellation()
                        switch try StudyDocuments.load(url) {
                        case .article(let source):
                            size += source.text.count
                            guard size <= StudyDocuments.maxCharacters else { throw StudioError(UI("文件太长，请分章节导入。")) }
                            articles.append(source)
                        case .dictionary(let records):
                            guard previousCards + cards.count + records.count <= 20_000 else { throw StudioError(UI("单次最多导入 20000 张词库卡片，请拆分文件。")) }
                            for (i, dto) in records.enumerated() {
                                if i.isMultiple(of: 128) { try Task.checkCancellation() }
                                let detected = StudyIndex.classify(tags: dto.tagPaths, language: dto.frontLanguageCode, domain: dto.contentDomain)
                                var card = ProposedCard(front: dto.frontText, back: dto.backText, track: detected.0, kind: detected.1,
                                    topic: dto.tagPaths.first { !$0.lowercased().hasPrefix("study/") } ?? "", source: url.lastPathComponent)
                                card.dictionaryEntry = dto; cards.append(card)
                            }
                        }
                    }
                    return (articles, cards)
                }
                let (articles, cards) = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard token == activeJob else { return }
                sources += articles; dictionary += cards; resetMaterial()
            } catch is CancellationError {
            } catch { if token == activeJob, !Task.isCancelled { message = L10n.key(error.localizedDescription) } }
        }
    }
    private func analyze() {
        guard canStart, let parts else { return }
        let id = runID, backend = settings.backend
        if draft.key == id && draft.completed == parts.count { preview = true; return }
        let token = UUID(); activeJob = token
        analyzing = true; busy = true; message = ""; progress = UI("正在准备材料…")
        let inputCards = dictionary
        job = Task {
            defer { if activeJob == token { busy = false; analyzing = false; job = nil } }
            do {
                if draft.key != id {
                    let worker = Task.detached(priority: .userInitiated) {
                        var next = StudioExtractionDraft<StudioRunID>()
                        try next.begin(id, dictionary: inputCards, track: id.track, kind: id.kind, checking: { try Task.checkCancellation() })
                        return next
                    }
                    let initial = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                    try Task.checkCancellation()
                    guard activeJob == token, id == runID else { return }
                    draft = initial
                }
                if draft.completed == parts.count { preview = true; return }
                guard let backend else { available = false; return }
                let service = AIService()
                try await StudioMaterialPlan.run(parts, from: draft.completed, current: { activeJob == token && id == runID },
                    progress: { i in progress = UI("分析中 \(i+1) / \(parts.count)") },
                    extract: { p in try await service.extract(p.text, source: p.name, track: id.track, kind: id.kind,
                                                              language: id.language, backend: backend) },
                    accept: { i, result in draft.accept(result, segment: i, for: id) })
                preview = true
            } catch {
                guard activeJob == token, id == runID else { return }
                message = Task.isCancelled || error is CancellationError ? UI("已取消；已完成的段落仍保留在此窗口。") : error.localizedDescription
            }
        }
    }
    private func commit() {
        do {
            guard draft.canSave, draft.key == runID, !busy else { return }
            let r = try StudioCommit.apply(draft.cards, in: context, lens: lens)
            message = UI("已保存 \(r.inserted) 张，跳过重复 \(r.skipped) 张。"); finished = true
        } catch { message = L10n.key(error.localizedDescription) }
    }
}

private struct StudioCandidateRow: View {
    @Binding var card: ProposedCard
    let lens: StudyLens?
    var body: some View {
        HStack(alignment: .top) {
            Toggle(UI("选择"), isOn: $card.included).labelsHidden()
            VStack(alignment: .leading, spacing: 6) {
                TextField(UI("正面"), text: $card.front, axis: .vertical)
                TextField(UI("背面"), text: $card.back, axis: .vertical)
                HStack {
                    Picker(UI("分类"), selection: Binding(get: { card.track }, set: { track in
                        card.track = track
                        card.kind = track.supportsKinds ? (card.kind == .grammar ? .grammar : .vocabulary) : .all
                    })) {
                        if card.track == .all { Text(UI("请选择分类")).tag(StudyTrack.all) }
                        ForEach(StudyTrack.allCases.filter { $0 != .all }, id: \.self) { t in Text(L10n.key(t.title)).tag(t) }
                    }.labelsHidden()
                    if card.track.supportsKinds {
                        Picker(UI("类型"), selection: $card.kind) {
                            ForEach([StudyKind.vocabulary, .grammar], id: \.self) { k in Text(L10n.key(k.title)).tag(k) }
                        }.labelsHidden()
                    }
                    TextField(UI("主题标签"), text: $card.topic)
                }
                if let lens, !lens.tag.isEmpty, lens.track == .all || lens.track == card.track {
                    Label(lens.tag, systemImage: "tag").font(.caption).foregroundStyle(.secondary)
                }
                Text(card.source).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 5)
    }
}
