#!/bin/bash
# No cloud credentials, CLI login or preinstalled copy of the app is required.
set -euo pipefail
cd "$(dirname "$0")/.."
testdir=$(mktemp -d "${TMPDIR:-/tmp}/lingovault-tests.XXXXXX")
trap 'rm -rf "$testdir"' EXIT
swift test --scratch-path "$testdir/swiftpm"
xcodebuild -project LingoVault.xcodeproj -scheme LingoVault-macOS \
  -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "$testdir/xcode" CODE_SIGNING_ALLOWED=NO test
