#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out="${SINGBAR_DIST:-$PWD/build/dist}"
out="$(cd "$out" && pwd)"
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
for helper in "$app/Contents/Helpers/"*; do
    codesign --force --sign - "$helper"
done
codesign --force --sign - "$app"
python3 tools/dist/verify.py "$app"
xcrun swift tools/dist/Artwork.swift "$dest"
dmgbuild -s tools/dist/layout.py -D stage="$dest" "SingBar" "$dest/SingBar-macOS.dmg"
hdiutil verify "$dest/SingBar-macOS.dmg"
mkdir "$dest/mounted" "$dest/copied"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$dest/mounted" "$dest/SingBar-macOS.dmg"
trap 'hdiutil detach "$dest/mounted"' EXIT
test "$(readlink "$dest/mounted/Applications")" = /Applications
python3 tools/dist/verify.py "$dest/mounted/SingBar.app"
ditto "$dest/mounted/SingBar.app" "$dest/copied/SingBar.app"
python3 tools/dist/verify.py "$dest/copied/SingBar.app"
hdiutil detach "$dest/mounted"
trap - EXIT
mv "$dest/SingBar-macOS.dmg" "$out/SingBar-macOS.dmg"
echo "$dest" > "$out/stage.txt"
echo "$out/SingBar-macOS.dmg"
