#!/bin/bash
# Create a read-only drag-and-drop disk image from a clean build.
set -euo pipefail
cd "$(dirname "$0")"
umask 022
version=$(plutil -extract CFBundleShortVersionString raw src/Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
out=${1:-"$PWD/build"}
mkdir -p "$out"
file="$out/codexSwitch-$version-universal.dmg"
if [[ -e "$file" ]]; then echo "Already exists: $file" >&2; exit 1; fi
stage=$(mktemp -d "${TMPDIR:-/tmp}/codexSwitchDMG.XXXXXXXX")
app=$(bash build.sh --universal)
mkdir "$stage/image"
ditto --norsrc "$app" "$stage/image/codexSwitch.app"
ln -s /Applications "$stage/image/Applications"
cp INSTALL.txt "$stage/image/安装说明.txt"
codesign --verify --deep --strict "$stage/image/codexSwitch.app"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "codexSwitch $version" \
  -srcfolder "$stage/image" "$stage/codexSwitch.dmg"
hdiutil verify -quiet "$stage/codexSwitch.dmg"
mv "$stage/codexSwitch.dmg" "$file"
chmod 644 "$file"
printf '%s\n' "$file"
