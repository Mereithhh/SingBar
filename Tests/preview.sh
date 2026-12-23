#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="${SINGBAR_TMP:-$PWD/build/tests}"
mkdir -p "$tmp"
files=()
for f in Sources/*.swift;do [[ "$f" == Sources/App.swift || "$f" == Sources/Migration.swift ]] || files+=("$f"); done
xcrun swiftc -swift-version 5 -whole-module-optimization -target "$(uname -m)-apple-macos14.0" -parse-as-library Helper/{Gate,SplitDNS}.swift "${files[@]}" Tests/TailnetExample.swift Tests/WindowPreview.swift -o "$tmp/preview"
"$tmp/preview" "$tmp" "${1:-${SINGBAR_BUILD:-$PWD/build}/SingBar.app}" "${2:-}"
