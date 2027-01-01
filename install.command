#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test -x /usr/bin/ruby || { echo "需要 macOS 自带的 Ruby";exit 1; }
xcode-select -p >/dev/null || { echo "请先运行 xcode-select --install";exit 1; }
if pgrep -x codexSwitch >/dev/null;then echo "请先退出正在运行的 codexSwitch。";exit 1;fi
app=$(bash build.sh)
dir="$HOME/Applications"
mkdir -p "$dir"
dest="$dir/codexSwitch.app"
stage=$(mktemp -d "$dir/.codexSwitch.XXXXXXXX")
ditto --norsrc "$app" "$stage/codexSwitch.app"
codesign --verify --deep --strict "$stage/codexSwitch.app"
if [[ -e "$dest" ]];then
    [[ ! -L "$dest" && "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" = io.github.codexswitch.menubar ]] || { echo "目标位置有其他应用，已停止。";exit 1; }
    mv "$dest" "$stage/previous"
fi
if ! mv "$stage/codexSwitch.app" "$dest"; then
    if [[ -d "$stage/previous" ]];then mv "$stage/previous" "$dest";fi
    exit 1
fi
echo "已安装 $dest"
open "$dest"
