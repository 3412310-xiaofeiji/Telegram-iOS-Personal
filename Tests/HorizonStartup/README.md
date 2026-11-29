# HorizonChat self-sign startup recovery

This opt-in is for `org.h3412310.horizonchat` only. It does not change the bundle ID, request an Apple account, install a profile, move existing data, or disable the general DEBUG logger assertion.

## Configuration and build

Optional build JSON key:

```json
{"selfsign_app_group_identifier": "group.c62c547e05ec8894.2"}
```

The normal default is empty (original `group.<bundle ID>` behavior). The unsigned Horizon workflow explicitly selects group 2, not group 1 used by Minis. The main app and all six extensions receive `HorizonAppGroupIdentifier`; both entitlement generators use the identical identifier. A signature must actually grant that group; an Info.plist key cannot grant an entitlement. No profile or private key is included or uploaded.

Run `horizon-full-build.yml` manually with `mode=device-unsigned`. The workflow preserves the pinned rules_apple opt-in, unsigned analysis gate, Xcode 27 toolchain, arm64 validation and existing secrets handling. It also checks every embedded app/extension's group configuration. A complete device compile is authoritative; host tests do not establish iOS compilability.

## Storage selection and no implicit migration

`BuildConfig` owns the shared policy; every Swift container request, including widget utilities, Siri's two entry points, debug export and background URLSession, uses it.

1. First opt-in launch with an accessible configured group selects that group.
2. First opt-in launch without it uses main-app `Library/Application Support/HorizonStartup/PrivateData/telegram-data` and displays an explicit acknowledgement screen explaining that shared-data extensions are unavailable.
3. The choice is atomically pinned in `Library/Application Support/HorizonStartup/storage-selection-v1.txt` before account initialization. A private choice stays private even if a later signature grants a group. A previously chosen shared group becoming inaccessible, an unreadable/corrupt pin, or a configured group changing produces a visible error screen, NOT a fresh empty private database.
4. If accessible legacy `group.<bundle ID>/telegram-data` exists at first opt-in launch, startup stops rather than silently opening another store. If the private root already exists without a pin, private storage is retained. Inaccessible historical groups cannot be discovered without appropriate entitlements; no claim of automatic migration or recovery is made.
5. A 1 MiB atomic preflight runs before upgrades/key/database initialization; the existing TempBox write test is also retained. Either failure stops initialization and displays a persistent standard UIKit error screen attached to the UIWindowScene. There is no crash-on-OK action.
6. No user database/account file is moved, cleared or removed by this fix. Only random write probes, this implementation's shared activation marker, and bounded diagnostic files are managed. Existing upstream unrelated cleanup behavior is unchanged.

## Extensions fail closed

Extensions never fall back to their own sandbox. A configured shared container is exposed only after the main app has passed both write tests and written a shared activation marker matching group, main bundle ID and build number. The marker is revoked on each main startup when the group is accessible. Private mode uses no shared background-session identifier; sharing, rich notification/account access, Siri, widgets and broadcast shared-data functionality cannot access private main-app accounts. Share displays a specific unavailability explanation instead of constructing a separate account store.

All seven signed targets still need suitable provisioning to install and share data. This code does not make a single-app profile authorize six other application identifiers. Arbitrarily inconsistent per-target entitlements cannot be fully coordinated if the main app cannot access a previously writable shared group; the current-build marker is a safety gate, not a substitute for coherent signing. This limitation must not be described as guaranteed extension compatibility. Original system notifications may still be delivered without rich account processing.

## Redacted diagnostics and safe termination

Available independently of `Logger.shared`, starting at the first instruction of didFinishLaunching:

- `Documents/StartupDiagnostics/startup.log`
- `Documents/StartupDiagnostics/startup.previous.log`

Only lines `v1 phase=<number>` are accepted; there is no arbitrary string/error logging API. Rotation keeps the previous launch (or previous approximately 32 KiB segment) and current log, at most approximately 64 KiB total. The diagnostic directory is excluded from backup. Opt-in main Info.plist enables file sharing for export; signing tools may override that key. Other Documents files, if any, also become file-sharing visible, so export only the StartupDiagnostics directory, not the entire application container.

Phases:

|Value|Meaning|
|---|---|
|1|launch entered|
|2|configured group accessible|
|3|configured group unavailable|
|4|private storage selected|
|5|shared storage pinned|
|6|storage/pinned group unavailable|
|7|write test began|
|8|write test passed|
|9|write test failed|
|10|regular logger initialized|
|11|window attached to UIWindowScene (not proof account UI completed)|
|12|terminating|
|13|configuration/legacy-data conflict|
|14|filesystem/policy/activation failure|

No API ID/hash, group identifier, filesystem path, device/account/message identifier, raw NSError description, token or notification payload is written into these diagnostic files. Existing Telegram logging is separate and is not made safe to publish wholesale. An early opt-in bootstrap logger has valid private directories but file/console logging disabled; regular logging replaces it only after storage tests. Termination uses `Logger.sharedIfInitialized`, retaining DEBUG assertions for incorrect uses elsewhere.

## Local tests

```sh
cc -std=c11 -Wall -Wextra -Werror Tests/HorizonStartup/storage_policy_test.c -o /tmp/horizon-storage-test
/tmp/horizon-storage-test
python3 Tests/HorizonStartup/test_source.py
git diff --check
```

The C test executes the exact production selection function across all eight pin/group combinations. Python checks default-off serialization, malformed identifiers, official-build isolation, every Swift container request, diagnostic vocabulary and termination guard. These tests also run before dependencies in CI.

## Device acceptance checks (requires the newly compiled IPA)

- Correct group 2 entitlements: open app, no black screen, phase 2/5/8/10/11; extensions share only after main activation.
- First install with no group: usable main UI after acknowledging private-mode warning, phase 3/4/8/10/11; Share explains unavailability; no extension-local database is created.
- Private mode then grant group: stays on same private data, warning remains; no automatic move and no fresh group account store.
- Shared mode then remove group: visible recoverable storage error, no private replacement store; restore the previous signature to recover access.
- Unwritable storage/low space: visible error, phase 9 or 14, no account database continuation.
- Terminate after early failure: no `Logger.shared` assertion trap at applicationWillTerminate.
- Restart twice: current and previous diagnostic files are bounded and contain phase lines only.

The old crash proves the termination-time uninitialized Logger trap. Missing App Group and write-test early return remain the leading original black-screen hypotheses until a fresh device launch supplies diagnostic phases. A successful CI build alone does not prove the device root cause or signing compatibility.
