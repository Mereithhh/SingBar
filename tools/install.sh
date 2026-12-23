#!/bin/bash
# Install a checked build. Never interrupt a running proxy or overwrite an unrelated bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
src="${1:-${SINGBAR_BUILD:-$PWD/build}/SingBar.app}"
dest="$HOME/Applications/SingBar.app"
tmp="$HOME/Library/Application Support/SingBar/Backups"
mkdir -p "$HOME/Applications" "$tmp"
check_bundle() {
    test "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" = "com.mereith.SingBar"
    /usr/bin/codesign --verify --deep --strict "$1"
}
check_bundle "$src"
if [[ -e "$dest" ]]; then
    check_bundle "$dest"
    python3 - "$dest" <<'PY'
import os,sys,subprocess as sp,threading,signal,socket,time
from pathlib import Path
bundle = Path(sys.argv[1])
for port in (7897,19097):
    with socket.socket() as s:
        s.settimeout(.5)
        if s.connect_ex(('127.0.0.1',port))==0:sys.exit("代理正在运行，请先断开")
def active():
    rows=sp.check_output(["ps","-A","-o","pid=,comm="],text=True).splitlines()
    return [int(line.split(None,1)[0]) for line in rows if line.strip().endswith(' '+str(bundle/'Contents/MacOS/SingBar'))]
pids=active()
if len(pids)>1: sys.exit("请等待诊断完成")
if pids:
    for lease in (Path.home()/'Library/Application Support/SingBar').glob('run-*/lease'):
        if lease.read_text()==str(pids[0]):sys.exit("客户端仍有活动会话")
    os.kill(pids[0],signal.SIGTERM)
    cutoff=time.monotonic()+5
    while active():
        if time.monotonic()>cutoff:sys.exit("未能退出旧版")
        threading.Event().wait(.10)
PY
fi
staging="$(mktemp -d "$tmp/install-XXXXXXXX")"
/bin/cp -cR "$src" "$staging/SingBar.app" || /usr/bin/ditto "$src" "$staging/SingBar.app"
check_bundle "$staging/SingBar.app"
if [[ -d "$dest" ]]; then mv "$dest" "$staging/previous.app"; fi
if ! mv "$staging/SingBar.app" "$dest" || ! check_bundle "$dest"; then
    if [[ -d "$dest" ]]; then mv "$dest" "$staging/failed.app"; fi
    if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$dest"; fi
    exit 1
fi
if [[ "${2:-}" == --no-open ]]; then :
elif [[ "${2:-}" == --replay-demo ]]; then open "$dest" --args --replay-demo
else open "$dest"; fi
echo "$dest"
