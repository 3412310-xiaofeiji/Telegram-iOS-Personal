# ChatGPTTranslation shared support — experimental UI retired

## Current product state (user-requested removal)

The independent experimental ChatGPT OAuth settings page and message-menu action are removed at the user's explicit request, not because account eligibility was proven invalid. No sign-in, catalog-refresh, translation task or background subscription is installed by that retired UI. `ChatGPTDiagnosticsView` and `ChatGPTTranslationPresentation.diagnosticsController` remain public shared interfaces for API/file import/deletion diagnostics; transport, SSE and the separately imported Codex provider are retained. Existing experimental credentials are not silently erased: diagnostics offers an explicit, confirmed local-only cleanup that neither contacts a server nor removes imported/API credentials.

The material below is historical protocol/recovery context, **not instructions to restore the removed routes**. The old settings/controller view APIs no longer exist. API translation and auth.json/Kelivo import continue through PersonalTranslation.

## Historical status (before retirement)

Implemented experimental user-test integration: SettingsUI has a real official OAuth entry, and TelegramUI's message context menu has a separate ChatGPT翻译 action using real privacy flags. No user account, OAuth registration, secret or paid API was used. Baseline component passed 19 XCTest cases plus Xcode 27.1 simulator compilation in run 46335251619; integration changes require the next regression run and full-app build. This is **not a verified production or physical-device login**.

Public documents were fetched independently during this task:
- https://developers.openai.com/siwc/token-sharing-open-source/sign-in
- https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference
- https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
- https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions
- https://developers.openai.com/siwc/token-sharing-open-source/token-reference
- https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery
- https://auth.openai.com/.well-known/openid-configuration
- https://auth.openai.com/.well-known/jwks.json
- https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/callback
- https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/callback/https(host:path:)

Apple's current Callback API exposes `customScheme` and `https(host:path:)`, NOT `http(host:path:)`. The HTTPS API requires an associated domain and cannot substitute for OpenAI's mandatory HTTP 127.0.0.1 callback. No nonexistent SDK API or fake callback scheme is used. The native adapter instead opens SFSafariViewController over a foreground app and uses an actual Network.framework loopback listener. It cancels on backgrounding. Real-device Safari-to-loopback behavior is a mandatory release gate, not a claimed result. If the product requires ASWebAuthenticationSession's matching-callback API specifically, that requirement is presently blocked by the protocol/API mismatch; do not silently replace HTTP with HTTPS/custom schemes.

## Integration owned by lead

1. Copy this folder to `source/PersonalChatGPTTranslation` (not into PersonalTranslation). It has no external Swift package dependencies. Add `//PersonalChatGPTTranslation:ChatGPTTranslation` to SettingsUI's Bazel deps, and to the UI module that owns the chosen-text action. Never add to TelegramCore/extensions. SwiftPM supports macOS core tests and iOS 15+ native UI; the lead's Xcode 27 build must validate framework auto-linking in Bazel.
2. In XiaofeijiSettingsController import ChatGPTTranslation. Add a separate action, e.g. stableId 33, called `ChatGPT 官方授权与翻译`. Its handler presents `UIHostingController(rootView: NavigationView { ChatGPTTranslationSettingsView() })` via the existing applicationBindings.presentNativeController. Leave action 31/manual-key settings intact and explicitly labeled as a different, potentially billable provider.
3. Add a distinct, user-selected `ChatGPT 翻译…` chosen-text action. Construct `ChatGPTTranslationInput(text:isSecretChat:isProtected:isEphemeral:)` from real Telegram privacy flags, then present `ChatGPTTranslationPresentation.controller(for:)` through the existing native presentation binding. Never hardcode flags false or redirect a manual-key action automatically. Existing TranslationSelection's identically named fields can be mapped directly without a module dependency.
4. Both settings and translation use ChatGPTServices.authorization, one actor for the app lifetime. Multiple account/workspace slots need distinct connectionIDs and one retained actor per ID; the included settings UI exposes only the primary slot. Do not create multiple authorization actors for the same slot, including in another process. No app-group credential sharing is enabled.
5. Keep SIWC UserDefaults keys `personalSIWC.*` separate from `personalAI.*`; no credentials go into UserDefaults. Enabling manual API translation must not enable SIWC or vice versa. No fallback occurs after authorization, eligibility, quota or inference failure.

## Implemented boundaries

First bootstrap uses dynamic_agent_client; later sign-ins retain the issued client ID and verified subject. Stable non-secret host UUID, fresh random 256-bit state/nonce/verifier, S256, exact URI binding and callback replay rejection. Token exchange has no client secret. ID token validation uses fixed HTTPS JWKS, RS256 Security.framework signature verification, issuer/audience/azp/expiry/nonce/subject checks; token-supplied key URLs are rejected. Keychain credentials are nonsynchronizing WhenUnlockedThisDeviceOnly items, rotating tokens saved together, refresh single-flight independent of waiter cancellation. Logout cancels inference, prevents late credential resurrection, attempts revocation, clears local credentials, retains registration/host ID and reports unconfirmed remote revocation. URLSession is ephemeral with no cookies/cache/credential storage, bounded receipt and no redirects. Browser OAuth navigation is not restricted by that network delegate.

