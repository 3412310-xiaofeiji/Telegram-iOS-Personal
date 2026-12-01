#!/bin/bash
# Codemagic manual-only device-unsigned build. No signing identity or deployment.
set -euo pipefail
umask 077
cd "${CM_BUILD_DIR:?Missing Codemagic checkout}"
export RUNNER_TEMP="$(mktemp -d "${TMPDIR:-/tmp}/codemagic-horizon.XXXXXX")"
export CM_BUILD_OUTPUT_DIR="${CM_BUILD_OUTPUT_DIR:-$CM_BUILD_DIR/codemagic-output}"
mkdir -p "$CM_BUILD_OUTPUT_DIR"
export GITHUB_STEP_SUMMARY="$RUNNER_TEMP/BUILD-SUMMARY.md"
export GITHUB_RUN_NUMBER="${PROJECT_BUILD_NUMBER:?Missing Codemagic project build number}"
export GITHUB_SHA="$(git rev-parse HEAD)"
export BUILD_MODE=device-unsigned
python3 - <<'CM_GATE'
import json,os,pathlib,platform,shutil,subprocess,sys
base='19804a6dc2881c17fde01144703fa2a5c2a096b3'
def ensure_reviewed_ancestor(base):
    # A fetched base object alone does not connect a shallow HEAD to its parents.
    # Deepen the exact checked-out HEAD, never switch/reset it or trust a new tip.
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    for deepen in (50, 100, 200, 400, None):
        result = subprocess.run(['git', 'merge-base', '--is-ancestor', base, head],
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if result.returncode == 0:
            assert subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip() == head
            print(f'ANCESTRY GATE PASS: fixed base {base} is ancestor of checked-out {head}', flush=True)
            return
        shallow = subprocess.check_output(['git', 'rev-parse', '--is-shallow-repository'], text=True).strip() == 'true'
        if result.returncode not in (1, 128) or not shallow or deepen is None:
            raise SystemExit(f'STOP: fixed reviewed base is not a verified ancestor (git exit {result.returncode}); no audit bypass')
        print(f'ANCESTRY HISTORY: deepening checked-out HEAD by {deepen}; fixed base and source gates unchanged', flush=True)
        subprocess.run(['git', 'fetch', '--no-tags', '--deepen=' + str(deepen), 'origin', head], check=True, timeout=180)
    raise AssertionError('Unreachable ancestry gate state')
ensure_reviewed_ancestor(base)
changed=subprocess.check_output(['git','diff','--name-only',base,'HEAD'],text=True).splitlines()
reviewed = {
    'PersonalChatGPTTranslation/BUILD': '0a20123f51724d4f68b264e9f909061786b47e342c6e696150fa62f9cb2f2599',
    'submodules/TelegramUI/Sources/GroupOwnMessageDeletionScreen.swift': 'b33bc774f7bdef8794b85d8af496b40e9ae506afa3012ce7a9f63c31978987fc',
    'Tests/GroupOwnDeletePolicy/test_ui_compile_contract.py': '2c5978bc1942db0a04d5fb41e4a7a3c48d892186287e47905b0991e6fd58abb4',
    'third-party/td/build-td-bazel.sh': '0f3991455e7c4ad8c52f7d9ac936d53d7217f89b0e8e997ce9a3a6440053755b',
    '.gitmodules': '40c628d6cf83557c40687c61aa501e23733862103c2f946a6f1f0c92ce584f8a',
    'submodules/SettingsUI/Sources/XiaofeijiSettingsController.swift': '286fad40aab2e85b46e65608ee7972c6100dec1ee1c2bd651fc29ee1f88dd76e',
    'Tests/ChatGPTIntegration/test_integration.py': 'dac10d3b0202e23d488cddebc45a009f6cc75759cabb039f75dbba3a8af8e57e',
    'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/Authorization.swift': '8c795adfc80ade22d04089bb49f9079917276b63acc4beba85d77b8bc77be795',
    'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/ChatGPTSignInController.swift': 'a2ced06a2722e37cda4cb7a0501bbee5305d0984c71e5500c59610557a672be9',
    'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/Diagnostics.swift': 'd8ddd630032a1aa887659ea0b0cb680a8284dc048a9479dbe9e64ec3daed94d5',
    'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/Presentation.swift': '61d4add98456eb862d645b8f735645fedc27de4d342af50e98517a8518d3f7d9',
    'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/Primitives.swift': '2f67ebb5f39c1244c0a4f0ef826c09db2d891ac09eba5f822d00ac7559a049fe',
    'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/Translation.swift': 'a4bc7b41eaf11d0448c76e90fc639238909e6ba98815e7b8321c795799ba5514',
    'PersonalChatGPTTranslation/Tests/ChatGPTTranslationTests/DiagnosticTests.swift': 'b863099eaea2a835f16feefbdf972f1f3ff745a94bd5f45c647f7dd4125b6611',
    'Tests/ChatGPTDiagnostics/test_diagnostics.py': '9c8b6ce93bcc46337b04b953610472f6c7ccb1003670b9dde71641eea0f05928',
    'submodules/TelegramCore/Sources/Network/Network.swift': 'f118fe2e9d28ea8702883e75493dad545739873306decf92015f53357b848e93',
    'submodules/TelegramCore/Sources/TelegramEngine/Messages/GroupOwnMessageDeletion.swift': '9b0431b9988da6061b28165ed31e20dc9c7ca554fb46128d7fd0cf1aeef41531',
    'CURRENT-CHAT-SAFETY-AUDIT.md': 'f2f7408cbd1042a21892af7f3343fabc969740545ea346f58982da7c5c1aec6c',
    'PersonalChatGPTTranslation/INTEGRATION.md': 'a072475f3318c7ec4a15156e33ce2fd943157e47a6b752241d5fab8172686c57',
    'PersonalChatGPTTranslation/Tests/ChatGPTTranslationTests/IntegrationSecurityTests.swift': '21269de86a9c474f0e2457385e8a693206680f463f23272857409c5e555c7e9f',
    'PersonalChatGPTTranslation/Tests/ChatGPTTranslationTests/CatalogTransportTests.swift': '8a7ac3e126cf874fb42926a1358db84d61a52c3c7cc86b7d6274436dcbd0e37c',
    'PersonalChatGPTTranslation/Tests/ChatGPTTranslationTests/ModelsPolicyTests.swift': '652cb0b460f9b210450095f35b40cc6c1f6a9513d868a00638c318bb32846d39',
    'submodules/TelegramCore/Sources/TelegramEngine/Messages/GroupOwnMessageDeletionPolicy.swift': 'd23eb6cbbd6c837ed60fd40a76762c11ea309c3359d9b41b978847be1c88ccbb',
    'submodules/TelegramCore/Tests/GroupOwnMessageDeletionPolicyTests.swift': '84c2d9147ce68622a22f057bd9e2a633b80aa96032619793f1cb2c137a8f8c0e',
    'submodules/TelegramUI/Sources/ChatController.swift': '7e68689690a052fbcc742e53ba9e1f9dc6f7179616a5725674ed028e498ccb84',
    'Tests/GroupOwnDeletePolicy/test_integration.py': '607a6c48c1d916a067671e3c85130a693bf739249243c835d863e67a88d959d2',
    'Tests/GroupOwnDeletePolicy/test_current_chat_scope.py': 'd34959e1eb7b03a938030f153d1f406e192a563d25a122b418120ed59ab661ce',
    'Tests/ChatGPTModelsRepair/test_models_repair.py': '4db90256456baae6f626781743f901dcfde637b4759223204b9d9b309ea4854b',
}

assert set(changed)<= {'codemagic.yaml','ci/codemagic-device-unsigned.sh','ci/verify-pinned-submodules.py'} | set(reviewed), 'Unexpected source changes require review'
import hashlib
for path, digest in reviewed.items():
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest() == digest, f'Reviewed recovery patch changed: {path}'
v=json.load(open('versions.json'))
x=subprocess.check_output(['xcodebuild','-version'],text=True).splitlines()[0].split()[1]
m=subprocess.check_output(['sw_vers','-productVersion'],text=True).strip()
ram=int(subprocess.check_output(['sysctl','-n','hw.memsize'],text=True))//1024**3
free=shutil.disk_usage('.').free//1024**3
presence={k:bool(os.environ.get(k)) for k in ('TELEGRAM_API_ID','TELEGRAM_API_HASH')}
print(json.dumps(dict(source=os.environ['GITHUB_SHA'],base=base,xcode=x,macos=m,ram_gib=ram,cpu=os.cpu_count(),free_gib=free,bazel=v['bazel'].split(':')[0],secret_presence=presence),sort_keys=True),flush=True)
assert v['xcode']=='27.1' and v['macos']=='27' and v['bazel']=='9.2.0:dd466352a3e4d3581b8898740ee1ff208866ccbe25f8d367c5dcb950219587e6', 'Toolchain lock changed'
assert x==v['xcode'] and m.split('.')[0]==v['macos'] and platform.machine()=='arm64', 'Toolchain mismatch'
assert ram>=10 and free>=20, 'Insufficient resources for bounded build'
if not all(presence.values()):
    raise SystemExit('STOP: add TELEGRAM_API_ID and TELEGRAM_API_HASH as Secret variables in Codemagic telegram_build group; no placeholder or credential extraction permitted')
print('FULL BUILD GATE PASS: device-unsigned, jobs=3, memory=HOST_RAM*.65; no signing/deployment',flush=True)
CM_GATE
# Xcode's metal path can be a stub: require a real iPhoneOS AIR compile, not --find.
python3 - <<'METAL_GATE'
import os,pathlib,subprocess,tempfile
sdk=subprocess.check_output(['xcrun','--sdk','iphoneos','--show-sdk-path'],text=True).strip()
platform=subprocess.check_output(['xcrun','--sdk','iphoneos','--show-sdk-platform-path'],text=True).strip()
assert pathlib.Path(sdk).is_dir() and platform.endswith('/iPhoneOS.platform'), 'Expected pinned Xcode iPhoneOS SDK'
with tempfile.TemporaryDirectory(prefix='metal-gate-',dir=os.environ['RUNNER_TEMP']) as tmp:
    source=pathlib.Path(tmp)/'probe.metal'
    air=pathlib.Path(tmp)/'probe.air'
    source.write_text('#include <metal_stdlib>\nusing namespace metal;\nkernel void horizon_probe(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i; }\n')
    command=['xcrun','--sdk','iphoneos','metal','-target','air64-apple-ios15.0','-isysroot',sdk,'-c',str(source),'-o',str(air)]
    def probe():
        air.unlink(missing_ok=True)
        result=subprocess.run(command,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
        if result.returncode == 0 and air.is_file() and air.stat().st_size > 0:
            return True
        print('Metal real-compile probe failed (including possible Xcode stub):',result.stdout,flush=True)
        return False
    if not probe():
        print('Installing missing Apple Metal Toolchain with official xcodebuild component downloader; no login/payment automation',flush=True)
        subprocess.run(['xcodebuild','-downloadComponent','MetalToolchain'],stdin=subprocess.DEVNULL,check=True,timeout=900)
        if not probe():
            # Mount only the selected downloaded official Metal component.
            import re
            info=subprocess.run(['xcodebuild','-showComponent','MetalToolchain'],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
            print(info.stdout,flush=True)
            match=re.search(r'^Asset Path:\s*(.+)$',info.stdout,re.MULTILINE)
            root=pathlib.Path('/System/Library/AssetsV2/com_apple_MobileAsset_MetalToolchain')
            candidates=[]
            if match:
                asset=pathlib.Path(match.group(1).strip()).resolve()
                if root.resolve() in asset.parents and asset.is_dir():
                    candidates=sorted(asset.glob('Restore/*.dmg'))
            if len(candidates) != 1:
                raise SystemExit('STOP: selected official Metal component must have exactly one Restore DMG; no guessed toolchain')
            print('Mounting selected Apple Metal component read-only:',candidates[0],flush=True)
            subprocess.run(['hdiutil','attach','-readonly','-nobrowse',str(candidates[0])],stdin=subprocess.DEVNULL,check=True,timeout=180)
            subprocess.run(['xcrun','--kill-cache'],stdin=subprocess.DEVNULL,check=True,timeout=30)
            subprocess.run(['xcodebuild','-showComponent','MetalToolchain'],stdin=subprocess.DEVNULL,check=True,timeout=120)
            if not probe():
                raise SystemExit('STOP: Metal Toolchain cannot compile iPhoneOS AIR after official download and read-only mount; no shader skip or SDK override permitted')
    print('METAL GATE PASS: real iPhoneOS AIR compiled; target air64-apple-ios15.0; selected Xcode/SDK unchanged',flush=True)
METAL_GATE
cc -std=c11 -Wall -Wextra -Werror Tests/HorizonStartup/storage_policy_test.c -o "$RUNNER_TEMP/horizon-storage-test"
"$RUNNER_TEMP/horizon-storage-test"
python3 Tests/HorizonStartup/test_source.py
python3 Tests/HorizonTransfer/test_policy.py
python3 Tests/XiaofeijiSettings/test_settings.py
python3 Tests/ChatGPTIntegration/test_integration.py
python3 Tests/ChatGPTDiagnostics/test_diagnostics.py
sh PersonalChatGPTTranslation/verify-on-macos.sh
python3 Tests/GroupOwnDeletePolicy/test_ui_compile_contract.py
python3 Tests/GroupOwnDeletePolicy/run_tests.py

set -eu
git submodule sync --recursive
git config submodule.submodules/TgVoipWebrtc/tgcalls.url https://github.com/TelegramMessenger/tgcalls.git
# Always complete recursive initialization; an existing clone directory is not a checkout.
# Plain command under set -e: a failed fetch MUST NOT proceed to tests or Bazel.
git submodule update --init --recursive --depth 1 --jobs 3
python3 ci/verify-pinned-submodules.py
python3 - <<'PY'
import shutil
free = shutil.disk_usage('.').free // (1024**3)
print(f'Free disk after dependencies: {free} GiB')
assert free >= 12, 'Less than 12 GiB left for compilation; stopping safely'
PY

set -eu
umask 077
cleanup() {
  rm -f "$RUNNER_TEMP/horizon-configuration.json"
  rm -rf build-input/configuration-repository build-input/configuration-repository-workdir
  # rules_python marks extracted toolchains read-only. Restore owner write
  # permission before removal; preserve the original build exit status.
  if [ -d "$RUNNER_TEMP/horizon-bazel" ]; then
    chmod -R u+w "$RUNNER_TEMP/horizon-bazel" 2>/dev/null || true
    rm -rf "$RUNNER_TEMP/horizon-bazel"
  fi
}
trap 'status=$?; cleanup; exit "$status"' EXIT
python3 - <<'PY'
import json, os, re, sys, time
from types import SimpleNamespace
sys.path.insert(0, 'build-system/Make')
from BazelLocation import locate_bazel
from Make import BazelCommandLine, resolve_configuration
import PostboxImportCheck
api_id = os.environ['TELEGRAM_API_ID']
api_hash = os.environ['TELEGRAM_API_HASH']
if not re.fullmatch(r'[1-9][0-9]*', api_id) or not re.fullmatch(r'[0-9a-fA-F]{32}', api_hash):
    raise SystemExit('Missing or invalid Telegram repository secrets; values are not displayed')
config_path = os.path.join(os.environ['RUNNER_TEMP'], 'horizon-configuration.json')
with open(config_path, 'w') as f:
    json.dump(dict(bundle_id='org.h3412310.horizonchat', api_id=api_id, api_hash=api_hash,
        team_id='3Z4WM6S986', is_internal_build='true', is_appstore_build='false',
        appstore_id='0', app_specific_url_scheme='horizonchat', premium_iap_product_id='',
        enable_siri=False, enable_icloud=False,
        selfsign_app_group_identifier="group.c62c547e05ec8894.2"), f)
if PostboxImportCheck.run(os.getcwd()) != 0:
    raise SystemExit('Postbox import precheck failed')
bazel = locate_bazel(os.getcwd(), None, None)  # Exact versions.json version + SHA256.
command = BazelCommandLine(bazel, False, False, os.path.join(os.environ['RUNNER_TEMP'], 'horizon-bazel'))
# Upstream build CLI does not expose disableProvisioningProfiles for build;
# its BazelCommandLine implementation does. No signing/account operation occurs.
resolve_configuration(os.getcwd(), command, SimpleNamespace(configurationPath=config_path,
    gitCodesigningRepository=None, codesigningInformationPath=None, xcodeManagedCodesigning=True), None)
mode = os.environ.get('BUILD_MODE', 'simulator')
if mode not in ('simulator', 'device-analysis', 'device-unsigned'):
    raise SystemExit('Invalid build mode')
command.set_configuration('debug_arm64' if mode.startswith('device-') else 'debug_sim_arm64')
command.set_disable_provisioning_profiles()
command.set_build_number(int(os.environ['GITHUB_RUN_NUMBER']))
command.set_custom_target('//Telegram:Telegram')
def invoke_timed(stage):
    started = time.monotonic()
    print(f'BUILD STAGE START: {stage}; jobs=3; memory=HOST_RAM*.65', flush=True)
    try:
        command.invoke_build()
    finally:
        print(f'BUILD STAGE END: {stage}; elapsed_seconds={time.monotonic() - started:.1f}', flush=True)
command.common_args = [a for a in command.common_args if a != '--verbose_failures']
command.common_build_args += ['--jobs=3', '--local_resources=memory=HOST_RAM*.65',
    '--features=apple.skip_codesign_simulator_bundles', '--noverbose_failures']
if mode.startswith('device-'):
    # CI-only unsigned archive opt-in. Keep normal device signing checks intact.
    # The upstream codesigning_args and codesigning_command both return early
    # for disable_legacy_signing, including imported/nested frameworks.
    import hashlib, pathlib, subprocess
    rules = pathlib.Path('build-system/bazel-rules/rules_apple')
    assert subprocess.check_output(['git', '-C', str(rules), 'rev-parse', 'HEAD'], text=True).strip() == '485016eb5b0948cc17307064e7977a6d68e94046'
    path = rules / 'apple/internal/ios_rules.bzl'
    original = path.read_text()
    assert hashlib.sha256(original.encode()).hexdigest() == 'b6776b1c10a2c965f01259dd95ebe1b045afc5e22b3446b8ae81d44f11c3a7da', 'Pinned rule changed; review required'
    before = '    if platform_prerequisites.platform.is_device:\n        processor_partials.append(\n            partials.provisioning_profile_partial('
    after = '    if (platform_prerequisites.platform.is_device and\n        not ("horizon.unsigned_device_archive" in features and\n             "disable_legacy_signing" in features)):\n        processor_partials.append(\n            partials.provisioning_profile_partial('
    assert original.count(before) == 6, 'Unexpected provisioning partial call sites'
    path.write_text(original.replace(before, after))
    print('CI-only unsigned iOS provisioning embedding opt-in applied at six audited call sites; no profile is supplied or fabricated')
    command.common_build_args += ['--features=disable_legacy_signing',
        '--features=horizon.unsigned_device_archive']
    if mode == 'device-analysis':
        command.common_build_args += ['--nobuild']
    else:
        # Analysis gate must pass on this exact source/configuration before compile.
        command.common_build_args += ['--nobuild']
        invoke_timed('device-analysis')
        command.common_build_args.remove('--nobuild')
        # Compile the actual UI module (including the production deletion screen)
        # before application assembly. This is not the Foundation-only policy test.
        # Explicit iPhoneOS platform/CPU are required for a top-level swift_library;
        # the application normally supplies these through its Apple transition.
        print('UI COMPILE GATE START: real TelegramUI, iPhoneOS arm64; dependencies may take time', flush=True)
        ui_args = ['--platforms=@build_bazel_apple_support//platforms:ios_arm64',
            '--cpu=ios_arm64', '--apple_platform_type=ios', '--ios_minimum_os=15.0']
        command.set_custom_target('//submodules/TelegramUI:TelegramUI')
        command.common_build_args += ui_args
        invoke_timed('production-TelegramUI')
        del command.common_build_args[-len(ui_args):]
        command.set_custom_target('//Telegram:Telegram')
        print('UI COMPILE GATE PASS: actual production TelegramUI compiled; full application archive still required', flush=True)
# No remote/disk-cache service, no subcommand dump, no configuration upload.
invoke_timed('full-Telegram-archive')
if mode == 'device-analysis':
    with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as f:
        f.write('## Unsigned device analysis passed\n\n'
                '`//Telegram:Telegram`, `debug_arm64`, disableProvisioningProfiles + '
                '`disable_legacy_signing`, `--nobuild`. No device code was compiled; '
                'no IPA was produced, signed or uploaded. Full device compilation and signing remain unverified.\n')
PY
python3 - <<'PY'
import os, pathlib, plistlib, zipfile
if os.environ.get('BUILD_MODE') == 'device-analysis':
    raise SystemExit(0)
archive = pathlib.Path('bazel-bin/Telegram/Telegram.ipa')
assert archive.is_file(), 'Full application archive was not produced'
if os.environ.get('BUILD_MODE') == 'device-unsigned':
    import hashlib, shutil, struct, subprocess, tempfile
    checked = 0
    with zipfile.ZipFile(archive) as z, tempfile.TemporaryDirectory() as temp:
        names = z.namelist()
        assert not any(n.endswith('.mobileprovision') for n in names), 'Unexpected embedded provisioning profile'
        main = plistlib.loads(z.read('Payload/Telegram.app/Info.plist'))
        assert main['CFBundleIdentifier'] == 'org.h3412310.horizonchat'
        assert main['CFBundleDisplayName'] == '小飞机', 'Incorrect visible application name'
        for name in names:
            if name.endswith(('.app/Info.plist', '.appex/Info.plist')):
                info = plistlib.loads(z.read(name))
                if 'CFBundleExecutable' in info:
                    assert info.get('HorizonAppGroupIdentifier') == 'group.c62c547e05ec8894.2', 'Missing selfsign group configuration'
                    assert info.get('CFBundleSupportedPlatforms') == ['iPhoneOS'], 'Non-device embedded application'
                    assert info['CFBundleIdentifier'].startswith('org.h3412310.horizonchat'), 'Unexpected embedded application identifier'
            if name.endswith('/'):
                continue
            data = z.read(name)
            if data[:4] != b'\xcf\xfa\xed\xfe':
                assert data[:4] not in (b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca', b'\xfe\xed\xfa\xce', b'\xce\xfa\xed\xfe'), 'Unexpected non-arm64 or fat Mach-O'
                continue
            magic, cpu, subtype, kind, ncmds, size, flags, reserved = struct.unpack_from('<8I', data)
            assert cpu == 0x0100000c, 'Non-arm64 Mach-O'
            offset, device = 32, False
            for _ in range(ncmds):
                cmd, length = struct.unpack_from('<II', data, offset)
                assert length >= 8 and offset + length <= len(data)
                if cmd == 0x32:
                    assert struct.unpack_from('<I', data, offset + 8)[0] == 2, 'Non-iOS Mach-O platform'
                    device = True
                if cmd == 0x25:
                    device = True
                offset += length
            assert device, 'Missing iPhoneOS Mach-O deployment platform'
            path = pathlib.Path(temp) / 'check-binary'
            path.write_bytes(data)
            signature = subprocess.run(['codesign', '-dv', str(path)], capture_output=True, text=True)
            details = signature.stdout + signature.stderr
            assert 'Authority=' not in details, 'Developer-signed binary in unsigned archive'
            assert signature.returncode == 0 or 'not signed at all' in details, 'Unable to inspect signature'
            assert signature.returncode != 0 or 'Signature=adhoc' in details, 'Unexpected non-ad-hoc signature'
            checked += 1
    assert checked > 0, 'No device Mach-O executable validated'
    output = pathlib.Path(os.environ['CM_BUILD_OUTPUT_DIR'])
    output.mkdir(exist_ok=True)
    target = output / 'HorizonChat-unsigned-arm64.ipa'
    # Never mutate source ZipInfo: ZipFile.open uses its compression/CRC metadata.
    # Debug Bazel IPAs can contain ZIP_STORED members; interpreting those as
    # DEFLATE produced zlib.error despite the source passing the checks above.
    import copy
    pending = target.with_suffix('.ipa.partial')
    target.unlink(missing_ok=True)
    pending.unlink(missing_ok=True)
    try:
        with zipfile.ZipFile(archive) as source, zipfile.ZipFile(pending, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as dest:
            assert source.testzip() is None, 'Source IPA CRC integrity failed'
            source_items = source.infolist()
            assert len({item.filename for item in source_items}) == len(source_items), 'Duplicate source IPA members'
            for item in source_items:
                output_item = copy.copy(item)  # Preserve modes/symlinks, timestamps and extra fields.
                output_item.compress_type = zipfile.ZIP_DEFLATED
                with source.open(item) as src, dest.open(output_item, 'w', force_zip64=True) as dst:
                    shutil.copyfileobj(src, dst, 1024*1024)
        assert pending.stat().st_size < 500_000_000, 'Deflated IPA still exceeds conservative 500 MB artifact limit'
        with zipfile.ZipFile(archive) as source, zipfile.ZipFile(pending) as result:
            assert result.testzip() is None, 'Deflated IPA CRC integrity failed'
            assert source.namelist() == result.namelist(), 'Repacked IPA member list changed'
            for item in source.infolist():
                packed = result.getinfo(item.filename)
                assert (item.file_size, item.CRC, item.external_attr) == (packed.file_size, packed.CRC, packed.external_attr), 'Repacked IPA content or permissions changed'
                with source.open(item) as src, result.open(packed) as dst:
                    while True:
                        chunk = src.read(1024*1024)
                        assert chunk == dst.read(1024*1024), 'Repacked IPA bytes changed'
                        if not chunk:
                            break
        pending.replace(target)  # Publish only a closed, fully verified archive.
    finally:
        pending.unlink(missing_ok=True)
    digest = hashlib.sha256(target.read_bytes()).hexdigest()
    with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as f:
        f.write(f'## Unsigned iPhoneOS arm64 archive validated\n\nSource: `{os.environ["GITHUB_SHA"]}`. Checked {checked} arm64 iPhoneOS Mach-O files and embedded app identifiers. No provisioning profile or developer identity used. Linker ad-hoc signatures may remain; this is NOT a signed installable IPA.\n\nSHA256: `{digest}`. Only the deflated IPA is retained under the Codemagic personal account retention policy; no raw configuration, caches, dSYMs or profiles. Compiled Telegram API identity is inherently extractable from any binary.\n')
    raise SystemExit(0)
with zipfile.ZipFile(archive) as z:
    info = plistlib.loads(z.read('Payload/Telegram.app/Info.plist'))
    assert info['CFBundleIdentifier'] == 'org.h3412310.horizonchat'
    assert info.get('CFBundleSupportedPlatforms') == ['iPhoneSimulator'], 'Not a simulator baseline'
    assert 'Payload/Telegram.app/Telegram' in z.namelist(), 'Main executable absent'
with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as f:
    f.write('## Full Telegram simulator baseline compiled\n\n'
            'Target: `//Telegram:Telegram`, `debug_sim_arm64`, including the TelegramUI dependency on ManualAITranslation.\n\n'
            'Custom bundle: `org.h3412310.horizonchat`. This is NOT a device IPA and is NOT installable on an iPhone. '
            'No binary, raw configuration, dSYM, cache or Release is uploaded. '
            'Simulator archive is temporary; compiled Telegram API identity is inherently extractable from a binary.\n\n'
            'A device build still requires suitable profiles/certificates for the custom app and extensions. '
            'No Apple account changes were made. Horizon Chat display name/icon remain follow-up work before distribution.\n')
PY


cp "$GITHUB_STEP_SUMMARY" "$CM_BUILD_OUTPUT_DIR/BUILD-SUMMARY.md"
