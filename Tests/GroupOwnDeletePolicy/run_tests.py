#!/usr/bin/env python3
"""Run XCTest against exact production policy source, without Telegram's Bazel graph."""
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
subprocess.run(['python3', str(root / 'Tests/GroupOwnDeletePolicy/test_integration.py')], check=True)
with tempfile.TemporaryDirectory(prefix='group-own-policy-') as temp:
    package = Path(temp)
    (package / 'Sources/GroupOwnDeletePolicy').mkdir(parents=True)
    (package / 'Tests/GroupOwnDeletePolicyTests').mkdir(parents=True)
    shutil.copy2(root / 'submodules/TelegramCore/Sources/TelegramEngine/Messages/GroupOwnMessageDeletionPolicy.swift', package / 'Sources/GroupOwnDeletePolicy')
    shutil.copy2(root / 'submodules/TelegramCore/Tests/GroupOwnMessageDeletionPolicyTests.swift', package / 'Tests/GroupOwnDeletePolicyTests')
    (package / 'Package.swift').write_text('''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "GroupOwnDeletePolicy", targets: [
    .target(name: "GroupOwnDeletePolicy"),
    .testTarget(name: "GroupOwnDeletePolicyTests", dependencies: ["GroupOwnDeletePolicy"])
])
''')
    subprocess.run(['swift', 'test', '--package-path', str(package)], check=True)
