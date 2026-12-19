#!/bin/bash
set -euo pipefail

if [[ -n "${CI:-}${TRANSNAP_PACKAGING:-}" || "$ACTION" != build || "$CODE_SIGNING_ALLOWED" != YES ]]; then
  exit 0
fi
if [[ ! -x "$TARGET_BUILD_DIR/$EXECUTABLE_PATH" ||
      "$(/usr/bin/env -i /usr/bin/plutil -extract TranSnapPrepareOCR raw -o - "$TARGET_BUILD_DIR/$INFOPLIST_PATH")" != true ]]; then
  exit 0
fi

echo "正在本机准备文字识别…"
if ! /usr/bin/env -i HOME="$HOME" TMPDIR="$TMPDIR" "$TARGET_BUILD_DIR/$EXECUTABLE_PATH" --prepare-ocr; then
  echo "本机文字识别准备未完成，应用启动后会重试。"
fi
