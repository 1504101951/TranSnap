#!/usr/bin/env bash
set -euo pipefail

case "$1" in
  macos) archive=TranSnap.zip; checksum=SHA256SUMS.txt ;;
  windows) archive=TranSnap-Setup.exe; checksum=TranSnap-Setup.exe.sha256 ;;
  *) exit 1 ;;
esac

bash scripts/verify-release-tag.sh

ensure_release() {
  local tag="$1"
  shift
  if ! gh release view "$tag" >/dev/null 2>&1; then
    gh release create "$tag" "$@" || gh release view "$tag" >/dev/null
  fi
}

ensure_release "$GITHUB_REF_NAME" --title "${GITHUB_REF_NAME#v}" --notes-from-tag --verify-tag --latest
gh release upload "$GITHUB_REF_NAME" "dist/$archive" "dist/$checksum" --clobber
gh release edit "$GITHUB_REF_NAME" --latest
ensure_release appcast --title appcast --notes 'TranSnap 应用内更新清单' --latest=false
gh release upload appcast "dist/appcast-$1.xml" --clobber
