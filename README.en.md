# SingBar

**Which app is downloading, which route did it take, and did the switch work?** Follow a spike on your Mac from the live chart to a connection, then verify the next request.

[简体中文](README.md) · [Latest source release](https://github.com/Mereithhh/SingBar/releases/latest) · [Measurements](docs/measurements.md) · [Discussion](https://github.com/Mereithhh/SingBar/discussions/1) · [Issues](https://github.com/Mereithhh/SingBar/issues)

[![macOS build and loopback tests](https://github.com/Mereithhh/SingBar/actions/workflows/mac.yml/badge.svg?branch=main)](https://github.com/Mereithhh/SingBar/actions/workflows/mac.yml)

![Live chart, per-exit totals and active downloads with synthetic data](docs/overview.png)

SingBar is an independent SwiftUI and AppKit menu bar client for macOS, powered by [sing-box](https://github.com/SagerNet/sing-box). The interface is in Simplified Chinese. Bring your own subscription or nodes. All screenshots use synthetic traffic.

## Build and try it

This release ships source. The app is built and signed ad hoc on your Mac. There is no Developer ID signed or notarized download. Requires macOS 14+, recent Xcode Command Line Tools, and [Homebrew](https://brew.sh/). Tested on Apple silicon.

```sh
brew install sing-box
git clone --depth 1 --branch v1.8.0 https://github.com/Mereithhh/SingBar.git
make -C SingBar install
```

The build copies your installed [sing-box executable](https://formulae.brew.sh/formula/sing-box) with Clash API and gVisor support. The installer opens `~/Applications/SingBar.app`. Disconnect before updating.

1. Try **查看示例** for an interactive demo with no network changes. Drag the timeline, inspect a connection, switch its group and undo.
2. Open **订阅与设置** to add a public HTTPS URL, paste text or import a UTF-8 file.
3. Pick **仅本机端口** for a local HTTP or SOCKS5 proxy on `127.0.0.1:7897`, then click **连接**. Configure the application you want to proxy.
4. For system routing, disconnect and quit other tunnel clients first. **整机 TUN** installs an on-demand helper with administrator consent. Routine reconnects reuse it. Upgrading, repairing or removing it requires approval.

## Follow a request

![Live rates, an active connection and its routing decision](docs/flows.png)

Open **连接与分流** to see live upload and download rates, sorted by download speed. A dash means there is no valid interval yet. `0 B/s` means the connection was idle. Select **累计** for totals. Direct routes are identified by type even if their names are customized.

Select an exit on the overview to filter connections, or scrub back up to 15 minutes. After changing a group, open a new connection from the same app to the same destination within 30 seconds. Existing connections may keep their previous exit. When the original app is known, verification requires a matching app name. Otherwise SingBar only confirms the destination's route. You can undo the change.

The chart uses network interface counters when disconnected and core traffic when connected. Very short flows may fall between samples. The app pauses sampling when the window is minimized or occluded, and discards the in-memory timeline when the window closes.

## Import boundaries

SingBar converts supported inputs locally. Each source has separate preferences and a previous version for rollback. The selected remote source refreshes every 12 hours by default. Server-provided intervals, usage and expiry are supported. Switch sources while disconnected.

- Plain or Base64 lists of common Shadowsocks, VLESS, VMess, Trojan, TUIC and Hysteria2 links.
- Clash YAML with inline nodes, basic selectors, automatic groups, ordered fallback and common domain, port, network and IP rules.
- A subset of sing-box JSON outbounds and routing. SingBar supplies its own listeners, controller, system DNS and probe target.
- Up to 2 MiB and 500 nodes per profile. HTTPS subscription URLs must be public and serve the response directly.

For compatible remote Clash profiles with ordered fallback and geographic or logical rules, auto mode requests matching sing-box JSON from the same host, port and path. Both responses must pass consistency checks. This extra request does not apply to pasted profiles or local files.

Remote proxy providers, arbitrary plugins, custom DNS, YAML aliases and disabled certificate verification are outside the generic importer's scope. Some vendor-specific fields are ignored. Check behavior before migrating. **仅节点** explicitly drops original groups, rules and DNS, bypasses private IPs and sends other traffic to the selected node.

Credentials are stored in plaintext in a user-private directory. See [security notes](SECURITY.md). Remove the helper via **订阅与设置 → 整机服务 → 卸载** before deleting the app.

## Contribute

`make test` runs local conversion, loopback relay and live chart tests with Python 3. No subscription or elevation is required. Keep ports 17897 and 19098 free. Use `make preview` for synthetic screenshots and `make bench` for the UI data pipeline benchmark.

Copyright © 2026 Mereithhh and SingBar contributors. [GNU GPL version 3 or later](LICENSE), without warranty. SingBar is independent of SagerNet. The separately installed engine has its own [license and naming terms](https://github.com/SagerNet/sing-box/blob/testing/LICENSE).
