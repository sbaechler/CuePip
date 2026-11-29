import SwiftUI
import AppKit

struct MCPSettingsSection: View {
    private let service = AppMCP.shared
    private var helper: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lingovault-mcp").path }
    @State private var copied=false
    var body: some View {
        Section("MCP") {
            Picker(UI("本机 AI 访问"), selection: Binding(get:{service.access},set:{service.configure($0)})) {
                ForEach(MCPAccess.allCases,id:\.self) { mode in Text(mode.title).tag(mode) }
            }.pickerStyle(.segmented)
            Text(UI("立即生效。允许已连接的本机 AI 客户端读取词库；操作模式还可添加笔记、卡片和切换页面。")).font(.caption).foregroundStyle(.secondary)
            Button(copied ? UI("已复制") : UI("复制 MCP 客户端配置")) {
                let config = ["mcpServers":["lingovault":["command":helper,"args":[] as [String]] as [String:Any]]]
                if let data=try? JSONSerialization.data(withJSONObject:config,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]) {
                    NSPasteboard.general.clearContents(); copied=NSPasteboard.general.setString(String(decoding:data,as:UTF8.self),forType:.string)
                }
            }
            if let error=service.problem {
                Text(error).font(.caption).textSelection(.enabled)
                Button(UI("重试")) { service.configure(service.access) }
            }
            if let name=service.lastTool { LabeledContent(UI("最近调用"),value:name).font(.caption) }
        }
    }
}
