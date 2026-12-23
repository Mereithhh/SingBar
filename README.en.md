# SingBar

**Which app is downloading? Where did the request go?** Follow a spike on the live chart to the matching rule and exit. After switching routes, check what the next connection actually used.

## [↓ Download SingBar for Mac · Universal DMG](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-macOS.dmg)

macOS 14+ · Apple silicon and Intel · Simplified Chinese interface · [First launch and signing](#install) · [简体中文](README.md)

[15-second demo](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-demo.mp4) · [Release files and SHA-256](https://github.com/Mereithhh/SingBar/releases/latest) · [Measurements](docs/measurements.md) · [Discussion](https://github.com/Mereithhh/SingBar/discussions/1)

![Inspect a spike, switch routes and verify a new connection using synthetic data](docs/demo.gif)

SingBar is an independent SwiftUI and AppKit menu bar client powered by [sing-box](https://github.com/SagerNet/sing-box). Live monitoring starts automatically. Drag the chart to inspect the past. Bring your own subscription or try the built-in offline demo.

## Install

1. Open [SingBar-macOS.dmg](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-macOS.dmg), drag SingBar to Applications and eject the disk image. The engine is included. No Homebrew, compiler or terminal required.
2. Open SingBar from Applications. **This build is ad hoc signed. It lacks Apple Developer ID signing and notarization.** If macOS cannot verify the developer or check the app for malware, review [Apple’s guidance](https://support.apple.com/en-us/102445). Only consider Open Anyway in Privacy & Security if you trust the download. Stop if macOS reports damage or malware.

To upgrade, disconnect and quit the old version, then replace the app in its original location. Source builds normally live in `~/Applications`. Profiles are stored separately. Check the installed TUN service for updates in Settings.

![First run, with local proxy selected](docs/welcome.png)

1. Paste a public HTTPS subscription URL or use **粘贴内容** or **选择文件** to import local text. You can try **体验离线示例** without a subscription.
2. The first import defaults to **仅本机端口** for a local HTTP or SOCKS5 proxy. Point your chosen app at `127.0.0.1:7897`. For system routing, quit other tunnel clients and choose **整机 TUN**. Installing the helper requires administrator consent. Routine reconnects reuse it. Upgrading, repairing or removing it requires approval.
3. Press ⌘↩ to validate and connect. Select **仅保存** to save without connecting. Closing the window during validation cancels the pending connection. Manage additional subscriptions under **订阅与设置**.

**Will it rewrite my file?** SingBar reads the selected file and checks a converted copy in its own data directory with the bundled sing-box. Generic imports generate local listeners, a control interface and DNS settings. **仅节点** also discards original groups and rules. SingBar runs on macOS 14 or later and leaves macOS system proxy settings alone.

### Try a separate Chrome window

With Google Chrome installed, connect in local mode and choose **实时概览 → 打开临时 Chrome**. Press ⌘L in the new window to enter a URL. You can also find this action in the lower-left port menu and the menu bar panel under **…**. [See the controls](docs/local.png).

This starts a separate Incognito instance with a temporary profile and a web proxy. It uses additional resources while running. The regular browser keeps its own logins and settings. Save your work before disconnecting or reconnecting. SingBar asks the temporary instance to quit and respects Chrome's download prompts. Files you downloaded remain on disk. Chrome bypasses loopback by default and managed browsers may have their own policies.

### Why is my browser still using its usual connection?

**本机代理就绪** means the local port passed a SOCKS5 handshake. This check never contacts a remote server. Copy the HTTP or SOCKS5 endpoint from the overview or the lower-left port menu, set it in your app and make a new request.

For system routing, quit other tunnel clients, choose **改用整机 TUN…** and confirm. The local listener stays up during first-time authorization. Switching interrupts existing connections. If the tunnel fails to start, SingBar tries once to restore local mode. It only saves the new mode after a successful switch.

### Launch and connect automatically

Right-click the menu bar icon and open **订阅与设置 → 启动**, or press ⌘, in the main window. All three options are independent.

- **登录 Mac 时打开 SingBar** opens the app at login using [macOS Login Items](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp). Use **打开系统登录项** if macOS requires approval.
- **启动时仅显示菜单栏图标** skips the main window and chart sampling until you open it.
- **启动时自动连接** uses the selected local snapshot first. A local proxy still requires configuration in your chosen app. TUN requires an already installed service. No administrator prompt is requested at startup. Click the warning icon for failure details.

Selecting another subscription resets window and connection preferences for startup. Replacing a subscription, rolling it back or switching between local proxy and TUN disables automatic connection. Scheduled updates keep the setting. [View settings](docs/settings.png)

## Follow a request

![Live rates grouped by application, four Safari connections and three exits using demo data](docs/apps.png)

Choose **实时概览 → 按应用** to rank apps by live download or upload rate. Click an app to [inspect its connections](docs/related.png). This view groups identical app names, lists unidentified traffic separately, and excludes missing rates from sums. New unidentified connections can trigger a local lookup at most once every five seconds while this view is open. Very short transfers may only appear in the overall chart. Replay is per connection.

Open **连接与分流** to see live upload and download rates, sorted by download speed. A dash means there is no valid interval yet. `0 B/s` means the connection was idle. Select **累计** for totals. Direct routes are identified by type even if their names are customized.

Select a Safari connection and choose **查看相关连接 → 只看此应用** to see the combined download and upload rates for Safari. You can also filter by destination or actual exit and refine the results with search. App filters match identified names only. The rate subtotal excludes rows without a valid interval.

Select an exit on the overview to filter connections, or scrub back up to 15 minutes. After changing a group, open a new connection from the same app to the same destination within 30 seconds. Existing connections may keep their previous exit. When the original app is known, verification requires a matching app name. Otherwise SingBar only confirms the destination's route. You can undo the change.

To retry one old connection, select it in **连接与分流**, click **断开这条连接** and retry in the original app. This can interrupt downloads and other requests sharing that connection.

The chart uses network interface counters when disconnected and core traffic when connected. While connected and idle, the live chart still records zero rates about once a second. Unchanged lists can skip the refresh. [See the measurements](docs/measurements.md).

Very short flows may fall between samples. The app pauses sampling when the window is minimized or occluded, and discards the in-memory timeline when the window closes.

## Import boundaries

SingBar converts supported inputs locally. Each source has separate preferences and a previous version for rollback. The selected remote source refreshes every 12 hours by default. Server-provided intervals, usage and expiry are supported. Switch sources while disconnected.

**Mid-download?** Refreshing a subscription leaves active transfers alone. Changes to usage, expiry or refresh intervals alone keep the current and previous versions intact. If the configuration changes, open **查看更新** in the menu bar to [review the counts](docs/pending.png). Wait until your download finishes, then choose **应用并重连…** or let the next connection pick up the change. Reconnecting interrupts existing connections. If the new engine fails to start through this button, SingBar tries once to reconnect with the prior configuration. Successful startup does not verify internet access through every node.

- Plain or Base64 lists of common Shadowsocks, VLESS, VMess, Trojan, TUIC and Hysteria2 links.
- Clash YAML with inline nodes, basic selectors, automatic groups, ordered fallback and common domain, port, network and IP rules.
- A subset of sing-box JSON outbounds and routing. SingBar supplies its own listeners, controller, system DNS and probe target.
- Up to 2 MiB and 500 nodes per profile. HTTPS subscription URLs must be public and serve the response directly.

For compatible remote Clash profiles with ordered fallback and geographic or logical rules, auto mode requests matching sing-box JSON from the same host, port and path. The app compares protocols, credentials, TLS, transports, group membership and routing conditions. Mismatches fail the import or refresh. This extra request does not apply to pasted profiles or local files.

Generic imports preserve supported URL test tolerances and intervals, with intervals bounded to 60 seconds through 24 hours. They use `www.gstatic.com/generate_204` and flag replacement of a custom probe URL. Generic native groups requiring interruption of existing connections are rejected.

Remote proxy providers, arbitrary plugins, custom DNS, YAML aliases and disabled certificate verification are outside the generic importer's scope. Some vendor-specific fields are ignored. Check behavior before migrating. **仅节点** explicitly drops original groups, rules and DNS, bypasses private IPs and sends other traffic to the selected node.

Credentials are stored in plaintext in a user-private directory. See [security notes](SECURITY.md). Before deleting the app, disconnect, turn off any login and automatic connection options, and remove the helper via **订阅与设置 → 整机服务 → 卸载**.

## Contribute

With recent Xcode Command Line Tools, run `make setup` in the client source directory. It uses your existing engine or installs it via Homebrew, then opens `~/Applications/SingBar.app`. Alternatively set `SINGBOX_BIN` and run `make install` with a build that includes Clash API and gVisor support. See [distribution builds](tools/dist/README.md).

`make test` runs local conversion, loopback relay and live chart tests with Python 3. No subscription or elevation is required. Keep ports 17897 and 19098 free. Use `make preview` for synthetic screenshots and `make bench` for the UI data pipeline benchmark.

Copyright © 2026 Mereithhh and SingBar contributors. [GNU GPL version 3 or later](LICENSE), without warranty. SingBar is independent of SagerNet. The DMG includes an unmodified standalone sing-box 1.14.9 executable under its [own license and naming terms](https://github.com/SagerNet/sing-box/blob/v1.14.9/LICENSE). The matching core and module sources are in `SingBar-core-source.zip` on the release page.
