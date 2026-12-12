#!/bin/bash
# Stages the exact signed bundle in a fresh disposable Applications directory.
set -euo pipefail
cd "$(dirname "$0")/.."
scenario="${1:-smoke}"
case "$scenario" in
  smoke) export SHOUBIAN_CHECK_WINDOW=1; warm=2; duration=2; trials=1 ;;
  idle) warm=120; duration=600; trials=3 ;;
  idle-once) warm=120; duration=600; trials=1 ;;
  *) echo '用法: verify_release.sh [smoke|idle|idle-once]' >&2; exit 2 ;;
esac
tmp="$(mktemp -d "${TMPDIR:-/tmp}/shoubian-release.XXXXXXXX")"
report="${SHOUBIAN_RELEASE_EVIDENCE:-$PWD/dist/verification/release}"
mkdir -p "$report"
./script/install.sh "$tmp/Applications"
installed="$tmp/Applications/Puar.app"
shasum -a 256 "$installed/Contents/MacOS/Puar" | awk '{print $1}' > "$tmp/$scenario-binary.sha256"
if [[ "$scenario" == smoke ]]; then
  /usr/bin/open -n -W "$installed" --args --report-permissions "$tmp/permissions.json"
fi
xcrun clang Tests/ReleaseHost/Sampler.c -o "$tmp/sample"
xcrun swiftc -parse-as-library Tests/ReleaseHost/Run.swift -o "$tmp/host"
window_server_pid="$(/usr/bin/pgrep -x WindowServer | head -n 1 || true)"
if [[ "$scenario" == idle* ]]; then
  export SHOUBIAN_IDLE_SERVICES="$PWD/Tests/ReleaseHost/IdleServices.py" SHOUBIAN_IDLE_SERVICES_REPORT="$tmp/idle-services.json"
fi
SHOUBIAN_WINDOWSERVER_PID="$window_server_pid" /usr/bin/caffeinate -i "$tmp/host" "$installed" "$tmp/sample" "$tmp/$scenario.json" "$warm" "$duration" "$trials"
expected="$(cat "$tmp/$scenario-binary.sha256")"
check_staged_bundle() {
  /usr/bin/codesign --verify --strict "$1"
  local actual
  actual="$(shasum -a 256 "$1/Contents/MacOS/Puar" | awk '{print $1}')"
  [[ "$actual" == "$expected" ]]
}
# The release may be rebuilt while a 36-minute run is in progress.
# Only attest to updating the same frozen executable used in the measurements.
check_staged_bundle "$PWD/dist/Puar.app"
./script/install.sh "$tmp/Applications"
shopt -s nullglob
active_backups=("$tmp/Applications"/Puar-更新前-*.zip)
[[ ${#active_backups[@]} -eq 1 ]]
check_staged_bundle "$installed"
backup_hash="$(shasum -a 256 "${active_backups[0]}" | awk '{print $1}')"
/usr/bin/ditto -x -k "${active_backups[0]}" "$tmp/restore"
check_staged_bundle "$tmp/restore/Puar.app"
./script/uninstall.sh "$tmp/Applications" "$tmp/Trash"
[[ ! -d "$installed" ]]
remaining=("$tmp/Applications"/Puar-更新前-*.{app,zip})
backups=("$tmp/Trash"/Puar-卸载-*/Puar-更新前-*.zip)
uninstalled=("$tmp/Trash"/Puar-卸载-*/Puar.app)
[[ ${#remaining[@]} -eq 0 && ${#backups[@]} -eq 1 && ${#uninstalled[@]} -eq 1 ]]
[[ "${backups[0]%/*}" == "${uninstalled[0]%/*}" ]]
[[ "$(shasum -a 256 "${backups[0]}" | awk '{print $1}')" == "$backup_hash" ]]
check_staged_bundle "${uninstalled[0]}"
cp "$tmp/$scenario-binary.sha256" "$tmp/$scenario.json" "$report/"
if [[ "$scenario" == smoke ]]; then cp "$tmp/permissions.json" "$report/"; fi
if [[ "$scenario" == idle* ]]; then cp "$tmp/idle-services.json" "$report/"; fi
rm -rf -- "$tmp"
echo '安装、正常退出、覆盖更新和移至废纸篓已验证。'
