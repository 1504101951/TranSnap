#!/bin/bash
set -euo pipefail

built_app="build/macos/Build/Products/Release/TranSnap.app"
archive="dist/TranSnap.zip"
identity="${TRANSNAP_SIGN_IDENTITY:-TranSnap Local Signing}"
bundle_id="com.coolyang.transnap"
target="/Applications/TranSnap.app"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
package_stage=""
install_stage=""
installing=0
candidate_file=""
normalized_file=""
ordered_file=""
package_only=0
ocr_pid=""

is_target_app_name() {
  local base
  base="$(basename "$1")"
  base="$(printf '%s' "$base" | /usr/bin/tr '[:upper:]' '[:lower:]')"
  [[ "$base" == "transnap.app" ]] && return 0
  [[ "$base" == transnap\ *.app ]]
}

bundle_id_of() {
  /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
}

admin_remove() {
  osascript - "$1" <<'EOF'
on run argv
  set targetPath to quoted form of item 1 of argv
  do shell script "/bin/rm -rf -- " & targetPath with administrator privileges
end run
EOF
}

should_remove_app() {
  local app="$1"
  local id
  is_target_app_name "$app" || return 1
  [[ -d "$app" ]] || return 1
  id="$(bundle_id_of "$app")"
  if [[ "$id" == "$bundle_id" ]]; then
    return 0
  fi
  [[ -z "$id" && -f "$app/Contents/MacOS/TranSnap" ]]
}

list_app_candidates() {
  local root
  local -a roots
  mdfind "kMDItemCFBundleIdentifier == '${bundle_id}'" 2>/dev/null || true
  mdfind 'kMDItemFSName == "TranSnap.app"' 2>/dev/null || true
  for root in /Applications "$HOME/Applications"; do
    [[ -d "$root" ]] || continue
    find "$root" -maxdepth 1 \( -iname 'TranSnap.app' -o -iname 'TranSnap *.app' \) -print
  done
  roots=(
    "$PWD/build"
    "$PWD/dist"
    "$HOME/.Trash"
    "$HOME/Library/Developer/Xcode/DerivedData"
    /private/tmp
    /var/folders
  )
  [[ /tmp -ef /private/tmp ]] || roots+=(/tmp)
  for root in "${roots[@]}"; do
    [[ -d "$root" ]] || continue
    find "$root" \( -iname 'TranSnap.app' -o -iname 'TranSnap *.app' \) -prune -print 2>/dev/null || true
  done
  "$lsregister" -dump 2>/dev/null | /usr/bin/awk -v bundle="$bundle_id" '
    function emit() {
      if (matched && path != "") print path
    }
    /^--------------------------------------------------------------------------------$/ { emit(); path=""; matched=0; next }
    /^path:[[:space:]]/ {
      line = $0
      sub(/^path:[[:space:]]+/, "", line)
      sub(/[[:space:]]+\(0x[0-9A-Fa-f]+\)$/, "", line)
      path = line
      next
    }
    /^identifier:[[:space:]]/ {
      if ($2 == bundle) matched = 1
      next
    }
    END { emit() }
  '
}

app_is_running() {
  local pid executable
  while IFS= read -r pid; do
    executable="$(ps -p "$pid" -o comm=)" || continue
    [[ "$executable" -ef "$1/Contents/MacOS/TranSnap" ]] && return 0
  done < <(pgrep -x TranSnap || true)
  return 1
}

remove_app_copy() {
  local app="$1"
  if [[ -d "$app" ]]; then
    app_is_running "$app" && return 0
    echo "删除旧副本：$app"
    "$lsregister" -u "$app" >/dev/null 2>&1 || true
    removed_registration=1
    rm -rf "$app" 2>/dev/null || admin_remove "$app"
    if [[ -e "$app" ]]; then
      echo "无法删除：$app" >&2
      exit 1
    fi
    return 0
  fi
  echo "注销已不在磁盘上的登记：$app"
  "$lsregister" -u "$app" >/dev/null 2>&1 || true
  removed_registration=1
}

is_installed_path() {
  [[ "${1#/System/Volumes/Data}" == "$target" || "$1" -ef "$target" ]]
}

