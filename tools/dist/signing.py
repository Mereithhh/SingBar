"""Developer ID distribution. Credentials stay in the macOS keychain."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys


HELPERS = ("SingTunnel", "SingWatch", "SingBarCore")
ARCHES = ("arm64", "x86_64")


def run(*args):
    subprocess.run(args, check=True)


def read(*args, stderr=None):
    return subprocess.check_output(args, text=True, stderr=stderr)


def credentials():
    identity = os.environ.get("SINGBAR_SIGN_IDENTITY", "").upper()
    profile = os.environ.get("SINGBAR_NOTARY_PROFILE", "")
    if not re.fullmatch("[A-F0-9]{40}", identity):
        raise SystemExit("Set SINGBAR_SIGN_IDENTITY to a Developer ID Application certificate fingerprint (40 hex digits).")
    if not profile.strip() or profile.startswith("-") or not profile.isprintable():
        raise SystemExit("Set SINGBAR_NOTARY_PROFILE to the notarytool keychain profile name.")
    identities = read("/usr/bin/security", "find-identity", "-v", "-p", "codesigning")
    match = re.search(r'^\s*\d+\)\s+' + identity +
                      r'\s+"Developer ID Application: [^"\n]+ \(([A-Z0-9]{10})\)"\s*$',
                      identities, re.MULTILINE)
    if not match:
        raise SystemExit("No matching valid Developer ID Application identity in the keychain.")
    return identity, profile, match.group(1)


def verify_signer(path, team, arch=None):
    args = ["--arch", arch] if arch else []
    details = read("/usr/bin/codesign", "--display", "--verbose=4", *args, path,
                   stderr=subprocess.STDOUT)
    lines = details.splitlines()
    if (f"TeamIdentifier={team}" not in lines or
            not any(line.startswith("Authority=Developer ID Application: ") for line in lines) or
            not re.search(r"^Timestamp=.*[0-9]", details, re.MULTILINE)):
        raise SystemExit(f"Missing Developer ID, expected team or secure timestamp on {path.name}")
    if arch and not re.search(r"^CodeDirectory .*flags=\S*\bruntime\b", details, re.MULTILINE):
        raise SystemExit(f"Missing hardened runtime on {path.name} ({arch})")


def executables(app):
    helpers = app / "Contents/Helpers"
    main = app / "Contents/MacOS/SingBar"
    if (app.is_symlink() or any(file.is_symlink() for file in app.rglob("*")) or
            not main.is_file() or list(main.parent.iterdir()) != [main] or
            {file.name for file in helpers.iterdir()} != set(HELPERS) or
            any(not (helpers / name).is_file() for name in HELPERS)):
        raise SystemExit("Unexpected app structure or nested executable.")
    return [helpers / name for name in HELPERS] + [app]


def verify_app(app, team):
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", "--all-architectures", app)
    for target in executables(app):
        for arch in ARCHES:
            verify_signer(target, team, arch)


def sign_app(app, identity, team):
    # Sign inside out. --deep is only for verification.
    for target in executables(app):
        run("/usr/bin/codesign", "--force", "--timestamp", "--options", "runtime",
            "--sign", identity, target)
    verify_app(app, team)


def notarize(dmg, identity, profile, team):
    run("/usr/bin/codesign", "--force", "--timestamp", "--identifier",
        "com.mereith.SingBar.dmg", "--sign", identity, dmg)
    verify_signer(dmg, team)
    result = json.loads(read("/usr/bin/xcrun", "notarytool", "submit", dmg,
                             "--keychain-profile", profile, "--wait", "--timeout", "30m",
                             "--output-format", "json"))
    if result.get("status") != "Accepted":
        raise SystemExit(f"Apple did not accept this DMG. Check notarytool log for {result.get('id', 'the submission')}.")
    run("/usr/bin/xcrun", "stapler", "staple", dmg)
    run("/usr/bin/xcrun", "stapler", "validate", dmg)
    run("/usr/bin/codesign", "--verify", "--strict", dmg)
    run("/usr/sbin/spctl", "--assess", "--type", "open", "--context", "context:primary-signature",
        "--verbose=2", dmg)


def main():
    command = sys.argv[1:]
    identity, profile, team = credentials()
    if command == ["check"]:
        return
    if len(command) != 2:
        raise SystemExit("Use bash tools/dist/package.sh --notarize")
    path = Path(command[1])
    if command[0] == "sign-app":
        sign_app(path, identity, team)
    elif command[0] == "notarize":
        notarize(path, identity, profile, team)
    elif command[0] == "assess":
        verify_app(path, team)
        run("/usr/sbin/spctl", "--assess", "--type", "execute", "--verbose=2", path)
    else:
        raise SystemExit("Unknown distribution step")


if __name__ == "__main__":
    main()
