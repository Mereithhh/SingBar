# SingBar · 用 SwiftUI 写的 Mac 原生 sing-box 客户端

**哪个 App 刚才跑满了带宽？换完节点，网页真的走新线路了吗？** 拖动实时曲线回看流量高峰，点开连接就能核对分流规则和实际节点。SingBar 免费开源，常驻 Mac 菜单栏，内置 sing-box。

[![下载 Mac 版 DMG](docs/download.svg)](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-macOS.dmg)

[直接下载](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-macOS.dmg) · macOS 14+ · Apple 芯片和 Intel 通用 · 内置内核 · [首次打开说明（未公证）](#安装)

[官网](https://mereithhh.github.io/SingBar/) · [English](README.en.md) · [15 秒演示](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-demo.mp4) · [订阅兼容性](#订阅兼容性) · [性能对比](#性能对比) · [讨论](https://github.com/Mereithhh/SingBar/discussions/1)

- **预览订阅**　粘贴常用的 Clash 或 sing-box 订阅，在 Mac 上转换。先看节点、策略组、规则和 DNS 会怎么变，再决定要不要保存。
- **查流量**　按上传或下载速度给应用排序。拖动曲线，回看最近 15 分钟流量高峰时的主要连接。
- **查分流**　点一条连接，就能看到它来自哪个应用、命中了哪条规则、实际用了哪个节点。无法识别的应用会单独列出。
- **换节点**　已有下载可以继续。SingBar 会用新连接核对换线结果。需要重试时，可以只断开一条旧连接。
- **按需连接**　用临时 Chrome 试一条线路，选「系统代理」让 Safari 跟着走，或用「整机 TUN」覆盖终端和其他应用。

**实时概览约占 61 MiB 内存**，含 sing-box。1.17 在 512 条本机空闲连接下测了 4 轮，隐藏窗口后均停止界面采样。[查看测试条件](docs/measurements.md)

![拖动流量峰值、查看分流、切换并验证出口。15 秒离线示例。](docs/demo.gif)

演示使用模拟数据。实际联网需自备订阅或节点。

## 几款代理客户端怎么选？

| 你的需求 | 可以选 |
| --- | --- |
| 在 Mac 上沿用 Clash 订阅，想看懂每个 App 的流量和分流 | **SingBar** 用 SwiftUI 和 AppKit 开发，支持转换前后对照、流量回看和换线验证。 |
| 已有完整的 sing-box 配置，在苹果设备上直接运行 | [官方 sing-box for Apple](https://sing-box.sagernet.org/installation/clients/sfm/) 支持本地和远程配置，也使用 [SwiftUI](https://github.com/SagerNet/sing-box-for-apple/blob/5c4616dcaa26ddeb8ca6061df8fdf6e68ca720ac/ApplicationLibrary/Views/Connections/ConnectionDetailsView.swift#L3-L5)。 |
| 想在多个桌面系统上用同一款 sing-box 客户端 | [GUI.for.SingBox](https://github.com/GUI-for-Cores/GUI.for.SingBox) 使用 Wails 和 Vue 3，支持跨平台使用。 |
| 依赖远程节点提供器或复杂的 Mihomo 规则 | [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev/tree/v2.5.10) 内置 Mihomo，支持 Windows、Linux 和 macOS。 |

迁移前可以先核对 [SingBar 支持的配置](#订阅兼容性)，也可以在本机预览，无需把订阅交给在线转换网站。

## 性能对比

在同一台 Mac 上，保持 512 条本机连接，SingBar 自带的内核比 Clash Verge Rev 自带的内核**少用 8.8 MiB 内存，约 23%**。Mihomo 读取连接列表更快，加密传输也略快。

| 只测内核 | SingBar 1.16.0 的 sing-box | Clash Verge Rev 2.5.10 的 Mihomo |
| --- | ---: | ---: |
| 512 条连接时的内存占用 | 29.65 MiB | 38.45 MiB |
| 读取连接列表耗时 | 2.627 ms | 0.985 ms |
| 本机直连传输速度 | 5,902 MiB/s | 5,660 MiB/s |
| 本机 Shadowsocks 加密传输速度 | 2,288 MiB/s | 2,400 MiB/s |

表中数据来自本机测试，无法推算两个桌面 App 的总占用或外网速度。另测 SingBar 自身，在 512 条空闲连接下打开连接列表，1.16 的客户端和内核合计消耗的 CPU 时间比 1.15 少 36%。[逐轮数据和复测方法](docs/measurements.md)

## 安装

1. 打开 [SingBar-macOS.dmg](https://github.com/Mereithhh/SingBar/releases/latest/download/SingBar-macOS.dmg)，将 SingBar 拖入「应用程序」，推出磁盘映像。无需终端、Homebrew 或 Xcode。
2. 从「应用程序」打开 SingBar。**本版使用临时签名，尚无 Apple Developer ID 签名或公证。** 如果仅提示无法验证开发者或无法检查恶意软件，确认来源可信后，可按 [Apple 说明](https://support.apple.com/zh-cn/102445) 前往「系统设置 → 隐私与安全性」查看「仍要打开」。如提示已损坏或包含恶意软件，请停止。
3. 可以先点「体验离线示例」，不用订阅，也不会更改网络。要实际使用，请按下方步骤添加自己的订阅。

[发布记录、SHA-256 校验值及源码](https://github.com/Mereithhh/SingBar/releases/latest) · [自行编译](#开发)

**Mac App Store 版已列入计划。** 整机代理还需适配 [Apple 的沙盒要求](https://developer.apple.com/app-store/review/guidelines/#software-requirements)。目前尚未送审，上架时间未定。

升级前先断开并退出旧版，再替换原位置的 App。源码安装通常在 `~/Applications`，请避免保留两个副本。订阅保存在应用之外。使用整机服务时，可在「订阅与设置」中检查和更新服务。

### 首次使用

![首次添加订阅，选择仅本机端口、系统代理或整机 TUN](docs/welcome.png)

1. 粘贴 HTTPS 地址，或用「粘贴内容」「选择文件」导入节点或本地配置。默认自动识别格式，名称可留空。想先了解交互可以点「体验离线示例」。
2. 默认「仅本机端口」不会更改系统网络。想让 Safari 等遵循 macOS 设置的应用自动使用代理，选「系统代理」。需要终端和其他应用也按规则分流，先退出其他隧道客户端，选「整机 TUN」。首次安装服务需管理员确认，日常连接和断开复用授权。升级、修复或卸载服务需要再次确认。
3. 点「校验并连接」或按 ⌘↩。只想保存时点「仅保存」。校验过程中也可以改为仅保存，关闭窗口会取消待执行的连接。校验失败不会连接。

**会改我的原配置吗？** 「选择文件」只读取原文件。SingBar 把转换结果另存到自己的数据目录，用内置的 sing-box 校验。通用导入会重新生成本地端口、控制接口和 DNS 设置。选「仅节点」还会舍弃原分组和规则。[查看各格式保留哪些内容](#订阅兼容性)。

**想先看结果？** 首次添加、新增或替换订阅时，点「预览导入」。确认会保存刚刚校验过的那份内容，无需再次下载。取消会删除预览，不影响已有订阅。如果原订阅已刷新，请重新预览。

| 首次导入，查看转换结果 | 替换订阅，对比保存前后的变化 |
| --- | --- |
| ![浅色模式下的导入预览](docs/import-preview.png) | ![深色模式下切换至仅节点，原规则和 DNS 将被舍弃](docs/replace-preview.png) |

支持 macOS 14 及以上版本。断开后，可从左下角或「订阅与设置 → 连接方式」切换模式。

| 适用场景 | 选择 | 会改什么 |
| --- | --- | --- |
| 只给一个应用或临时 Chrome 用 | 仅本机端口 | 提供 `127.0.0.1:7897`，不改系统网络 |
| 日常用 Safari 浏览网页 | 系统代理 | 临时接入 HTTP 和 HTTPS，断开后撤下。已有代理或自动配置时会停止并提示 |
| 终端 SSH、UDP 或内网域名 | 整机 TUN | 建立虚拟网卡，按订阅规则分流 |

### 通过出口访问内网设备

如果出口已加入你的 Tailscale 网络，订阅要同时把内网地址段和专用 DNS 查询送到这个出口。整机 TUN 会识别明确经出口访问 `100.100.100.100` 的 UDP 域名后缀规则。连接期间，macOS 会把这个后缀加入搜索列表，输入 `ssh build-2` 就可以尝试解析完整内网域名。断开时撤销该项，原来的 DNS 设置保留。旧版用户请先在「订阅与设置」里升级整机服务。

使用同源双格式订阅时，SingBar 还会校验服务端提供的短名、内网 IP 与代理转发规则是否一致。静态短名表需要订阅方随设备变化更新。「仅节点」会舍弃原分流与 DNS。系统代理只覆盖采用 macOS 代理设置的应用，终端通常需要整机 TUN。

### 先用一个窗口试试订阅

装有 Google Chrome 时，选「仅本机端口」连接，点「实时概览 → 打开临时 Chrome」。在新窗口按 ⌘L 输入网址，回到 SingBar 查看实时下载、规则和出口。已有活动连接时，点左下角的端口或菜单栏面板的「…」也能找到入口。

![打开临时 Chrome、复制其他应用的代理地址或改用整机 TUN](docs/local.png)

临时 Chrome 使用独立资料目录和无痕窗口，不沿用日常窗口的登录状态。只在点击时启动，浏览器运行时会占用额外资源。断开或重连会请求退出这个临时实例，请先保存工作。若 Chrome 询问是否退出，请在下载完成后自行关闭。下载文件仍会保留。

### 浏览器为什么没走代理？

「本机代理就绪」表示本机端口已通过 SOCKS5 握手。这个检查不访问外网。临时窗口只为该 Chrome 实例指定网页代理，既有 Chrome、Safari 和其他应用保持原设置。Chrome 默认绕过回环地址，组织策略也可能影响代理。实际出口取决于路由模式和分流规则。

没有 Chrome 也能用。从左下角的端口菜单复制 HTTP 或 SOCKS5 地址，在支持代理的应用里填入 `127.0.0.1:7897`，然后重新发起请求。

想让整台 Mac 按规则分流，先退出其他隧道客户端，点「改用整机 TUN…」并确认。首次安装服务时，本机代理会保持运行。切换时已有连接会中断。如果整机连接启动失败，应用会尝试恢复一次本机代理。成功切换后才保存新的连接方式。

已有订阅时，在「订阅与设置」中管理、添加或替换。当前订阅的连接方式和路由模式会单独保存。

### 每次登录 Mac 后自动连接

右键点菜单栏图标，打开「订阅与设置 → 启动」。在主窗口也可以按 ⌘,。以下三项可单独开启。

- **登录 Mac 时打开 SingBar** 使用 [macOS 登录项](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp)。如果需要批准，点「打开系统登录项」检查。
- **启动时仅显示菜单栏图标** 跳过主窗口和流量图采样。想看实时流量时，点菜单栏图标，再选「打开主窗口」。
- **启动时自动连接** 用本地已校验的当前订阅启动，随后按原计划更新。仅本机端口仍需在目标应用里设置代理。系统代理和整机 TUN 需要先安装对应服务。自动连接不会请求管理员授权，失败时点菜单栏警告图标查看原因。

切换订阅将恢复显示窗口并关闭自动连接。替换订阅、回退版本或更改连接方式也会关闭自动连接，常规订阅刷新保留设置。[查看启动设置](docs/settings.png)

## 用一次下载看懂分流

![按应用看实时速率，Safari 的四条连接走了三个出口，示例数据](docs/apps.png)

- **正在下载时**，打开「连接与分流」就能看到每条连接的实时上下行，默认按下载速率从高到低排列。点「累计」看总量。短横线表示还算不出速率，`0 B/s` 表示本次采样没有传输。
- **想知道为什么走这条线路**，点一行看应用、命中规则和实际出口。可直接定位规则，也能筛选直连或代理。直连按配置类型识别，支持自定义名称。点「识别应用」可以补查当前用户的活跃连接。
- **想看整个 Safari 占了多少带宽**，打开「实时概览 → 按应用」，切换下载或上传排行。点 Safari 看所有同名应用的活动连接，再按目标或出口筛选。切回[按连接](docs/overview.png)可以看速率最高的五条连接。
- **峰值过去后**，拖动曲线查看那一秒的主要贡献者。点「返回实时」继续看当前速率。采样只保留在内存里，最小化或完全遮挡窗口时暂停，关闭窗口时清空。
- **需要换线时**，在详情里更改策略组，用原应用在 30 秒内向相同目标发起新连接。原连接可能沿用旧出口。如果原应用已知，必须匹配同名应用才会确认。原应用未知时只核对目标出口。可以撤销切换。

**只想让一条旧连接重连？** 在「连接与分流」选中仍走旧出口的活动连接，点「断开这条连接」，再回原应用重试。该连接上的下载可能中断，同一连接承载的其他请求也会受影响。

| [按应用查看流量](docs/related.png) | [切换后的新连接验证](docs/verified.png) |
| --- | --- |
| ![示例中的四条 Safari 连接及筛选合计](docs/related.png) | ![深色模式下验证新出口，支持撤销](docs/verified.png) |

未连接时显示本机网络接口计数，连接后显示经内核处理的流量。连接空闲时，图表仍按约一秒的间隔记录零速率，列表没变化就跳过刷新。[查看空闲与下载时的实测数据](docs/measurements.md)

短连接可能被漏掉。出口占比按活动连接累计字节计算。网卡累计、内核累计、服务商计费是三种不同口径。

应用排行只统计实时采样到的活动连接。只能识别到部分应用时，其余连接单列为「未识别应用」。仅有一次采样的连接会计入条数，速率暂不计入合计。两次采样之间已结束的传输可能只出现在总流量里。应用排行可见时，新出现的未识别连接会触发本机补查，自动补查最多每 5 秒一次。回放仍按连接展示。

## 订阅兼容性

![订阅管理，示例用量与到期日期](docs/settings.png)

每个订阅独立保存线路选择、连接方式、路由模式和一个回退版本。当前远程订阅默认每 12 小时更新，服务商可通过响应头指定 1–168 小时的间隔，并提供已用流量、总量和到期时间。连接期间可添加备用订阅，断开后切换。

**下载到一半，订阅更新怎么办？** 可以继续下载。只变了用量、到期时间或刷新间隔时，SingBar 保留当前连接和上一个可回退版本。下载或校验失败也会保留原配置。

配置有变化时，点菜单栏的「查看更新」，可在「订阅与设置」查看节点、策略组和规则的数量变化。等下载完成再点「应用并重连…」，也可以等下次连接时生效。**重连会中断已有连接。** 用「应用并重连」时，如果新配置未能启动，SingBar 会尝试用上版配置重新连接一次。启动成功不代表所有节点都能访问外网。

![在线刷新后先查看变化，再决定何时重连，示例数据](docs/pending.png)

| 输入 | 支持范围 |
| --- | --- |
| HTTPS、粘贴或 UTF-8 文件 | 公网 HTTPS 直链，不跟随跳转。内容上限 2 MiB，每份 1–500 个节点 |
| 节点列表及其 Base64 编码 | Shadowsocks、VLESS、VMess、Trojan、TUIC、Hysteria2 的常用字段，部分 WebSocket、gRPC、TLS 和 Reality 参数 |
| Clash YAML | 内嵌节点，select、url-test、fallback，常用域名、IP、端口、网络和 MATCH 规则 |
| sing-box JSON | 受支持的出站、选择器、延迟组和基础路由。使用本地生成的入站、控制接口与 DNS |
| 同源双格式 | 高级选项，适用于同一个地址能分别返回 Clash 与 sing-box 配置的服务。会检查节点、分组与分流一致性 |

自动识别遇到带顺序故障切换和复杂地理或组合规则的兼容 Clash 订阅时，会向同一主机、端口和路径请求配套的 sing-box JSON。两份配置校验一致后记住该模式。单独的文本和文件不会触发这个请求。

通用导入使用系统 DNS，测速目标为 `www.gstatic.com/generate_204`。更换自定义测速地址时会提示。自动测速组保留支持的延迟容差和检测间隔，间隔限制在 60 秒到 24 小时。双格式订阅会额外核对协议、凭据、TLS、传输和分流条件，发现不一致时拒绝本次导入或更新。

不支持完整 Mihomo 配置、远程提供器、YAML 锚点、任意插件、自定义 DNS、跳过证书验证或要求切换时中断现有连接的通用原生策略。部分厂商扩展字段不会保留。先检查分流结果再决定是否迁移。

遇到策略不兼容，可明确选择「仅节点」。这会舍弃原规则、分组与 DNS，改为私网直连、其余流量经「节点选择」。仍需满足节点兼容条件。转换在本机完成，不把订阅交给在线转换网站。

## 本机数据和卸载

订阅地址及凭据以明文保存在 `~/Library/Application Support/SingBar`，受当前账户文件权限保护。请保护好该目录和备份。不要在 issue 里贴订阅、日志原文、真实连接或未遮挡的截图。详见[安全说明](SECURITY.md)。

卸载时先断开，在「订阅与设置」里关闭已开启的登录项和自动连接，卸载整机服务，再退出并移除 App。如需清除订阅，可先在设置中移除，或确认无需恢复后移除上述数据目录。

## 开发

[![macOS 构建及回环测试](https://github.com/Mereithhh/SingBar/actions/workflows/mac.yml/badge.svg?branch=main)](https://github.com/Mereithhh/SingBar/actions/workflows/mac.yml)

自行编译需要近期 Xcode 命令行工具。解压[客户端源码](https://github.com/Mereithhh/SingBar/releases/latest)，在源码目录执行 `make setup`。它优先复用已安装的内核，找不到时用 Homebrew 安装，编译后打开 `~/Applications/SingBar.app`。也可指定 `SINGBOX_BIN` 执行 `make install`。内核需带 Clash API 与 gVisor 支持。[构建通用 DMG 和内核源码包](tools/dist/README.md)。

```sh
make test       # 编译，校验订阅，在回环地址上验证 TCP、UDP、实时下载和回退
make preview    # 用内置示例渲染界面到 build/tests
make bench      # 在合成连接上测量解析、汇总、搜索与选中耗时
```

测试不需要真实订阅、管理员权限或系统路由变更。需要 Python 3 和可用端口 17897、19098。欢迎[提交脱敏的最小复现](https://github.com/Mereithhh/SingBar/issues/new/choose)，特别是转换后规则行为发生变化的情况。

## 许可证

Copyright © 2026 Mereithhh and SingBar contributors. SingBar 以 [GNU GPL 第 3 版或任意后续版本](LICENSE)（`GPL-3.0-or-later`）发布，不提供担保。

SingBar 与 SagerNet 无隶属或官方合作关系。DMG 包含未修改的 sing-box 1.14.9 独立可执行文件，适用其[上游许可证及名称条款](https://github.com/SagerNet/sing-box/blob/v1.14.9/LICENSE)。内核及依赖源码见同版发布页的 `SingBar-core-source.zip`。
