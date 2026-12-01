#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/display-luminance-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -parse-as-library -enable-bare-slash-regex -module-cache-path "$TEST_DIR/module-cache" \
  DisplayLuminance/M1DDCService.swift DisplayLuminance/DisplayLuminanceViewModel.swift \
  DisplayLuminance/BrightnessKeyRouting.swift DisplayLuminance/NativeBrightnessService.swift \
  Tests/BrightnessKeysTests.swift -o "$TEST_DIR/brightness-keys-tests"
"$TEST_DIR/brightness-keys-tests"
