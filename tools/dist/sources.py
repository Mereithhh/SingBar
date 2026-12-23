"""Collect the exact upstream code, module sources and notices, without local paths."""
from pathlib import Path
import json
import sys
import zipfile

out = Path(sys.argv[1])
raw = (out / "modules.json").read_text().lstrip()
modules = []
while raw:
    item, end = json.JSONDecoder().raw_decode(raw)
    raw = raw[end:].lstrip()
    if item.get("Error") or item.get("Replace") or not item.get("Sum"):
        raise ValueError("Unverified or replaced dependency")
    modules.append(item)
assert modules
root = "SingBar-core-source/"
notice_names = ("license", "licence", "notice", "copying", "copyright", "authors")
with zipfile.ZipFile(out / "SingBar-core-source.zip", "w", compression=zipfile.ZIP_DEFLATED) as archive, \
     (out / "ThirdPartyNotices.txt").open("w", encoding="utf-8") as notices:
    archive.write(out / "core.tar.gz", root + "core.tar.gz", compress_type=zipfile.ZIP_STORED)
    archive.write(Path(__file__).with_name("build-core.sh"), root + "build-core.sh")
    archive.write(out / "sing-box-LICENSE", root + "LICENSE")
    archive.writestr(root + "README.txt",
        "Unmodified sing-box 1.14.9 and the Go module archives for both macOS architectures.\n"
        "Use Go 1.26.12 and Xcode Command Line Tools on a Mac. From this directory run\n"
        "bash build-core.sh\n"
        "The build uses the included file proxy. Output is build/dist/sing-box.\n"
        "The SingBar source archive includes the desktop client, packaging scripts and full GPL.\n")
    notices.write("SingBar includes sing-box 1.14.9 as a separate executable.\n"
                  "Source and build scripts: https://github.com/Mereithhh/SingBar/releases\n"
                  "See sing-box-LICENSE and LICENSE for licensing terms.\n")
    for mod in modules:
        notices.write("\n" + "="*65 + "\n" + mod["Path"] + " " + mod["Version"] + "\n")
        for key in ("Info", "GoMod", "Zip"):
            file = Path(mod[key])
            name = file.as_posix().split("/cache/download/", 1)[1]
            assert "/@v/" in name and ".." not in Path(name).parts and not name.startswith("/")
            archive.write(file, root + "proxy/" + name, compress_type=zipfile.ZIP_STORED)
        folder = Path(mod["Dir"])
        files = [p for p in sorted(folder.rglob("*")) if p.is_file() and
                 p.name.lower().startswith(notice_names) and p.suffix.lower() not in (".go", ".sum")]
        if not files:
            raise ValueError("Review license for " + mod["Path"])
        for doc in files:
            text = doc.read_bytes()
            if b"\x00" in text: continue
            notices.write("\n" + str(doc.relative_to(folder)) + "\n" + text.decode("utf-8", "replace") + "\n")
    archive.write(out / "ThirdPartyNotices.txt", root + "ThirdPartyNotices.txt")
print("Modules with corresponding source and notices:", len(modules))
