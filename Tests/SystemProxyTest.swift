import AppKit
import Darwin

extension ReplayTest {
    // No launchd connection, privilege prompt or system network changes.
    static func systemProxy(_ parent:Store) async throws {
        splitDNS()
        let initial:SystemProxy.Values = ["HTTPEnable":0,"ExceptionsList":["*.example.test"]]
        let settings = SystemProxy.proposal(initial)!
        precondition(SystemProxy.matches(settings) && !SystemProxy.matches(initial))
        for name in ["HTTPEnable","HTTPSEnable","SOCKSEnable","ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"] {
            precondition(SystemProxy.proposal([name:1]) == nil && SystemProxy.proposal([name:"unknown"]) == nil)
        }
        for scheme in ["http","https"] {
            for name in ["example.org","localhost","127.0.0.1","skip.example.test"] {
                let url = URL(string:scheme+"://"+name)!
                precondition(SystemProxy.selected(for:url,settings:settings) == (name == "example.org"))
            }
        }
        let store = Store(root:parent.root.appendingPathComponent("proxy test"),bin:parent.bin)
        try store.prepare()
        let id = try await store.update(link:"ss://aes-128-gcm:example@192.0.2.8:443#Example")
        try store.add(id,name:"Check",initial:Preferences(link:.system))
        let model = Model(store)
        precondition(model.link == .system && model.phase == .off && model.startup.connect == nil)
        model.serviceInstalled = true
        model.serviceReady = true
        model.proxySupported = false
        let startup = Startup(menuOnly:true,connect:.system)
        precondition(!model.setStartup(startup) && model.needsProxyUpgrade)
        model.proxySupported = true
        precondition(model.setStartup(startup))
        let older = Model(store)
        older.proxySupported = false
        older.connectAtLaunch(tunnelReady:true,conflict:false)
        precondition(older.phase == .off && !older.managingService && older.active == nil && older.error != nil)
        model.setLink(.local)
        precondition(store.index?.startup?.connect == nil && model.link == .local)
        for link in [Link.tun,.system] {
            let (dir,_,_) = try store.makeRun(id:id,settings:Preferences(link:link),port:7897,apiPort:19097)
            defer { try? Store.fm.removeItem(at:dir) }
            let system = link == .system
            let (payload,rendered) = try Tunnel.packet(directory:dir,short:true,system:system)
            let packet = try JSONDecoder().decode(TunnelMessage.self,from:payload)
            let header = payload.count | (system ? TunnelMessage.proxyFlag : 0)
            let decoded = try TunnelMessage.decodeLength(header)
            precondition(decoded.count == payload.count && decoded.system == system)
            precondition((header > TunnelMessage.maxSize) == system)
            precondition((try? packet.validated(system:!system)) == nil)
            let clean = try JSONSerialization.jsonObject(with:packet.validated(system:system)) as! JSON
            let preflight = try JSONSerialization.jsonObject(with:rendered) as! NSDictionary
            precondition(preflight.isEqual(to:clean))
            let listeners = clean["inbounds"] as! [JSON]
            let types = listeners.compactMap { $0["type"] as? String }
            precondition(types == (system ? ["mixed"] : ["tun","mixed"]))
            precondition(listeners.last?["listen"] as? String == "127.0.0.1")
            precondition(listeners.last?["listen_port"] as? Int == SystemProxy.port)
        }
        for bad in [0,TunnelMessage.proxyFlag,TunnelMessage.maxSize+1,0xffffffff] {
            precondition((try? TunnelMessage.decodeLength(bad)) == nil)
        }
        print("proxy: native CFNetwork HTTP(S), bypass, conflict, startup approval, legacy header rejection and no TUN OK")
        try await monitorProxy()
    }
    private static func splitDNS() {
        func accepts(_ name:String, _ ip:String, file:Bool = false) -> Bool {
            var server:JSON = ["type":"hosts","tag":"tailnet-hosts","predefined":[name:[ip]]]
            if file { server["path"] = ["/etc/hosts"] }
            return (try? TunnelMessage.validate(server,"dns.servers")) != nil
        }
        precondition(accepts("build-2","100.64.0.1") && accepts("db","100.127.255.254"))
        for value in ["", "-a", "a-", "localhost", "x.example", "*", String(repeating:"a",count:64)] {
            precondition(!accepts(value,"100.64.0.1"))
        }
        for value in ["127.0.0.1", "100.63.0.1", "100.128.0.1", "100.64..0.1", "100.64.0.999"] {
            precondition(!accepts("db",value))
        }
        precondition(!accepts("db","100.64.0.1",file:true))
        let dns:JSON = ["servers":[["tag":"mesh","type":"udp","server":"100.100.100.100","detour":"gateway"]],
            "rules":[["domain_suffix":["mesh.example","MESH.EXAMPLE",".","com","a.local","*.test","bad..test","127.0.0.1"],"server":"mesh"] as JSON,
                     ["domain_suffix":["skip.example"],"server":"mesh","clash_mode":"direct"] as JSON,
                     ["domain_suffix":["other.example"],"server":"public"] as JSON]]
        var config:JSON = ["inbounds":[["type":"tun"]],"route":["rules":[["action":"hijack-dns"]]],"dns":dns]
        let zones = SplitDNS.zones(config)
        precondition(zones == ["mesh.example"])
        let proposal = SplitDNS.proposal(zones)!
        precondition(proposal["ServerAddresses"] as? [String] == ["172.19.0.2"])
        precondition(proposal["SupplementalMatchDomainsNoSearch"] as? Int == 0)
        precondition(proposal["SupplementalMatchDomains"] as? [String] == ["mesh.example"])
        precondition(SplitDNS.proposal([""]) == nil && SplitDNS.proposal([]) == nil)
        config["inbounds"] = [["type":"mixed"]]
        precondition(SplitDNS.zones(config).isEmpty)
        config["inbounds"] = [["type":"tun"]]
        config["route"] = ["rules":[]]
        precondition(SplitDNS.zones(config).isEmpty)
        print("split DNS: only explicit MagicDNS suffixes over TUN, short-name expansion, no root or wildcards OK")
    }
    private static func monitorProxy() async throws {
        var endpoints = [Int32](repeating:0,count:2)
        precondition(socketpair(AF_UNIX,SOCK_STREAM,0,&endpoints) == 0)
        defer { endpoints.forEach { close($0) } }
        var selected = true
        var lost = 0
        let monitor = try ProxyMonitor(selected:{selected},allowed:{ _ in true }) { lost += 1 }
        try await monitor.activate(peer:endpoints[0])
        var ack:UInt8 = 0
        precondition(recv(endpoints[1],&ack,1,MSG_DONTWAIT) == 1 && ack == 2)
        monitor.changed()
        precondition(lost == 0)
        selected = false
        monitor.changed()
        monitor.changed()
        precondition(lost == 1)
        let busy = try ProxyMonitor(selected:{true},allowed:{ _ in false }) { fatalError() }
        do { try await busy.activate(peer:endpoints[0]); fatalError("existing proxy must block activation") }
        catch is Failure {}
        busy.stop()
        precondition(recv(endpoints[1],&ack,1,MSG_DONTWAIT) == -1 && errno == EAGAIN)
        for cancel in [true,false] {
            let pending = try ProxyMonitor(selected:{false},allowed:{ _ in true }) { fatalError() }
            Task { @MainActor in
                if cancel { pending.stop() } else { pending.changed(final:true) }
            }
            do { try await pending.activate(peer:endpoints[0]); fatalError("unverified proxy reported ready") }
            catch is Failure {}
            pending.stop()
        }
        print("proxy: separate activation, ownership loss, refusal, cancellation and verification timeout OK")
    }
}
