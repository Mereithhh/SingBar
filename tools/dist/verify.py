"""Check the actual Mach-O files, including both slices of nested executables."""
import os, plistlib, re, subprocess as sp, sys
from pathlib import Path

if not __debug__:
    raise SystemExit("Distribution checks require Python assertions. Disable PYTHONOPTIMIZE.")

app = Path(sys.argv[1])
contents = app / "Contents"
def read(*args):
    return sp.check_output(args, text=True)

sp.run(["codesign","--verify","--deep","--strict","--all-architectures",app],check=True)
plist = plistlib.loads((contents / "Info.plist").read_bytes())
assert plist["CFBundleIdentifier"] == "com.mereith.SingBar"
assert plist["LSMinimumSystemVersion"] == "14.0"
for file in app.rglob("*"):
    assert not file.is_symlink(), file
    assert file.stat().st_mode & (5 if file.is_dir() else 4) == (5 if file.is_dir() else 4), file
    if file.is_file():
        assert file.suffix not in (".json",".srs",".yml",".yaml",".log")
        data = file.read_bytes()
        assert os.fsencode(Path.home()) + b"/" not in data, file
for name in ("LICENSE","sing-box-LICENSE","ThirdPartyNotices.txt","sync.rb","node_links.rb","portable.rb","rule_files.rb","clash_sets.rb"):
    assert (contents / "Resources" / name).stat().st_size > 100
for name in ("MacOS/SingBar", "Helpers/SingTunnel", "Helpers/SingWatch", "Helpers/SingBarCore"):
    binary = contents / name
    assert binary.stat().st_mode & 0o111 == 0o111
    assert set(read("lipo","-archs",binary).split()) == {"arm64","x86_64"}
    for arch in ["arm64","x86_64"]:
        meta = read("otool","-arch",arch,"-l",binary)
        assert re.search(r"minos 14\.0\b",meta), name
        for dep in read("otool","-arch",arch,"-L",binary).splitlines()[1:]:
            assert dep.strip().startswith(("/System/Library/","/usr/lib/","@rpath/libswift")), dep
    print(name, "arm64 + x86_64, macOS 14.0, system libraries")
print("SingBar",plist["CFBundleShortVersionString"],"distribution bundle OK")
