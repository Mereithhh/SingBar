#!/bin/bash
# The Homebrew bottle is not available for every macOS architecture.
set -euo pipefail
version=1.14.9
case "$(uname -m)" in
    x86_64)
        arch=amd64
        digest=fd04b6a862e146e63d0669d2f94d390e128023a6a0290f25a16f243457d1a4c6 ;;
    arm64)
        arch=arm64
        digest=eabde74438348b7e4566515eb76a7b575578fd38578189ecbd98586e50c462b5 ;;
    *) echo "Unsupported macOS architecture" >&2; exit 1 ;;
esac
base="sing-box-$version-darwin-$arch"
dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/singbar-core.XXXXXXXX")
cd "$dir"
curl -q -fLsS --retry 3 --max-time 90 \
  "https://github.com/SagerNet/sing-box/releases/download/v$version/$base.tar.gz" -o core.tar.gz
echo "$digest  core.tar.gz" | shasum -a 256 -c - >&2
tar -xzf core.tar.gz "$base/sing-box"
test -x "$base/sing-box"
printf '%s\n' "$dir/$base/sing-box"
