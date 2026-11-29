import Darwin
import Foundation
import Observation

@Observable
@MainActor
final class SettingsStore {
    private static let apiKeyKey = "openai-compatible-api-key"
    private static let defaultTTSRate = 0.45
    private static let supportedTTSRateRange = 0.2...0.6

    private enum Keys {
        static let baseURL = "settings.ai.baseURL"
        static let model = "settings.ai.model"
        static let customHeaders = "settings.ai.customHeaders"
        static let ttsRate = "settings.tts.rate"
        static let themePreference = "settings.theme.preference"
    }

    var interfaceLanguage = L10n.current
    var provider = AIProvider(rawValue: UserDefaults.standard.string(forKey: "ai.provider") ?? "") ?? .api
    var modelProfiles: [String: AIModelPreference]
    var backend: AIBackend? { provider == .api ? configuration.map(AIBackend.api) : (provider.executable == nil ? nil : .cli(provider, modelProfiles[provider.rawValue] ?? .init())) }
    var baseURLText: String
    var model: String
    var customHeadersText: String
    var ttsRate: Double
    var themePreference: ThemePreference
    var apiKey: String {
        didSet {
            if apiKey != oldValue {
                apiKeyWasEdited = true
                // The keychain read runs off the main actor. A monotonically changing
                // revision lets its result prove that no local edit/save happened while
                // it was suspended, even when a save later resets apiKeyWasEdited.
                apiKeyRevision &+= 1
            }
        }
    }

    private(set) var persistenceErrorMessage: String?
    /// False until the stored key has been read. Guards `saveThrowing` so a save that
    /// happens before the read completes cannot delete the key it never loaded.
    private(set) var isAPIKeyLoaded = false
    /// Set once the value differs from what was loaded, so an explicitly typed key is
    /// written even if the read is still pending, and is not overwritten when it lands.
    private var apiKeyWasEdited = false
    /// Changes whenever the in-memory key changes. This is separate from
    /// `apiKeyWasEdited`: a successful save resets that flag, but must not make an older
    /// in-flight keychain read authoritative again.
    private var apiKeyRevision: UInt64 = 0
    private var loadTask: Task<Void, Never>?

    /// Pure state transition used by `performLoad` and covered by integration tests.
    /// The loaded value is safe to adopt only when the key has neither been edited nor
    /// changed since the read started.
    static func shouldAdoptLoadedAPIKey(
        loadRevision: UInt64,
        currentRevision: UInt64,
        wasEdited: Bool
    ) -> Bool {
        !wasEdited && loadRevision == currentRevision
    }

    init(defaults: UserDefaults = .standard) {
        modelProfiles = defaults.data(forKey: "ai.modelProfiles.v1").flatMap { try? JSONDecoder().decode([String: AIModelPreference].self, from: $0) } ?? [:]
        provider = AIProvider(rawValue: defaults.string(forKey: "ai.provider") ?? "") ?? .api
        baseURLText = defaults.string(forKey: Keys.baseURL) ?? "https://api.openai.com/v1"
        model = defaults.string(forKey: Keys.model) ?? "gpt-4.1-mini"
        customHeadersText = defaults.string(forKey: Keys.customHeaders) ?? ""
        let storedRate = defaults.object(forKey: Keys.ttsRate) as? Double
        ttsRate = Self.supportedTTSRateRange.clamped(storedRate ?? Self.defaultTTSRate)
        themePreference = ThemePreference(rawValue: defaults.string(forKey: Keys.themePreference) ?? "") ?? .system
        persistenceErrorMessage = nil
        apiKey = ""
    }

    /// Reads the stored key off the launch path.
    ///
    /// `SecItemCopyMatching` blocks until securityd answers, and it shows a consent
    /// prompt whenever the binary's signature has changed. Doing that inside `init`
    /// — which runs during `App.init`, before any scene exists — froze the whole app at
    /// launch with no window on screen to explain why.
    func loadStoredAPIKeyIfNeeded() async {
        guard !isAPIKeyLoaded else { return }
        // Memoized: both the main window and the Settings scene call this, and two
        // concurrent SecItemCopyMatching calls would stack two consent prompts and race
        // to publish contradictory results.
        if let loadTask {
            await loadTask.value
            return
        }

        let task = Task { await performLoad() }
        loadTask = task
        await task.value
        loadTask = nil
    }

