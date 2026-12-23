#!/bin/bash
# Compare an actual 1.18.0 core to this release. All traffic is loopback.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SINGBAR_BASE_CORE:?Set SINGBAR_BASE_CORE to the 1.18.0 executable}"
: "${SINGBOX_BIN:?Set SINGBOX_BIN to this build of SingBarCore}"
base="$SINGBAR_BASE_CORE"
current="$SINGBOX_BIN"
root="${SINGBAR_TMP:-$PWD/build/tests}/compare"
mkdir -p "$root"
for mode in idle live; do
    SINGBAR_TMP="$root/before-$mode" SINGBOX_BIN="$base" ROWS=16 TICKS=2 \
        bash Tests/bench-ui.sh --baseline-1.18.0 "--$mode" >/dev/null
    SINGBAR_TMP="$root/after-$mode" SINGBOX_BIN="$current" ROWS=16 TICKS=2 \
        bash Tests/bench-ui.sh "--$mode" >/dev/null
done
export ROWS=512 TICKS=6
for round in 1 2 3 4; do
    order=(before after)
    if ((round % 2 == 0)); then order=(after before); fi
    for variant in "${order[@]}"; do
        export SINGBOX_BIN="$current"
        if [[ $variant == before ]]; then export SINGBOX_BIN="$base"; fi
        for mode in live idle; do
            dir="$root/$variant-$mode"
            echo "Round $round $variant $mode"
            python3 -B Tests/live_bench.py "$dir/monitor" "$dir" "--$mode" | tee "$root/$variant-$mode-$round.log"
        done
    done
done

# Repeat live draws back-to-back, without interleaving idle window tests.
mkdir -p "$root/pairs"
for round in {1..8}; do
    order=(before after)
    if ((round % 2 == 0)); then order=(after before); fi
    for variant in "${order[@]}"; do
        export SINGBOX_BIN="$current"
        if [[ $variant == before ]]; then export SINGBOX_BIN="$base"; fi
        dir="$root/$variant-live"
        echo "Live pair $round $variant"
        python3 -B Tests/live_bench.py "$dir/monitor" "$dir" | tee "$root/pairs/$variant-$round.log"
    done
done
