#!/bin/bash
# Can also run inside the unpacked core source archive, with no network.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${SINGBAR_DIST:-$PWD/build/dist}"
version=1.14.9
export GOTOOLCHAIN=go1.26.12
export CGO_ENABLED=1 GOOS=darwin MACOSX_DEPLOYMENT_TARGET=14.0
tags=with_clash_api,with_gvisor,with_quic,with_utls
flags="-s -w -buildid= -X github.com/sagernet/sing-box/constant.Version=$version"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
if [[ -f "$here/core.tar.gz" ]]; then
    cp "$here/core.tar.gz" "$out/core.tar.gz"
    export GOPROXY="file://$here/proxy"
else
    curl -fLsS --retry 2 "https://codeload.github.com/SagerNet/sing-box/tar.gz/refs/tags/v$version" -o "$out/core.tar.gz"
fi
cd "$out"
echo "0ab5b568826632ee4e38354b269bf30d6737ac20639c48da03d4bc8c191beef3  core.tar.gz" | shasum -a 256 -c -
tar xzf core.tar.gz
cd "sing-box-$version"
go version
python3 "$here/overlay.py" "$out/overlay"
overlay="$out/overlay/overlay.json"
go test -mod=readonly -trimpath -overlay "$overlay" -tags "$tags" -run '^TestSingBar' ./experimental/clashapi
for arch in arm64 amd64; do
    export GOARCH=$arch
    go build -mod=readonly -buildvcs=false -trimpath -overlay "$overlay" -tags "$tags" -ldflags "$flags" -o "$out/SingBarCore-$arch" ./cmd/sing-box
    go list -mod=readonly -deps -overlay "$overlay" -tags "$tags" -f '{{if .Module}}{{if not .Module.Main}}{{.Module.Path}}@{{.Module.Version}}{{end}}{{end}}' ./cmd/sing-box > "$out/list-$arch"
done
lipo -create "$out/SingBarCore-arm64" "$out/SingBarCore-amd64" -output "$out/SingBarCore"
codesign --force --sign - "$out/SingBarCore"
cp LICENSE "$out/sing-box-LICENSE"
if [[ ! -f "$here/core.tar.gz" ]]; then
    LC_ALL=C sort -u "$out/list-arm64" "$out/list-amd64" | grep . | xargs go mod download -json > "$out/modules.json"
    python3 "$here/sources.py" "$out"
fi
