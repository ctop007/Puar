#!/bin/bash
# Production overlay in WindowServer. Capture is restricted to synthetic windows owned by XCTest.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/shoubian-translation-windows.XXXXXXXX")"
SHOUBIAN_D05_WINDOWSERVER="$work" swift test --filter CaptureWindowServerTests
if [[ ! -s "$work/windowserver.json" ]]; then
    echo "没有生成系统合成证据，请查看上方的 XCTest 权限或跳过原因。" >&2
    exit 2
fi
dest=dist/verification/capture
mkdir -p "$dest"
cp "$work"/windowserver*.png "$work/windowserver.json" "$dest/"
