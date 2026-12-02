# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

CuePip (formerly LingoVault — most identifiers, targets and the Xcode project still use that name) is a macOS 14+ SwiftUI/SwiftData flashcard app. AI providers draft cards from documents; reviews are scheduled locally with an FSRS-6 implementation. Swift 6.0, Xcode 26.x / macOS 26 SDK.

## Commands

```bash
Scripts/test.sh                      # full suite: SwiftPM core tests + Xcode app tests (what CI runs)
swift test                           # core package tests only (fast)
swift test --filter FSRSSchedulerTests            # one test class
swift test --filter FSRSSchedulerTests/testName   # one test method
xcodebuild -project LingoVault.xcodeproj -scheme LingoVault-macOS -destination "platform=macOS,arch=$(uname -m)" CODE_SIGNING_ALLOWED=NO test
xcodebuild ... test -only-testing:LingoVaultTests/MCPBridgeTests   # one app test class
Scripts/package_release.sh           # release build from exported source (universal, ad-hoc signed)
```

Benchmarks: `Scripts/Benchmarks/main.swift` is compiled with `swiftc -O` together with `Sources/LingoVaultCore/*.swift` (no package target).

## Layout and build structure

- `Sources/LingoVaultCore` — platform-independent domain logic (FSRS scheduler, import/export, tagging, presenters, prompt building, smart-capture parsing). Exposed as an SPM library and tested by `Tests/LingoVaultCoreTests` via `swift test`.
- **The Xcode app target does not depend on the package** — it compiles `Sources/LingoVaultCore` directly into the app module (no `import LingoVaultCore` in `App/`). Code there must compile both ways.
- `App/Shared` — SwiftUI views, SwiftData `@Model`s (`Models/PersistenceModels.swift`), services (AI, Keychain, TTS, MCP, settings). `App/macOS` — app entry point and assets.
- `AppTests` — XCTest bundle hosted in the app (`@testable import LingoVault`).
- `project.yml` is the XcodeGen spec, but `LingoVault.xcodeproj` is committed; keep both in sync when adding files/targets/settings.
- Naming constraints in `project.yml`: app target `LingoVault-macOS` ships as `CuePip.app`, but `PRODUCT_MODULE_NAME` must stay `LingoVault` to keep persisted SwiftData type names stable. Bundle id `com.example.LingoVault.macOS` is also referenced at runtime (e.g. by the MCP helper's UserDefaults suite). `TEST_HOST` is pinned to `CuePip.app` deliberately.

## MCP architecture

Two pieces let external AI clients (Codex, Claude Code) drive the app (`docs/MCP.md`, written in Chinese):
- `lingovault-mcp` (`App/MCPHelper`) — a tiny stdio MCP server embedded in `CuePip.app/Contents/Helpers/` by a post-build script. It answers handshake/`tools/list` itself, then forwards tool calls over a private Unix socket, launching the installed app if needed (only when `mcp.access` is `read`/`write`). `--connect-only` is for tests.
- In-app: `MCPListener` (accept queue, bounded workers) → `AppMCP`/`AppTools` on the main actor. Only the app process touches SwiftData. `App/MCPCommon` (`LocalWire` framing, `MCPTools` catalog) is compiled into both targets.
- Access levels: off (default) / read / read+write. No delete, settings, or rating tools by design; `add_cards` previews unless `commit: true`.

## AI providers

`AIService` (actor) + `CLIProvider.swift`: either an OpenAI-compatible API (key in Keychain, requests built by `OpenAIRequestBuilder` in core) or a local CLI (`codex`, `claude`, `agy`) run as a sandboxed subprocess in a temp workspace. Scheduling never calls an AI.

## Localization

UI strings are written in **Simplified Chinese as the source key** via `UI("…")` (`App/Shared/App/InterfaceLanguage.swift`), translated in `App/Shared/Resources/{en,ja,zh-Hans}.lproj/Localizable.strings`. When adding a string, add the same key to all three files (they are kept at equal entry counts).

## Release / public source

`Scripts/public-files.txt` is a positive allowlist of what ships in the source archive (`Scripts/export_source.py`). New tracked files that should be public must be added there or packaging omits them; a manifest entry that matches nothing fails the export. `MARKETING_VERSION` in `project.yml` drives the release, which also requires `docs/releases/v<version>.md`. FSRS notice files (`App/Shared/Resources/FSRS-Notice.txt`, `docs/licenses/py-fsrs-LICENSE.txt`) must stay byte-identical.

FSRS scheduler tests compare against the py-fsrs reference implementation — changes to `FSRSScheduler.swift` should keep those parity tests passing.
