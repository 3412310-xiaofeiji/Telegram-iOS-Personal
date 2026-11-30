# ChatGPTTranslation integration candidate — release gated

## Status

All implementation files are isolated here; the live `source` tree, remote repository and other browser tabs were not modified. This is implemented code, not a research-only placeholder, but **not a verified production login**. No user account, OAuth registration, secret or paid API was used.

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
- Official token-reference now mentions earliest_refresh_at but does not specify a format in the fetched text. This candidate currently refreshes within 90 seconds of expiry and ignores that additional response field. Before production, verify its exact wire format/semantics and align scheduling; do not claim that part implemented.
- Rotation Keychain-write failure is fail-closed: best-effort old-item deletion plus an in-memory fault latch prevents refresh-token reuse until new authorization or successful logout. Fault-injection regression tests were added; their execution still awaits Xcode.
- The native UI is an integration candidate with visible verification wording, not permission to ship an unverified login button. Do not mark the SIWC feature done until the above build/device/server gates pass.
