import Foundation

enum ThoughtLevel: String, Codable, CaseIterable, Sendable {
    case automatic, low, medium, high, xhigh, max, ultra
    var wireValue: String? { self == .automatic ? nil : rawValue }
    var title: String {
        switch self {
        case .automatic: UI("服务默认"); case .low: UI("低"); case .medium: UI("中"); case .high: UI("高")
        case .xhigh: UI("很高"); case .max: "Max"; case .ultra: "Ultra"
        }
    }
}

struct AIModelPreference: Codable, Equatable, Sendable {
    var model = ""
    var effort = ThoughtLevel.automatic
    func arguments(for provider: AIProvider) -> [String] {
        guard provider != .api else { return [] }
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
        var args = id.isEmpty ? [] : ["--model", id]
        if let level = effort.wireValue {
            args += provider == .codex ? ["-c", "model_reasoning_effort=\"\(level)\""] : ["--effort", level]
        }
        return args
    }
}

struct ModelOption: Identifiable, Hashable, Sendable {
    let id: String
    var levels: [ThoughtLevel] = []
}

enum ModelCatalog {
    private struct Cache: Decodable {
        struct Entry: Decodable {
            struct Level: Decodable { let effort: String }
            let slug: String
            let visibility: String?
            let supported_reasoning_levels: [Level]?
        }
        let models: [Entry]
    }
    static func local(_ provider: AIProvider) -> [ModelOption] {
        switch provider {
        case .claude: return ["sonnet", "opus", "haiku"].map { ModelOption(id: $0) }
        case .codex:
            let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
            guard let data = try? Data(contentsOf: home.appendingPathComponent("models_cache.json")),
                  let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return [] }
            return cache.models.filter { $0.visibility != "hide" }.map {
                ModelOption(id: $0.slug, levels: ($0.supported_reasoning_levels ?? []).compactMap { ThoughtLevel(rawValue: $0.effort) })
            }
        default: return []
        }
    }

    static func levels(for provider: AIProvider, option: ModelOption?) -> [ThoughtLevel] {
        let specific = option?.levels ?? []
        if !specific.isEmpty { return [.automatic] + specific.filter { $0 != .automatic } }
        switch provider {
        case .api, .codex: return [.automatic,.low,.medium,.high,.xhigh]
        case .claude, .agy: return [.automatic,.low,.medium,.high,.xhigh,.max]
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    @MainActor static func apiRequest(base: String, key: String, headers: String) throws -> URLRequest {
        guard let base = URL(string: base.trimmingCharacters(in: .whitespacesAndNewlines)), let host = base.host,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              base.scheme == "https" || (base.scheme == "http" && SettingsStore.isLocalHost(host)) else {
            throw StudioError(UI("请检查接口地址，远程服务需使用 HTTPS。"))
        }
        let root = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty ? base.appending(path: "v1") : base
        var request = URLRequest(url: root.appending(path: "models")); request.timeoutInterval = 12
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        for line in headers.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { request.setValue(parts[1].trimmingCharacters(in: .whitespaces), forHTTPHeaderField: name) }
        }
        return request
    }

    static func api(_ request: URLRequest) async throws -> [ModelOption] {
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw StudioError(UI("服务未返回模型列表，仍可手动输入模型 ID。"))
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 4_000_000 else { throw StudioError(UI("模型列表过大。")) }
            data.append(byte)
        }
        struct Result: Decodable { struct Entry: Decodable { let id: String }; let data: [Entry] }
        let ids = try JSONDecoder().decode(Result.self, from: data).data.map(\.id).filter { !$0.isEmpty }
        return Set(ids).sorted().map { ModelOption(id: $0) }
    }
    static func agy() async throws -> [ModelOption] {
        guard let binary = AIProvider.agy.executable else { throw StudioError(UI("未检测到 CLI。请先安装并在终端登录。")) }
        let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent("models")
        try Data().write(to: out)
        let writer = try FileHandle(forWritingTo: out); defer { try? writer.close() }
        let proc = Process(); proc.executableURL = binary; proc.arguments = ["models"]
        proc.currentDirectoryURL = tmp; proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = writer; proc.standardError = FileHandle.nullDevice
        try proc.run()
        defer { if proc.isRunning { proc.terminate() } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while proc.isRunning {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw StudioError(UI("读取模型超时，仍可手动输入模型 ID。")) }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard proc.terminationStatus == 0 else { throw StudioError(UI("服务未返回模型列表，仍可手动输入模型 ID。")) }
        return try String(contentsOf: out, encoding: .utf8).split(whereSeparator: \.isNewline).compactMap {
            let cols = $0.split(separator: "\t", maxSplits: 1)
            return cols.count == 2 ? ModelOption(id: String(cols[0])) : nil
        }
    }
}
