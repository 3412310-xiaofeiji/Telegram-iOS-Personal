# 小飞机 / Horizon transfer policy v1

Baseline: known-good `803082441cf92c680d242a1a0cf91fd45f8b022b`, device run `46300837368` (13.2(7)). The startupfix `4ef0176e`, group2 shared/private pin, early Logger and native one-time Postbox appearance initialization are retained unchanged.

## Default maximum, not opt-in

The exact main bundle `org.h3412310.horizonchat` with `HorizonAppGroupIdentifier=group.c62c547e05ec8894.2` defaults to **maximum download + upload Boost on** when no preferences exist, including an in-place upgrade from 13.2(7). No settings visit or activation is required. Saved off/medium preferences take precedence on every later launch. Defaults are a primitive property-list dictionary in the main app's standard UserDefaults, not shared-suite/account/Postbox theme serialization. No JSON encoder touches native preferences. Official apps and all extensions receive off policies and cannot write these settings through the policy API.

Settings > Appearance > Horizon > Transfer optimization offers Off/Medium/Maximum download and an independent upload Boost toggle. These controls are optional troubleshooting, not prerequisites. New managers read a lock-protected immutable snapshot; no cached mutable preferences object crosses queues. In-flight managers retain their original parameters. Changing settings affects newly created transfers without a restart.

## Real supported path and parameters

Only known size **strictly >1MiB**, non-secret transfers receive new boosts. Size exactly 1MiB, smaller or unknown, encrypted/secret downloads/uploads, custom streaming upload producers and forceNoBigParts uploads retain original behavior. Resource uploads require a reliable hintFileSize; data/temp-file uploads use actual available size. No later growth from unknown causes a policy switch mid-transfer.

* Non-Rust master download: medium uses at least 512KiB and 8 pending; maximum at least 1MiB and 12 pending. Off preserves upstream 128KiB/6 (or story 512KiB). No existing larger parameter is reduced.
* Rust's existing adaptive master/CDN windows (16/32) and adaptive chunk selection remain unchanged. CDN chunks remain 128KiB and original CDN windows, alignment, hash and reupload verification remain unchanged on both engines. These conservative CDN/Rust exclusions are intentional; not every download receives the master maximum.
* The eligible cloud-resource entry point uses `originalV2 || supportedPolicyV2`. This is an automatic scoped route migration: even an older `useExperimentalDownload=false` does not make the visible maximum a no-op for eligible files. It does NOT toggle or replace the Rust/network engine, rewrite network settings, or force secret/small/unknown files to V2. Off restores the original routing decision and never disables an already-enabled FetchV2. No restart is required by this per-transfer route policy.
* Upload Boost ORs into existing `useLargerParts` and `increaseParallelParts`. The already-existing manager selects 30 parallel instead of 3 where applicable. Existing caller-selected 30 is never reduced even with Boost off. Original 10MiB big-file transitions and 128/256/512KiB initialization rules are untouched (upstream may choose 16KiB for complete small uploads without larger-parts). forceNoBigParts, secret/encryption, cancellation and caller flags remain authoritative. No live chunk-size switching code was added.

**Risk:** default maximum can cause heat, battery use, memory/network pressure, throttling or even slower transfers. This is not a promise of 10x, line-rate or any upper speed. Premium/flood waits, server/account limits, CDN hashes, file-reference revalidation and secret/cancel paths are not bypassed. The protected upload manager and FetchV2 update state machine are fingerprinted against the known-good baseline in CI.

## Safe diagnostics and appearance

The existing preview/share diagnostic is retained. Added output is limited to schema, numeric download tier and upload Boolean plus fixed scope text. It is configuration evidence, NOT measured throughput or transfer completion. No ordinary transfer logs, file names, resource IDs, account IDs, URLs, tokens or content are collected/exported. Existing bounded numeric startup phases remain the only read logs. Green-white native one-time default, restore and diagnostic controls remain present; no appearance migration source was modified.

## Visible name only

The exact selfsign app's `CFBundleDisplayName` is **小飞机**, including the common display-name fragment used by compatible extensions. Arabic/Korean localized display-name overrides are removed only in the generated selfsign resources so they inherit the generated name; privacy translations are preserved. Official builds retain all original resources and the Telegram name. Bundle identifiers, executable/target/module, URL scheme, account storage/keychain identity, group and pin are unchanged. Final device-IPA validation asserts `CFBundleDisplayName == 小飞机` and the existing exact bundle ID.

## Reference and attribution

Parameter behavior was audited against Swiftgram/Telegram-iOS commit `b460f1d8948e725331b34981cc2a563aeeae97fd` (FetchV2.swift and MultipartUpload.swift), and implemented independently through Telegram's existing parameter entries. No SG modules/services/API keys/app groups were copied or linked. The audited GitHub repository metadata reports license=null and its license endpoint returns 404; that is **not** an affirmative grant for Swiftgram-specific code. No new Swiftgram license assumption is made. Telegram and embedded components retain their existing license obligations; public source attribution and this reference are supplied, not legal certification. Read-only audit remains untouched.

## Validation and device acceptance

`Tests/HorizonTransfer/test_policy.py` audits production integration plus byte-identical protected state-machine hashes, then on macOS compiles and executes the complete production Foundation policy with `policy_tests.swift`. It covers default-on install/upgrade, explicit off/downgrade persistence via reopening defaults, exact bundle/group scope, concurrent reads, unknown/secret/small files, >1MiB, 10MiB +/-1, forceNoBigParts, Rust 16/32 preservation, and original V2 routing when off. Structural assertions preserve upload OR flags, original CDN settings and FloodPremiumWait. This is not an end-to-end speed benchmark or an iOS XCTest result.

Existing startup C/Python/native appearance crash regressions remain in the same precompile CI step. The standard xcode-27 / Xcode27.1 unsigned device workflow is manually dispatched once; no secrets dump, billing change, paid runner, Apple profile/account/private-key operation is introduced. IPA still requires owner LCSign signing.

On device install over 13.2(7), never uninstall/reset: verify all accounts, green-white/manual appearance, display name, larger known non-secret downloads/uploads without opening settings, compare Wi-Fi and mobile throughput/heat, cancel/retry, seek/stream/CDN, secret files and <=1MiB files. Toggle off/medium and relaunch to verify persistence. Real-device speed, thermal and server-limit behavior remain unmeasured until owner testing.
