#!/bin/bash
set -euo pipefail
destination="${1:-$HOME/Applications}"
trash="${2:-$HOME/.Trash}"
app="$destination/Puar.app"
[[ -d "$app" ]] || { echo '这个目录没有安装 Puar。'; exit 0; }
id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")"
[[ "$id" == com.shoubian.toolbox ]] || { echo '同名文件不属于 Puar。' >&2; exit 1; }
processes="$(/bin/ps -A -o comm=)"
if grep -Fxq -- "$(cd "$app" && pwd -P)/Contents/MacOS/Puar" <<< "$processes"; then
  echo '请关闭登录时启动、断开代理，然后从菜单退出 Puar。' >&2; exit 1
fi
if [[ -f "$HOME/Library/Application Support/Shoubian/Proxy/system-restore.plist" ]]; then
  echo '有待恢复的代理设置。请在网络代理窗口恢复原设置或确认保留现状。' >&2; exit 1
fi
if [[ -f "/Library/LaunchDaemons/com.shoubian.toolbox.helper.plist" ]]; then
  echo '提示：系统仍安装有免密代理授权服务，建议先在 Puar「网络代理」页点击「卸载服务」，或以管理员身份清理 /Library/LaunchDaemons/com.shoubian.toolbox.helper.plist。' >&2
fi
mkdir -p "$trash"
target="$(mktemp -d "$trash/Puar-卸载-XXXXXXXX")"
mv "$app" "$target/Puar.app"
shopt -s nullglob
for backup in "$destination"/{Puar,轻拾,手作}-更新前-*.app; do
  name="${backup##*/}"
  [[ "$name" =~ ^(Puar|轻拾|手作)-更新前-[0-9]{8}-[0-9]{6}-[0-9]+\.app$ && -d "$backup" && ! -L "$backup" ]] || continue
  backup_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$backup/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$backup_id" == com.shoubian.toolbox ]]; then mv "$backup" "$target/$name"; fi
done
for backup in "$destination"/{Puar,轻拾}-更新前-*.zip; do
  name="${backup##*/}"
  [[ "$name" =~ ^(Puar|轻拾)-更新前-[0-9]{8}-[0-9]{6}-[0-9]+\.zip$ && -f "$backup" && ! -L "$backup" ]] || continue
  backup_id="$(/usr/bin/unzip -p "$backup" Puar.app/Contents/Info.plist | /usr/bin/plutil -extract CFBundleIdentifier raw -o - - 2>/dev/null || true)"
  if [[ "$backup_id" == com.shoubian.toolbox ]]; then mv "$backup" "$target/$name"; fi
done
echo "应用及更新备份已移至 ${target}。待办、笔记、剪贴片段和录制文件已保留。"
