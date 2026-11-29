# 开发手册

在本地修改前请先阅读[项目许可](LICENSE)。为了让问题可重现，提交反馈时附 macOS / Xcode 版本、复现步骤和最小化的虚构卡片，不要提交真实词库、CLI 登录信息或 API 密钥。

| 路径 | 职责 |
| --- | --- |
| `Sources/LingoVaultCore/` | 不依赖界面的调度、统计、标签、导入与练习逻辑，可独立运行 Swift Package 测试 |
| `App/Shared/` | SwiftUI 窗口、SwiftData 模型、系统服务及资源；Services 内按 AI、设置、钥匙串、语音、导入等职责分文件 |
| `App/macOS/` | 应用入口、菜单命令、图标资源 |
| `App/MCPCommon/` · `App/MCPHelper/` | 同机通信协议及 stdio 辅助程序；词库由主应用读写 |
| `Tests/` · `AppTests/` | 核心库测试和由 macOS 应用承载的集成测试 |
| `project.yml` · `LingoVault.xcodeproj/` | XcodeGen 工程定义和对应的已生成工程 |

## 构建与测试

使用包含 macOS 26 SDK 的 Xcode 26.x；已有工程可直接打开，普通构建不依赖生成器。对外应用名是 CuePip；工程、scheme 和 Swift 模块保留 LingoVault 旧名，现有构建命令不需修改。

```sh
open LingoVault.xcodeproj    # LingoVault-macOS → My Mac → Run
swift test                   # 仅核心库
Scripts/test.sh              # 核心库 + 当前 Mac 架构的 Xcode 测试
```

增删应用源文件或更改 target 时，使用 XcodeGen（本版使用 2.47.0）运行 `xcodegen generate`，一并提交 `project.yml` 与生成工程差异。只改 Swift 函数体不需要重新生成。引入新目录、资源类型或公开文档时同步更新 [公开文件清单](Scripts/public-files.txt)，用干净导出验证构建。保持应用 bundle ID 与已持久化模型兼容。

## 性能与界面改动

合成基准不读取现有词库。比较时使用相同工具链、数据规模和编译选项；不要把单个函数耗时当成整页响应时间。

```sh
bench=$(mktemp -d)
swiftc -O Sources/LingoVaultCore/*.swift Scripts/Benchmarks/main.swift -o "$bench/bench"
"$bench/bench"
```

窗口改动请附示例数据的浅色 / 深色截图，并检查键盘导航、减弱动态效果和最低系统版本的回退。[产品边界](PRODUCT.md) · [设计约定](DESIGN.md) · [发行手册](docs/RELEASING.md)