Models come only from the selected account's /v1/models catalog (`models`, visibility=list, slug/display_name). Inference is /v1/responses with array input, instructions, store=false and stream=true. SSE transport receipt is capped and parsed after EOF; UI does not display live partial deltas. Success requires response.completed; failed/incomplete/refusal/interrupted streams never become a translation. Each translation requires explicit consent and rejects secret/protected/ephemeral or oversized text. Plan scope checks do not infer eligibility from a Plus subscription.

## Verification / remaining gates

- Local tree-sitter Swift grammar parsing passed for every Swift source/test file. Shell script passed `sh -n`. These are NOT a Swift typecheck or XCTest pass.
- This Linux environment has no Swift compiler/Xcode and only an old iOS 16.5 SDK. Run `sh verify-on-macos.sh` on the lead's Xcode runner; fix any compiler/availability/actor-isolation diagnostics before integration. Tests use generated local RSA keys and mock tokens, never an account.
- Run actual iOS simulator builds, Bazel app linking and real-device callback tests: Safari IPv4 loopback delivery, cancellation, repeated/incorrect callback paths, wrong state, backgrounding, app unlock/Keychain behavior, fresh install/upgrade and foreground completion.
- Validate legitimate initial/returning sign-in, scope-denied and ineligible accounts, account identity mismatch, successful refresh rotation and revocation with an authorized tester only after code review. No such account test has been performed.
- Official token-reference was checked again on 2026-12-01. It lists earliest_refresh_at without type/units/example. Presence (including null, scalar or object) persists a refresh-blocked flag. This flag restricts refresh only: an unexpired access token remains usable even inside the normal 90-second proactive-refresh window. At actual expiry the unknown policy fails closed with a reauthentication message, never guessing units or sending refresh early. Only responses without this field use the existing near-expiry 90-second refresh schedule. A server 401 is not retried automatically.
- Rotation Keychain-write failure is fail-closed: best-effort old-item deletion plus an in-memory fault latch prevents refresh-token reuse until new authorization or successful logout. Fault-injection regression tests were added; their execution still awaits Xcode.
- The native UI is explicitly labeled experimental and included for user-initiated testing, not a production compatibility claim. Do not mark real-device or server-account validation done until those gates pass.

## Build10 model-list diagnosis (2026-12-01)

The provided device log shows successful OAuth callback validation and token HTTP 200, followed by a catalog limit failure. `accountPlanPermission` records granted scope names only, not a successful endpoint request, subscription eligibility, or a usable catalog. Earlier `refresh_policy_unknown` failures occur locally before HTTP when a stored credential approaches expiry and carries an opaque refresh policy. The previous implementation incorrectly withheld an otherwise unexpired access token during its last 90 seconds; this is fixed without enabling any unknown-policy refresh. Already-expired credentials still require reauthorization.

Build13 provides the missing evidence: token HTTP 200 succeeded, then catalog HTTP 200 JSON exceeded the old 262,144-byte cap, once declaring 850,906 bytes; streamed overflow observed exactly cap+1=262,145. This is a bounded-receipt failure, not an OAuth failure. The catalog-only cap is now **2,097,152 bytes**, with the same 1,024-model schema limit and bounded slugs/display names. Only the official models host/path can request this larger transport allowance; token/JWKS/revocation/Responses limits are unchanged. Declared and observed cap+1 rejection remain enforced and partial catalogs never become choices. Tests cover the observed size, 1.5MiB, exact 2MiB, cap+1, malformed/public-API schemas and model limits.

Safe diagnostics report finite HTTP/content/size classes, terminal failures, finite exclusion counters and wallet/API categories. They retain the last 160 events plus 24 error summaries, with safe numeric build/version, random non-account run UUID, level/time and overwritten count. They are memory only, cleared on restart/clear, do not guarantee crash capture and export explicitly through Files. No raw headers, body, URL, credential, account/peer identity or text is exported. High-frequency page events are sampled, while terminal statistics remain complete.

The official models-and-inference documentation was fetched on 2026-12-01 and explicitly supports this OAuth plan-sharing flow at `GET https://api.openai.com/v1/models`, with `models`, `visibility: list`, `slug` and `display_name`, and `POST /v1/responses`. The ordinary API-key catalog (`data`/`id`) is a different contract and remains rejected, never converted into evidence of plan eligibility. Invalid JSON is now a definite unsupported-schema failure rather than an unclassified Foundation error. No user token or authenticated OpenAI request was used for this review.

Added tests include synthetic URLProtocol header/streaming boundaries and uneven chunks, sanitized content types, the still-valid/expired opaque-policy branches, malformed catalogs, final translation consent failures and counter propagation. Linux source-level gates are not a Swift typecheck: run `sh PersonalChatGPTTranslation/verify-on-macos.sh` before any unified app build. A new installed binary is required for these changes to affect device behavior. Real account/model selection is not yet verified; do not call this end-to-end fixed until new safe device diagnostics establish successful parsing.
