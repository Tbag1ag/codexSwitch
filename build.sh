#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
umask 077
out=$(mktemp -d "${TMPDIR:-/tmp}/codexSwitch.XXXXXXXX")
app="$out/codexSwitch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swift_args=(-swift-version 5 -module-cache-path "$out/modules")
binary="$app/Contents/MacOS/codexSwitch"
compile() {
  swiftc "${swift_args[@]}" -target "$1-apple-macosx14.0" -O src/{main,Panel,Island,QuotaMode}.swift -o "$2"
}
if [[ "${1:-}" == --universal ]]; then
  compile arm64 "$out/arm64"
  compile x86_64 "$out/x86_64"
  lipo -create "$out/arm64" "$out/x86_64" -output "$binary"
  for arch in arm64 x86_64; do lipo "$binary" -verify_arch "$arch"; done
else
  compile "$(uname -m)" "$binary"
fi
swiftc "${swift_args[@]}" src/icon.swift -o "$out/icon"
"$out/icon" "$out/AppIcon.iconset"
iconutil -c icns "$out/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
export COPYFILE_DISABLE=1
cp src/Info.plist "$app/Contents/"
cp src/{engine,usage,backend,sync,verify,pins,layout_capture,layout_editor,layout_mirror,layout_move,layout_order,layout_plan}.rb src/quit.applescript "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist" >/dev/null
chmod -R u+rwX,go+rX "$app"
if [[ -n "${CODE_SIGN_IDENTITY:-}" && "$CODE_SIGN_IDENTITY" != "-" ]]; then
  codesign --force --sign "$CODE_SIGN_IDENTITY" --options runtime --timestamp "$app"
else
  codesign --force --sign - --options runtime --timestamp=none "$app"
fi
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
