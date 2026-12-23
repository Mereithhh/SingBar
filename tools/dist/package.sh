#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
signed=false
if [[ $# == 1 && $1 == --notarize ]]; then
    python3 -B tools/dist/signing.py check
    signed=true
elif [[ $# != 0 || -n ${SINGBAR_SIGN_IDENTITY+x} || -n ${SINGBAR_NOTARY_PROFILE+x} ]]; then
    echo "Use --notarize for Developer ID distribution, or unset both signing variables for a local build." >&2
    exit 1
else
    echo "Local build only. This DMG will not be notarized." >&2
fi
out="${SINGBAR_DIST:-$PWD/build/dist}"
out="$(cd "$out" && pwd)"
result="$out"
if $signed; then
    result="$out/notarized"
    if [[ -e "$result" || -L "$result" ]]; then
        echo "Use a fresh distribution directory. A notarized output path already exists." >&2
        exit 1
    fi
fi
dest="$(mktemp -d "$out/pack.XXXXXXXX")"
app="$dest/SingBar.app"
cp -R "$out/arm64/SingBar.app" "$app"
for file in MacOS/SingBar Helpers/SingWatch Helpers/SingTunnel; do
    lipo -create "$out/arm64/SingBar.app/Contents/$file" "$out/x86_64/SingBar.app/Contents/$file" -output "$app/Contents/$file"
done
cp "$out/sing-box-LICENSE" "$out/ThirdPartyNotices.txt" "$app/Contents/Resources/"
find "$app" -type d -exec chmod 755 {} +
find "$app" -type f -exec chmod 644 {} +
chmod 755 "$app/Contents/MacOS/SingBar" "$app/Contents/Helpers/"*
if $signed; then
    python3 -B tools/dist/signing.py sign-app "$app"
else
    for helper in "$app/Contents/Helpers/"*; do
        codesign --force --sign - "$helper"
    done
    codesign --force --sign - "$app"
fi
python3 tools/dist/verify.py "$app"
xcrun swift tools/dist/Artwork.swift "$dest"
dmgbuild -s tools/dist/layout.py -D stage="$dest" "SingBar" "$dest/SingBar-macOS.dmg"
if $signed; then
    python3 -B tools/dist/signing.py notarize "$dest/SingBar-macOS.dmg"
fi
hdiutil verify "$dest/SingBar-macOS.dmg"
mkdir "$dest/mounted" "$dest/copied"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$dest/mounted" "$dest/SingBar-macOS.dmg"
trap 'hdiutil detach "$dest/mounted"' EXIT
test "$(readlink "$dest/mounted/Applications")" = /Applications
python3 tools/dist/verify.py "$dest/mounted/SingBar.app"
ditto "$dest/mounted/SingBar.app" "$dest/copied/SingBar.app"
python3 tools/dist/verify.py "$dest/copied/SingBar.app"
if $signed; then
    python3 -B tools/dist/signing.py assess "$dest/copied/SingBar.app"
fi
hdiutil detach "$dest/mounted"
trap - EXIT
if $signed; then mkdir "$result"; fi
echo "$dest" > "$result/stage.txt"
mv "$dest/SingBar-macOS.dmg" "$result/SingBar-macOS.dmg"
echo "$result/SingBar-macOS.dmg"
