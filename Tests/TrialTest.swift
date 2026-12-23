import Combine
import Darwin
import Foundation

extension ReplayTest {
    static func trial(_ parent:Store,port:String) async throws {
        let uri = "ss://aes-128-gcm:example@192.0.2.8:443#Example"
        let first = Store(root:parent.root.appendingPathComponent("existing proxy"),bin:parent.bin)
        try first.prepare()
        let fixed = (17897,19098)
        let original = Model(first,ports:fixed)
        original.update(link:uri,adding:"Existing",connect:true)
        for await busy in original.$syncing.values where !busy { break }
        for await phase in original.$phase.values where !phase.busy { break }
        precondition(original.online)
        let held = openEcho(port)
        let store = Store(root:parent.root.appendingPathComponent("trial"),bin:parent.bin)
        try store.prepare()
        let m = Model(store,ports:fixed)
        m.update(link:uri,adding:"New",connect:true)
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.canTryLocal && m.active == nil && m.error?.contains("17897") == true)
        let source = m.trialCandidate!
        m.testTunnel()
        precondition(m.phase == .off && !m.managingService && m.trialCandidate == source)
        var stale = source
        stale.current = "expired"
        m.tryLocal(stale)
        precondition(m.active == nil && m.trialCandidate == source)
        let other = Model(store,ports:(try LocalPort.temporaryPair(avoiding:fixed).0,fixed.1))
        other.toggle()
        precondition(other.error?.contains("19098") == true && other.trialCandidate == source)
        other.error = nil
        precondition(other.trialCandidate == nil)
        echo(held)

        m.setLink(.tun)
        precondition(m.trialCandidate == nil)
        m.serviceReady = true
        let startup = Startup(menuOnly:true,connect:.tun)
        precondition(m.setStartup(startup))
        m.connectAtLaunch(tunnelReady:true,conflict:true)
        precondition(m.phase == .off && !m.managingService && m.trialCandidate == source)
        let prefs = store.prefs
        do {
            _ = try Session(store:store,id:source.current,settings:prefs,temporary:true)
            preconditionFailure("temporary sessions must not accept a service mode")
        } catch { }
        m.tryLocal(source)
        for await phase in m.$phase.values where !phase.busy { break }
        precondition(m.online && m.usingTrial && m.link == .local && !m.managingService)
        precondition(!m.canSwitchSource && !m.canSwitchToTunnel && !m.canEditStartup && !m.canTryLocal)
        precondition(m.trialCandidate == nil && m.error == nil && m.preferences == prefs && prefs.link == .tun)
        let session = m.active!
        let proxy = session.api.proxyPort, control = session.api.port
        precondition(Set([proxy,control,fixed.0,fixed.1]).count == 4 && session.ready)
        precondition(m.endpoint == "127.0.0.1:\(proxy)" && m.subtitle.contains(m.endpoint))
        let config = try parse(session.directory.appendingPathComponent("config.json"))
        let inputs = config["inbounds"] as! [JSON]
        precondition(inputs.count == 1 && inputs[0]["type"] as? String == "mixed")
        precondition(inputs[0]["listen"] as? String == "127.0.0.1" && inputs[0]["listen_port"] as? Int == proxy)
        let guest = try GuestChrome(port:proxy,temporary:store.root)
        defer { guest.clean() }
        let options = guest.process(URL(fileURLWithPath:"/usr/bin/true")).arguments!
        precondition(options.contains("--proxy-server=http://" + m.endpoint))
        let second = openEcho(port,proxy:proxy)
        echo(held)
        let frame = try await session.api.frame()
        precondition(!frame.rows.isEmpty)
        close(second)
        m.toggle()
        for await phase in m.$phase.values where phase == .off { break }
        precondition(!m.usingTrial && m.canTryLocal && m.link == .tun && m.endpoint == "127.0.0.1:17897")
        precondition(m.startup == startup && store.index?.startup == startup && store.prefs == prefs)
        precondition(store.index?.selected == source && !Store.fm.fileExists(atPath:session.directory.path))
        precondition(LocalPort.available(proxy) && LocalPort.available(control))
        echo(held)
        close(held)
        original.disconnect()
        for await phase in original.$phase.values where phase == .off { break }
        m.setLink(.local)
        m.toggle()
        for await phase in m.$phase.values where !phase.busy { break }
        precondition(m.online && !m.usingTrial && m.controller?.proxyPort == fixed.0 && m.controller?.port == fixed.1)
        close(openEcho(port))
        m.disconnect()
        for await phase in m.$phase.values where phase == .off { break }
        print("temporary local trial: held connection, both port conflicts, manual opt-in, traffic, startup, cleanup and fixed reconnect OK")
    }
}
