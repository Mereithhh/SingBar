import AppKit
import ServiceManagement

private final class TestLogin:LoginService {
    var status = SMAppService.Status.notRegistered
    var approvalNeeded = false
    var deny = false
    var writes = 0
    func register() throws {
        writes += 1
        if deny { throw Failure("denied") }
        status = approvalNeeded ? .requiresApproval : .enabled
    }
    func unregister() throws {
        writes += 1
        if deny { throw Failure("denied") }
        status = .notRegistered
    }
}

extension ReplayTest {
    static func launchOptions(_ parent:Store,port:String) async throws {
        let system = TestLogin()
        let login = LoginItem(system)
        login.inspect()
        precondition(system.writes == 0 && login.status == .notRegistered)
        system.approvalNeeded = true
        login.set(true)
        precondition(login.status == .requiresApproval)
        system.status = .enabled
        login.inspect()
        precondition(login.status == .enabled && system.writes == 1)
        system.deny = true
        login.set(false)
        precondition(login.status == .enabled && login.problem != nil)
        system.deny = false
        login.set(false)
        precondition(login.status == .notRegistered && login.problem == nil)
        let store = Store(root:parent.root.appendingPathComponent("startup"),bin:parent.bin)
        try store.prepare()
        let local = Startup(menuOnly:true,connect:.local)
        let tun = Startup(menuOnly:true,connect:.tun)
        let input = "ss://aes-128-gcm:example@192.0.2.8:443#Example"
        let id = try await store.update(link:input)
        let example = #"{"outbounds":[{"type":"selector","tag":"Group","outbounds":["A","DIRECT"],"default":"DIRECT"},{"type":"shadowsocks","tag":"A","server":"192.0.2.8","server_port":443,"method":"aes-128-gcm","password":"fixture"},{"type":"direct","tag":"DIRECT"}]}"#
        let test = try await store.update(link:example)
        let directory = try store.directory(test)
        var profile = try store.profile(test)
        precondition(profile.selectorDefaults == ["Group":"DIRECT"])
        for cached in [true,false] {
            if !cached { profile.selectorDefaults = nil }
            let initial = try profile.selections(in:directory,preferences:Preferences())
            let changed = try profile.selections(in:directory,preferences:Preferences(choices:["Group":"A"]))
            let deleted = try profile.selections(in:directory,preferences:Preferences(choices:["Group":"Missing"]))
            precondition(initial == ["Group":"DIRECT"] && changed == ["Group":"A"] && deleted == initial)
        }
        let empty = Model(store)
        precondition(!empty.setStartup(local) && !empty.startsInMenuBar)
        try store.add(id,name:"One",initial:Preferences(link:.local))
        let original = Model(store)
        original.setup(automatic:true)
        precondition(original.phase == .off && !original.startsInMenuBar)
        precondition(!original.setStartup(tun) && original.setStartup(local))
        let m = Model(store,ports:(17897,19098))
        let desktop = Desktop(model:m)
        precondition(m.startsInMenuBar && m.startup == local)
        m.setup(automatic:true)
        for await phase in m.$phase.values where phase == .on || phase == .off { break }
        precondition(m.online && m.active?.ready == true && m.link == .local)
        precondition(!desktop.dash.running && !desktop.dash.visible)
        let fd = openEcho(port)
        echo(fd)
        close(fd)
        // Another process owns the test port. Do not start a second core or
        // authenticate in an attempt to recover from this conflict.
        let other = Model(store,ports:(17897,19098))
        other.setup(automatic:true)
        precondition(other.phase == .off && other.active == nil && other.error != nil && !other.managingService)
        m.disconnect()
        for await phase in m.$phase.values where phase == .off { break }
        precondition(m.active == nil && !desktop.dash.running)
        let missing = store.prefsURL
        try Store.fm.removeItem(at:missing)
        let damaged = Model(store)
        damaged.connectAtLaunch(tunnelReady:false,conflict:false)
        precondition(damaged.active == nil && damaged.error != nil && !damaged.managingService)
        try save(Preferences(link:.local),missing)
        m.setLink(.tun)
        precondition(m.startup.connect == nil && store.index?.startup?.connect == nil)
        m.serviceReady = false
        precondition(!m.setStartup(tun))
        m.serviceReady = true
        precondition(m.setStartup(tun))
        let blocked = Model(store)
        blocked.connectAtLaunch(tunnelReady:false,conflict:false)
        precondition(blocked.phase == .off && !blocked.managingService && blocked.error?.contains("整机服务") == true)
        blocked.connectAtLaunch(tunnelReady:true,conflict:true)
        precondition(blocked.active == nil && !blocked.managingService && blocked.error?.contains("Clash") == true)
        blocked.setLink(.local)
        precondition(blocked.setStartup(local))
        let revision = try await store.update(link:input)
        try store.promote(revision)
        precondition(Model(store).startup == local)
        let next = try await store.update(link:input)
        try store.promote(next,replacingSource:true)
        precondition(Model(store).startup == Startup(menuOnly:true))
        let after = Model(store)
        precondition(after.setStartup(local))
        let backup = try await store.update(link:input)
        try store.add(backup,name:"Backup",activate:false)
        precondition(Model(store).startup == local)
        try store.removeSource(store.index!.sources[1].id)
        precondition(Model(store).startup == local)
        try store.add(try await store.update(link:input),name:"Switched")
        precondition(Model(store).startup == Startup())
        try store.selectSource(store.index!.sources[1].id)
        precondition(Model(store).startup == Startup())
        print("old and indexed selectors, simulated login states, menu-only launch, auto-connect echo, busy port, missing prefs, blocked tunnel and source isolation OK")
    }
}
