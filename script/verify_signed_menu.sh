#!/bin/bash
# Uses two temporary native bundles, an isolated user home, and a PID-targeted Escape.
set -euo pipefail
cd "$(dirname "$0")/.."
repo="$PWD"
work="$(mktemp -d "${TMPDIR:-/tmp}/shoubian-signed-menu.XXXXXXXX")"
app="$work/Applications/Puar.app"
editor="$work/ClipboardEditor.app"
mkdir -p "$work/Applications" "$editor/Contents/MacOS" "$work/Tests/SignedMenuHostTests"
ditto "dist/Puar.app" "$app"
codesign --verify --strict "$app"
if [[ "${1:-}" == --proxy-isolated ]]; then
  # 同标识应用只能运行一份。为验收副本单独签名，并记录实际受测标识和二进制摘要。
  export SHOUBIAN_SIGNED_PROXY_ORIGINAL_SHA="$(shasum -a 256 "$app/Contents/MacOS/Puar" | cut -d' ' -f1)"
  export SHOUBIAN_SIGNED_PROXY_BUNDLE_ID="com.shoubian.fixture.menuproxy.$(uuidgen | tr '[:upper:]' '[:lower:]')"
  /usr/bin/plutil -replace CFBundleIdentifier -string "$SHOUBIAN_SIGNED_PROXY_BUNDLE_ID" "$app/Contents/Info.plist"
  codesign --force --sign - "$app"
  codesign --verify --strict "$app"
fi
cat > "$editor/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ClipboardEditor</string>
<key>CFBundleIdentifier</key><string>com.shoubian.fixture.ClipboardEditor</string>
<key>CFBundleName</key><string>ClipboardEditor</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 -parse-as-library Tests/ClipboardHostFixture/Editor.swift -o "$editor/Contents/MacOS/ClipboardEditor"
codesign --sign - --force "$editor"
cat > "$work/Package.swift" <<'MANIFEST'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SignedMenuHost", platforms: [.macOS(.v15)], targets: [.testTarget(name: "SignedMenuHostTests")], swiftLanguageModes: [.v5])
MANIFEST
cp Tests/ShoubianTests/SignedMenuHostTests.swift "$work/Tests/SignedMenuHostTests/"
report="${SHOUBIAN_RELEASE_EVIDENCE:-$repo/dist/verification/release}"
mkdir -p "$report"
export SHOUBIAN_SIGNED_MENU_APP="$app" SHOUBIAN_SIGNED_MENU_EDITOR="$editor" SHOUBIAN_SIGNED_MENU_EVIDENCE="$work/result.json"
case "${1:-}" in
  "")
    swift test --package-path "$work" --filter SignedMenuHostTests.testMenuOpensClipboardAndEscapeReturnsToEditor
    cp "$work/result.json" "$report/menu-clipboard.json"
    ;;
  --proxy|--proxy-isolated|--both)
    if [[ -n "${SHOUBIAN_TEST_MIHOMO:-}" ]]; then export SHOUBIAN_SIGNED_PROXY_CORE="$SHOUBIAN_TEST_MIHOMO"; fi
    export SHOUBIAN_SIGNED_PROXY_SAMPLER="$work/sample" SHOUBIAN_SIGNED_PROXY_EVIDENCE="$work/proxy.json"
    [[ -x "${SHOUBIAN_SIGNED_PROXY_CORE:-$app/Contents/Helpers/mihomo}" ]]
    xcrun clang Tests/ReleaseHost/Sampler.c -o "$SHOUBIAN_SIGNED_PROXY_SAMPLER"
    if [[ "$1" == --both ]]; then
      swift test --package-path "$work" --filter 'SignedMenuHostTests.testMenuOpens'
      cp "$work/result.json" "$report/menu-clipboard.json"
    else
      swift test --package-path "$work" --filter SignedMenuHostTests.testMenuOpensLocalDirectProxyAndReleasesIt
    fi
    if [[ "$1" == --proxy-isolated ]]; then
      cp "$work/proxy.json" "$report/menu-proxy-isolated.json"
    else
      cp "$work/proxy.json" "$report/menu-proxy.json"
    fi
    ;;
  *) echo 'verify_signed_menu.sh [--proxy|--proxy-isolated|--both]' >&2; exit 2 ;;
esac
rm -rf -- "$work"
