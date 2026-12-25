#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v dmgbuild >/dev/null; then
  echo "请在打包环境中安装 dmgbuild，详见开发文档。" >&2
  exit 1
fi
arch="${FOCUSECHO_ARCH:-$(uname -m)}"
out="${1:-$PWD/dist}"
mkdir -p "$out" .build
stage="$(mktemp -d "$PWD/.build/distribution.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
CONFIGURATION=release ./scripts/install.sh "$stage"
app="$stage/FocusEcho.app"
image="FocusEcho-macOS-$arch.dmg"
lipo -verify_arch "$arch" "$app/Contents/MacOS/FocusEcho"
codesign --verify --strict -R='identifier "app.shike.focus"' "$app"
dmgbuild -s scripts/dmg-settings.py -D "app=$app" -D "background=$PWD/docs/assets/installer.png" FocusEcho "$stage/$image"
hdiutil verify "$stage/$image" >/dev/null
mv "$stage/$image" "$out/$image"
(cd "$out" && shasum -a 256 "$image" > "$image.sha256")
echo "已生成 $out/$image"
