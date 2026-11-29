# 发行手册

发布物与开发目录分开。打包脚本不安装应用、不注册 MCP、不读取签名账户，也不创建 Git 标签、GitHub 仓库或 Release。

## 1 · 准备一个版本

核对 `project.yml` 的 `MARKETING_VERSION` / 应用 `CURRENT_PROJECT_VERSION`、对应的 `docs/releases/v版本.md` 和两份 README。调整工程后运行 `xcodegen generate`。若更新第三方实现，一并核查源码许可及随应用分发的声明。图册使用虚构样本，不截取真实词库。

## 2 · 从公开源码打包

在仓库根目录运行：

```sh
Scripts/package_release.sh
```

需要 Xcode、macOS 命令行开发工具和 Python 3（仅用于发布脚本）。脚本按 [public-files.txt](../Scripts/public-files.txt) 导出新源码树，先归档源码，再在该树中运行 Swift Package 和 Xcode 测试，构建 Universal Release。它按从内到外的顺序对 helper、应用做 ad-hoc 签名，解压 ZIP 验证签名、架构、图标、许可证与 MCP 握手，最后写入 SHA-256。任一环节失败则不交付半成品。

输出为 `dist/CuePip/v版本/`。脚本拒绝覆盖已有版本；重做时指定新目录，例如 `RELEASE_DIR="$PWD/dist/recheck" Scripts/package_release.sh`。本流程**不产生 Apple 公证版本**；计划面向普通用户分发公证包时，需要独立的 Developer ID 签名、公证、装订及新校验值，不能把这里的 ZIP 改名后标为已公证。

## 3 · 在 GitHub 上发布（手动）

1. 若从已有开发目录首次公开，先运行 `python3 Scripts/export_source.py dist/github/CuePip`（目标应不存在）。检查导出的树，在**这份干净目录**中建立仓库；不要上传整个开发目录。之后的发行从与标签对应的干净检出运行。仓库说明建议写「本地优先的 macOS 闪卡工具，源码公开，限非商业使用」。
2. 检查导出目录不含用户词库、机器路径、密钥、构建缓存和本机 Xcode 用户状态；确认 README 图片、示例、LICENSE 和 NOTICE 都随源码提交。
3. 在同一提交上标记版本，在 GitHub 新建同名 **Draft Release**，复制发行说明，附上应用 ZIP、配套源码 ZIP、SHA256SUMS 和 RELEASE-NOTES.md。在隔离目录验证附件校验值，再决定是否公开。
4. GitHub Actions 配置仅做测试，不自动发布。未获单独商业授权时，以 PolyForm Noncommercial 的允许用途为边界；第三方材料沿用各自许可。
