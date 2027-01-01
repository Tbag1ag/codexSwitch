#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dir=$(mktemp -d "${TMPDIR:-/tmp}/codexSwitchTests.XXXXXXXX")
export HOME="$dir"
for t in src/*_test.rb; do /usr/bin/ruby "$t"; done
swiftc -swift-version 5 -module-cache-path "$dir/modules" src/QuotaMode.swift src/check-mode.swift -o "$dir/mode"
"$dir/mode"
osacompile -o "$dir/quit.scpt" src/quit.applescript
