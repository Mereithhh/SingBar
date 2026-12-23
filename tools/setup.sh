#!/bin/bash
# Build on this Mac. Only the setup target may install a missing dependency.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]] || (( $(sw_vers -productVersion | cut -d. -f1) < 14 )); then
    echo "SingBar requires macOS 14 or later." >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null || ! xcrun --find python3 >/dev/null; then
    echo "Install Xcode Command Line Tools with xcode-select --install, then retry." >&2
    exit 1
fi
if ! /usr/bin/ruby --disable-gems -e 'require "yaml"; require "net/http"' >/dev/null; then
    echo "The system Ruby with YAML and Net::HTTP is required for local conversion." >&2
    exit 1
fi
if [[ -z "${SINGBOX_BIN:-}" ]]; then
    export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
    if ! command -v sing-box >/dev/null; then
        if ! command -v brew >/dev/null; then
            echo "Install Homebrew from https://brew.sh or provide SINGBOX_BIN." >&2
            exit 1
        fi
        echo "Installing the missing sing-box dependency using Homebrew…"
        brew install sing-box
        SINGBOX_BIN="$(brew --prefix sing-box)/bin/sing-box"
        export SINGBOX_BIN
    fi
fi
bash tools/build.sh
exec bash tools/install.sh "${SINGBAR_BUILD:-$PWD/build}/SingBar.app" "${1:-}"
