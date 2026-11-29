import Foundation
import Darwin

enum AIProvider: String, CaseIterable, Sendable {
    case api, codex, claude, agy
    var title: String {
        switch self { case .api: UI("自定义 API"); case .codex: "Codex CLI"; case .claude: "Claude Code"; case .agy: "Antigravity CLI" }
    }
    var executable: URL? {
        guard self != .api else { return nil }
        let fm = FileManager.default
        let dirs = [fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        return dirs.map { URL(fileURLWithPath: $0).appendingPathComponent(rawValue) }.first { fm.isExecutableFile(atPath: $0.path) }
    }
}

enum AIBackend: Sendable { case api(OpenAICompatibleConfiguration), cli(AIProvider, AIModelPreference) }
struct StudioError: LocalizedError { let message: String; init(_ message: String) { self.message = message }; var errorDescription: String? { message } }

enum LocalCLI {
    static func generate(provider: AIProvider, prompt: String, preference: AIModelPreference = .init(), executableOverride: URL? = nil) async throws -> String {
        guard let tool = executableOverride ?? provider.executable else { throw StudioError(UI("未检测到 CLI。请先安装并在终端登录。")) }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tmp) }
        let input = tmp.appendingPathComponent("request"), output = tmp.appendingPathComponent("result")
        let work = tmp.appendingPathComponent("workspace")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = tool; process.currentDirectoryURL = work
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [tool.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":")
        process.environment = env
        var payload = Data(prompt.utf8)
        switch provider {
        case .api: throw StudioError(UI("请选择 CLI 服务。"))
        case .codex:
            process.arguments = ["exec","--ephemeral","--ignore-user-config","--skip-git-repo-check","-s","read-only",
                                 "--disable","shell_tool","--disable","apps","--disable","plugins","-c","web_search=\"disabled\"",
                                 "-o",output.path,"-"]
        case .claude:
            process.arguments = ["-p","--tools","","--restricted","--strict-mcp-config","--mcp-config","{\"mcpServers\":{}}",
                                 "--no-session-persistence","--output-format","text"]
        case .agy:
            process.arguments = ["--input-format","stream-json","--output-format","stream-json","--print-timeout","120s",
                                 "--disable-slash-commands","--sandbox","--mode","plan","--settings",
                                 #"{"toolPermission":"strict","allowNonWorkspaceAccess":false,"permissions":{"deny":["command(*)","read_file(*)","write_file(*)","read_url(*)","mcp(*)"]}}"#]
            payload = try JSONSerialization.data(withJSONObject: ["event":"user","message":["content":prompt]])
            payload.append(10)
        }
        // Keep the stdin marker as the last positional argument for codex exec.
        if provider == .codex { process.arguments?.removeLast() }
        process.arguments = (process.arguments ?? []) + preference.arguments(for: provider) + (provider == .codex ? ["-"] : [])
        try payload.write(to: input)
        try Data().write(to: output)
        let stdin = try FileHandle(forReadingFrom: input), stdout = try FileHandle(forWritingTo: output)
        defer { try? stdin.close(); try? stdout.close() }
        process.standardInput = stdin
        process.standardOutput = provider == .codex ? FileHandle.nullDevice : stdout
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let deadline = ContinuousClock.now.advanced(by: .seconds(135))
        func size() -> Int { (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        do {
            while process.isRunning {
                try Task.checkCancellation()
                if ContinuousClock.now > deadline { throw StudioError(UI("CLI 请求超时。请在终端检查登录状态。")) }
                if size() > 4_000_000 { throw StudioError(UI("CLI 输出过大。")) }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            if process.isRunning { process.terminate() }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            throw error
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0, size() <= 4_000_000 else {
            throw StudioError(UI("\(provider.title) 退出（\(process.terminationStatus)）。请在终端检查版本、登录、网络和额度。"))
        }
        let value = try String(contentsOf: output, encoding: .utf8)
        if provider == .agy {
            for line in value.split(separator: "\n").reversed() {
                guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String:Any],
                      event["event"] as? String == "result", let result = event["result"] as? [String:Any],
                      result["status"] as? String == "SUCCESS", let answer = result["response"] as? String else { continue }
                return answer
            }
            throw StudioError(UI("Antigravity 没有返回成功结果。"))
        }
        return value
    }
}
