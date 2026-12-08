#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d /private/tmp/shoubian-layout.XXXXXXXX)"
trap 'rm -rf -- "$work"' EXIT
app="$work/Fixture.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.shoubian.fixture.window-layout</string>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun --sdk macosx swiftc -target arm64-apple-macos15.0 Tests/WindowHostFixture/main.swift -o "$app/Contents/MacOS/Fixture"
codesign --sign - "$app"
SHOUBIAN_WINDOW_FIXTURE="$app" swift test --filter WindowManagementTests
