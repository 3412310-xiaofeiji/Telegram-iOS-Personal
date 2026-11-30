#!/bin/sh
set -eu
cd "$(dirname "$0")"
if ! command -v swift >/dev/null 2>&1 || ! command -v xcodebuild >/dev/null 2>&1; then
    echo 'Requires a macOS Xcode runner; Linux parsing is not an Apple SDK compile.' >&2
    exit 2
fi
swift test --parallel
xcodebuild -scheme ChatGPTTranslation -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath /tmp/ChatGPTTranslationDerived CODE_SIGNING_ALLOWED=NO build
