#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="${SINGBAR_TMP:-$PWD/build/tests}"
app="${1:-${SINGBAR_BUILD:-$PWD/build}/SingBar.app}"
mkdir -p "$tmp"
dir="$(mktemp -d "$tmp/launch.XXXXXXXX")"
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/old"
git archive v1.11.0 Sources Helper | tar -x -C "$dir/old"
compile() {
    local root="$1" name="$2" f
    local files=()
    if [[ -f "$root/Helper/SplitDNS.swift" ]]; then files+=("$root/Helper/SplitDNS.swift"); fi
    for f in "$root"/Sources/*.swift; do
        [[ "$f" == */App.swift || "$f" == */Migration.swift ]] || files+=("$f")
    done
    xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -O -whole-module-optimization -parse-as-library \
        "$root/Helper/Gate.swift" "${files[@]}" Tests/StartupBench.swift -o "$dir/$name"
}
compile "$dir/old" previous
compile "$PWD" current
"$dir/current" "$dir" "$app" prepare
for build in previous current current previous previous current current previous; do
    "$dir/$build" "$dir" "$app" "$build"
done
