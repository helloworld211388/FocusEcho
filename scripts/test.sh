#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
toolchain="$(dirname "$(xcrun --find swiftc)")/.."
plugins="$toolchain/lib/swift/host/plugins/testing"
args=(--disable-xctest)
if [[ -f "$plugins/libTestingMacros.dylib" ]]; then
    args+=(-Xswiftc -plugin-path -Xswiftc "$plugins")
fi
swift test "${args[@]}"
