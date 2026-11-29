<p align="center"><img src="App/macOS/Assets.xcassets/AppIcon.appiconset/Folio-128@2x.png" width="80" height="80" alt=""></p>
<h1 align="center">CuePip</h1>
<p align="center"><strong>Turn your lecture notes, articles, and video transcripts into flashcards on your Mac.</strong></p>
<p align="center"><a href="https://github.com/nohairblingbling/CuePip/releases/tag/v1.0.0">Download for Mac</a> · <a href="#get-started">Get started</a> · <a href="docs/examples/field-notes/README.md">Try a sample deck</a> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/previews/field-notes/en-desk-dark.png">
    <img src="docs/previews/field-notes/en-desk-light.png" width="100%" alt="CuePip on macOS: Today shows the review queue; Card Studio previews three editable research-methods cards.">
  </picture>
</p>

Drag a PDF or a document into CuePip and choose **Analyze & preview** in Card Studio. Your chosen AI provider extracts key ideas and drafts question-and-answer cards. Edit the wording, pick a topic, and save only the cards you want to review.

- **Bring your own files.** Drop in text-based PDFs, Word documents (.docx), Markdown, RTF, or plain text. For a scanned PDF, run OCR first. You can also send a selected passage through macOS Services or paste a video transcript excerpt.
- **Study a subject or a language.** Keep a separate view for each course or project. For English or Japanese, switch between vocabulary and grammar, or bring your own word list as a CSV or TSV.
- **Review on a schedule that fits the card.** Reveal the answer and choose a rating. Each button shows when the card will come back. An idea you struggled with and one you knew immediately needn’t share a due date.

## Get started

CuePip runs on **macOS 14 or later** (Apple Silicon and Intel). Download the Universal ZIP and its SHA-256 checksums from the [GitHub release](https://github.com/nohairblingbling/CuePip/releases/tag/v1.0.0). This build is ad-hoc signed, **not notarized by Apple**. To build from source, open `LingoVault.xcodeproj` in Xcode 26.x with the macOS 26 SDK, select **LingoVault-macOS → My Mac**, and press **⌘R**.

**Try it without an AI account:** press **⇧⌘I**, drop in the [three-card sample CSV](docs/examples/field-notes/course-survey.en.csv), choose **Preview deck → Save selected cards**, then open **Today** to review. To try AI drafting instead, use the [original lecture note](docs/examples/field-notes/course-survey.en.md) and choose **Analyze & preview** after configuring a provider.

## What schedules the reviews?

CuePip implements the [FSRS-6 memory model](https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm) in Swift. It estimates difficulty and memory stability per card and schedules toward your chosen recall target (90% by default). Scheduling runs on your Mac; it doesn’t ask an AI model when to show a card.

The [scheduler tests](Tests/LingoVaultCoreTests/FSRSSchedulerTests.swift) compare an overdue card’s four possible ratings against the [py-fsrs reference implementation](https://github.com/open-spaced-repetition/py-fsrs/blob/e40a5a74799a12c9b15e01559a9b2c9f6be7a648/fsrs/scheduler.py). CuePip keeps its own short relearning steps. [See the review controls →](docs/previews/field-notes/en-answer-dark.png)

## What leaves my Mac?

Your library, review history, and backups are local. **AI drafting is opt-in:** analyzing a document sends its selected material to the provider you configure. Use Codex CLI, Claude Code, Antigravity CLI, or an OpenAI-compatible API. A local CLI can still call a cloud model; API keys are stored in Keychain. The separate [MCP integration](docs/MCP.md) for external AI clients is off by default.

[Test script](Scripts/test.sh) · [Window gallery](docs/previews/folio/README.md)

**License:** Source available for noncommercial use under [PolyForm Noncommercial 1.0.0](LICENSE). Commercial use outside those terms requires separate permission. Adapted FSRS material retains its [MIT notice](NOTICE.md).
