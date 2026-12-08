#!/bin/bash
# Two disposable native apps, a named pasteboard and synthetic text. No TCC prompts.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/shoubian-clipboard-host.XXXXXXXX")"
report="${SHOUBIAN_CLIPBOARD_EVIDENCE_DIR:-$PWD/dist/verification/clipboard}"
runner="$work/ClipboardProbe.app"
editor="$work/ClipboardEditor.app"
bundle() {
    mkdir -p "$1/Contents/MacOS"
    cat > "$1/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$2</string>
<key>CFBundleIdentifier</key><string>com.shoubian.fixture.$2</string>
<key>CFBundleName</key><string>$2</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
}
bundle "$runner" ClipboardProbe
bundle "$editor" ClipboardEditor
sdk="$(xcrun --sdk macosx --show-sdk-path)"
flags=(-swift-version 5 -parse-as-library -sdk "$sdk" -target arm64-apple-macosx15.0)
xcrun swiftc "${flags[@]}" Tests/ClipboardHostFixture/Editor.swift -o "$editor/Contents/MacOS/ClipboardEditor"
if [[ "${1:-}" == --ax ]]; then
    codesign -s - --force "$editor"
    status=0
    SHOUBIAN_CLIPBOARD_TEST_EDITOR="$editor" SHOUBIAN_CLIPBOARD_TEST_EVIDENCE="$work/ax-result.json" swift test --filter ClipboardAXHostTests || status=$?
    if [[ ! -f "$work/ax-result.json" ]]; then
        echo "本次 XCTest 未生成 AX 宿主证据，请查看上方的权限或跳过原因。" >&2
        exit 2
    fi
    mkdir -p "$report"
    cp "$work/ax-result.json" "$report/"
    exit "$status"
fi
mkdir "$work/sources"
cp Sources/Shoubian/App/{ThemeAccent,HandworkStyle,HandworkComponents,MenuBarIcon,PermissionSettings,SettingsComponents,Shortcuts,WorkspaceSearch}.swift Sources/Shoubian/Windows/WindowCommand.swift Sources/Shoubian/Clipboard/*.swift Sources/Shoubian/AI/*.swift Sources/Shoubian/Capture/*.swift Sources/Shoubian/Organizer/*.swift Tests/ClipboardHostFixture/{Runner,HistoryLoad}.swift "$work/sources/"
xcrun swiftc "${flags[@]}" "$work/sources/"*.swift -o "$runner/Contents/MacOS/ClipboardProbe"
codesign -s - --force "$editor"
codesign -s - --force "$runner"
open -g -n "$runner" --args "$work" "$editor" "${1:-}"
for ((i=0; i<180; i++)); do
    if [[ -f "$work/result.json" ]]; then
        cat "$work/result.json"
        echo
        /usr/bin/plutil -extract passed raw "$work/result.json" | /usr/bin/grep -qx true
        dest="$report"
        mkdir -p "$dest"
        if [[ "${1:-}" == --history-load ]]; then
            cp "$work/result.json" "$dest/history-load.json"
            exit 0
        fi
        cp "$work"/{light.png,dark.png} "$dest/"
        if [[ "${1:-}" == --panel-only ]]; then
            cp "$work"/search-{light,dark}.png "$dest/"
            cp "$work/result.json" "$dest/panel-metrics.json"
        else
            cp "$work/result.json" "$dest/result.json"
        fi
        exit 0
    fi
    sleep 1
done
echo "等待宿主验收超时：$work" >&2
exit 1
