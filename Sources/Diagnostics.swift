import Foundation

@MainActor enum Diagnostics {
    static func run(_ command: String, store: Store) async throws {
        try store.prepare()
        if command == "--import" || command == "--refresh" {
            var link:String?
            if command == "--import" {
                try require(isatty(STDIN_FILENO) == 0,"请在设置中添加订阅，或从标准输入传入订阅地址")
                var input = Data()
                while let chunk = try FileHandle.standardInput.read(upToCount:65536), !chunk.isEmpty {
                    input.append(chunk)
                    try require(input.count <= 2_097_152,"订阅内容超过 2 MiB")
                }
                link = String(decoding:input,as:UTF8.self)
            }
            let id = try await store.update(link:link)
            try store.promote(id,replacingSource:link != nil)
        }
        guard let id = store.index?.current else { throw Failure("请先导入订阅") }
        let profile = try store.profile(id)
        print("nodes=\(profile.nodeCount) groups=\(profile.groups.count) ordered=\(profile.groups.filter(\.ordered).count) rules=\(profile.ruleCount)")
        if command == "--check" || command == "--import" || command == "--refresh" { return }
        if command == "--tun-test" {
            try await tunnel(store: store, id: id, profile: profile)
            return
        }
        guard ["--smoke","--benchmark","--watch-test"].contains(command) else { throw Failure("参数无效") }
        var prefs = store.prefs
        prefs.link = .local
        prefs.routing = command == "--benchmark" ? .direct : .rule
        let session = try Session(store: store, id: id, settings: prefs, port: 17897, apiPort: 19098)
        defer { session.stop() }
        let start = Date()
        let all = try await session.start()
        let ready = Int(-start.timeIntervalSinceNow * 1000)
        let api = session.api
        let count = profile.groups.filter { all[$0.tag] != nil }.count
        try require(count == profile.groups.count && !LocalPort.available(17897), "缺少策略组或监听端口")
        print("ready=\(ready)ms live=\(count) port=17897")
        fflush(stdout)
        if command == "--watch-test" { try await Task.sleep(nanoseconds: 30_000_000_000); return }
        if command == "--benchmark" { await session.waitForExit(); return }
        let denied = try? await Controller(port: 19098, token: "invalid").proxies()
        try require(denied == nil, "控制接口认证失败")
        try await api.mode(.direct)
        try await api.mode(.global)
        try await api.mode(.rule)
        if let group = profile.groups.first(where: { $0.adjustable && $0.members.count > 1 }),
           let old = all[group.tag]?["now"] as? String, let other = group.members.first(where: { $0 != old }) {
            try await api.select(group.tag, other)
            try require(try await api.proxies()[group.tag]?["now"] as? String == other, "切换未生效")
            try await api.select(group.tag, old)
        } else { throw Failure("缺少可切换策略组") }
        let alive = try await Policy.refresh(profile, api: api, force: true).success
        let latest = try await api.proxies()
        let valid = profile.groups.filter { g in
            guard g.ordered, let current = latest[g.tag]?["now"] as? String else { return false }
            return Policy.winner(g, healthy: Set(alive.keys), previous: all[g.tag]?["now"] as? String) == current
        }.count
        try require(valid == profile.groups.filter(\.ordered).count, "故障切换不符合订阅顺序")
        print("auth=OK mode=OK select=OK fallback=\(valid) successfulProbes=\(alive.count)")
        session.stop()
        await session.waitForExit()
        try require(LocalPort.available(17897) && LocalPort.available(19098), "退出后端口仍占用")
        print("shutdown=OK")
    }

    static func capture(_ path: String, _ args: [String]) async -> String {
        await Task.detached {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            p.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin"]
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return "" }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }.value
    }
    static func interface(_ address: String) async -> String {
        let result = await capture("/sbin/route", ["-n","get",address])
        let line = result.split(separator:"\n").first { $0.contains("interface:") }
        return line?.split(separator: " ").last.map(String.init) ?? ""
    }

    // Explicit, interactive diagnostic. No elevation is requested by the build or CI.
    static func networkState() async -> [String] {
        let dns = await capture("/usr/sbin/scutil", ["--dns"]).split(separator:"\n")
            .filter { $0.contains("nameserver[") || $0.contains("domain   ") || $0.contains("if_index") }
            .joined(separator:"\n")
        let proxy = await capture("/usr/sbin/scutil", ["--proxy"])
        let vpns = await capture("/usr/sbin/scutil", ["--nc","list"])
        return [dns, proxy, vpns]
    }

    static func tunnel(store: Store, id: String, profile: Profile,
                       created: ((Session)->Void)? = nil) async throws {
        let original = await networkState()
        let old = await interface("1.1.1.1")
        let privateRoute = await interface("100.100.100.100")
        try require(!old.isEmpty && !old.hasPrefix("utun"), "已有全局隧道，未改动现有连接")
        var prefs = store.prefs
        prefs.routing = .rule
        prefs.link = .tun
        let session = try Session(store: store, id: id, settings: prefs)
        defer { session.stop() }
        created?(session)
        var problem: Error?
        print("starting short test with installed service"); fflush(stdout)
        do {
            try Task.checkCancellation()
            try await session.start(shortTest: true)
            let new = await interface("1.1.1.1")
            let kept = await interface("100.100.100.100") == privateRoute
            print("TUN route=\(new.hasPrefix("utun")) privateRouteUnchanged=\(kept)"); fflush(stdout)
            try require(new.hasPrefix("utun") && (!privateRoute.hasPrefix("utun") || kept), "路由与预期不符")
            let before = try await session.api.call("/connections")["downloadTotal"] as? Int ?? 0
            let code = await capture("/usr/bin/curl", ["-q","--noproxy","*","--max-time","6","-s","-o","/dev/null","-w","%{http_code}","https://www.gstatic.com/generate_204"])
            let after = try await session.api.call("/connections")["downloadTotal"] as? Int ?? 0
            print("TUN HTTPS=\(code) coreTraffic=\(after > before)")
            try require(code == "204" && after > before, "整机 HTTPS 检查未通过")
            try require(try await session.api.proxies().count >= profile.groups.count, "策略组不可用")
        } catch { problem = error }
        session.stop()
        await session.waitForExit()
        let restored = await interface("1.1.1.1") == old
        let privateRestored = await interface("100.100.100.100") == privateRoute
        let same = await networkState() == original
        try require(restored && privateRestored && same && LocalPort.available(7897) && LocalPort.available(19097),
                    "网络状态和测试前不同，请检查系统网络设置")
        if let problem { throw problem }
        print("TUN shutdown=OK route restored=OK")
    }
}
