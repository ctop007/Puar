#!/bin/bash
# Use the same temporary Applications folder and fixture home across the upgrade.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:?before, after, installed, read, candidate, walkthrough, fault or uninstall}"; work="${2:?isolated work directory}"
[[ "$work" == /private/tmp/shoubian-round2.* && -d "$work" ]]
mkdir -p "$work/Applications" "$work/home" "$work/host/Tests/SignedMenuHostTests"
case "$mode" in
  before) [[ ! -e "$work/Applications/手作.app" ]]; ditto -x -k dist/rollback/1.0.0/手作-macOS.zip "$work/Applications" ;;
  after) script/install.sh "$work/Applications" ;;
  read|candidate|walkthrough|installed|fault) ;;
  uninstall)
    script/uninstall.sh "$work/Applications" "$work/Trash"
    python3 script/verify_upgrade_receipt.py "$work" "$mode"
    exit ;;
  *) exit 2 ;;
esac
installed="$work/Applications/Puar.app"
if [[ "$mode" == before || "$mode" == read ]]; then installed="$work/Applications/手作.app"; fi
if [[ "$mode" == candidate ]]; then installed="$PWD/dist/Puar.app"; fi
codesign --verify --strict --deep "$installed"
cat > "$work/host/Package.swift" <<'PKG'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name:"Round2",platforms:[.macOS(.v15)],targets:[.testTarget(name:"SignedMenuHostTests")],swiftLanguageModes:[.v5])
PKG
cp Tests/ShoubianTests/SignedMenuHostTests.swift "$work/host/Tests/SignedMenuHostTests/"
export SHOUBIAN_ROUND2_APP="$installed" SHOUBIAN_ROUND2_HOME="$work/home" SHOUBIAN_ROUND2_OUT="$PWD/dist/verification/1.0.1/shell"
if [[ "$mode" == walkthrough || "$mode" == candidate ]]; then
  scratch="$(mktemp -d "$work/settings.XXXXXXXX")"
  prefs_id="com.shoubian.fixture.settings.$(uuidgen)"
  export SHOUBIAN_ROUND2_APP="$scratch/Puar.app"
  source_app="$installed"
  if [[ "$mode" == candidate ]]; then source_app="$PWD/dist/Puar.app"; fi
  ditto "$source_app" "$SHOUBIAN_ROUND2_APP"
  /usr/bin/plutil -replace CFBundleIdentifier -string "$prefs_id" "$SHOUBIAN_ROUND2_APP/Contents/Info.plist"
  codesign --force --sign - --identifier "$prefs_id" "$SHOUBIAN_ROUND2_APP"
  codesign --verify --strict "$SHOUBIAN_ROUND2_APP"
  cleanup_fixture() {
    # Only the copied, randomly named test bundle can match this executable.
    python3 - "$SHOUBIAN_ROUND2_APP/Contents/MacOS/Puar" <<'PYTHON'
import os, signal, subprocess, sys
for line in subprocess.check_output(['ps', '-A', '-o', 'pid=,comm='], text=True).splitlines():
    pid, executable = line.strip().split(None, 1)
    if executable == sys.argv[1]:
        try: os.kill(int(pid), signal.SIGTERM)
        except ProcessLookupError: pass
PYTHON
    /usr/bin/defaults delete "$prefs_id" >/dev/null 2>&1 || true
  }
  trap cleanup_fixture EXIT
fi
if [[ "$mode" == fault ]]; then
  export SHOUBIAN_MENU_FAULT=1 SHOUBIAN_ROUND2_HOME="$(mktemp -d "$work/fault.XXXXXXXX")"
fi
swift test --package-path "$work/host" --filter testSettingsAndMenuRoundTrip
case "$mode" in
  before|read|after) python3 script/verify_upgrade_receipt.py "$work" "$mode" ;;
  installed) python3 script/verify_upgrade_receipt.py "$work" after ;;
  candidate)
    python3 - "$source_app" "$SHOUBIAN_ROUND2_APP" "$SHOUBIAN_ROUND2_OUT" <<'PYTHON'
import hashlib
import json
from pathlib import Path
import plistlib
import sys
from zipfile import ZipFile

source, tested, output = map(Path, sys.argv[1:])
binary = Path("Contents/MacOS/Puar")
archive = Path("dist/Puar-macOS.zip")
with ZipFile(archive) as package:
    assert package.read("Puar.app/" + str(binary)) == (source / binary).read_bytes()
info = plistlib.loads((tested / "Contents/Info.plist").read_bytes())
actions = output / info["CFBundleShortVersionString"] / "设置副本/actions.json"
steps = json.loads(actions.read_text())
assert steps and all(step["bundleID"] == info["CFBundleIdentifier"] for step in steps)
def sha(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()
report = {"version": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"],
          "releaseZIP_SHA256": sha(archive), "releaseExecutableSHA256": sha(source / binary),
          "testedBundleID": info["CFBundleIdentifier"], "resignedExecutableSHA256": sha(tested / binary),
          "actionsSHA256": sha(actions), "steps": len(steps)}
actions.with_name("source.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
PYTHON
    ;;
esac
