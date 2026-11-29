import SwiftUI

struct ModelPreferencesSection: View {
    let provider: AIProvider
    @Binding var preference: AIModelPreference
    @Binding var credentials: AICredentialsDraft
    @State private var options: [ModelOption] = []
    @State private var choosing = false
    @State private var search = ""
    @State private var reading = false
    @State private var failure: String?
    @State private var fetch: Task<Void, Never>?
    @State private var requestID = UUID()
    private var model: Binding<String> { provider == .api ? $credentials.model : $preference.model }
    private var levels: [ThoughtLevel] { ModelCatalog.levels(for: provider, option: options.first { $0.id == model.wrappedValue }) }

    var body: some View {
        Section(UI("模型与推理")) {
            LabeledContent(UI("模型")) {
                HStack {
                    TextField(UI("模型 ID"), text: model, prompt: Text(provider == .api ? UI("模型 ID") : UI("服务默认")))
                        .labelsHidden().textFieldStyle(.roundedBorder)
                    Button(UI("选择模型")) { search = ""; choosing = true }
                        .popover(isPresented: $choosing) {
                            VStack(alignment: .leading, spacing: 9) {
                                TextField(UI("搜索模型"), text: $search).textFieldStyle(.roundedBorder)
                                if provider != .api {
                                    Button(UI("服务默认")) { model.wrappedValue = ""; choosing = false }
                                }
                                let visible = options.filter { search.isEmpty || $0.id.localizedCaseInsensitiveContains(search) }
                                if !visible.isEmpty {
                                    ScrollView {
                                        LazyVStack(alignment: .leading, spacing: 2) {
                                            ForEach(visible) { option in
                                                Button {
                                                    model.wrappedValue = option.id; choosing = false
                                                } label: {
                                                    HStack { Text(option.id); Spacer(); if option.id == model.wrappedValue { Image(systemName: "checkmark") } }
                                                        .contentShape(.rect).padding(.vertical, 4)
                                                }.buttonStyle(.plain)
                                            }
                                        }
                                    }.frame(maxHeight: 185)
                                } else if !reading {
                                    Text(options.isEmpty ? UI("可读取列表，也可直接输入模型 ID。") : UI("没有匹配内容")).foregroundStyle(.secondary)
                                }
                                if let failure { Text(failure).foregroundStyle(.secondary).font(.caption) }
                                Button { refresh() } label: { Label(reading ? UI("正在读取") : UI("读取模型列表"), systemImage: "arrow.clockwise") }.disabled(reading)
                            }.padding(14).frame(width: 300)
                        }
                }
            }
            Picker(UI("思考等级"), selection: $preference.effort) {
                ForEach(levels, id: \.self) { level in Text(level.title).tag(level) }
            }.pickerStyle(.segmented)
            Text(UI("服务默认不发送等级参数。较高等级可能更慢、消耗更多额度；可用等级取决于模型。"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { options = ModelCatalog.local(provider) }
        .onChange(of: levels) { _, valid in if !valid.contains(preference.effort) { preference.effort = .automatic } }
        .onChange(of: credentials.baseURLText) { _, _ in if provider == .api { cancel(); options = []; failure = nil } }
        .onDisappear { cancel() }
    }
    private func cancel() { requestID = UUID(); fetch?.cancel(); reading = false }
    private func refresh() {
        cancel(); reading = true; failure = nil
        let token = requestID
        fetch = Task {
            defer { if requestID == token { reading = false } }
            do {
                let list: [ModelOption]
                switch provider {
                case .api: list = try await ModelCatalog.api(ModelCatalog.apiRequest(base: credentials.baseURLText, key: credentials.apiKey, headers: credentials.customHeadersText))
                case .agy: list = try await ModelCatalog.agy()
                default: list = ModelCatalog.local(provider)
                }
                try Task.checkCancellation(); guard requestID == token else { return }
                options = list
                if list.isEmpty { failure = UI("服务未返回模型列表，仍可手动输入模型 ID。") }
            } catch is CancellationError {} catch {
                if requestID == token { failure = error.localizedDescription }
            }
        }
    }
}
