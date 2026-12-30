#!/usr/bin/env bash
set -euo pipefail

git fetch --force origin "refs/tags/$GITHUB_REF_NAME:refs/tags/$GITHUB_REF_NAME"
if [[ "$(git rev-parse "refs/tags/$GITHUB_REF_NAME^{commit}")" != "$(git rev-parse HEAD)" ]]; then
  echo "::error::标签 $GITHUB_REF_NAME 已移至其他提交"
  exit 1
fi
version="$(sed -n 's/^version: //p' pubspec.yaml | tr -d '\r')"
if [[ "v${version%%+*}" != "$GITHUB_REF_NAME" ]]; then
  echo "::error::标签 $GITHUB_REF_NAME 与 pubspec.yaml 版本 $version 不一致"
  exit 1
fi
tags="$(git ls-remote --tags --refs --sort=-v:refname origin 'v[0-9]*' | sed 's|.*refs/tags/||')"
previous="$(awk -v current="$GITHUB_REF_NAME" '$0 != current && !found { print; found = 1 }' <<<"$tags")"
if [[ -n "$previous" ]]; then
  git fetch --quiet --depth=1 origin "refs/tags/$previous"
  published="$(git show FETCH_HEAD:pubspec.yaml | sed -n 's/^version: //p' | tr -d '\r')"
  if (( ${version##*+} <= ${published##*+} )); then
    echo "::error::构建号 ${version##*+} 必须大于 $previous 的构建号 ${published##*+}"
    exit 1
  fi
fi
echo "version=$version" >> "$GITHUB_OUTPUT"
