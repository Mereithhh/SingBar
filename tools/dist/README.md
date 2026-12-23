# Universal macOS distribution

The public DMG uses an ad hoc signature. Developer ID signing requires an Apple Developer Program membership and a local signing identity. Adding distribution tools to the repository does not change existing downloads.

## Build both architectures

Build in a clean checkout on macOS with Xcode Command Line Tools, Go 1.26.12 and Python 3. The deployment target is macOS 14. Use a fresh output directory for each release. These commands use the repository root as the working directory.

```sh
export SINGBAR_DIST="$PWD/build/dist"
python3 -m venv build/packaging
. build/packaging/bin/activate
python3 -m pip install dmgbuild==2.0.0 ds-store==1.3.4 mac-alias==2.2.4
bash tools/dist/build-core.sh
export SINGBOX_BIN="$SINGBAR_DIST/SingBarCore"
bash tools/dist/compile.sh
```

The core script checks the pinned archive digest, uses Go’s build overlay to add incremental connection statistics to the authenticated controller and builds SingBarCore for both architectures and collects the corresponding Go module archives and notices. To rebuild just the engine without a network connection, unpack the release's `SingBar-core-source.zip`, enter `SingBar-core-source` and run `bash build-core.sh` with the specified Go toolchain installed.

### How monitoring works

The upstream archive stays intact. The build checks its SHA-256 and fails if the three replacement sites in `overlay.py` drift. The overlay identifies the executable as SingBarCore and wraps the authenticated connection handler. It leaves routing, transport, DNS and packet accounting unchanged. The Go tests run before packaging. The corresponding source ZIP contains the overlay, tests, pinned archive and module archives. Building the client from source against an ordinary compatible sing-box is still supported.

SingBar requests `GET /connections?singbar=1` from the existing loopback controller. The first response is a full snapshot. For subsequent requests the client echoes `X-SingBar-Next` in the `since` query parameter. A matching `X-SingBar-Base` indicates a delta with the additions, IDs to remove, absolute byte counters that changed and the latest aggregate totals. Every request uses the usual authorization header. A cursor grants no access. Standard clients and WebSocket requests use the upstream handler.

The server keeps one bounded index per controller. Beyond 8,192 active trackers it uses upstream snapshots. Concurrent readers, restarts, attribution requests and a lost response can trigger a fresh snapshot. On an inconsistent delta the client requests an ordinary full snapshot. The controller has no background timer. A flow that starts and ends entirely between two samples can contribute to totals without appearing in the table.

## Package for local testing

Leave both signing variables unset. This path creates an ad hoc signature, without contacting the Apple notary service.

```sh
bash tools/dist/package.sh
export RESULT="$SINGBAR_DIST"
```

## Package for Developer ID distribution

After compilation, choose this path for public distribution once credentials are available. Use a trusted checkout. Install the **Developer ID Application** certificate and its private key in the local keychain. List valid signing identities and create a notary profile once using Apple's interactive prompts. Keep credentials out of the repository, command history and logs.

```sh
security find-identity -v -p codesigning
xcrun notarytool store-credentials SingBar
```

Use the 40-character fingerprint printed next to the desired identity. The profile name refers to a keychain entry, not a password. The following command uploads the signed disk image to Apple for notarization.

```sh
export SINGBAR_SIGN_IDENTITY='<40 hex digits>'
export SINGBAR_NOTARY_PROFILE=SingBar
bash tools/dist/package.sh --notarize
export RESULT="$SINGBAR_DIST/notarized"
```

The script signs all three helpers and the app with hardened runtime and secure timestamps. It checks both architectures, signs the DMG and submits only that outer container. It requires an accepted result, attaches and validates the ticket, verifies the image and checks Gatekeeper on the DMG and copied app. See [Apple's distribution guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution).

If any step fails, stop. Never publish a file from a `pack.*` staging directory. A timeout can leave a submission in progress. Check the status and inspect an unsuccessful submission using the ID shown in the history.

```sh
xcrun notarytool history --keychain-profile SingBar
xcrun notarytool log '<submission ID>' --keychain-profile SingBar
```

## Verify the result

Use the result directory from the chosen path only after a successful exit. Both paths mount the image read-only and check the mounted and copied apps, deployment targets, dynamic library paths, resources and signatures. The offline unit tests exercise error handling without an Apple account. They cannot establish notarization.

Run the loopback suite on the copied app using free ports 17897 and 19098.

```sh
export SINGBAR_BUILD="$(cat "$RESULT/stage.txt")/copied"
export SINGBAR_TMP="$(mktemp -d "$SINGBAR_DIST/test.XXXXXXXX")"
export SINGBOX_BIN="$SINGBAR_BUILD/SingBar.app/Contents/Helpers/SingBarCore"
python3 -B Tests/distribution.py
/usr/bin/ruby --disable-gems Tests/rules.rb
/usr/bin/ruby --disable-gems Tests/portable.rb
/usr/bin/ruby --disable-gems Tests/clash_sets.rb
python3 -B Tests/clash_sets.py
python3 -B Tests/installer.py
python3 -B Tests/datagrams.py
SINGBAR_EXPECT_INCREMENTAL=1 python3 -B Tests/monitor.py
SINGBAR_EXPECT_INCREMENTAL=1 bash Tests/replay.sh "$SINGBAR_BUILD/SingBar.app"
shasum -a 256 "$RESULT/SingBar-macOS.dmg"
```

Before announcing a notarized release, test a browser download on a clean Mac. Drag the app into Applications, eject the image, launch the app and exercise the bundled core. Do not clear quarantine attributes. Distribute the final DMG with the same revision's client source, matching core source archive, and SHA-256 checksums. Keep notices and both licenses in the bundle.
