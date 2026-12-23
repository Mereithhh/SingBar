# Universal macOS distribution

Build in a clean checkout on macOS with Xcode Command Line Tools, Go 1.26.12 and Python 3. The deployment target is macOS 14. Use a fresh output directory for each release. These commands use the repository root as the working directory.

```sh
export SINGBAR_DIST="$PWD/build/dist"
python3 -m venv build/packaging
. build/packaging/bin/activate
python3 -m pip install dmgbuild==2.0.0 ds-store==1.3.4 mac-alias==2.2.4
bash tools/dist/build-core.sh
export SINGBOX_BIN="$SINGBAR_DIST/sing-box"
bash tools/dist/compile.sh
bash tools/dist/package.sh
```

The core script checks the pinned archive digest, builds the upstream executable for both architectures and collects the corresponding Go module archives and notices. To rebuild just the engine without a network connection, unpack the release's `SingBar-core-source.zip`, enter `SingBar-core-source` and run `bash build-core.sh` with the specified Go toolchain installed.

The package script merges the binaries, signs them ad hoc, verifies the disk image, mounts it read-only and checks the mounted and copied apps. It checks both slices, deployment targets, dynamic library paths, resources and signatures. This does not confer Developer ID signing or notarization.

Run the loopback suite on the copied app using free ports 17897 and 19098.

```sh
export SINGBAR_BUILD="$(cat "$SINGBAR_DIST/stage.txt")/copied"
export SINGBAR_TMP="$(mktemp -d "$SINGBAR_DIST/test.XXXXXXXX")"
export SINGBOX_BIN="$SINGBAR_BUILD/SingBar.app/Contents/Helpers/sing-box"
/usr/bin/ruby --disable-gems Tests/rules.rb
/usr/bin/ruby --disable-gems Tests/portable.rb
python3 -B Tests/installer.py
python3 -B Tests/datagrams.py
bash Tests/replay.sh "$SINGBAR_BUILD/SingBar.app"
```

Distribute the DMG with the same revision's client source, matching core source archive, and SHA-256 checksums. Keep notices and both licenses in the bundle.
