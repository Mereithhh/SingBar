#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="${SINGBAR_TMP:-$PWD/build/tests}"
mkdir -p "$tmp"
xcrun swiftc -swift-version 5 -parse-as-library -O -whole-module-optimization -D LIVE \
  Helper/Gate.swift Sources/{Attribution,Dashboard,Replay,DeviceTraffic,Tunnel,Storage,Session,Policies,Traffic}.swift \
  Tests/MonitorBench.swift -o "$tmp/monitor"
"$tmp/monitor"
