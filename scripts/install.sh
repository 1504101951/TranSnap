#!/bin/bash
set -euo pipefail

base="https://github.com/1504101951/TranSnap/releases/latest/download"
bundle_id="com.coolyang.transnap"
target="/Applications/TranSnap.app"

bundle_value() {
  /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist" 2>/dev/null || true
}

quit_running() {
  pgrep -x TranSnap > /dev/null || return 0
  echo "正在关闭 TranSnap…"
  pkill -x TranSnap || true
  for _ in 1 2 3 4 5; do
    sleep 1
    pgrep -x TranSnap > /dev/null || return 0
  done
  echo "TranSnap 未能在 5 秒内退出，请手动退出后重新执行。" >&2
  exit 1
}

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "TranSnap 只支持 Apple 芯片 Mac。" >&2
  exit 1
fi
if (( $(sw_vers -productVersion | cut -d. -f1) < 26 )); then
  echo "TranSnap 需要 macOS 26 或更高版本。" >&2
  exit 1
fi
if [[ -e "$target" && "$(bundle_value "$target" CFBundleIdentifier)" != "$bundle_id" ]]; then
  echo "$target 是其他应用，停止安装。" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
echo "正在下载最新版本…"
curl -fL --progress-bar "$base/TranSnap.zip" -o "$work/TranSnap.zip"
curl -fsSL "$base/SHA256SUMS.txt" -o "$work/SHA256SUMS.txt"
(cd "$work" && shasum -a 256 -c SHA256SUMS.txt > /dev/null)
ditto -x -k "$work/TranSnap.zip" "$work/unpacked"
app="$work/unpacked/TranSnap.app"
codesign --verify --deep --strict "$app"
if [[ "$(bundle_value "$app" CFBundleIdentifier)" != "$bundle_id" ]]; then
  echo "下载内容不是 TranSnap，停止安装。" >&2
  exit 1
fi

if [[ "$(bundle_value "$app" TranSnapPrepareOCR)" == true ]]; then
  echo "正在本机准备文字识别…"
  if ! "$app/Contents/MacOS/TranSnap" --prepare-ocr; then
    echo "本机文字识别准备未完成，应用启动后会重试。"
  fi
fi
quit_running
if [[ -e "$target" ]]; then
  mv "$target" "$work/previous"
fi
if ! ditto "$app" "$target"; then
  rm -rf "$target"
  [[ ! -e "$work/previous" ]] || mv "$work/previous" "$target"
  echo "安装失败，已保留原有应用。" >&2
  exit 1
fi
echo "已安装 TranSnap $(bundle_value "$target" CFBundleShortVersionString)：$target"
open "$target"