remove_existing_copies() {
  local path line physical
  local xctest="$PWD/build/xctest" xctest_physical
  xctest_physical="$(cd "$xctest" 2>/dev/null && pwd -P)" || xctest_physical="$(pwd -P)/build/xctest"
  local removed_registration=0
  echo "正在查找本机其余 TranSnap 副本…"
  candidate_file="$(mktemp)"
  normalized_file="$(mktemp)"
  ordered_file="$(mktemp)"
  list_app_candidates > "$candidate_file"
  while IFS= read -r path || [[ -n "$path" ]]; do
    [[ -n "$path" ]] || continue
    is_installed_path "$path" && continue
    [[ "${path#/System/Volumes/Data}" == "${xctest#/System/Volumes/Data}"/* ]] && continue
    if [[ -d "$path" ]]; then
      physical="$(cd "$path" && pwd -P)" || physical="$path"
    else
      physical="$path"
    fi
    [[ "${physical#/System/Volumes/Data}" == "${xctest_physical#/System/Volumes/Data}"/* ]] && continue
    printf '%s\n' "$physical"
  done < "$candidate_file" | sort -u > "$normalized_file"
  while IFS= read -r path || [[ -n "$path" ]]; do
    [[ -n "$path" ]] || continue
    printf '%07d %s\n' "${#path}" "$path"
  done < "$normalized_file" | sort -nr > "$ordered_file"
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    path="${line:8}"
    [[ -n "$path" ]] || continue
    is_installed_path "$path" && continue
    case "$path" in
      /Volumes/.timemachine/*|*/Backups.backupdb/*|*/.MobileBackups/*)
        echo "跳过备份卷：$path" >&2
        continue
        ;;
    esac
    if [[ "$path" -ef "$built_app" || "$path" -ef "$package_stage/TranSnap.app" || "$path" -ef "$install_stage/TranSnap.app" ]]; then
      continue
    fi
    if [[ -d "$path" ]]; then
      if should_remove_app "$path"; then
        remove_app_copy "$path"
      else
        echo "跳过非本应用副本：$path" >&2
      fi
    elif is_target_app_name "$path"; then
      remove_app_copy "$path"
    fi
  done < "$ordered_file"
  if [[ "$removed_registration" == 1 ]]; then
    "$lsregister" -gc >/dev/null
  fi
  rm -f "$candidate_file" "$normalized_file" "$ordered_file"
  candidate_file=""
  normalized_file=""
  ordered_file=""
}

install_bundle() {
  local src="$1"
  local dest="$2"
  if [[ -e "$dest" ]]; then
    rm -rf "$dest" 2>/dev/null || admin_remove "$dest" || return 1
  fi
  if ditto "$src" "$dest" 2>/dev/null; then
    return 0
  fi
  osascript - "$src" "$dest" <<'EOF'
on run argv
  set srcPath to quoted form of item 1 of argv
  set dstPath to quoted form of item 2 of argv
  do shell script "/bin/rm -rf -- " & dstPath & " && /usr/bin/ditto -- " & srcPath & " " & dstPath with administrator privileges
end run
EOF
}

prepare_ocr() {
  local verification
  if [[ "$package_only" == 1 || -n "$ocr_pid" ]]; then return 0; fi
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print TranSnapPrepareOCR' "$1/Contents/Info.plist" 2>/dev/null || true)" != true ]]; then
    return 0
  fi
  if [[ "$1" == "$target" ]] && ! verification="$(codesign --verify --deep --strict -R="$signing_requirement" "$1" 2>&1)"; then
    echo "已安装版本未通过验签，将使用新包准备文字识别。$verification"
    return 0
  fi
  echo "正在本机准备文字识别…"
  "$1/Contents/MacOS/TranSnap" --prepare-ocr &
  ocr_pid=$!
}

cleanup_on_exit() {
  local status=$?
  if [[ -n "$ocr_pid" ]]; then
    if jobs -pr | grep -Fxq "$ocr_pid"; then kill "$ocr_pid" || true; fi
    wait "$ocr_pid" || true
  fi
  if [[ "$installing" == 1 ]]; then
    if [[ ! -d "$install_stage/previous" ]]; then
      rm -rf "$target" 2>/dev/null || admin_remove "$target"
    elif ! install_bundle "$install_stage/previous" "$target"; then
      echo "恢复失败，旧版保留在 $install_stage/previous" >&2
      install_stage=""
    fi
  fi
  if [[ -n "$install_stage" ]]; then
    rm -rf "$install_stage"
  fi
  if [[ -n "$package_stage" && -d "$package_stage/TranSnap.app" ]]; then
    "$lsregister" -u "$package_stage/TranSnap.app" >/dev/null 2>&1 || true
  fi
  if [[ -n "$package_stage" ]]; then
    rm -rf "$package_stage"
    if [[ -d "$built_app" ]] && ! app_is_running "$built_app"; then
      "$lsregister" -u "$PWD/$built_app" >/dev/null 2>&1 || true
      rm -rf "$built_app"
    fi
  fi
  [[ -n "$candidate_file" ]] && rm -f "$candidate_file"
  [[ -n "$normalized_file" ]] && rm -f "$normalized_file"
  [[ -n "$ordered_file" ]] && rm -f "$ordered_file"
  exit "$status"
}

quit_running_apps() {
  local pid waited
  if ! pgrep -x TranSnap >/dev/null; then
    return 0
  fi
  echo "正在强制退出 TranSnap…"
  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    kill -9 "$pid" 2>/dev/null || true
  done < <(pgrep -x TranSnap || true)
  waited=0
  while pgrep -x TranSnap >/dev/null; do
    if [[ "$waited" -ge 5 ]]; then
      echo "无法强制退出 TranSnap。" >&2
      exit 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
}

replace_installed_app() {
  if [[ -e "$target" ]]; then
    [[ "$(bundle_id_of "$target")" == "$bundle_id" ]] || {
      echo "目标位置存在其他应用，停止安装。" >&2
      exit 1
    }
    ditto "$target" "$install_stage/previous"
  fi
  installing=1
  install_bundle "$install_stage/TranSnap.app" "$target"
  codesign --verify --deep --strict "$target"
  installing=0
}

bundle_diarizer() {
  local manifest=assets/speech/models.json folder=build/macos/SpeechModels
  local name size digest model partial resource
  name="$(plutil -extract macos.files.0.file raw -o - "$manifest")"
  size="$(plutil -extract macos.files.0.size raw -o - "$manifest")"
  digest="$(plutil -extract macos.files.0.sha256 raw -o - "$manifest")"
  model="$folder/$name"
  if [[ ! -f "$model" || "$(stat -f %z "$model")" != "$size" ]] ||
     ! printf '%s  %s\n' "$digest" "$model" | shasum -a 256 -c --status; then
    mkdir -p "$folder"
    partial="$model.part"
    if [[ ! -f "$partial" || "$(stat -f %z "$partial")" -lt "$size" ]]; then
      curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 --continue-at - --max-filesize "$size" \
        -o "$partial" "https://github.com/1504101951/TranSnap/releases/download/models-v1/$name"
    fi
    if [[ "$(stat -f %z "$partial")" != "$size" ]] ||
       ! printf '%s  %s\n' "$digest" "$partial" | shasum -a 256 -c --status; then
      rm -f "$partial"
      echo "说话人区分模型校验失败，请重新下载 ${name}。" >&2
      return 1
    fi
    mv -f "$partial" "$model"
  fi
  ditto -x -k "$model" "$1"
  for resource in Segmentation.mlmodelc FBank.mlmodelc Embedding.mlmodelc PldaRho.mlmodelc plda-parameters.json; do
    if [[ ! -s "$1/$resource" ]]; then
      echo "说话人区分模型缺少 ${resource}。" >&2
      return 1
    fi
  done
}

project_inputs() {
  {
    printf '%s\0' pubspec.yaml pubspec.lock scripts/package-and-install-macos.sh
    find -s lib assets shaders macos \( -name xcuserdata -o -path "$ephemeral" -o -name .DS_Store \) -prune -o -type f -print0
  } | xargs -0 shasum -a 256 | shasum -a 256
}

flutter_configuration() {
  {
    printf '%s\n' "$PWD" "$PATH" "${PUB_CACHE:-}" "${DEVELOPER_DIR:-}" "${SDKROOT:-}" "${TOOLCHAINS:-}"
    printf '%s\n' "$certificate" "${FLUTTER_ROOT:-}" "${DART_DEFINES:-}" "${MACOSX_DEPLOYMENT_TARGET:-}"
    printf '%s\n' "${FLUTTER_TARGET:-}" "${FLUTTER_BUILD_NAME:-}" "${FLUTTER_BUILD_NUMBER:-}" "${EXTRA_GEN_SNAPSHOT_OPTIONS:-}"
    xcode-select -p || return 1
    command -v flutter || return 1
    flutter --no-version-check --version --machine || return 1
    xcodebuild -version || return 1
    shasum -a 256 pubspec.yaml pubspec.lock .dart_tool/package_config.json .flutter-plugins-dependencies \
      macos/Runner.xcodeproj/project.pbxproj macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme \
      macos/Runner/Configs/*.xcconfig macos/Flutter/*.xcconfig \
      macos/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved \
      "$ephemeral/Flutter-Generated.xcconfig" "$ephemeral/flutter_export_environment.sh" \
      "$ephemeral/flutter_native_integration.env" "$ephemeral/Packages/FlutterGeneratedPluginSwiftPackage/Package.swift"
  } | shasum -a 256
}

resolved_inputs() {
  {
    find -s build/macos/SourcePackages/{checkouts,artifacts} -name .git -prune -o -type f -print0 || return 1
    awk '!/\/DOES_NOT_EXIST_RERUN_FOR_WILDCARD[[:digit:]]+$/ {printf "%s%c", $0, 0}' "$ephemeral/FlutterInputs.xcfilelist"
  } | xargs -0 shasum -a 256 | shasum -a 256
}

cd -P "$(dirname "$0")/.."
case "${1:-}" in
  "") ;;
  --package-only) package_only=1 ;;
  *)
    echo "未知参数：$1（仅支持 --package-only）" >&2
    exit 1
    ;;
esac
if [[ "$identity" == "-" ]]; then
  echo "禁止ad-hoc交付；请配置固定代码签名证书。" >&2
  exit 1
fi
identities="$(security find-identity -v -p codesigning)"
certificate="$(awk -v name="\"$identity\"" 'index($0, name) { print $2 }' <<< "$identities" | sort -u)"
if [[ ! "$certificate" =~ ^[[:xdigit:]]{40}$ ]]; then
  echo "无法唯一确定有效代码签名身份：${identity}。请在钥匙串中完成证书和私钥配置。" >&2
  exit 1
fi
signing_requirement="identifier \"$bundle_id\" and certificate leaf = H\"$certificate\""

trap cleanup_on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -e "$built_app" ]]; then
  if ! should_remove_app "$built_app"; then
    echo "构建目标存在其他应用，停止打包：$built_app" >&2
    exit 1
  fi
  if app_is_running "$built_app"; then
    echo "构建目标正在运行，停止打包：$built_app" >&2
    exit 1
  fi
fi

mkdir -p dist
ephemeral=macos/Flutter/ephemeral
receipt=build/macos/local-package.sha256
sources=""
build_mode=flutter
if [[ -z "${CI:-}${XCODE_XCCONFIG_FILE:-}${FLUTTER_ENGINE:-}" && "$identity" == "TranSnap Local Signing" &&
      -f pubspec.lock && ! -e pubspec_overrides.yaml ]] &&
   ! compgen -A variable FLUTTER_XCODE_ >/dev/null &&
   ! grep -q 'source: path' pubspec.lock &&
   [[ -z "$(find lib assets shaders macos -path "$ephemeral" -prune -o -type l -print -quit)" ]]; then
  sources="$(project_inputs)"
fi
if [[ -n "$sources" && -s "$receipt" && -s .dart_tool/package_config.json && -s .flutter-plugins-dependencies &&
      -s "$ephemeral/FlutterInputs.xcfilelist" && -s "$ephemeral/FlutterOutputs.xcfilelist" ]] &&
   configuration="$(flutter_configuration)" && [[ "$configuration" == "$(sed -n '1p' "$receipt")" ]]; then
  build_mode=xcode
  if [[ "$sources" == "$(sed -n '2p' "$receipt")" && -f "$archive" && -f dist/SHA256SUMS.txt ]] &&
     dependencies="$(resolved_inputs)" && [[ "$dependencies" == "$(sed -n '3p' "$receipt")" ]] &&
     checksum="$(cd dist && shasum -a 256 TranSnap.zip)" &&
     [[ "$checksum" == "$(sed -n '4p' "$receipt")" && "$checksum" == "$(<dist/SHA256SUMS.txt)" ]]; then
    build_mode=archive
  fi
fi

if [[ "$build_mode" != archive ]]; then
  export TRANSNAP_PACKAGING=1
  package_stage="$(mktemp -d dist/package.XXXXXX)"
  if [[ -d "$target" ]]; then prepare_ocr "$target"; fi
  if [[ "$build_mode" == xcode ]]; then
    xcodebuild -quiet -workspace "$PWD/macos/Runner.xcworkspace" -scheme Runner -configuration Release \
      -destination 'generic/platform=macOS' -derivedDataPath "$PWD/build/macos" \
      -clonedSourcePackagesDirPath "$PWD/build/macos/SourcePackages" -skipPackageUpdates -onlyUsePackageVersionsFromResolvedFile \
      OBJROOT="$PWD/build/macos/Build/Intermediates.noindex" SYMROOT="$PWD/build/macos/Build/Products" \
      COMPILER_INDEX_STORE_ENABLE=NO EXCLUDED_ARCHS=x86_64 TRANSNAP_SWIFT_MODE=incremental
  else
    if [[ -n "$sources" ]]; then export FLUTTER_XCODE_TRANSNAP_SWIFT_MODE=incremental; fi
    flutter build macos --release
  fi
  ditto "$built_app" "$package_stage/TranSnap.app"
  bundle_diarizer "$package_stage/TranSnap.app/Contents/Resources/FluidAudio"
  sign_flags=(--force --sign "$identity")
  if [[ "$identity" == "Developer ID Application:"* ]]; then
    sign_flags+=(--options runtime --timestamp)
  else
    sign_flags+=(--timestamp=none)
  fi
  resign() {
    local target="$1"
    shift
    if codesign -d "$target" >/dev/null 2>&1; then
      codesign --remove-signature "$target"
    fi
    codesign "${sign_flags[@]}" "$@" "$target"
  }
  while IFS= read -r -d '' library; do
    resign "$library"
  done < <(find "$package_stage/TranSnap.app/Contents" -type f -name '*.dylib' -print0)
  sparkle="$package_stage/TranSnap.app/Contents/Frameworks/Sparkle.framework/Versions/Current"
  for service in "$sparkle"/XPCServices/*.xpc; do
    resign "$service"
  done
  resign "$sparkle/Autoupdate"
  resign "$sparkle/Updater.app"
  for framework in "$package_stage/TranSnap.app/Contents/Frameworks/"*.framework; do
    resign "$framework"
  done
  resign "$package_stage/TranSnap.app/Contents/MacOS/transnap-mcp" --identifier "$bundle_id.mcp"
  resign "$package_stage/TranSnap.app" --entitlements macos/Runner/Release.entitlements
  codesign --verify --deep --strict -R="$signing_requirement" "$package_stage/TranSnap.app"
  requirement="$(codesign -d -r- "$package_stage/TranSnap.app" 2>&1)"
  printf '%s\n' "$requirement"
  if /usr/bin/grep -q 'designated.*cdhash' <<< "$requirement"; then
    echo "签名身份仍绑定cdhash，拒绝发布。" >&2
    exit 1
  fi
  prepare_ocr "$package_stage/TranSnap.app"
  ditto -c -k --zlibCompressionLevel 5 --sequesterRsrc --keepParent "$package_stage/TranSnap.app" "$package_stage/TranSnap.zip"
  mv -f "$package_stage/TranSnap.zip" "$archive"
  (cd dist && shasum -a 256 TranSnap.zip > SHA256SUMS.txt)
  if [[ -n "$sources" && "$sources" == "$(project_inputs)" ]] &&
     configuration="$(flutter_configuration)" && dependencies="$(resolved_inputs)"; then
    printf '%s\n' "$configuration" "$sources" "$dependencies" "$(<dist/SHA256SUMS.txt)" > "$package_stage/receipt"
    mv -f "$package_stage/receipt" "$receipt"
  fi
  echo "Archive: $PWD/$archive"
  [[ "$package_only" == 0 ]] || exit 0
fi

install_stage="$(mktemp -d "${TMPDIR:-/tmp}/transnap-install.XXXXXX")"
ditto -x -k "$archive" "$install_stage"
codesign --verify --deep --strict -R="$signing_requirement" "$install_stage/TranSnap.app"
[[ "$(bundle_id_of "$install_stage/TranSnap.app")" == "$bundle_id" ]] || {
  echo "归档包含其他应用，停止安装。" >&2
  exit 1
}
if [[ "$build_mode" == archive ]]; then
  echo "构建输入未变，已重新验签：$PWD/$archive"
  [[ "$package_only" == 0 ]] || exit 0
  prepare_ocr "$install_stage/TranSnap.app"
fi

if [[ -n "$ocr_pid" ]] && ! wait "$ocr_pid"; then
  echo "本机文字识别准备未完成，应用启动后会重试。"
fi
ocr_pid=""
quit_running_apps
replace_installed_app
remove_existing_copies
"$lsregister" -f "$target"
echo "已安装：$target"
open -R "$target"
