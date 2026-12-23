import Foundation

// The helper never receives an executable, an absolute file path, or an argument list.
// Decode a bounded data message, whitelist the current subscription schema, then
// reconstruct machine-wide settings. Unknown capabilities fail closed.
struct TunnelMessage: Codable {
    static let maxSize = 32 * 1024 * 1024
    // A v1/v2 helper rejects this as oversized. Never let a request for
    // HTTP(S) proxying start a legacy TUN or install a default route.
    static let proxyFlag = 1 << 31
    static func decodeLength(_ header:Int) throws -> (count:Int,system:Bool) {
        let count = header & ~proxyFlag
        try check(count > 0 && count <= maxSize)
        return (count,header & proxyFlag != 0)
    }
    let config: Data
    let rules: [String:Data]
    let shortTest: Bool
    enum Invalid: Error { case request }
    static func check(_ flag: Bool) throws { if !flag { throw Invalid.request } }
    typealias Object = [String:Any]
    static let fields: [String:Set<String>] = [
        "": ["log","dns","outbounds","route","inbounds","experimental"],
        "log":["level"], "dns":["final","rules","servers","strategy"],
        "dns.servers":["type","tag","server","server_port","detour","domain_resolver"],
        "dns.rules":["clash_mode","domain","domain_suffix","rule_set","server","query_type"],
        "route":["auto_detect_interface","default_domain_resolver","find_process","final","rule_set","rules"],
        "route.rules":["action","clash_mode","domain","domain_keyword","domain_suffix","ip_cidr","ip_is_private","mode","outbound","port","protocol","rule_set","rules","source_port","type","network","method"],
        "route.rules.rules":["domain_keyword","domain_suffix","domain","ip_cidr","network","port","source_port","rule_set"],
        "route.rule_set":["type","tag","format","path"],
        "outbounds":["type","default","detour","flow","interrupt_exist_connections","interval","method","outbounds","packet_encoding","password","server","server_port","tag","tls","tolerance","url","uuid","network","security","alter_id","congestion_control","transport"],
        "outbounds.transport":["type","path","headers","service_name"],
        "outbounds.transport.headers":["Host"],
        "outbounds.tls":["enabled","alpn","reality","server_name","utls"],
        "outbounds.tls.utls":["enabled","fingerprint"],
        "outbounds.tls.reality":["enabled","public_key","short_id"],
        "inbounds":["address","auto_route","listen","listen_port","stack","strict_route","tag","type"],
        "experimental":["clash_api"], "experimental.clash_api":["default_mode","external_controller","secret"]
    ]
    // A subscription can supply literal tailnet names. Never let a privileged
    // hosts resolver open a file, redirect public domains or target loopback.
    static func validateHosts(_ obj:Object) throws {
        guard obj.count == 3, obj["tag"] as? String == "tailnet-hosts",
              let hosts = obj["predefined"] as? [String:[String]], (1...256).contains(hosts.count)
        else { throw Invalid.request }
        for (name,addresses) in hosts {
            try check((1...63).contains(name.utf8.count) && name != "localhost" &&
                      name.first != "-" && name.last != "-" &&
                      name.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
            guard addresses.count == 1, let address = addresses.first, address.utf8.count <= 15
            else { throw Invalid.request }
            let bytes = address.split(separator:".").compactMap { UInt8($0) }
            try check(bytes.count == 4 && bytes[0] == 100 && (64...127).contains(bytes[1])
                      && bytes.map(String.init).joined(separator:".") == address)
        }
    }
    static func validate(_ value: Any, _ path: String = "", depth: Int = 0) throws {
        try check(depth <= 12)
        if let obj = value as? Object {
            if path == "route.rules", obj["action"] as? String == "route-options" {
                try check(obj.count == 3)
                guard let names = obj["domain"] as? [String], names.count == 1,
                      let address = obj["override_address"] as? String else { throw Invalid.request }
                try validateHosts(["type":"hosts","tag":"tailnet-hosts","predefined":[names[0]:[address]]])
                return
            }
            if path == "dns.servers", obj["type"] as? String == "hosts" {
                try validateHosts(obj)
                return
            }
            guard let allowed = fields[path] else { throw Invalid.request }
            for (key,v) in obj {
                try check(allowed.contains(key))
                try validate(v,path.isEmpty ? key : path+"."+key,depth:depth+1)
            }
        } else if let list = value as? [Any] {
            for item in list { try validate(item,path,depth:depth+1) }
        } else if let s = value as? String {
            try check(s.utf8.count < 4096 && !s.contains("\0"))
        } else { try check(value is NSNumber) }
    }
    func validated(system:Bool = false,prepareForRun:Bool = false) throws -> Data {
        try Self.check(config.count < 2_097_152 && rules.count <= 32)
        guard let raw = try JSONSerialization.jsonObject(with:config) as? Object,
              let exp = raw["experimental"] as? Object, let api = exp["clash_api"] as? Object,
              let token = api["secret"] as? String, let mode = api["default_mode"] as? String,
              let dns = raw["dns"] as? Object, let servers = dns["servers"] as? [Object],
              let obs = raw["outbounds"] as? [Object], let route = raw["route"] as? Object,
              let sets = route["rule_set"] as? [Object], let policies = route["rules"] as? [Object]
        else { throw Invalid.request }
        try Self.validate(raw)
        try Self.check(token.utf8.count == 72 && ["global","rule","direct"].contains(mode))
        try Self.check(api["external_controller"] as? String == "127.0.0.1:19097")
        try Self.check(!obs.isEmpty && obs.count <= 512 && sets.count == rules.count)
        for ob in obs {
            try Self.check(["direct","selector","urltest","vless","shadowsocks","trojan","vmess","tuic","hysteria2"].contains(ob["type"] as? String ?? ""))
            if let transport = ob["transport"] {
                guard let t = transport as? Object, ["ws","grpc"].contains(t["type"] as? String ?? "") else { throw Invalid.request }
            }
            if let url = ob["url"] as? String { try Self.check(["http","https"].contains(URL(string:url)?.scheme ?? "")) }
        }
        for srv in servers { try Self.check(["udp","tcp","tls","https","local","hosts"].contains(srv["type"] as? String ?? "")) }
        let hosts = servers.first { $0["type"] as? String == "hosts" }?["predefined"] as? [String:[String]]
        for rule in policies {
            let action = rule["action"] as? String ?? "route"
            if action == "route-options" {
                guard let name = (rule["domain"] as? [String])?.first, let ip = rule["override_address"] as? String,
                      hosts?[name] == [ip] else { throw Invalid.request }
            } else { try Self.check(["route","hijack-dns","sniff","reject"].contains(action)) }
        }
        var names = Set<String>()
        for set in sets {
            guard let name = set["path"] as? String, set["type"] as? String == "local",
                  set["format"] as? String == "binary", let bytes = rules[name] else { throw Invalid.request }
            try Self.check((0..<32).contains(where:{name == "rules-\($0).srs"}) && names.insert(name).inserted)
            try Self.check(bytes.starts(with:[83,82,83]) && bytes.count <= 16_777_216)
        }
        let inputs = raw["inbounds"] as? [Object]
        if system {
            try Self.check(inputs?.count == 1 && inputs?.first?["type"] as? String == "mixed")
        } else {
            try Self.check(inputs?.count == 2 && inputs?.first?["type"] as? String == "tun")
        }
        var listeners:[Object] = []
        if !system {
            listeners.append(["type":"tun","tag":"tun-in","stack":"gvisor","address":["172.19.0.1/30"],"auto_route":true,"strict_route":false])
        }
        listeners.append(["type":"mixed","tag":"mixed-in","listen":"127.0.0.1","listen_port":7897])
        var clean: Object = [
            "log":["level":"error"], "route":route, "dns":dns, "outbounds":obs,
            "inbounds":listeners,
            "experimental":["clash_api":["external_controller":"127.0.0.1:19097","secret":token,"default_mode":mode]]
        ]
        if prepareForRun { TailnetNames.prepare(&clean) }
        return try JSONSerialization.data(withJSONObject:clean)
    }
}
