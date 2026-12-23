"""Build SingBarCore without editing the extracted upstream source tree."""
import json
from pathlib import Path
import sys

upstream = Path.cwd()
here = Path(__file__).resolve().parent
out = Path(sys.argv[1]).resolve()
out.mkdir(parents=True, exist_ok=True)
replacements = {}

def replace(path, original, new):
    src = upstream / path
    text = src.read_text()
    if text.count(original) != 1:
        raise SystemExit(f"Review upstream changes to {path} before building SingBarCore")
    dest = out / src.name
    dest.write_text("// Modified for SingBarCore on 2026-12-23. See monitor.go.\n" +
                    text.replace(original, new))
    replacements[str(src)] = str(dest)

replace("cmd/sing-box/cmd.go", '"sing-box",', '"SingBarCore",')
replace("cmd/sing-box/cmd_version.go", '"sing-box version "', '"SingBarCore version "')
replace("experimental/clashapi/connections.go",
        'r.Get("/", getConnections(ctx, trafficManager))',
        'r.Get("/", singBarMonitor(trafficManager, getConnections(ctx, trafficManager)))')
for name in ["monitor.go","monitor_test.go","accounting.go"]:
    package = "common/trafficcontrol" if name == "accounting.go" else "experimental/clashapi"
    path = upstream / package / name
    if path.exists():
        raise SystemExit(f"Unexpected upstream file: {name}")
    replacements[str(path)] = str(here / name)
(out / "overlay.json").write_text(json.dumps({"Replace": replacements}))
