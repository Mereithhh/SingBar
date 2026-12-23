# Security and privacy

## 报告问题

请使用 GitHub 的 [私密安全报告](https://github.com/Mereithhh/SingBar/security/advisories/new)。公开 issue 中请仅使用虚构的节点、域名和凭据，不要提交整个配置目录、截图原件或真实订阅。若凭据已泄露，请在服务商处更换。

## Scope

Use [private vulnerability reporting](https://github.com/Mereithhh/SingBar/security/advisories/new) for sensitive reports. Include the release, macOS version, connection mode and a minimal synthetic example. Never post active tokens, URLs, connection history or an Application Support archive.

- Use subscriptions from sources you trust. A provider can influence where traffic goes, including direct routing. HTTPS verification and configuration checks do not establish that a provider is trustworthy.
- Subscription URLs, node credentials and rollback snapshots are plaintext under `~/Library/Application Support/SingBar`. The directory is private to your account, which does not protect against software running as you or somebody with access to your backups.
- Previewing a remote subscription contacts the provider. SingBar keeps the checked copy in a private temporary directory until you save or dismiss the preview. Cancellation removes that copy. A crash can leave data on disk until the next startup cleanup.
- Remote imports contact the provider. Auto mode can request a matching JSON response at the same origin and path. Paired profiles also contact referenced rule sources. Generic profiles use the system resolver and `www.gstatic.com/generate_204` for reachability checks. Paired profiles may supply their own DNS and probe targets. A local conversion does not send the profile to a conversion service.
- The mixed listener on `127.0.0.1:7897` is not authenticated. Other local processes may use it. The controller on `127.0.0.1:19097` uses a per-session token. App attribution is best effort and may be unavailable.
- Temporary Chrome is optional. SingBar checks the installed Chrome executable's Google signature and passes a separate temporary data directory and an HTTP proxy address to that process. This does not enforce proxy use for all protocols, extension traffic or local addresses. Browser and organization policies may override flags. Close temporary Chrome before changing proxies. If it remains open, another process listening on that port can receive its proxy requests. SingBar removes the directory on observed exit and checks for abandoned profiles at the next temporary launch. A crash may leave temporary files. Downloads remain on disk.
- Local mode runs as the current user. Optional TUN mode changes system routes. The installed helper uses a socket restricted to the installing account, checks peer identity and rebuilds a bounded configuration. Any process with access as that account is inside the trust boundary. The helper and its copy of the core persist across app upgrades. Use the service controls to update or remove them.
- Do not run the app or build scripts as root. Disconnect and uninstall the system service in Settings before removing the app. The DMG includes the engine. This build has an ad hoc signature and lacks Apple notarization. Download only from the project release page and compare with SHA256SUMS to detect corruption. Checksums hosted alongside a download do not authenticate its publisher. Stop if macOS reports damage or malware.
