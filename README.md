# SingBar

**谁在下载，走了哪条线路，切换后真的生效了吗？** 在 Mac 上点开实时曲线，就能顺着一条连接查下去。

[English](README.en.md) · [安装](#安装) · [下载源码](https://github.com/Mereithhh/SingBar/releases/latest) · [订阅兼容性](#订阅兼容性) · [实测数据](docs/measurements.md) · [参与讨论](https://github.com/Mereithhh/SingBar/discussions/1)

[![macOS 构建及回环测试](https://github.com/Mereithhh/SingBar/actions/workflows/mac.yml/badge.svg?branch=main)](https://github.com/Mereithhh/SingBar/actions/workflows/mac.yml)

![SingBar 实时概览。上下行、出口占比和下载最快的五条连接同时显示。示例数据。](docs/overview.png)

SingBar 是独立开发的 macOS 原生菜单栏客户端，使用 [sing-box](https://github.com/SagerNet/sing-box) 转发流量。界面为简体中文，使用 SwiftUI 和 AppKit。你需要自己的订阅或节点。图中均为模拟数据。

## 安装

需要 macOS 14 以上、近期 Xcode 命令行工具和 [Homebrew](https://brew.sh/)。已在 Apple 芯片上测试。当前发布源码，在本机编译和临时签名，尚无 Apple Developer ID 签名及公证的安装包。

```sh
git clone --depth 1 --branch v1.9.0 https://github.com/Mereithhh/SingBar.git SingBar-1.9.0 && make -C SingBar-1.9.0 setup
```

已经下载本版 [源码 ZIP](https://github.com/Mereithhh/SingBar/releases/tag/v1.9.0)？解压后在源码目录执行 `make setup`。它优先复用已安装的 [sing-box](https://formulae.brew.sh/formula/sing-box)，找不到时才用 Homebrew 安装。编译后打开 `~/Applications/SingBar.app`，不会启动 Homebrew 服务。如需自行管理依赖，可指定 `SINGBOX_BIN` 并执行 `make install`。内核需带 `with_clash_api` 和 `with_gvisor`。

升级时先断开代理，再用新版本的源码安装。旧目录里的 `make install` 只编译当前检出的代码。安装程序会检查本机代理端口，备份原应用，保留订阅和偏好。

### 首次使用

![首次添加订阅，选择仅本机端口或整机 TUN](docs/welcome.png)

1. 粘贴 HTTPS 地址，或用「粘贴内容」「选择文件」导入节点或本地配置。默认自动识别格式，名称可留空。想先了解交互可以点「体验离线示例」。
2. 默认「仅本机端口」不会更改系统网络。在要使用代理的应用中指定 HTTP 或 SOCKS5 代理 `127.0.0.1:7897`。需要接管整机流量时，先退出其他隧道客户端，选择「整机 TUN」。首次安装服务需管理员确认，日常连接和断开复用授权。升级、修复或卸载服务需要再次确认。
3. 点「校验并连接」或按 ⌘↩。只想保存时点「仅保存」。校验过程中也可以改为仅保存，关闭窗口会取消待执行的连接。校验失败不会连接。

已有订阅时，在「订阅与设置」中管理、添加或替换。当前订阅的连接方式和路由模式会单独保存。

## 用一次下载看懂分流

- **正在下载时**，打开「连接与分流」就能看到每条连接的实时上下行，默认按下载速率从高到低排列。点「累计」看总量。短横线表示还算不出速率，`0 B/s` 表示本次采样没有传输。
- **想知道为什么走这条线路**，点一行看应用、命中规则和实际出口。可直接定位规则，也能筛选直连或代理。直连按配置类型识别，支持自定义名称。点「识别应用」可以补查当前用户的活跃连接。
- **峰值过去后**，拖动曲线查看那一秒的主要贡献者。点「返回实时」继续看当前速率。采样只保留在内存里，最小化或完全遮挡窗口时暂停，关闭窗口时清空。
- **需要换线时**，在详情里更改策略组，用原应用在 30 秒内向相同目标发起新连接。原连接可能沿用旧出口。如果原应用已知，必须匹配同名应用才会确认。原应用未知时只核对目标出口。可以撤销切换。

| [连接与分流](docs/flows.png) | [切换后的新连接验证](docs/verified.png) |
| --- | --- |
| ![筛选连接、查看实际出口和规则](docs/flows.png) | ![深色模式下验证新出口，支持撤销](docs/verified.png) |

未连接时显示本机网络接口计数，连接后显示经内核处理的流量。采样间隔约一秒，短连接可能被漏掉。出口占比按活动连接累计字节计算。网卡累计、内核累计、服务商计费是三种不同口径。

## 订阅兼容性

![订阅管理，示例用量与到期日期](docs/settings.png)

每个订阅独立保存线路选择、连接方式、路由模式和一个回退版本。当前远程订阅默认每 12 小时更新，服务商可通过响应头指定 1–168 小时的间隔，并提供已用流量、总量和到期时间。连接期间可添加备用订阅，断开后切换。更新失败保留原配置，更新成功后重连生效。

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

卸载时先断开，在「订阅与设置 → 整机服务」里卸载服务，再退出并移除 App。如需清除订阅，可先在设置中移除，或确认无需恢复后移除上述数据目录。

## 开发

```sh
make test       # 编译，校验订阅，在回环地址上验证 TCP、UDP、实时下载和回退
make preview    # 用内置示例渲染界面到 build/tests
make bench      # 在合成连接上测量解析、汇总、搜索与选中耗时
```

测试不需要真实订阅、管理员权限或系统路由变更。需要 Python 3 和可用端口 17897、19098。欢迎[提交脱敏的最小复现](https://github.com/Mereithhh/SingBar/issues/new/choose)，特别是转换后规则行为发生变化的情况。

## 许可证

Copyright © 2026 Mereithhh and SingBar contributors. SingBar 以 [GNU GPL 第 3 版或任意后续版本](LICENSE)（`GPL-3.0-or-later`）发布，不提供担保。

SingBar 与 SagerNet 无隶属或官方合作关系。第三方内核由用户在本机独立安装，适用其[上游许可证及名称条款](https://github.com/SagerNet/sing-box/blob/testing/LICENSE)。
