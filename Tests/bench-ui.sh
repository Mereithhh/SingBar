#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="${SINGBAR_TMP:-$PWD/build/tests}"
mkdir -p "$tmp"
root="$PWD"
flags=()
fixture=()
options=()
live=0
source=Tests/MonitorBench.swift
for flag in "$@"; do
    case "$flag" in
        --baseline)
            root="$tmp/reference-1.7.1"
            mkdir -p "$root"
            git archive v1.7.1 Sources Helper | tar -x -C "$root"
            flags+=(-D LEGACY_TABLE)
            ;;
        --baseline-1.9.1|--baseline-1.10.0|--baseline-1.13.0|--baseline-1.15.0|--baseline-1.18.0|--baseline-1.22.0|--baseline-1.25.0|--baseline-1.26.0)
            version="${flag#--baseline-}"
            if [[ "$version" == 1.22.0 ]]; then flags+=(-D LEGACY_COUNTERS); fi
            root="$tmp/reference-$version"
            mkdir -p "$root"
            git archive "v$version" Sources Helper | tar -x -C "$root"
            ;;
        --core) fixture+=(--core) ;;
        --lookup) options+=(--lookup); fixture+=(--lookup) ;;
        --varied) fixture+=(--varied) ;;
        --live) flags+=(-D RENDER); live=1 ;;
        --idle) source=Tests/IdleBench.swift; live=2 ;;
        --activity) source=Tests/ActivityBench.swift; live=3 ;;
        --render) flags+=(-D RENDER) ;;
        *) echo "usage: $0 [--baseline | --baseline-1.9.1 | --baseline-1.10.0 | --baseline-1.13.0 | --baseline-1.15.0 | --baseline-1.18.0 | --baseline-1.22.0 | --baseline-1.25.0 | --baseline-1.26.0] [--core] [--lookup] [--varied] [--render | --live | --idle | --activity]" >&2; exit 2 ;;
    esac
done
files=()
if [[ -f "$root/Helper/SplitDNS.swift" ]]; then files+=("$root/Helper/SplitDNS.swift"); fi
if [[ ! -f "$root/Sources/LiveSample.swift" ]]; then flags+=(-D LEGACY_LIVE); fi
for f in "$root"/Sources/*.swift; do
    [[ "$f" == */App.swift || "$f" == */Migration.swift ]] || files+=("$f")
done
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -parse-as-library -O -whole-module-optimization \
  ${flags[@]+"${flags[@]}"} "$root/Helper/Gate.swift" "${files[@]}" "$source" -o "$tmp/monitor"
if [[ $live == 3 ]]; then exec "$tmp/monitor"; fi
fixtures="$(mktemp -d "$tmp/frames.XXXXXXXX")"
trap 'rm -rf "$fixtures"' EXIT
if [[ $live == 2 ]]; then
    default="0 512"
    if [[ "${SINGBAR_ACTIVE:-0}" != 0 ]]; then default=512; fi
    for count in ${ROWS:-$default}; do
        ROWS="$count" python3 -B Tests/live_bench.py "$tmp/monitor" "$fixtures" --idle
    done
    exit 0
fi
if [[ $live == 1 ]]; then
    python3 -B Tests/live_bench.py "$tmp/monitor" "$fixtures"
    exit 0
fi
"$tmp/monitor" "$fixtures" --prepare ${fixture[@]+"${fixture[@]}"}
/usr/bin/time -l "$tmp/monitor" "$fixtures" ${options[@]+"${options[@]}"}
