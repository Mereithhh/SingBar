import AppKit

extension ReplayTest {
    static func switchSources(_ parent:Store,port:String) async throws {
        let store = Store(root:parent.root.appendingPathComponent("switch"),bin:parent.bin)
        try store.prepare()
        let uri = "ss://aes-128-gcm:example@192.0.2.8:443#"
        let first = try await store.update(link:uri+"A")
        try store.add(first,name:"Home",initial:Preferences(link:.local))
        let m = Model(store,ports:(17897,19098))
        let startup = Startup(menuOnly:true,connect:.local)
        precondition(m.link == .local && m.setStartup(startup))
        func settled(_ expected:Model.Phase = .on) async {
            for await busy in m.$syncing.values where !busy { break }
            // finish() publishes .off before starting the next session.
            for await phase in m.$phase.values where phase == expected { break }
        }
        m.toggle()
        await settled()
        guard let original = m.active, m.online else { fatalError("start home") }
        defer { m.active?.stop() }
        let fd = openEcho(port); defer { close(fd) }
        m.update(link:uri+"B\n"+uri.replacingOccurrences(of:".8:",with:".9:")+"C",adding:"Work")
        await settled()
        precondition(m.sources.count == 2 && m.active === original && m.canSwitchSource)
        let home = m.sources[0], work = m.sources[1]
        let draft = ImportDraft()
        for action in ["replace","rename","add"] {
            draft.reset(action,name:"Test")
            draft.link = uri + "draft"
            draft.selectionChanged()
            precondition((draft.action.isEmpty && draft.name.isEmpty && draft.link.isEmpty) == (action != "add"))
        }
        precondition(m.switchRequest(home) == nil && m.switchRequest(work)?.requested.link == .local)
        m.joined = true
        precondition(m.switchRequest(work) == nil)
        m.joined = false
        m.pendingUpdate = SubscriptionUpdate(id:"pending",running:m.profile,next:m.profile)
        precondition(m.switchRequest(work) == nil)
        m.pendingUpdate = nil

        let stale = m.switchRequest(work)!
        let saved = Preferences(choices:["节点选择":"C"],link:.tun)
        let prefs = store.preferencesFile(work.key)
        try save(saved,prefs)
        m.switchSource(stale)
        await settled()
        precondition(m.error != nil && m.active === original && m.startup == startup)
        let plan = m.switchRequest(work)!
        precondition(plan.requested.link == .local && plan.requested.choices == saved.choices)
        precondition(plan.explanation.contains("不自动连接"))
        // Well-formed JSON with an invalid core option passes the snapshot reader.
        // The original TCP stream must keep working after the failed core check.
        let file = try store.directory(work.current).appendingPathComponent("profile.json")
        let intact = try Data(contentsOf:file)
        var bad = try parse(file)
        bad["invalid_config_option"] = true
        try write(try JSONSerialization.data(withJSONObject:bad),file)
        m.switchSource(plan)
        await settled()
        precondition(m.error?.contains("内核校验") == true && m.active === original && m.online)
        echo(fd)
        try write(intact,file)

        var attempts = 0
        m.switchSource(plan) { session in
            attempts += 1
            precondition(session.settings == plan.requested && session.settings.link == .local)
            precondition(store.index?.selected == home && store.index?.startup == startup)
            throw Failure("模拟启动失败")
        }
        precondition(!m.canSwitchSource)
        await settled()
        precondition(attempts == 1 && m.error?.contains("已恢复原订阅") == true && m.online)
        precondition(m.active?.id == first && m.startup == startup && store.index?.selected == home)
        precondition((try? load(Preferences.self,prefs)) == saved && !original.isRunning)
        close(openEcho(port))
        m.switchSource(plan) // Old sheet, same source, different session.
        precondition(!m.syncing && m.error?.contains("重新确认") == true)

        let next = m.switchRequest(work)!
        m.switchSource(next) { session in
            precondition(session.settings.link == .local)
            let state = try await session.start()
            precondition(session.ready && store.index?.selected == home && store.index?.startup == startup)
            return state
        }
        await settled()
        precondition(m.online && m.error == nil && m.current["节点选择"] == "C")
        precondition(store.index?.selected == work && store.prefs == next.requested && m.link == .local)
        precondition(m.startup == Startup() && store.index?.startup == nil && m.sources == [work,home])
        precondition(m.active?.id == work.current && m.profile?.nodeCount == 2 && !m.pending)
        close(openEcho(port))
        m.switchSource(m.switchRequest(home)!) { _ in fatalError("cancelled switch") }
        m.disconnect()
        await settled(.off)
        precondition(m.phase == .off && m.active == nil && store.index?.selected == work)
        print("source switch: preflight preserved TCP, recovery, delayed selection, local mode, cancellation passed")
    }
}
