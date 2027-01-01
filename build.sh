#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
umask 077
out=$(mktemp -d "${TMPDIR:-/tmp}/codexSwitch.XXXXXXXX")
app="$out/codexSwitch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swift_args=(-swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$out/modules")
swiftc "${swift_args[@]}" -O src/{main,Panel,Island,QuotaMode}.swift -o "$app/Contents/MacOS/codexSwitch"
swiftc "${swift_args[@]}" src/icon.swift -o "$out/icon"
"$out/icon" "$out/AppIcon.iconset"
iconutil -c icns "$out/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
export COPYFILE_DISABLE=1
cp src/Info.plist "$app/Contents/"
cp src/{engine,usage,backend,sync,verify,pins,layout_capture,layout_editor,layout_mirror,layout_move,layout_order,layout_plan}.rb src/quit.applescript "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist" >/dev/null
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
