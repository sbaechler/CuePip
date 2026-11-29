import Foundation

/// The AI credential fields, held locally until 保存.
///
/// Binding them straight into `SettingsStore` made every keystroke live app-wide: clearing
/// the API Key to paste a new one and then closing the window without saving left
/// `configuration` nil, silently disabling every AI action until the app relaunched.
struct AICredentialsDraft: Equatable {
    var baseURLText = ""
    var model = ""
    var apiKey = ""
    var customHeadersText = ""

    init() {}

    @MainActor
    init(store: SettingsStore) {
        baseURLText = store.baseURLText
        model = store.model
        apiKey = store.apiKey
        customHeadersText = store.customHeadersText
    }

    private var headers: [String: String] {
        customHeadersText
            .split(whereSeparator: \.isNewline)
            .reduce(into: [:]) { result, line in
                let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { return }
                let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, !value.isEmpty else { return }
                result[key] = value
            }
    }

    @MainActor func apiConfiguration(effort: ThoughtLevel) -> OpenAICompatibleConfiguration? {
        let normalizedBaseURL = baseURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let url = URL(string: normalizedBaseURL),
            let scheme = url.scheme?.lowercased(),
            let host = url.host,
            !normalizedAPIKey.isEmpty,
            !normalizedModel.isEmpty
        else {
            return nil
        }
        // http would send the Bearer key in cleartext, and App Transport Security blocks
        // it for remote hosts anyway — which surfaced as an opaque -1022 failure. Allow it
        // only where it can legitimately work: a local service.
        switch scheme {
        case "https":
            break
        case "http" where SettingsStore.isLocalHost(host):
            break
        default:
            return nil
        }

        return OpenAICompatibleConfiguration(
            baseURL: url,
            apiKey: normalizedAPIKey,
            model: normalizedModel,
            customHeaders: headers, reasoningEffort: effort.wireValue
        )
    }

    /// The keychain only supplies the key. Never re-seed unrelated text fields, or
    /// replace a key edited while the asynchronous read was still in flight.
    mutating func mergeLoadedKey(_ key: String, baseline: Self) {
        if apiKey == baseline.apiKey { apiKey = key }
    }

    @MainActor
    func apply(to store: SettingsStore) {
        store.baseURLText = baseURLText
        store.model = model
        store.apiKey = apiKey
        store.customHeadersText = customHeadersText
    }
}

/// A connection probe has values, not a SettingsStore or a write path.
struct ConnectionTestDraft: Equatable {
    let provider: AIProvider
    let credentials: AICredentialsDraft
    let preference: AIModelPreference

    @MainActor func test(using send: (AIBackend) async throws -> String) async throws -> String {
        let backend: AIBackend
        if provider == .api {
            guard let api = credentials.apiConfiguration(effort: preference.effort) else {
                throw StudioError(UI("请填写有效的 Base URL、模型和 API Key。"))
            }
            backend = .api(api)
        } else {
            guard provider.executable != nil else {
                throw StudioError(UI("未检测到 CLI。请先安装并在终端登录。"))
            }
            backend = .cli(provider, preference)
        }
        return try await send(backend)
    }
}

