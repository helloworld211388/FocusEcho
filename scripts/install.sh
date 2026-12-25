#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config="${CONFIGURATION:-release}"
destination="${1:-$HOME/Applications}"
name="FocusEcho"
identifier="$(plutil -extract CFBundleIdentifier raw scripts/Info.plist)"
case "$config" in
    release) ;;
    debug) name="FocusEcho Preview"; identifier="$identifier.debug" ;;
    *) echo "CONFIGURATION 请选择 release 或 debug" >&2; exit 2 ;;
esac
if ! command -v npm >/dev/null; then
    echo "请先安装 Node.js 和 npm 以构建桌面界面。" >&2
    exit 1
fi
(
    cd ui
    if [[ ! -x node_modules/.bin/esbuild || ! -f node_modules/.focusecho-lock ]] || ! cmp -s package-lock.json node_modules/.focusecho-lock; then
        npm ci --ignore-scripts --no-audit --no-fund --prefer-offline
        cp package-lock.json node_modules/.focusecho-lock
    fi
    npm run build
)
build_args=(-c "$config")
if [[ -n "${FOCUSECHO_ARCH:-}" ]]; then
    build_args+=(--arch "$FOCUSECHO_ARCH")
fi
swift build "${build_args[@]}"
bin="$(swift build "${build_args[@]}" --show-bin-path)"
mkdir -p "$destination"
stage="$(mktemp -d .build/focusecho.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/AppIcon.iconset"
cp "$bin/FocusEcho" "$app/Contents/MacOS/"
if [[ "$config" == release ]]; then
    # Drop debug symbols carrying absolute build paths before signing the app.
    xcrun strip -S -x "$app/Contents/MacOS/FocusEcho"
fi
mkdir -p "$app/Contents/Resources/UI"
cp .build/ui/{index.html,main.css,main.js,main.js.LEGAL.txt} "$app/Contents/Resources/UI/"
cp scripts/Info.plist "$app/Contents/"
cp LICENSE THIRD_PARTY_NOTICES.txt "$app/Contents/Resources/"
# A preview must never claim the production bundle ID, even on first launch.
if [[ "$config" == debug ]]; then
    plist="$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "$identifier" "$plist"
    plutil -replace CFBundleName -string "$name" "$plist"
    plutil -replace CFBundleDisplayName -string "$name" "$plist"
fi
swift scripts/icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
target="$destination/$name.app"
if [[ -e "$target" ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == "$identifier" ]] || exit 1
    mv "$target" "$stage/previous.app"
fi
if ! mv "$app" "$target"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$target"; fi
    exit 1
fi
echo "已安装到 $target"
