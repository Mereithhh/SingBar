#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${SINGBAR_BUILD:-$PWD/build}"
arch="${SINGBAR_ARCH:-$(uname -m)}"
case "$arch" in arm64|x86_64) ;; *) echo "Unknown architecture" >&2; exit 1 ;; esac
app="$out/SingBar.app"
core="${SINGBOX_BIN:-$(command -v sing-box || true)}"
test -x "$core" || { echo "Install sing-box first (brew install sing-box)" >&2; exit 1; }
for feature in with_clash_api with_gvisor; do
  "$core" version | grep -q "$feature" || { echo "sing-box requires $feature" >&2; exit 1; }
done
mkdir -p "$app/Contents/"{Helpers,MacOS,Resources}
cp Info.plist "$app/Contents/"
cp LICENSE tools/{sync,rule_files,node_links,portable,clash_sets}.rb "$app/Contents/Resources/"
license="$(cd "$(dirname "$core")" && cd "$(dirname "$(readlink "$core" || echo "$core")")/.." && pwd)/LICENSE"
if [[ -r "$license" ]]; then cp "$license" "$app/Contents/Resources/sing-box-LICENSE"; fi
if [[ ! -x "$app/Contents/Helpers/SingBarCore" ]] || ! cmp -s "$core" "$app/Contents/Helpers/SingBarCore"; then
  /bin/cp -cL "$core" "$app/Contents/Helpers/SingBarCore" || /bin/cp -L "$core" "$app/Contents/Helpers/SingBarCore"
fi
rm -f "$app/Contents/Helpers/sing-box" # previous generated helper name
clang -arch "$arch" -mmacosx-version-min=14 -Wall -Wextra -Werror -Os Sources/watch.c -o "$app/Contents/Helpers/SingWatch"
clang -arch "$arch" -mmacosx-version-min=14 -Wall -Wextra -Werror -Os -c Helper/launch.c -o "$out/launch.o"
xcrun swiftc -swift-version 5 -D SINGBAR_HELPER -O -whole-module-optimization -target "$arch-apple-macos14.0" -parse-as-library -import-objc-header Helper/launch.h Helper/{Daemon,Gate,SplitDNS}.swift Sources/SystemProxy.swift "$out/launch.o" -o "$app/Contents/Helpers/SingTunnel"
xcrun swiftc -swift-version 5 -O -whole-module-optimization -target "$arch-apple-macos14.0" -parse-as-library Helper/{Gate,SplitDNS}.swift Sources/*.swift -o "$app/Contents/MacOS/SingBar"
if [[ -f tools/Icon.swift ]]; then
  xcrun swift tools/Icon.swift "$out"
  iconutil --convert icns -o "$app/Contents/Resources/SingBar.icns" "$out/SingBar.iconset"
fi
for binary in "$app/Contents/Helpers/"*; do
  codesign --verify "$binary" 2>/dev/null || codesign --force --sign - "$binary"
done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "$app"
