#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-$(mktemp -d)}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fixture="$work/CaptureFixture.app"
mkdir -p "$fixture/Contents/MacOS"
cat > "$fixture/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>CaptureFixture</string>
<key>CFBundleName</key><string>Puar 截图测试</string>
<key>CFBundleIdentifier</key><string>com.shoubian.fixture.Capture</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0.1</string>
</dict></plist>
PLIST
xcrun swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos15" \
  Sources/Shoubian/App/{ThemeAccent,HandworkStyle,HandworkComponents,MenuBarIcon,SettingsComponents}.swift Sources/Shoubian/AI/*.swift Sources/Shoubian/Capture/*.swift Tests/CaptureHostFixture/CaptureFixture.swift -o "$fixture/Contents/MacOS/CaptureFixture"
codesign --force --sign - "$fixture"
SHOUBIAN_CAPTURE_APP="$fixture" SHOUBIAN_CAPTURE_ROUND="$out" swift test --filter testSystemSaveAndBatchPinConfirmation
printf '%s\n' "$out"
