#!/bin/bash
# Build both native apps against a single universal core.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="${SINGBAR_DIST:-$PWD/build/dist}"
: "${SINGBOX_BIN:?Provide the universal sing-box binary}"
for arch in arm64 x86_64; do
    lipo "$SINGBOX_BIN" -verify_arch "$arch"
    SINGBAR_BUILD="$out/$arch" SINGBAR_ARCH="$arch" bash tools/build.sh
done
