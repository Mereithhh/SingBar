#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="${SINGBAR_TMP:-$PWD/build/tests}"
mkdir -p "$tmp"
files=()
for f in Sources/*.swift; do
    [[ "$f" == Sources/App.swift || "$f" == Sources/Migration.swift ]] || files+=("$f")
done
xcrun swiftc -swift-version 5 -whole-module-optimization -target "${SINGBAR_ARCH:-$(uname -m)}-apple-macos14.0" \
    -parse-as-library Helper/{Gate,SplitDNS}.swift "${files[@]}" Tests/{TailnetExample,ReplayTest,TrialTest,FlowTest,SnapshotTest,StartupTest,SubscriptionTest,SourceSwitchTest,SystemProxyTest,AppInstallTest,ConnectivityTest}.swift -o "$tmp/replay-test"
python3 - "$tmp/replay-test" "${1:-${SINGBAR_BUILD:-$PWD/build}/SingBar.app}" "$tmp" <<'PY'
import socketserver,subprocess,sys,tempfile,threading,time
sys.dont_write_bytecode = True
from Tests.web_fixture import fixture
class Echo(socketserver.BaseRequestHandler):
    def handle(self):
        with self.request as sock:
            sock.settimeout(15)
            while data:=sock.recv(1024):
                if data == b'\x05\x01\x00':
                    # Refuse SOCKS authentication on this non-proxy listener.
                    sock.sendall(b'\x05\xff')
                    return
                if data==b'D':
                    block=b'x' * 65536
                    for _ in range(80):
                        sock.sendall(block)
                        time.sleep(.05)  # pace the download across multiple real samples
                else:
                    sock.sendall(data)
with tempfile.TemporaryDirectory(dir=sys.argv[3],prefix='replay-') as scratch, \
     socketserver.ThreadingTCPServer(('127.0.0.1',0),Echo) as server, fixture(scratch) as exit_server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    threading.Thread(target=exit_server.serve_forever,daemon=True).start()
    subprocess.run([*sys.argv[1:3],scratch,str(server.server_address[1]),str(exit_server.server_address[1])],check=True,timeout=60)
    exit_server.shutdown()
    assert exit_server.paths == [b"/ok", b"/redirect", b"/portal"]
    server.shutdown()
PY
