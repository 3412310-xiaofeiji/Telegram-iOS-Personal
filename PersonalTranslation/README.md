# Personal manual AI translation (unofficial)

This public fork preserves the upstream Telegram interface and adds an opt-in manual AI translation sheet. It is not an official Telegram or OpenAI client. No Telegram API identity, provider key or signing credential is supplied here. Before distributing an app, choose an unofficial app name and your own non-Telegram icon and bundle identity, and comply with upstream licenses.

## Implemented surface

- `Sources/ManualAITranslation`: independent Swift package for HTTPS OpenAI-compatible chat-completions, runtime device-only Keychain, native SwiftUI settings and per-request confirmation.
- `TelegramUI/ChatInterfaceStateContextMenus.swift`: a separate **AI 翻译** long-press action. Native Telegram translation is now gated off independently; localization and manual AI/API translation remain. The adapter passes real secret/protected/ephemeral flags and omits blocked/empty/oversize selections.
- `BUILD` plus TelegramUI dependency connects this package to the official Bazel target. **This integration still requires a full Telegram compile and real-device verification.**
- Settings are reachable from the translation sheet; no background chat scanning or auto translation. Default disabled. No OAuth token extraction. ChatGPT subscriptions do not provide API credentials.

## Explicit privacy and safety limits

The provider receives only the selected message text, target language and model. Every request requires the user to review the endpoint and consent. API keys are entered at runtime, stored in nonsynchronizing device-only Keychain, and can be deleted. Do not enter a key unless you trust the configured endpoint: compatible services receive both the selected text and Authorization key.

Secret chats, protected messages, secret media and auto-expiring messages are blocked. Text is capped at 12,000 characters / 48,000 UTF-8 bytes; responses are capped at 256 KiB during streaming. Request/resource timeouts are 30/35 seconds. Cancel and closing the sheet cancel the task. No automatic retries, cookie persistence, disk response cache, telemetry or body logging. HTTP redirects are rejected. Errors shown to users are generic rather than raw provider responses.

The native sheet displays the complete message text selected via long-press; substring selection-menu integration is not yet implemented. The surrounding Telegram interface is not redesigned. Settings/confirmation strings are currently bilingual English/Chinese, not yet integrated into Telegram localization/theme infrastructure.

## Validation without Telegram credentials

Use the manually dispatched **Personal translation preflight** workflow. It uses the standard `xcode-27` arm64 runner (verified in the official runner-images README), selects Xcode 27.1, checks upstream toolchain versions, runs `swift test`, and compiles the package for iOS Simulator without signing. No Telegram credentials or external provider calls are used. There are no automatic triggers, releases or artifact/cache uploads. The inherited full-build workflow is explicitly disabled.

Tests cover zero requests before consent or on blocked selections, text limits, HTTPS configuration, selected-text-only JSON, missing/header-injection keys, cancellation before sending, sanitized 401/403/429/500/redirect errors, response limits/malformed JSON, and real temporary Keychain save/update/read/delete. The Keychain test uses only dummy values under a random test service. These tests are not a substitute for UI testing or the complete Telegram build. Live network streaming/redirect integration tests are still pending.

Local Apple environment commands:

```sh
cd PersonalTranslation
swift test
xcodebuild -scheme ManualAITranslation -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## Remaining full-app requirements

Obtain your own Telegram `api_id` and `api_hash` at https://my.telegram.org/apps. Keep these and signing materials in GitHub Secrets and generate real configuration in a temporary directory. Do not use upstream appstore identity or fake-signing materials. Client binaries necessarily include Telegram app identity: Secrets do not make API hash unextractable from a published IPA; do not publish IPA/dSYM/cache if strict API-hash confidentiality is required.

Initialize pinned official submodules only when preparing the full build. Current base: `24638bc69bd083981b178dd1e7f921eebbf7fc46`; app 13.2, Xcode 27.1, Bazel 9.2.0, macOS 27. Full Telegram compilation, API login, device signing and real-device privacy/UI verification remain separate gates. No transfer concurrency changes or acceleration claims are made.

## Current Chinese UI and endpoint isolation

The settings/consent/error/result UI is Chinese. Protocol scope is explicitly OpenAI Chat Completions compatibility, not universal native provider support. Users can choose a full HTTPS endpoint or a base URL (append chat/completions, with v1 for empty paths), enter a model ID, and confirm binding a newly entered key to the resolved endpoint. Endpoint-hash-based Keychain accounts prevent host/path changes from reusing previous or legacy unbound keys. No OAuth credential is converted to a paid API credential. Keys are device-only, nonsynchronizing; redirects/cookies/query/userinfo/fragments remain rejected. Synthetic resolution and Keychain isolation tests are mandatory in CI alongside the full iOS build. Vendor names describe compatible endpoint families, not authenticated service validation.

The common safe diagnostic ring receives only finite API stages, HTTP status and failure enums. It never receives endpoints, selected text, provider bodies, keys or account identity. Explicit local Codex auth.json / bounded Kelivo ZIP import is implemented separately; see IMPORT-PROTOCOL-REVIEW.md and ../OPEN_SOURCE_REUSE_AUDIT.md for pinned sources/licenses and the exact supported subset. Import preserves Kelivo saved endpoint paths (no editor-only /v1 normalization) and explicitly skips unsupported active model aliases/request overrides rather than silently discarding them. Only synthetic backups are test fixtures. Both packages reuse the same public ChatGPTDiagnosticsView and Files exporter; the failed build's private cross-module View error is fixed in source, pending a new CI compile.