    private func performLoad() async {
        let key = Self.apiKeyKey
        let loadRevision = apiKeyRevision
        let result = await Task.detached(priority: .userInitiated) {
            Result { try KeychainHelper.read(key: key) }
        }.value

        switch result {
        case let .success(stored):
            // Do not clobber a key the user typed or saved while the read was in flight.
            // Checking only apiKeyWasEdited is insufficient: saveThrowing resets that
            // flag after writing a new key, while this task may still hold an old read.
            if Self.shouldAdoptLoadedAPIKey(
                loadRevision: loadRevision,
                currentRevision: apiKeyRevision,
                wasEdited: apiKeyWasEdited
            ) {
                apiKey = stored ?? ""
                // Assignment above goes through didSet, so restore the loaded baseline.
                apiKeyWasEdited = false
            }
            persistenceErrorMessage = nil
            isAPIKeyLoaded = true
        case let .failure(error):
            // Deliberately leaves isAPIKeyLoaded false. Treating a denied or failed read
            // as "loaded, and empty" would let the next save delete the real stored key.
            persistenceErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func save(defaults: UserDefaults = .standard) -> Result<Void, Error> {
        Result {
            try saveThrowing(defaults: defaults)
        }
    }

    func saveThrowing(defaults: UserDefaults = .standard) throws {
        let normalizedBaseURL = baseURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTTSRate = Self.supportedTTSRateRange.clamped(ttsRate)

        do {
            if apiKeyWasEdited && !normalizedAPIKey.isEmpty {
                // Write an explicitly edited key even if the async read is pending.
                // General preferences and provider switches must not rewrite a credential.
                try KeychainHelper.save(key: Self.apiKeyKey, value: normalizedAPIKey)
            } else if apiKeyWasEdited && isAPIKeyLoaded {
                // Only delete once the stored key is known. Empty-and-not-loaded means
                // "not read yet", not "the user cleared it".
                try KeychainHelper.delete(key: Self.apiKeyKey)
            }

            defaults.set(interfaceLanguage.rawValue, forKey: "ui.language")
            defaults.set(try JSONEncoder().encode(modelProfiles), forKey: "ai.modelProfiles.v1")
            defaults.set(provider.rawValue, forKey: "ai.provider")
            defaults.set(normalizedBaseURL, forKey: Keys.baseURL)
            defaults.set(normalizedModel, forKey: Keys.model)
            defaults.set(customHeadersText, forKey: Keys.customHeaders)
            defaults.set(normalizedTTSRate, forKey: Keys.ttsRate)
            defaults.set(themePreference.rawValue, forKey: Keys.themePreference)

            baseURLText = normalizedBaseURL
            model = normalizedModel
            apiKey = normalizedAPIKey
            ttsRate = normalizedTTSRate
            persistenceErrorMessage = nil
            // The in-memory key now reflects the successful save. Keep the revision as
            // the historical guard against older async reads, but clear the edit flag so
            // a subsequent save does not mistake this baseline for a pending change.
            apiKeyWasEdited = false
            if !normalizedAPIKey.isEmpty {
                // What is in the keychain now matches what is in memory.
                isAPIKeyLoaded = true
            }
        } catch {
            persistenceErrorMessage = error.localizedDescription
            throw error
        }
    }

    var configuration: OpenAICompatibleConfiguration? {
        AICredentialsDraft(store: self).apiConfiguration(effort: modelProfiles[AIProvider.api.rawValue]?.effort ?? .automatic)
    }

}

extension SettingsStore {
    /// Why `configuration` is nil, so Settings can say which field is at fault instead of
    /// claiming everything is empty when the real problem is the URL scheme.
    enum ConfigurationProblem: Equatable {
        case missingFields
        case insecureRemoteHost
    }

    var configurationProblem: ConfigurationProblem? {
        guard configuration == nil else { return nil }
        let url = URL(string: baseURLText.trimmingCharacters(in: .whitespacesAndNewlines))
        if let url, let host = url.host, url.scheme?.lowercased() == "http",
           !Self.isLocalHost(host),
           !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .insecureRemoteHost
        }
        return .missingFields
    }

    /// Hosts where plain http can legitimately work: loopback, an unqualified hostname, an
    /// mDNS `.local` name, or a private-network address. These are exactly the ranges the
    /// app's `NSAllowsLocalNetworking` entry permits, so accepting anything wider would
    /// only produce an opaque ATS failure at request time.
    static func isLocalHost(_ host: String) -> Bool {
        let normalized = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if normalized == "localhost" || normalized == "::1" { return true }
        if normalized.hasSuffix(".local") || normalized.hasSuffix(".localhost") { return true }
        var addr = in6_addr()
        if inet_pton(AF_INET6, normalized, &addr) == 1 && (normalized.hasPrefix("fe80:") || normalized.hasPrefix("fc") || normalized.hasPrefix("fd")) {
            return true
        }
        if let octets = ipv4Octets(normalized) {
            switch (octets[0], octets[1]) {
            case (127, _), (10, _): return true
            case (192, 168): return true
            case (169, 254): return true
            case (172, 16...31): return true
            default: return false
            }
        }
        // A dotless name can only be resolved on the local network.
        return !normalized.contains(".") && !normalized.contains(":")
    }

    private static func ipv4Octets(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return octets
    }
}

private extension ClosedRange where Bound == Double {
    func clamped(_ value: Double) -> Double {
        Swift.min(Swift.max(value, lowerBound), upperBound)
    }
}
