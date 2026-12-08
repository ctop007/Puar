#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
case "$mode" in run|--verify|--package|--debug|--logs|--telemetry) ;; *) echo '用法: build_and_run.sh [--package|--verify|--debug|--logs|--telemetry]' >&2; exit 2 ;; esac
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
# Swift's escaping-closure diagnostics retain the original source path length
# even with -file-prefix-map. Equal-length private paths yield identical code.
release_root="$(mktemp -d /private/tmp/shoubian-release-build.XXXXXXXX)"
trap 'rm -rf -- "$release_root"' EXIT
cp Package.swift "$release_root/"
/usr/bin/ditto Sources "$release_root/Sources"
/usr/bin/ditto Tests/ShoubianTests "$release_root/Tests/ShoubianTests"
build_args=(--package-path "$release_root" --disable-sandbox --cache-path "$PWD/.build/cache" --config-path "$PWD/.build/config" --security-path "$PWD/.build/security" -c release -debug-info-format none -Xswiftc -file-prefix-map -Xswiftc "$release_root=.")
swift build "${build_args[@]}"
bin_dir="$(swift build "${build_args[@]}" --show-bin-path)"
bundle="$PWD/dist/Puar.app"
/usr/bin/python3 script/stage_release.py "$bin_dir/Puar" "$bin_dir/PuarFinder"
rm -rf -- "$release_root"
trap - EXIT
if [[ "$mode" == --package ]]; then echo "$bundle"; exit 0; fi
# Let an existing instance keep any unsaved editors and ongoing recording.
case "$mode" in
  --debug) exec lldb -- "$bundle/Contents/MacOS/Puar" ;;
  run|--verify|--logs|--telemetry) /usr/bin/open "$bundle" ;;
esac
case "$mode" in
  --verify) sleep 2; pgrep -x Puar ;;
  --logs|--telemetry) /usr/bin/log stream --info --style compact --predicate 'process == "Puar"' ;;
esac
