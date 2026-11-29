<p align="center"><img src="App/macOS/Assets.xcassets/AppIcon.appiconset/Folio-128@2x.png" width="80" height="80" alt=""></p>
<h1 align="center">CuePip</h1>
<p align="center"><strong>把课堂笔记、文章和视频字幕，做成能在 Mac 上复习的知识卡片。</strong></p>
<p align="center"><a href="https://github.com/nohairblingbling/CuePip/releases/tag/v1.0.0">下载 Mac 版</a> · <a href="#开始使用">开始使用</a> · <a href="docs/examples/field-notes/README.md">体验示例卡组</a> · <a href="README.md">English</a></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/previews/field-notes/zh-CN-desk-dark.png">
    <img src="docs/previews/field-notes/zh-CN-desk-light.png" width="100%" alt="CuePip 的两个 Mac 窗口：今日手记显示待复习卡片，制卡工作室里有三张可编辑的研究方法卡。">
  </picture>
</p>

把 PDF 讲义或其他文档直接拖进 CuePip，在制卡工作室点「分析并预览」。你选用的 AI 会从材料里提取知识点，自动生成一组问答卡片。你可以改写问题、调整分类，只把值得复习的卡片存进库里。

- **直接拖入文件。** 支持有文字层的 PDF、Word（.docx）、Markdown、RTF 和纯文本；扫描版 PDF 请先做文字识别（OCR）。读文章时也可以用 macOS「服务」发送选中的段落，看视频时可以粘贴字幕片段。
- **既能学专业课，也能学语言。** 按课程或项目整理知识卡片，复习时只看这一组。学英语、日语时，可以单独背词汇或练语法，也可以直接导入自己的 CSV / TSV 词表。
- **按记得牢不牢安排下次复习。** 先试着回答，再翻面评分。每个评分旁都标着下次间隔：同一节课里学到的两个概念，不必在同一天再背一遍。

## 开始使用

支持 **macOS 14 及以上**，提供 Apple Silicon / Intel 通用包。[发行说明](docs/releases/v1.0.0.md)列有文件名和校验方法。当前包为 ad-hoc 签名，**未经 Apple 公证**。如需从源码运行，用带 macOS 26 SDK 的 Xcode 26.x 打开 `LingoVault.xcodeproj`，选择 **LingoVault-macOS → My Mac**，按 **⌘R**。

**不配置 AI 也能试：** 按 **⇧⌘I**，拖入[三张示例卡（CSV）](docs/examples/field-notes/course-survey.zh-CN.csv)，点「预览词库 → 保存选中的卡片」，然后到「今天」开始复习。想试 AI 出题，则换用[课堂笔记原文](docs/examples/field-notes/course-survey.zh-CN.md)，配置好服务后点「分析并预览」。

## 复习间隔怎么算？

CuePip 用 Swift 实现了 [FSRS-6 记忆模型](https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm)。它分别估算每张卡的难度和记忆稳定性，再按你设定的目标记忆率排期，默认目标为 90%。整个过程在 Mac 上完成，不由 AI 决定复习日期。

[调度测试](Tests/LingoVaultCoreTests/FSRSSchedulerTests.swift)用一张逾期卡的四种评分结果对照了 [py-fsrs 参考实现](https://github.com/open-spaced-repetition/py-fsrs/blob/e40a5a74799a12c9b15e01559a9b2c9f6be7a648/fsrs/scheduler.py)；短时重学保留 CuePip 自己的规则。[查看评分界面](docs/previews/field-notes/zh-CN-answer-dark.png) · [排期与个人校准](docs/复习调度.md)

## 哪些数据会离开 Mac？

卡片、复习记录和备份都保存在本机。**AI 制卡由你主动发起**：分析文档时，选定的材料会发送给你配置的服务。可选 Codex CLI、Claude Code、Antigravity CLI 或兼容 OpenAI 的 API。本机调用 CLI 不代表模型离线运行；API 密钥存放在系统钥匙串。允许外部 AI 客户端访问词库的 [MCP 功能](docs/MCP.md)是独立开关，默认关闭。

[开发与测试](CONTRIBUTING.md) · [制卡工作室指南](docs/制卡工作室.md) · [窗口图册](docs/previews/folio/README.md)

**使用许可：** 原创部分采用 [PolyForm Noncommercial 1.0.0](LICENSE)，源码公开，限非商业使用。超出该许可的商业用途需另行授权。FSRS 相关第三方材料保留 [MIT 许可声明](NOTICE.md)。
