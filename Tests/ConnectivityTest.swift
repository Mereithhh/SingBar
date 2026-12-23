import Foundation
import Security

// Trust only this run's loopback certificate, only inside this test session.
private final class TestSite:NSObject,URLSessionDelegate,@unchecked Sendable {
    let anchor:SecCertificate
    init(_ root:URL) throws {
        let data = try Data(contentsOf:root.appendingPathComponent("cert.der"))
        anchor = SecCertificateCreateWithData(nil,data as CFData)!
    }
    func urlSession(_ session:URLSession,didReceive challenge:URLAuthenticationChallenge,
                    completionHandler:@escaping(URLSession.AuthChallengeDisposition,URLCredential?)->Void) {
        guard challenge.protectionSpace.host == "check.invalid", let trust = challenge.protectionSpace.serverTrust,
              SecTrustSetNetworkFetchAllowed(trust,false) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust,[anchor] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true) == errSecSuccess,
              SecTrustEvaluateWithError(trust,nil) else { completionHandler(.cancelAuthenticationChallenge,nil); return }
        completionHandler(.useCredential,URLCredential(trust:trust))
    }
}

extension ReplayTest {
    static func website(_ parent:Store,exitPort:Int) async throws {
        let store = Store(root:parent.root.appendingPathComponent("web-check"),bin:parent.bin)
        try store.prepare()
        let id = String(repeating:"a",count:24), dir = try store.directory(id)
        try Store.fm.createDirectory(at:dir,withIntermediateDirectories:false)
        let members = ["Exit","Other"] + (3...100).map { "Node \($0)" }
        let group = Group(tag:"Group",type:"select",members:members,url:Connectivity.target.absoluteString,probes:nil,interval:nil)
        let profile = Profile(groups:[group],primary:group.id,nodeCount:members.count,ruleCount:1,updated:Date().timeIntervalSince1970)
        try save(profile,dir.appendingPathComponent("meta.json"))
        var exits:[JSON] = [["type":"selector","tag":"Group","outbounds":members]]
        for tag in members {
            exits.append(["type":"socks","tag":tag,"server":"127.0.0.1","server_port":exitPort])
        }
        let cfg:JSON = ["inbounds":[["type":"tun"],["type":"mixed","listen":"127.0.0.1","tag":"test"]],
                        "outbounds":exits,"route":["final":"Group"]]
        try write(try JSONSerialization.data(withJSONObject:cfg),dir.appendingPathComponent("profile.json"))
        try store.promote(id)
        let m = Model(store,ports:(17897,19098))
        m.setLink(.local); m.toggle()
        for await phase in m.$phase.values where phase == .on || phase == .off { break }
        precondition(m.online && m.connectivity == nil && m.connectivityTask == nil)
        let session = m.active!, api = session.api
        defer { session.stop() }
        let url = URL(string:"https://check.invalid/ok")!
        let peer = SocketKey(network:"TCP",source:"127.0.0.1",sourcePort:45678,
                             target:"127.0.0.1",targetPort:17897)!
        let source:JSON = ["host":"check.invalid","destinationPort":"443","network":"tcp",
                           "type":"mixed/test","sourceIP":"127.0.0.1","sourcePort":"45678"]
        func lookup(_ rows:[JSON]) throws -> Connection? {
            let packet:JSON = ["connections":rows,"downloadTotal":0,"uploadTotal":0]
            let frame = try Frame(bytes:JSONSerialization.data(withJSONObject:packet),lookupPort:api.proxyPort)
            return Connectivity.match(peer,frame:frame,url:url)
        }
        let one:JSON = ["id":"one","start":"1","metadata":source,"chains":["Exit"]]
        let duplicate:JSON = ["id":"two","start":"2","metadata":source,"chains":["Other"]]
        let exact = try lookup([one]), ambiguous = try lookup([one,duplicate]), gone = try lookup([])
        precondition(exact?.exit == "Exit" && ambiguous == nil && gone == nil)
        for field in [["host":"another.invalid"],["destinationPort":"80"],["sourcePort":"34567"]] {
            var other = one
            other["metadata"] = source.merging(field) { _,new in new }
            let candidate = try lookup([other])
            precondition(candidate == nil)
        }
        let rejected = await Connectivity.check(api,url:url)
        guard case .certificate = rejected else { fatalError("Untrusted test site: \(rejected)") }
        let site = try TestSite(parent.root)
        m.runConnectivity { await Connectivity.check($0,url:url,delegate:site) }
        m.runConnectivity { _ in fatalError("Already running") }
        await m.connectivityTask?.value
        guard case .reached(_,let row?) = m.connectivity?.outcome else { fatalError("Expected exit: \(String(describing:m.connectivity))") }
        precondition(row.exit == "Exit" && row.host == "check.invalid" && !row.direct && row.route.contains("Group"))
        for (path,code) in [("redirect",302),("portal",200)] {
            let result = await Connectivity.check(api,url:url.deletingLastPathComponent().appendingPathComponent(path),delegate:site)
            precondition(result == .unexpected(code),"Expected \(code), got \(result)")
        }
        precondition(m.current[group.id] == "Exit" && m.online)
        var state:[String:JSON] = ["A":["all":["B"],"now":"B"],"B":["all":["C"],"now":"C"],"C":["type":"Socks"]]
        precondition(Connectivity.leaf("A",in:state) == "C")
        state["C"] = ["all":["A"],"now":"A"]
        precondition(Connectivity.leaf("A",in:state) == nil)
        state["C"] = ["all":["A"],"now":"missing"]
        precondition(Connectivity.leaf("A",in:state) == nil)
        let counter = parent.root.appendingPathComponent("attempts")
        precondition(!Store.fm.fileExists(atPath:counter.path))
        m.testSelected(group.tag)
        await m.connectivityTask?.value
        precondition(m.connectivity?.outcome == .node("Exit",nil))
        let single = try Data(contentsOf:counter).count
        let batch = try await Policy.refresh(profile,api:api,force:true)
        let all = try Data(contentsOf:counter).count - single
        precondition(single == 1 && all == 100 && batch.failed.count == 100)
        print("100 manual nodes, loopback SOCKS requests: selected \(single), all \(all)")
        m.select(group,"Other")
        precondition(m.connectivity == nil)
        for await busy in m.$applying.values where !busy { break }
        m.runConnectivity { _ in .reached(1,row) }
        let stale = m.connectivityTask
        m.clearConnectivity()
        m.runConnectivity { _ in .timeout }
        await stale?.value
        await m.connectivityTask?.value
        precondition(m.connectivity?.outcome == .timeout)
        m.pathChanged(offline:true)
        precondition(m.connectivity == nil)
        m.runConnectivity { _ in .reached(1,row) }
        let pending = m.connectivityTask
        m.disconnect()
        await pending?.value
        await session.waitForExit()
        precondition(m.connectivity == nil && m.connectivityTask == nil)
        print("Web check: TLS, 204 via exact SOCKS exit, redirect, portal, switch, cancellation and disconnect passed")
    }
}
