import SwiftUI
import SwiftData

private enum SettingsPage: String, CaseIterable {
    case general = "通用", ai = "AI 服务", data = "数据", about = "关于"
    var icon: String {
        switch self { case .general: "slider.horizontal.3"; case .ai: "sparkles"; case .data: "externaldrive"; case .about: "info.circle" }
    }
}
struct SettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = SettingsPage.general
    @FocusState private var navigationFocus: SettingsPage?
    @Environment(\.modelContext) private var modelContext
    @AppStorage(ReviewTuning.targetKey) private var savedTarget = 90
    @AppStorage(ReviewTuning.scaleKey) private var savedScale = 1.0
    @State private var target = 90
    @State private var scale = 1.0
    @State private var calibrationReport: String?
    @Environment(SettingsStore.self) private var settingsStore
    @AppStorage("settings.review.dailyGoal") private var savedDailyGoal = 20

    @State private var edition = InkEdition.slate
    @State private var profiles: [String: AIModelPreference] = [:]
    @State private var provider = AIProvider.api
    @State private var language = InterfaceLanguage.system
    @State private var dailyGoal = 20
    @State private var ttsRate = 0.45
    @State private var themePreference = ThemePreference.system
    @State private var credentials = AICredentialsDraft()
    @State private var credentialsBaseline = AICredentialsDraft()
    @State private var activeDataMode: ImportExportMode?
    @State private var successMessage: String?
    @State private var failureMessage: String?
    @State private var noticeID = UUID()
    @State private var isTestingConnection = false
    @State private var connectionID: UUID?
    @State private var connectionTask: Task<Void, Never>?

    private let aiService = AIService()

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                FolioMark().frame(width: 34, height: 34).padding(.bottom, 8)
                Text(UI("设置")).font(.system(size: 22, weight: .semibold)).padding(.bottom, 10)
                ForEach(SettingsPage.allCases, id: \.self) { value in
                    Button {
                        withAnimation(Folio.navigationAnimation(.page, reduced: reduceMotion)) { page = value }
                        navigationFocus = value
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: value.icon).frame(width: 18)
                            Text(L10n.key(value.rawValue))
                            Spacer()
                        }
                        .padding(9).contentShape(.rect)
                        .foregroundStyle(value == page ? Folio.accent : VaultPaper.ink)
                        .background(value == page ? Folio.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .focused($navigationFocus, equals: value)
                    .focusEffectDisabled()
                    .overlay {
                        if navigationFocus == value {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(Folio.accent, lineWidth: 1.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityAddTraits(value == page ? .isSelected : [])
                }
                Spacer()
            }
            .padding(17).frame(width: 145)
            Rectangle().fill(VaultPaper.rule).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L10n.key(page.rawValue)).font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(VaultPaper.ink).fixedSize()
                    Spacer()
                    if let successMessage {
                        Label(successMessage, systemImage: "checkmark.circle")
                            .font(LingoVaultType.metadata).foregroundStyle(.secondary)
                            .lineLimit(1).help(successMessage)
                    }
                    Button { saveSettings() } label: {
                        Label(UI("保存"), systemImage: "tray.and.arrow.down")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(PreferenceSaveStyle())
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!hasChanges)
                    .help(UI("保存") + " (⌘S)")
                }
                .frame(height: 32)
                .padding(.horizontal, 20).padding(.top, 16)
                Group {
                    switch page {
                    case .general: generalSettings
                    case .ai: aiSettings
                    case .data: dataSettings
                    case .about: about
                    }
                }
                .id(page)
                .transition(reduceMotion ? .identity : .asymmetric(insertion: .opacity, removal: .identity))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .tint(Folio.accent)
        .frame(minWidth: 680, minHeight: 480)
        .background(VaultPageBackground())
        .preferredColorScheme(themePreference.colorScheme)
        .task(id: noticeID) {
            guard successMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            successMessage = nil
        }
        .onChange(of: page) { _, _ in successMessage = nil }
        .onChange(of: hasChanges) { _, dirty in if dirty { successMessage = nil } }
        .alert(UI("操作失败"), isPresented: Binding(get: { failureMessage != nil },
                                                   set: { if !$0 { failureMessage = nil } })) {
            Button(UI("好"), role: .cancel) { failureMessage = nil }
        } message: { Text(failureMessage ?? "") }
        .alert(UI("个人校准"), isPresented: Binding(get: { calibrationReport != nil },
                                                   set: { if !$0 { calibrationReport = nil } })) {
            Button(UI("好"), role: .cancel) { calibrationReport = nil }
        } message: { Text(calibrationReport ?? "") }
        .sheet(item: $activeDataMode) { mode in
            NavigationStack { ImportExportView(mode: mode) }
        }
        .onAppear {
            credentials = AICredentialsDraft(store: settingsStore)
            credentialsBaseline = credentials
            edition = InkDesk.shared.edition
            profiles = settingsStore.modelProfiles
            provider = settingsStore.provider
            language = settingsStore.interfaceLanguage
            dailyGoal = savedDailyGoal
            target = savedTarget; scale = savedScale
            ttsRate = settingsStore.ttsRate
            themePreference = settingsStore.themePreference
        }
        .onChange(of: settingsStore.isAPIKeyLoaded) { _, loaded in
            guard loaded else { return }
            credentials.mergeLoadedKey(settingsStore.apiKey, baseline: credentialsBaseline)
            credentialsBaseline.apiKey = settingsStore.apiKey
        }
        .onChange(of: connectionDraft) { _, _ in cancelConnectionTest() }
        .onDisappear { cancelConnectionTest(); successMessage = nil; failureMessage = nil; calibrationReport = nil }
    }

    private var generalSettings: some View {
        Form {
            Section(UI("复习")) {
                Stepper(value: $dailyGoal, in: 1...200, step: 5) {
                    LabeledContent(UI("每日目标"), value: UI("\(dailyGoal) 次"))
                }
                Text(UI("“今天”页面按完成的练习次数计算进度。"))
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
            }

            Section("FSRS-6") {
                Stepper(value: $target, in: 80...95) {
                    LabeledContent(UI("目标记忆率"), value: "\(target)%")
                }
                Text(UI("默认 90%。目标越高，复习越频繁。只影响下次评分，不重排已有卡片。"))
                    .font(LingoVaultType.metadata).foregroundStyle(.secondary)
                LabeledContent(UI("个人校准")) {
                    Text(scale.formatted(.number.precision(.fractionLength(2))) + "×").monospacedDigit()
                    Button(UI("分析复习记录")) { calibrate() }
                    if scale != 1 { Button(UI("恢复默认")) { scale = 1 } }
                }
            }

            Section(UI("朗读")) {
                LabeledContent(UI("语速")) {
                    Text(ttsRate.formatted(.number.precision(.fractionLength(2))))
                        .monospacedDigit()
                }
                Slider(value: $ttsRate, in: 0.2...0.6)
                    .accessibilityLabel(UI("朗读语速"))
            }

            Section(UI("外观")) {
                Picker(UI("界面语言"), selection: $language) {
                    ForEach(InterfaceLanguage.allCases, id: \.self) { l in Text(l.title).tag(l) }
                }
                Picker(UI("配色"), selection: $edition) {
                    ForEach(InkEdition.allCases, id: \.self) { ink in Text(ink.title).tag(ink) }
                }.pickerStyle(.segmented)
                Picker(UI("主题"), selection: $themePreference) {
                    ForEach(ThemePreference.allCases) { preference in
                        Text(preference.title).tag(preference)
                    }
                }
                .pickerStyle(.segmented)
                Text(UI("外观在此窗口预览；所有更改在点击“保存”后应用。"))
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var aiSettings: some View {
        Form {
            Section(UI("服务来源")) {
                Picker(UI("AI 服务"), selection: $provider) {
                    ForEach(AIProvider.allCases, id: \.self) { p in Text(L10n.key(p.title)).tag(p) }
                }
                if provider != .api {
                    if let url = provider.executable {
                        LabeledContent(UI("已检测到"), value: url.path).textSelection(.enabled)
                    } else { Text(UI("未检测到 CLI。请先安装并在终端登录。")) }
                    Text(UI("使用该 CLI 自己的登录和额度。已安装不代表已登录；测试连接会发送一次请求。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if provider == .api {
            Section(UI("OpenAI 兼容接口")) {
                TextField("Base URL", text: $credentials.baseURLText, prompt: Text("https://api.openai.com/v1"))

                SecureField("API Key", text: $credentials.apiKey)
                if isPlaintextEndpoint {
                    Label(UI("该地址使用 http，API Key 会以明文传输。仅建议用于本机服务。"), systemImage: "exclamationmark.triangle")
                        .font(LingoVaultType.metadata)
                        .foregroundStyle(LingoVaultTheme.accentOrange)
                }
            }

            Section(UI("自定义请求头")) {
                TextEditor(text: $credentials.customHeadersText)
                    .font(.body.monospaced())
                    .frame(minHeight: 90)
                Text(UI("每行使用 Key: Value 格式。密钥只保存在 macOS 钥匙串中。"))
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
            }

            }
            ModelPreferencesSection(provider: provider, preference: Binding(
                get: { profiles[provider.rawValue] ?? AIModelPreference() },
                set: { profiles[provider.rawValue] = $0 }
            ), credentials: $credentials)
            .id(provider)
            Section {
                Button {
                    testConnection()
                } label: {
                    if isTestingConnection {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(UI("正在测试"))
                        }
                    } else {
                        Label(UI("测试当前连接"), systemImage: "network")
                    }
                }
                .disabled(isTestingConnection || (provider != .api && provider.executable == nil))
                .help(UI("使用当前填写的配置发送一次请求，不保存任何设置。"))
            } footer: {
                if hasUnsavedCredentials {
                    Text(UI("接口设置尚未保存，其他界面仍在使用上次保存的配置。"))
                        .font(LingoVaultType.metadata)
                        .foregroundStyle(LingoVaultTheme.accentOrange)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var hasUnsavedCredentials: Bool {
        profiles != settingsStore.modelProfiles || provider != settingsStore.provider || credentials != AICredentialsDraft(store: settingsStore)
    }

    private var hasChanges: Bool {
        hasUnsavedCredentials || edition != InkDesk.shared.edition || language != settingsStore.interfaceLanguage
        || dailyGoal != savedDailyGoal || target != savedTarget || scale != savedScale
        || ttsRate != settingsStore.ttsRate || themePreference != settingsStore.themePreference
    }

    private func showSuccess(_ message: String) {
        successMessage = message
        noticeID = UUID() // A second success restarts the clock, even when its text is identical.
        AccessibilityNotification.Announcement(message).post()
    }

    private func calibrate() {
        do {
            var query = FetchDescriptor<ReviewEvent>(predicate: #Predicate { $0.recallDelayRatio != nil },
                                                     sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            query.fetchLimit = 2000
            query.propertiesToFetch = [\.itemID, \.createdAt, \.recallDelayRatio, \.isCorrect]
            let rows = try modelContext.fetch(query).compactMap { event -> RecallObservation? in
                guard let ratio = event.recallDelayRatio else { return nil }
                return RecallObservation(cardID: event.itemID, delayRatio: ratio, recalled: event.isCorrect, date: event.createdAt)
            }
            switch RecallCalibration.fit(rows, current: scale) {
            case .insufficient(let n):
                calibrationReport = UI("已有 \(n) 条有效记录。至少需要 80 条跨日闪卡评分、10 张不同卡片，以及记住和忘记两种结果。当前间隔不变。")
            case .unchanged:
                calibrationReport = UI("在留出的近期复习记录上未见更好的预测，保留当前间隔。")
            case .candidate(let fitted):
                scale = fitted
                calibrationReport = UI("已用较早记录拟合，并在近期记录上验证。建议间隔系数为 \(fitted.formatted(.number.precision(.fractionLength(2))))×。点击保存后应用。")
            }
        } catch { failureMessage = error.localizedDescription }
    }

    private var isPlaintextEndpoint: Bool {
        URL(string: credentials.baseURLText.trimmingCharacters(in: .whitespacesAndNewlines))?
            .scheme?.lowercased() == "http"
    }

    /// Form-first, like its sibling tabs. A hand-rolled stack made the Settings window
    /// read as two different applications depending on which tab was open.
    private var dataSettings: some View {
        Form {
            MCPSettingsSection()
            Section(UI("备份")) {
                LabeledContent(UI("备份与卡片导出")) {
                    Button(UI("导出")) { activeDataMode = .exporting }
                }
                Text(UI("完整学习备份使用 JSON。只分享卡片时，可选 JSON 或 CSV。"))
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
            }

            Section(UI("导入")) {
                LabeledContent(UI("恢复备份或导入词表")) {
                    Button(UI("导入")) { activeDataMode = .importing }
                }
                Text(UI("先预览，再确认。备份按 UUID 恢复；普通词表按分类、类型和正面去重。"))
                    .font(LingoVaultType.metadata)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var about: some View {
        VStack(spacing: 12) {
            FolioMark().frame(width: 54, height: 54)
            Text("CuePip")
                .font(LingoVaultType.pageTitle)
            Text(UI("以本地存储为主的 Mac 记忆工作台"))
                .font(LingoVaultType.body)
                .foregroundStyle(.secondary)
            Text(UI("版本 \(Self.appVersion)"))
                .font(LingoVaultType.metadata)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Read from the bundle so it cannot drift from MARKETING_VERSION.
    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    @discardableResult
    private func saveSettings() -> Bool {
        let previousCredentials = AICredentialsDraft(store: settingsStore)
        let previousProvider = settingsStore.provider, previousLanguage = settingsStore.interfaceLanguage
        let previousProfiles = settingsStore.modelProfiles
        settingsStore.modelProfiles = profiles
        settingsStore.provider = provider
        settingsStore.interfaceLanguage = language
        let previousRate = settingsStore.ttsRate
        let previousTheme = settingsStore.themePreference
        credentials.apply(to: settingsStore)
        settingsStore.ttsRate = ttsRate
        settingsStore.themePreference = themePreference
        switch settingsStore.save() {
        case .success:
            UserDefaults.standard.set(edition.rawValue, forKey: "appearance.ink")
            InkDesk.shared.edition = edition
            savedDailyGoal = dailyGoal
            savedTarget = target; savedScale = scale
            credentials = AICredentialsDraft(store: settingsStore)
            credentialsBaseline = credentials
            showSuccess(UI("设置已保存到本机。"))
            return true
        case let .failure(error):
            settingsStore.modelProfiles = previousProfiles
            settingsStore.provider = previousProvider
            settingsStore.interfaceLanguage = previousLanguage
            previousCredentials.apply(to: settingsStore)
            settingsStore.ttsRate = previousRate
            settingsStore.themePreference = previousTheme
            failureMessage = UI("保存失败：\(error.localizedDescription)")
            return false
        }
    }

    private var connectionDraft: ConnectionTestDraft {
        ConnectionTestDraft(provider: provider, credentials: credentials,
                            preference: profiles[provider.rawValue] ?? .init())
    }

    private func cancelConnectionTest() {
        connectionID = nil
        connectionTask?.cancel()
        connectionTask = nil
        isTestingConnection = false
    }

    private func testConnection() {
        cancelConnectionTest()
        let request = connectionDraft, id = UUID()
        connectionID = id
        isTestingConnection = true
        successMessage = nil
        connectionTask = Task {
            defer { if connectionID == id { isTestingConnection = false; connectionTask = nil; connectionID = nil } }
            do {
                let status = try await request.test { try await aiService.testConnection(configuration: $0) }
                try Task.checkCancellation()
                guard connectionID == id, request == connectionDraft else { return }
                showSuccess(status == "ok" ? UI("连接成功。") : UI("接口已响应：\(status)"))
            } catch {
                guard !Task.isCancelled, connectionID == id, request == connectionDraft else { return }
                failureMessage = UI("连接失败：\(error.localizedDescription)")
            }
        }
    }

}

/// Deliberately part of the page header, not an extra floating title-bar capsule.
private struct PreferenceSaveStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 11).frame(height: 28)
            .foregroundStyle(enabled ? VaultPaper.onInk : Color.secondary)
            .background(enabled ? VaultPaper.ink : VaultPaper.sheet, in: shape)
            .overlay { shape.strokeBorder(contrast == .increased ? Color.primary : VaultPaper.rule, lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(shape)
    }
}
