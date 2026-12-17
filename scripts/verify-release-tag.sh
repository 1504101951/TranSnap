#!/usr/bin/env bash
set -euo pipefail

version="$(sed -n 's/^version: //p' pubspec.yaml | tr -d '\r')"
if [[ "v${version%%+*}" != "$GITHUB_REF_NAME" ]]; then
  echo "::error::标签 $GITHUB_REF_NAME 与 pubspec.yaml 版本 $version 不一致"
  exit 1
fi
echo "VERSION=$version" >> "$GITHUB_ENV"
