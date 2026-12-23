# SingBar · A native SwiftUI client for sing-box on Mac

**See bandwidth by app and routing by connection.** SingBar is a free, open-source menu bar app with sing-box built in. Paste a supported Clash or sing-box subscription to convert it on your Mac.

## [↓ Download SingBar for Mac · Universal DMG](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-macOS.dmg)

macOS 14+ · Apple silicon and Intel · Simplified Chinese interface · [First launch and signing](#install) · [简体中文](README.md)

[15-second demo](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-demo.mp4) · [Release files and SHA-256](https://github.com/Mereithhh/SingBar/releases/latest) · [Measurements](docs/measurements.md) · [Discussion](https://github.com/Mereithhh/SingBar/discussions/1)

- Preview a subscription on your Mac. Review nodes, groups, rules and DNS before saving.
- Check one HTTPS request through your live rules. See the actual exit, then test the selected node separately if the request went direct.
- Rank apps by upload or download speed. Scrub through 15 minutes of samples to see which connections drove a spike.
- Inspect the matching rule and actual exit. Switch nodes without forcing existing downloads to reconnect. Check the next matching connection or close just one old connection.
- Keep Clash Verge running. If a port is busy, [try the subscription on temporary ports](docs/trial.png) in a separate Chrome window.

**One download, 511 idle connections?** Select [**传输中**](docs/transferring.png) to see just the transfer. The list refreshes once a second. Hiding the window stops UI sampling and keeps the proxy running.

![Inspect a spike, switch routes and verify a new connection using synthetic data](docs/demo.gif)

## Which client fits your setup?

- Choose **SingBar** for a native SwiftUI and AppKit menu bar app that converts Clash subscriptions locally, shows traffic history by app and verifies the exit on new connections.
- Already have a complete sing-box configuration? [sing-box for Apple](https://sing-box.sagernet.org/installation/clients/sfm/) runs local and remote profiles and also uses [SwiftUI](https://github.com/SagerNet/sing-box-for-apple/blob/5c4616dcaa26ddeb8ca6061df8fdf6e68ca720ac/ApplicationLibrary/Views/Connections/ConnectionDetailsView.swift#L3-L5).
- [GUI.for.SingBox](https://github.com/GUI-for-Cores/GUI.for.SingBox) uses Wails and Vue 3 for a cross-platform sing-box interface.
- [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev/tree/v2.5.10) runs Mihomo on Windows, Linux and macOS. It is a better fit for remote proxy providers or complex Mihomo configurations.

## Performance

**Live rates with fewer window updates.** With one download and 511 idle connections, the client and core used 6.69 ms of CPU time per second on the connections page in 1.26.1, down from 8.62 ms in 1.26.0. The overview and core used about 59 MiB together. This test measured a background window on one Mac. It did not measure download speed. [Four runs and reproduction steps](docs/measurements.md)

The table below compares core APIs. Since 1.19, SingBar reads the whole list once. Each refresh then includes only new connections, closed IDs and updated counters. If the app misses an update, it fetches a fresh full list.

| Loopback control API | SingBar 1.18 full list | SingBar 1.19 updates | Clash Verge Rev 2.5.10 · Mihomo full list |
| --- | ---: | ---: | ---: |
| Response body | 185,362 bytes | 147 bytes | 348,689 bytes |
| Median read time | 2.499 ms | 0.128 ms | 0.914 ms |
| P95 read time | 3.569 ms | 0.210 ms | 1.237 ms |
| Core memory | 29.70 MiB | 24.30 MiB | 37.60 MiB |

These are core-only readings with different payloads. In a separate eight-round SwiftUI test, median time from request through offscreen drawing fell from 26.64 to 23.56 ms. Internet download speed still depends on the server and network. [Results, scripts and throughput tests](docs/measurements.md)

## Install

1. Open [SingBar-macOS.dmg](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-macOS.dmg), drag SingBar to Applications and eject the disk image. The engine is included. No Homebrew, compiler or terminal required.
2. Open SingBar from Applications. **This build is ad hoc signed. It lacks Apple Developer ID signing and notarization.** If macOS cannot verify the developer or check the app for malware, review [Apple’s guidance](https://support.apple.com/en-us/102445). Only consider Open Anyway in Privacy & Security if you trust the download. Stop if macOS reports damage or malware.

A Mac App Store edition is planned. System-wide routing needs work to meet [Apple’s sandbox requirements](https://developer.apple.com/app-store/review/guidelines/#software-requirements). We have no submission or release date yet.

**Upgrading?** Open the new DMG and double-click SingBar. [Check the version and location](docs/upgrade.png) before confirming. The installer checks both Applications folders and stops if both contain SingBar. If the old app comes to the front, quit it and try again. For a custom location, quit and replace the installed app in Finder.

Save any work in the temporary browser and finish transfers first. The installer checks the staged copy before asking the old app to quit. Quitting interrupts connections. The installer verifies the replacement and attempts to restore the previous copy if that check fails. Profiles and startup choices are preserved, including automatic connection. Eject the DMG once the new app is running.

Starting in 1.22, right-click the menu bar icon and choose **检查应用更新…** to [check for updates](docs/app-update.png). GitHub is contacted on request. Your browser handles downloads.

Older helpers continue to work. For incremental monitoring and dynamic aliases in system proxy or TUN mode, disconnect and choose **订阅与设置 → 升级整机服务** once. This upgrade requires administrator consent. Routine reconnects do not. Local mode uses the bundled engine immediately.

![First run, with local proxy selected](docs/welcome.png)

1. Paste a public HTTPS subscription URL or use **粘贴内容** or **选择文件** to import local text. You can try **体验离线示例** without a subscription.
2. The first import defaults to **仅本机端口** for a local HTTP or SOCKS5 proxy. Point your chosen app at `127.0.0.1:7897`. Choose **系统代理** to route HTTP and HTTPS from Safari and apps using macOS proxy settings. For SSH, UDP and system routing, quit other tunnel clients and choose **整机 TUN**. Installing the helper requires administrator consent. Routine reconnects reuse it. Upgrading, repairing or removing it requires approval.
3. Press ⌘↩ to validate and connect. Select **仅保存** to save without connecting. Closing the window during validation cancels the pending connection. Manage additional subscriptions under **订阅与设置**.

**Keep the old proxy running.** Click [**临时端口试连**](docs/trial.png) in the conflict message or under **订阅与设置 → 连接方式** while disconnected. SingBar uses the saved configuration and two free loopback ports. No administrator prompt is needed. Check the route with **实测联网**, open a temporary Chrome window or copy the displayed HTTP or SOCKS5 address into an app.

Click **结束试连** after your test downloads finish. The ports close and your usual connection and startup settings stay in place. Manual node and routing changes persist. Both cores run during the test. SingBar leaves system proxy, DNS and routing settings alone. An existing tunnel may still affect the exit.

**Verify the route.** Click **实测联网** in the [menu bar](docs/connectivity-menu.png) or [overview](docs/connectivity.png). SingBar sends a HEAD request through the local proxy to `https://www.gstatic.com/generate_204`. Success requires HTTP 204. It reports the exit and rule only when the core can still identify the exact socket. Other destinations or apps can take different routes.

**Test one node.** If that request went direct, click **单测主节点**. To test the selected member of another group, open [策略组](docs/policies.png) and click **单测所选**. A delay reading indicates a response, regardless of HTTP status. This updates core latency history and can affect automatic selection. **全部测速** still runs the full set of probes.

**Will it rewrite my file?** SingBar reads the selected file and checks a converted copy in its own data directory with the bundled sing-box. Generic imports generate local listeners, a control interface and DNS settings. **仅节点** also discards original groups and rules. SingBar requires macOS 14 or later. Local mode leaves system proxy settings alone.

**Preview before saving.** Choose **预览导入** when adding or replacing a subscription. Confirm to save the validated copy without another download. Cancel to discard it. If the original subscription has refreshed, preview it again.

| First import | Replacing a subscription in nodes-only mode |
| --- | --- |
| ![Import preview in light mode](docs/import-preview.png) | ![Dark mode showing which settings will be discarded](docs/replace-preview.png) |

### Try a separate Chrome window

With Google Chrome installed, connect in local mode and choose **实时概览 → 打开临时 Chrome**. Press ⌘L in the new window to enter a URL. You can also find this action in the lower-left port menu and the menu bar panel under **…**. [See the controls](docs/local.png).

This starts a separate Incognito instance with a temporary profile and a web proxy. It uses additional resources while running. The regular browser keeps its own logins and settings. Save your work before disconnecting or reconnecting. SingBar asks the temporary instance to quit and respects Chrome's download prompts. Files you downloaded remain on disk. Chrome bypasses loopback by default and managed browsers may have their own policies.

### Why is my browser still using its usual connection?

**本机代理就绪** means the local port passed a SOCKS5 handshake. This check never contacts a remote server. Copy the HTTP or SOCKS5 endpoint from the overview or the lower-left port menu, set it in your app and make a new request.

To switch modes, disconnect and choose **系统代理** in **订阅与设置**. This temporary HTTP and HTTPS proxy is removed on disconnect. Existing proxy or automatic configuration settings block activation. Apps that ignore the system proxy need separate configuration or TUN.

**Private devices.** Open **订阅与设置 → 内网设备** to check for a temporary macOS search suffix in TUN mode. **查看设备** lets you search by short name or IP, copy a full name and check its DNS answer through the active core in rule mode. An orange address differs from the subscription. A DNS answer may be cached and does not prove reachability.

![Private device lookup with sample data](docs/tailnet.png)

A compatible paired subscription must specify one MagicDNS suffix, UDP to `100.100.100.100` via the exit and matching private subnet and domain routes. For validated aliases, 1.20 resolves short names sent to the proxy before routing. After cache expiry, new connections can follow IPv4 changes within the declared subnet. New or renamed devices still require a subscription update. Direct DNS queries for bare labels still read the static table. TUN can temporarily register the suffix with macOS. In system proxy or TUN mode upgrade the helper once for live aliases. Nodes-only imports discard DNS and routing policy.

For system routing, quit other tunnel clients, choose **改用整机 TUN…** and confirm. The local listener stays up during first-time authorization. Switching interrupts existing connections. If the tunnel fails to start, SingBar tries once to restore local mode. It only saves the new mode after a successful switch.

### Launch and connect automatically

Right-click the menu bar icon and open **订阅与设置 → 启动**, or press ⌘, in the main window. All three options are independent.

- **登录 Mac 时打开 SingBar** opens the app at login using [macOS Login Items](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp). Use **打开系统登录项** if macOS requires approval.
- **启动时仅显示菜单栏图标** skips the main window and chart sampling until you open it.
- **启动时自动连接** uses the selected local snapshot first. A local proxy still requires configuration in your chosen app. Both system proxy and TUN require an installed, compatible helper. No administrator prompt is requested at startup. Click the warning icon for failure details.

Selecting another subscription resets window and connection preferences for startup. Replacing a subscription, rolling it back or changing the connection mode disables automatic connection. Scheduled updates keep the setting. [View settings](docs/settings.png)

## Follow a request

![Live rates grouped by application, four Safari connections and three exits using demo data](docs/apps.png)

Choose **实时概览 → 按应用** to rank apps by live download or upload rate. Click an app to [inspect its connections](docs/related.png). This view groups identical app names, lists unidentified traffic separately, and excludes missing rates from sums. New unidentified connections can trigger a local lookup at most once every five seconds while this view is open. Very short transfers may only appear in the overall chart. Replay is per connection.

Open **连接与分流** to see live upload and download rates, sorted by download speed. Select [**传输中**](docs/transferring.png) to hide idle connections. The filter includes uploads, works with search, and drops a row when the next sample shows no transfer. Select **累计** for totals on the same connections. A dash means there is no valid interval yet. `0 B/s` means the connection was idle. Direct routes are identified by type even if their names are customized.

Select a Safari connection and choose **查看相关连接 → 只看此应用** to see the combined download and upload rates for Safari. You can also filter by destination or actual exit and refine the results with search. App filters match identified names only. The rate subtotal excludes rows without a valid interval.

Select an exit on the overview to filter connections, or scrub back up to 15 minutes. After changing a group, open a new connection from the same app to the same destination within 30 seconds. Existing connections may keep their previous exit. When the original app is known, verification requires a matching app name. Otherwise SingBar only confirms the destination's route. You can undo the change.

To retry one old connection, select it in **连接与分流**, click **断开这条连接** and retry in the original app. This can interrupt downloads and other requests sharing that connection.

The chart uses network interface counters when disconnected and core traffic when connected. While connected and idle, the live chart still records zero rates about once a second. Unchanged lists can skip the refresh. [See the measurements](docs/measurements.md).

Very short flows may fall between samples. The app pauses sampling when the window is minimized or occluded, and discards the in-memory timeline when the window closes.

## Import boundaries

SingBar converts supported inputs locally. Each source has separate preferences and a previous version for rollback. The selected remote source refreshes every 12 hours by default. Server-provided intervals, usage and expiry are supported.

**Switch to a backup.** Add another subscription under **订阅与设置**. While connected, click the current name in the [menu bar panel](docs/switch-menu.png) or [sidebar](docs/switch-source.png), select the backup and confirm **切换并重连**. Apply any pending update first or switch while disconnected.

SingBar checks the saved configuration before closing connections and the temporary browser. Save your work first. If the new local proxy fails to start, SingBar tries once to reconnect with the original subscription. Once the controller and local proxy respond, SingBar saves your current connection method for the new subscription, uses its own routing mode and node choices, and clears automatic connection at launch. Remote reachability still depends on the selected node.

**Mid-download?** Refreshing a subscription leaves active transfers alone. Changes to usage, expiry or refresh intervals alone keep the current and previous versions intact. If the configuration changes, open **查看更新** in the menu bar to [review the counts](docs/pending.png). Wait until your download finishes, then choose **应用并重连…** or let the next connection pick up the change. Reconnecting interrupts existing connections. If the new engine fails to start through this button, SingBar tries once to reconnect with the prior configuration. Successful startup does not verify internet access through every node.

- Plain or Base64 lists of common Shadowsocks, VLESS, VMess, Trojan, TUIC and Hysteria2 links.
- Clash YAML with inline nodes, basic selectors, automatic groups, ordered fallback and common domain, port, network and IP rules.
- Clash `RULE-SET` with inline providers. **在线规则** opts into public HTTPS YAML and text lists. Previewing or importing in this mode contacts URLs chosen by the configuration. A remote subscription can change these on refresh. Pasted profiles and files fetch lists only during import or preview.
- A subset of sing-box JSON outbounds and routing. SingBar supplies its own listeners, controller, system DNS and probe target.
- Up to 2 MiB and 500 nodes per profile. HTTPS subscription URLs must be public and serve the response directly.

Supported `domain` patterns include exact names, `+.example.org`, `.example.org` and `*.example.org` (one label). `ipcidr` accepts IPv4 and IPv6 networks. `classical` supports exact domains, suffixes, keywords, IP networks, single source or destination ports, TCP and UDP. References to IP lists require `no-resolve`. Lists compile locally and refresh with the subscription. The importer ignores provider intervals and cache paths. No MRS, local file references, custom headers or proxy downloads. Up to 32 referenced sets, 100,000 entries and 128 one-label wildcard entries. Downloads are limited to 2 MiB each and 8 MiB combined.

For compatible remote Clash profiles with ordered fallback and geographic or logical rules, auto mode requests matching sing-box JSON from the same host, port and path. The app compares protocols, credentials, TLS, transports, group membership and routing conditions. Mismatches fail the import or refresh. This extra request does not apply to pasted profiles or local files.

Generic imports preserve supported URL test tolerances and intervals, with intervals bounded to 60 seconds through 24 hours. They use `www.gstatic.com/generate_204` and flag replacement of a custom probe URL. Generic native groups requiring interruption of existing connections are rejected.

Remote proxy providers, arbitrary plugins, custom DNS, YAML aliases and disabled certificate verification are outside the generic importer's scope. Some vendor-specific fields are ignored. Check behavior before migrating. **仅节点** explicitly drops original groups, rules and DNS, bypasses private IPs and sends other traffic to the selected node.

Credentials are stored in plaintext in a user-private directory. See [security notes](SECURITY.md). Before deleting the app, disconnect, turn off any login and automatic connection options, and remove the helper via **订阅与设置 → 整机服务 → 卸载**.

## Contribute

With recent Xcode Command Line Tools, run `make setup` in the client source directory. It uses your existing engine or installs it via Homebrew, then opens `~/Applications/SingBar.app`. Alternatively set `SINGBOX_BIN` and run `make install` with a build that includes Clash API and gVisor support. See [distribution builds](tools/dist/README.md).

`make test` runs local conversion, loopback relay and live chart tests with Python 3. No subscription or elevation is required. Keep ports 17897 and 19098 free. Use `make preview` for synthetic screenshots and `make bench` for the UI data pipeline benchmark.

Copyright © 2026 Mereithhh and SingBar contributors. [GNU GPL version 3 or later](LICENSE), without warranty. SingBar is independent of SagerNet. The DMG includes SingBarCore, an independent build based on sing-box 1.14.9 under its [own license and naming terms](https://github.com/SagerNet/sing-box/blob/v1.14.9/LICENSE). The [build overlay](tools/dist/README.md) changes the CLI name and adds opt-in incremental monitoring. Routing, forwarding and DNS use the upstream implementation. See `SingBar-core-source.zip` for the matching engine, modifications and module sources. Builds using the standard engine continue to read full connection snapshots.
