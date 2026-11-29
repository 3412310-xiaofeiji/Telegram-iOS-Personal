#!/usr/bin/env python3
"""Execute the real Foundation-only production policy on macOS; audit integration elsewhere."""
from pathlib import Path
import hashlib
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
policy = root / 'submodules/TelegramCore/Sources/Network/HorizonTransferPolicy.swift'
fetch = (root / 'submodules/TelegramCore/Sources/Network/FetchV2.swift').read_text()
upload = (root / 'submodules/TelegramCore/Sources/Network/MultipartUpload.swift').read_text()
route = (root / 'submodules/TelegramCore/Sources/Network/MultipartFetch.swift').read_text()
assert 'self.cdnPartSize = 128 * 1024' in fetch
assert 'self.cdnPendingParts = self.fastDownloads ? fastDownloadCdnPendingParts : 6' in fetch
assert 'useLargerParts: useLargerParts || boost' in upload
assert 'increaseParallelParts: increaseParallelParts || boost' in upload
assert 'secret: encrypt, forceNoBigParts: forceNoBigParts' in upload
assert 'policySize = nil // Unknown/custom streaming' in upload
assert 'transferPolicy.usesV2(original: network.useExperimentalFeatures' in route
assert 'let _ = resource as? TelegramCloudMediaResource' in route
assert 'FLOOD_PREMIUM_WAIT' in upload
# These protected production state machines are byte-identical to known-good 80308244.
protected = {
    'upload manager (part sizing, 10MiB boundary, cancellation)': upload.split('final class MultipartUploadManager {', 1)[1].split('\nfunc multipartUpload(', 1)[0],
    'download state machine (CDN hash, revalidation, cancel, premium limits)': fetch.split('        private func update() {', 1)[1],
}
expected = {
    'upload manager (part sizing, 10MiB boundary, cancellation)': '7ff27b26a031f453eca6f7f9627d00934b188a9c8ba967cc8caffcc9536fa843',
    'download state machine (CDN hash, revalidation, cancel, premium limits)': 'f7d0684225b64c8a09d8216161d023f20cf0aec908a5c41a3193066d8e611bbc',
}
for name, text in protected.items():
    assert hashlib.sha256(text.encode()).hexdigest() == expected[name], name
build = (root / 'Telegram/BUILD').read_text()
assert build.count('<string>{horizon_display_name}</string>') == 2
assert '"小飞机" if telegram_bundle_id == "org.h3412310.horizonchat"' in build
assert 'JSONEncoder' not in policy.read_text() and 'JSONDecoder' not in policy.read_text()
print('PASS: protected upstream state machines, OR upload flags, CDN/Rust isolation, supported V2 route, scoped display name')
if not shutil.which('swiftc'):
    print('SKIP locally: swiftc unavailable; real production Swift policy execution is mandatory on macOS CI')
else:
    with tempfile.TemporaryDirectory() as temp:
        main = Path(temp) / 'main.swift'
        main.write_text(policy.read_text() + '\n' + (root / 'Tests/HorizonTransfer/policy_tests.swift').read_text())
        executable = Path(temp) / 'policy-tests'
        subprocess.run(['swiftc', '-warnings-as-errors', str(main), '-o', str(executable)], check=True, timeout=120)
        subprocess.run([str(executable)], check=True, timeout=60)
