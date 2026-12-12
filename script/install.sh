#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source_app="$PWD/dist/Puar.app"
destination="${1:-$HOME/Applications}"

if [[ ! -d "$source_app" ]]; then ./script/build_and_run.sh --package; fi
/usr/bin/codesign --verify --strict "$source_app"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd -P)"
app="$destination/Puar.app"
previous="$app"
if [[ -d "$destination/手作.app" && ! -e "$app" ]]; then previous="$destination/手作.app"; fi
if [[ -e "$previous" ]]; then
  id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$previous/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$id" == com.tiwei.puar || "$id" == com.shoubian.toolbox ]] || { echo '同名文件不属于 Puar，请选择其他安装位置。' >&2; exit 1; }
  executable="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$previous/Contents/Info.plist")"
  processes="$(/bin/ps -A -o comm=)"
  if grep -Fxq -- "$previous/Contents/MacOS/$executable" <<< "$processes"; then
    echo '请从菜单退出旧版，等待录制保存后再更新。' >&2; exit 1
  fi
fi
stage="$(mktemp -d "$destination/.shoubian-install.XXXXXX")"
trap 'rmdir "$stage" 2>/dev/null || true' EXIT
/usr/bin/ditto "$source_app" "$stage/Puar.app"
/usr/bin/codesign --verify --strict "$stage/Puar.app"
backup="$destination/Puar-更新前-$(date +%Y%m%d-%H%M%S)-$$"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
finder_plugin_id="com.tiwei.puar.finder"
finder_was_enabled=0
if /usr/bin/pluginkit -m -i "$finder_plugin_id" 2>/dev/null | /usr/bin/grep -q '^+'; then
  finder_was_enabled=1
fi
if [[ -d "$previous/Contents/PlugIns/PuarFinder.appex" ]]; then
  # 替换前先停用并清理旧版访达扩展，避免 lsregister 与 pluginkit 连续触发导致访达同时挂载双扩展实例。
  /usr/bin/pluginkit -e ignore -i "$finder_plugin_id" >/dev/null 2>&1 || true
  /usr/bin/pkill -x PuarFinder >/dev/null 2>&1 || true
  /usr/bin/pluginkit -r "$previous/Contents/PlugIns/PuarFinder.appex" >/dev/null 2>&1 || true
  [[ -x "$lsregister" ]] && "$lsregister" -u "$previous" >/dev/null 2>&1 || true
  # 同时保留两个带相同扩展的 .app 会让访达加载错误的版本。用可直接解压的备份保存旧包。
  /usr/bin/ditto -c -k --keepParent "$previous" "$stage/previous.zip"
  /usr/bin/unzip -tqq "$stage/previous.zip"
  mv "$stage/previous.zip" "$backup.zip"
fi
if [[ -e "$previous" ]]; then mv "$previous" "$stage/previous"; fi
if mv "$stage/Puar.app" "$app"; then
  if [[ -f "$backup.zip" ]]; then
    rm -rf -- "$stage/previous"
  elif [[ -d "$stage/previous" ]]; then
    mv "$stage/previous" "$backup.app"
  fi
  # 在扩展暂停状态下完成 LaunchServices 与 PlugInKit 注册，最后一次性恢复启用，确保访达仅启动单个实例。
  [[ -x "$lsregister" ]] && "$lsregister" -f "$app" >/dev/null 2>&1 || true
  if [[ -d "$app/Contents/PlugIns/PuarFinder.appex" ]]; then
    /usr/bin/pluginkit -a "$app/Contents/PlugIns/PuarFinder.appex" >/dev/null 2>&1 || true
    if [[ "$finder_was_enabled" -eq 1 ]]; then
      /usr/bin/pluginkit -e use -i "$finder_plugin_id" >/dev/null 2>&1 || true
    fi
  fi
else
  if [[ -d "$stage/previous" ]]; then mv "$stage/previous" "$previous"; fi
  if [[ -d "$previous/Contents/PlugIns/PuarFinder.appex" ]]; then
    [[ -x "$lsregister" ]] && "$lsregister" -f "$previous" >/dev/null 2>&1 || true
    /usr/bin/pluginkit -a "$previous/Contents/PlugIns/PuarFinder.appex" >/dev/null 2>&1 || true
    if [[ "$finder_was_enabled" -eq 1 ]]; then
      /usr/bin/pluginkit -e use -i "$finder_plugin_id" >/dev/null 2>&1 || true
    fi
  fi
  exit 1
fi
echo "$app"
