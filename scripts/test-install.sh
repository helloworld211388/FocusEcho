#!/bin/bash
# Exercise both signed bundles without launching either or requesting permissions.
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$(mktemp -d)"
trap 'rm -rf "$dest"' EXIT
export SIGN_IDENTITY=-
CONFIGURATION=release ./scripts/install.sh "$dest"
release="$dest/FocusEcho.app"
for resource in index.html main.js main.css; do
    test -s "$release/Contents/Resources/UI/$resource"
done
codesign --verify --strict -R='identifier "app.shike.focus"' "$release"
# A distributable binary must not contain the builder's home directory.
if LC_ALL=C grep -aFq "$HOME/" "$release/Contents/MacOS/FocusEcho"; then
    echo "Found a local home path in the release executable" >&2
    exit 1
fi
before="$(shasum -a 256 "$release/Contents/MacOS/FocusEcho")"
CONFIGURATION=debug ./scripts/install.sh "$dest"
if [[ "$(shasum -a 256 "$release/Contents/MacOS/FocusEcho")" != "$before" ]]; then
    echo "Debug install replaced the release executable" >&2
    exit 1
fi
preview="$dest/FocusEcho Preview.app"
codesign --verify --strict -R='identifier "app.shike.focus.debug"' "$preview"
[[ "$(plutil -extract CFBundleIdentifier raw "$preview/Contents/Info.plist")" == app.shike.focus.debug ]]
echo "Release and preview have separate signed identities and installation paths."
