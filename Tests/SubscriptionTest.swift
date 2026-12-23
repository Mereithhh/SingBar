import AppKit

extension ReplayTest {
    // Replace the download only. Use the bundled converter, both validators,
    // the actual index and an isolated local sing-box process throughout.
    static func subscription(_ parent:Store,port:String) async throws {
        let root = parent.root.appendingPathComponent("refresh")
        let store = Store(root:root,bin:root.appendingPathComponent("bundle"))
        try store.prepare()
        let resources = store.sync.deletingLastPathComponent()
        try Store.fm.createDirectory(at:resources,withIntermediateDirectories:true)
        try Store.fm.createSymbolicLink(at:store.bin.appendingPathComponent("Helpers"),
                                        withDestinationURL:parent.bin.appendingPathComponent("Helpers"))
        try Store.fm.createSymbolicLink(at:resources.appendingPathComponent("real"),
                                        withDestinationURL:parent.sync.deletingLastPathComponent())
        let stub = """
        require_relative 'real/sync'
        class Fixture < Subscription
          def download(uri, **options)
            fixture = File.expand_path('../..',__dir__)
            File.open(File.join(fixture,'requests'),'a') { |f| f.write('x') }
            return [File.read(File.join(fixture,'sites')),nil] if options[:provider] && uri.host=='rules.example.org'
            metadata(JSON.parse(File.read(File.join(fixture,'headers'))))
            File.read(File.join(fixture,'body'))
          end
        end
        abort unless ARGV.length == 2 || [%w[--stdin auto],%w[--stdin online]].include?(ARGV.drop(2))
        Fixture.new(ARGV[1],ARGV[0]).snapshot(link:ARGV[2] ? STDIN.read : nil,mode:ARGV[3] || 'auto')
        """
        try write(Data(stub.utf8),store.sync)
        let a = "ss://aes-128-gcm:example@192.0.2.8:443#A"
        let b = "ss://aes-128-gcm:example@192.0.2.9:443#B"
        func response(_ body:String,used:Int = 100,hours:Int = 6) throws {
            try write(Data(body.utf8),root.appendingPathComponent("body"))
            try save(["subscription-userinfo":"download=\(used); total=1024",
                      "profile-update-interval":String(hours)],root.appendingPathComponent("headers"))
        }
        try response(a)
        let link = "https://example.org/subscription"
        let m = Model(store,ports:(17897,19098))
        let request = ImportPreview.Request(link:link,mode:"auto",replacing:false,selected:nil)
        let preview = try await ImportPreview(store:store,request:request)
        let first = preview.id
        precondition(store.index == nil && !m.syncing && m.profile == nil && m.active == nil)
        precondition(preview.profile.generatedGroup == true && preview.profile.generatedRoute == true)
        precondition(preview.profile.quota?["download"] == 100)
        try response(b)
        m.update(link:link,adding:"Example",preview:preview)
        for await busy in m.$syncing.values where !busy { break }
        let requests = try Data(contentsOf:root.appendingPathComponent("requests"))
        precondition(m.error == nil && requests.count == 1 && store.index?.current == first)
        precondition(m.current["节点选择"] == "A" && !m.online && m.link == .local)
        print("remote import preview: one request, same checked snapshot committed, no connection OK")
        var approvals = 0
        let approval = m.afterApproval { _ in approvals += 1 }
        m.saveWithoutConnecting()
        approval()
        precondition(approvals == 0)
        precondition(m.setStartup(Startup(connect:.local)))
        m.toggle()
        for await phase in m.$phase.values where phase == .on || phase == .off { break }
        guard let original = m.active, m.online else { fatalError("local proxy") }
        defer { m.active?.stop() }
        let fd = openEcho(port); defer { close(fd) }
        let replacement = try await ImportPreview(store:store,request:.init(link:link,mode:"auto",
                                                 replacing:true,selected:store.index?.selected))
        precondition(m.active === original && store.index?.current == first && !m.pending)
        echo(fd)
        func refresh(automatic:Bool = false) async {
            m.update(automatic:automatic)
            for await busy in m.$syncing.values where !busy { break }
            precondition(m.online && m.error == nil && m.startup.connect == .local)
        }
        try response(a,used:200,hours:24)
        await refresh()
        precondition(!m.pending && m.profile?.quota?["download"] == 200 && m.profile?.refreshHours == 24)
        precondition(m.active === original && store.index?.current == first && !m.canUndo && m.canSwitchToTunnel)
        echo(fd)
        try response(b)
        await refresh(automatic:true)
        precondition(m.pending && !m.canSwitchToTunnel && m.profile?.nodeCount == 1)
        let stale = m.pendingUpdate!.id
        let outdated = try? replacement.take(in:store,link:link,mode:"auto",replacing:true)
        precondition(outdated == nil && store.index?.current == stale && store.index?.previous == first)
        await refresh()
        precondition(m.pendingUpdate?.id == stale && store.index?.previous == first)
        echo(fd)
        try response(a)
        await refresh(automatic:true)
        precondition(m.active === original && !m.pending && store.index?.current == first && store.index?.previous == stale)
        try response(b + "\n" + b.replacingOccurrences(of:"#B",with:"#C"))
        await refresh()
        let next = m.pendingUpdate!
        precondition(next.summary.contains("1 → 2") && m.active === original && m.canApplyUpdate)
        m.applyUpdate(stale)
        precondition(!m.syncing)
        // A damaged pending file must never take the live core down.
        let file = try store.directory(next.id).appendingPathComponent("profile.json")
        let intact = try Data(contentsOf:file)
        try write(Data("{}".utf8),file)
        m.applyUpdate(next.id)
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.error != nil && m.online && m.active === original)
        echo(fd)
        try write(intact,file)
        m.applyUpdate(next.id)
        for await busy in m.$syncing.values where !busy { break }
        for await phase in m.$phase.values where phase == .on { break }
        precondition(m.active?.id == next.id && !m.pending && m.profile?.nodeCount == 2)
        precondition(m.current["节点选择"] == "B" && !original.isRunning && store.index?.previous == first)
        close(openEcho(port))
        try response(a)
        await refresh()
        let failed = m.pendingUpdate!.id
        var attempts = 0
        m.applyUpdate(failed) { session in
            attempts += 1
            precondition(session.settings.link == .local && session.id == failed)
            throw Failure("模拟启动失败")
        }
        for await busy in m.$syncing.values where !busy { break }
        for await phase in m.$phase.values where phase == .on { break }
        precondition(attempts == 1 && m.error?.contains("已恢复上版配置") == true && !m.pending)
        precondition(m.active?.id == next.id && store.index?.current == next.id && store.index?.previous == failed)
        precondition(!m.managingService && m.startup.connect == .local && m.current["节点选择"] == "B")
        close(openEcho(port))
        m.disconnect()
        for await phase in m.$phase.values where phase == .off { break }
        try response(b + "\n" + b.replacingOccurrences(of:"#B",with:"#C"))
        let candidate = try await store.update(link:link)
        precondition(candidate != next.id)
        let old = try store.directory(next.id), new = try store.directory(candidate)
        let data = Data("SRS-1".utf8)
        try write(data,old.appendingPathComponent("rules-0.srs"))
        func matches() throws -> Bool { try store.mergeRefresh(candidate,into:next.id) }
        var same = try matches()
        precondition(!same)
        try write(Data("SRS-2".utf8),new.appendingPathComponent("rules-0.srs"))
        same = try matches()
        precondition(!same)
        try write(data,new.appendingPathComponent("rules-0.srs"))
        let meta = new.appendingPathComponent("meta.json")
        var contents = try parse(meta)
        contents["ruleFiles"] = ["fixture":["etag":"updated"]]
        let groups = contents["groups"]
        contents["groups"] = []
        try write(try JSONSerialization.data(withJSONObject:contents),meta)
        same = try matches()
        precondition(!same)
        contents["groups"] = groups
        try write(try JSONSerialization.data(withJSONObject:contents),meta)
        same = try matches()
        let updated = try parse(old.appendingPathComponent("meta.json"))
        precondition(same && (updated["ruleFiles"] as? JSON)?["fixture"] != nil)
        precondition(store.index?.previous == failed && !Store.fm.fileExists(atPath:new.path))
        let legacy = Store(root:root.appendingPathComponent("legacy"),bin:store.bin)
        try legacy.prepare()
        for file in ["body","headers"] {
            try Store.fm.copyItem(at:root.appendingPathComponent(file),to:legacy.root.appendingPathComponent(file))
        }
        let initial = try await legacy.update(link:link)
        try legacy.promote(initial)
        try Store.fm.moveItem(at:legacy.directory(initial).appendingPathComponent("source.json"),
                              to:legacy.root.appendingPathComponent("source.json"))
        let reused = try await legacy.update()
        precondition(reused == initial)
        print("refresh: same socket, quota, pending edit/revert, stale action, preflight, real reconnect, startup recovery and rule bytes OK")
        try response("""
        proxies:
          - {type: ss, name: Test, server: 192.0.2.5, port: 443, cipher: aes-128-gcm, password: example}
        rule-providers:
          sites: {type: http, behavior: domain, format: text, url: "https://rules.example.org/list"}
        rules:
          - RULE-SET,sites,Test
          - MATCH,DIRECT
        """)
        let sites = root.appendingPathComponent("sites")
        try write(Data("+.example.org\n".utf8),sites)
        let sets = Store(root:root.appendingPathComponent("rules"),bin:store.bin)
        try sets.prepare()
        let online = try await ImportPreview(store:sets,request:.init(link:link,mode:"online",replacing:false,selected:nil))
        precondition(online.profile.ruleSets?.remote == 1 && online.profile.ruleSets?.entries == 1)
        let saved = try online.take(in:sets,link:link,mode:"online",replacing:false)
        try sets.promote(saved)
        var settings = Preferences()
        settings.link = .local
        try await sets.preflight(saved,settings:settings,ports:(17897,19098))
        for mode in [Link.tun,.system] {
            settings.link = mode
            let (run,_,_) = try sets.makeRun(id:saved,settings:settings,port:7897,apiPort:19097)
            defer { try? Store.fm.removeItem(at:run) }
            _ = try Tunnel.packet(directory:run,short:false,system:mode == .system)
        }
        let sameRules = try await sets.update()
        precondition(sameRules == saved)
        try write(Data("unsupported.*.test\n".utf8),sites)
        let broken = try? await sets.update()
        precondition(broken == nil && sets.index?.current == saved)
        try write(Data("+.changed.test\n".utf8),sites)
        let changed = try await sets.update()
        precondition(changed != saved && sets.index?.current == saved)
        try sets.promote(changed)
        precondition(sets.index?.previous == saved)
        try sets.rollback()
        precondition(sets.index?.current == saved)
        print("online rules: preview, compiled snapshot, unchanged refresh, failed refresh and changed bytes OK")
    }
}
