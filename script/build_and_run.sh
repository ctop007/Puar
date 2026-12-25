#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
case "$mode" in
  run|--verify|--package|--package-x86|--package-arm64|--release|--debug|--logs|--telemetry) ;;
  *) echo '用法: build_and_run.sh [--package|--package-x86|--package-arm64|--release|--verify|--debug|--logs|--telemetry]' >&2; exit 2 ;;
esac
host_arch="$(/usr/bin/uname -m)"
if [[ "$host_arch" != "arm64" && "$host_arch" != "x86_64" ]]; then
  host_arch="arm64"
fi
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
bundle="$PWD/dist/Puar.app"

build_single_arch() {
  local arch="$1"
  local pkg_name="$2"
  local stage_flag="${3:-}"
  # Swift's escaping-closure diagnostics retain the original source path length
  # even with -file-prefix-map. Equal-length private paths yield identical code.
  local release_root
  release_root="$(mktemp -d /private/tmp/shoubian-release-build.XXXXXXXX)"
  cp Package.swift "$release_root/"
  /usr/bin/ditto Sources "$release_root/Sources"
  /usr/bin/ditto Tests/ShoubianTests "$release_root/Tests/ShoubianTests"
  local build_args=(--package-path "$release_root" --arch "$arch" --disable-sandbox --cache-path "$PWD/.build/cache" --config-path "$PWD/.build/config" --security-path "$PWD/.build/security" -c release -debug-info-format none -Xswiftc -file-prefix-map -Xswiftc "$release_root=.")
  if ! swift build "${build_args[@]}"; then
    rm -rf -- "$release_root"
    return 1
  fi
  local bin_dir
  bin_dir="$(swift build "${build_args[@]}" --show-bin-path)"
  local stage_args=("$bin_dir/Puar" "$bin_dir/PuarFinder" "$pkg_name" "--expect-arch=$arch")
  if [[ -n "$stage_flag" ]]; then stage_args+=("$stage_flag"); fi
  if ! /usr/bin/python3 script/stage_release.py "${stage_args[@]}"; then
    rm -rf -- "$release_root"
    return 1
  fi
  rm -rf -- "$release_root"
}

build_dmg_from_zip() {
  local zip_path="$1"
  local dmg_path="$2"
  local vol_name="$3"
  local dmg_stage
  dmg_stage="$(mktemp -d /private/tmp/shoubian-dmg-stage.XXXXXXXX)"
  /usr/bin/ditto -x -k "$zip_path" "$dmg_stage/content"
  ln -s /Applications "$dmg_stage/content/Applications"
  rm -f -- "$dmg_path"
  /usr/bin/hdiutil create -volname "$vol_name" -srcfolder "$dmg_stage/content" -ov -format UDZO "$dmg_path" >/dev/null
  rm -rf -- "$dmg_stage"
}

if [[ "$mode" == --package-x86 ]]; then
  build_single_arch "x86_64" "Puar-macOS-x86_64.zip" "--package-only"
  echo "$PWD/dist/Puar-macOS-x86_64.zip"
  exit 0
elif [[ "$mode" == --package-arm64 ]]; then
  build_single_arch "arm64" "Puar-macOS-arm64.zip" "--package-only"
  echo "$PWD/dist/Puar-macOS-arm64.zip"
  exit 0
elif [[ "$mode" == --package || "$mode" == --release ]]; then
  # 分别编译独立的单架构包（不合并双架构）：先产出非宿主机架构独立包，再产出宿主机架构包并更新 dist/Puar.app。
  if [[ "$host_arch" == "arm64" ]]; then
    if [[ "${PUAR_SKIP_CROSS_ARCH:-0}" != "1" ]]; then
      build_single_arch "x86_64" "Puar-macOS-x86_64.zip" "--package-only"
    fi
    build_single_arch "arm64" "Puar-macOS-arm64.zip"
    cp -f "$PWD/dist/Puar-macOS-arm64.zip" "$PWD/dist/Puar-macOS.zip"
  else
    if [[ "${PUAR_SKIP_CROSS_ARCH:-0}" != "1" ]]; then
      build_single_arch "arm64" "Puar-macOS-arm64.zip" "--package-only"
    fi
    build_single_arch "x86_64" "Puar-macOS-x86_64.zip"
    cp -f "$PWD/dist/Puar-macOS-x86_64.zip" "$PWD/dist/Puar-macOS.zip"
  fi
  if [[ "$mode" == --release ]]; then
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
    release_dir="$PWD/dist/release-v${version}"
    mkdir -p "$release_dir"
    cp -f "$PWD/dist/Puar-macOS-arm64.zip" "$release_dir/Puar-macOS-v${version}-arm64.zip"
    cp -f "$PWD/dist/Puar-macOS-x86_64.zip" "$release_dir/Puar-macOS-v${version}-x86_64.zip"
    build_dmg_from_zip "$release_dir/Puar-macOS-v${version}-arm64.zip" "$release_dir/Puar-macOS-v${version}-arm64.dmg" "Puar"
    build_dmg_from_zip "$release_dir/Puar-macOS-v${version}-x86_64.zip" "$release_dir/Puar-macOS-v${version}-x86_64.dmg" "Puar"
    (
      cd "$release_dir"
      shasum -a 256 \
        "Puar-macOS-v${version}-arm64.dmg" \
        "Puar-macOS-v${version}-arm64.zip" \
        "Puar-macOS-v${version}-x86_64.dmg" \
        "Puar-macOS-v${version}-x86_64.zip" > SHA256SUMS.txt
    )
    echo "$release_dir"
    exit 0
  fi
  echo "$bundle"
  exit 0
else
  build_single_arch "$host_arch" "Puar-macOS-${host_arch}.zip"
  cp -f "$PWD/dist/Puar-macOS-${host_arch}.zip" "$PWD/dist/Puar-macOS.zip"
fi
# Let an existing instance keep any unsaved editors and ongoing recording.
case "$mode" in
  --debug) exec lldb -- "$bundle/Contents/MacOS/Puar" ;;
  run|--verify|--logs|--telemetry) /usr/bin/open "$bundle" ;;
esac
case "$mode" in
  --verify) sleep 2; pgrep -x Puar ;;
  --logs|--telemetry) /usr/bin/log stream --info --style compact --predicate 'process == "Puar"' ;;
esac
