import Foundation

@main enum TailnetTest {
    typealias Object = [String:Any]
    static func main() throws {
        let path = URL(fileURLWithPath:CommandLine.arguments[1])
        let source = try Data(contentsOf:path)
        let raw = try JSONSerialization.jsonObject(with:source) as! Object
        let info = TailnetNames(raw)!
        precondition(info.live != nil && info.addresses.count == 1 && info.suffixes == ["mesh.example"])
        let net = info.live!.network
        precondition(net.contains("100.70.0.8") && !net.contains("100.71.0.8"))
        precondition(net.outside.count == 16 && Set(net.outside).count == 16)
        precondition(TailnetNames.Network("100.64.0.0/9") == nil)
        precondition(TailnetNames.Network("100.64.0.1/16") == nil)
        precondition(TailnetNames.Network("127.0.0.0/10") == nil)

        var local = raw
        TailnetNames.prepare(&local)
        let localRules = (local["route"] as! Object)["rules"] as! [Object]
        precondition(localRules.filter { $0["action"] as? String == "resolve" }.count == 1)
        for system in [false,true] {
            var config = raw
            if system { config["inbounds"] = [["type":"mixed"]] }
            let wire = TunnelMessage(config:try JSONSerialization.data(withJSONObject:config),rules:[:],shortTest:false)
            let checked = try wire.validated(system:system,prepareForRun:true)
            let staged = try JSONSerialization.jsonObject(with:checked) as! Object
            precondition((staged["route"] as! NSDictionary).isEqual(local["route"]!))
            try checked.write(to:path.deletingLastPathComponent().appendingPathComponent(system ? "system.json":"tun.json"))
        }
        // Synthesized actions are never accepted from untrusted input.
        let injected = TunnelMessage(config:try JSONSerialization.data(withJSONObject:local),rules:[:],shortTest:false)
        precondition((try? injected.validated()) == nil)
        for mutation in 0...6 {
            var changed = raw, dns = raw["dns"] as! Object, route = raw["route"] as! Object
            var servers = dns["servers"] as! [Object], rules = dns["rules"] as! [Object]
            var policy = route["rules"] as! [Object]
            switch mutation {
            case 0: servers[1]["server"] = "1.1.1.1"
            case 1: rules.append(["domain_suffix":["second.example"],"server":"mesh"])
            case 2: rules.insert(["domain_suffix":["example"],"server":"public"],at:1)
            case 3: servers[1]["detour"] = "other"
            case 4: policy[1]["override_address"] = "100.70.0.2"
            case 5: policy[3]["ip_cidr"] = ["100.71.0.0/16"]
            default: servers[0]["path"] = ["/etc/hosts"]
            }
            dns["servers"] = servers; dns["rules"] = rules; route["rules"] = policy
            changed["dns"] = dns; changed["route"] = route
            let before = changed as NSDictionary
            TailnetNames.prepare(&changed)
            precondition(before.isEqual(changed))
        }
        try JSONSerialization.data(withJSONObject:local).write(to:path)
    }
}
