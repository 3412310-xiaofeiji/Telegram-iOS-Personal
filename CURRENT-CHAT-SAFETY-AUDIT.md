# Unified current-chat safety audit — 2026-12-01

Source changes extend the existing 16 reviewed-file digest gates; no original gate is removed. Exact new reviewed paths and updated SHA-256 values are pinned in ci/codemagic-device-unsigned.sh. The fixed ancestor, toolchain, unsigned-only restrictions, jobs/memory limits, manual dispatch and Codemagic 120-minute ceiling remain unchanged. Metal real-compile and ZipInfo-copy/archive-integrity protections are unchanged.

1. Immutable current account and selected peer; no global multi-chat deletion.
2. Separate supergroup/basic-group/private capability checks, refreshed before each batch.
3. Reject broadcasts, bots, secrets, Saved Messages, departed/deactivated/migrated groups; no migration following.
4. Separate channels.getMessages/deleteMessages and messages.getMessages/deleteMessages RPC namespaces.
5. Exact peer, cloud namespace, own user author, outgoing and ordinary-message requirements.
6. Private omitted from_id requires exact wire recipient, outgoing bit, decoded own author and private-only context; explicit conflicting authors are never repaired.
7. Descending paginated history, 100 per page, 10,000-page cap; only empty page proves accessible-history exhaustion.
8. ID-only protected, backup-excluded temporary ledger, removed on terminal states.
9. Preview before confirmation; no deletion until explicit destructive confirmation.
10. Private/basic only-me versus everyone modes are explicit; supergroups only everyone; server rejection never changes mode.
11. Re-fetch and validate every batch; reject injected/duplicate/wrong-peer IDs; missing/non-own records skipped.
12. At most 100 IDs, one batch in flight; ACK IDs/batches distinguished from actual newly deleted counts.
13. Destructive RPC disables automatic flood/server-error retry; errors stop, preserving possibly-in-flight uncertainty.
14. Cancel/close/background stops future batches; no claim to undo transmitted requests.
15. Shared bounded 160-event memory log: view/copy/export/clear; overwritten count disclosed; no body, identity, raw error, URL, token or cookie.
16. ChatGPT unknown-policy refresh stays blocked at expiry; valid access tokens are not prematurely invalidated. Catalog cap 262,144 bytes remains unchanged; safe HTTP header/length/receipt/limit metadata added.

Validation: Python structural gates complement but do not replace macOS XCTest, Swift typechecking and the unified app build. No real account deletion or authenticated OpenAI test was performed. Real device model selection and destructive API behavior remain unverified. No new full build may be dispatched before the exact source is successfully published and preflight gates pass.

Production compile follow-up: build 6b0e7df7ae3def2365e780bc passed 40 ChatGPT XCTest cases, the iOS Simulator package build and 19 deletion-policy XCTest cases, then failed real TelegramCore compilation because requestWithAdditionalData belongs to a download worker, not Network. Both destructive RPCs now use the actual main-session Network.request returning Signal<T, MTRpcError>, without download tuple mappings. Network.request gains a default-false failOnServerErrors parameter forwarded to the existing error policy; existing callers retain their defaults. These two destructive calls explicitly keep automaticFloodWait:false and failOnServerErrors:true, with no outer retry and unchanged possibly-in-flight accounting. The API ownership/signature/forwarding mutation guard checks every current-chat Network member; macOS also compiles and executes the actual production error policy for flood/server stop behavior and unchanged default behavior. All original 27 reviewed paths are retained; Network.swift is one newly reviewed pinned path (28 total), with a two-line API/forwarding diff only. Real TelegramUI compilation, full unsigned build and archive integrity remain required; none are claimed passed by static checks.

Real CI follow-up: Codemagic build 6b0e7a13ae3def2365e77f3d checked out exact published tree 85e8df61a75a1f6dc386374988690ba667b6494d and passed the fixed-ancestor/source/resource gates. The synthetic near-expiry XCTest failed because its negative substring assertion matched the diagnostic export header's documented refreshPolicyBlocked label, not an emitted event. The assertion now checks only actual event rows after the explicit export separator, retaining both positive near-expiry/permission assertions and both negative refresh-event assertions. Production token policy, catalog cap, deletion behavior, and all build gates are unchanged. The failed build is not treated as a passing test run; the correction requires another real macOS run.
