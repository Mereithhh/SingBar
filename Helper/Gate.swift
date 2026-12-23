import Foundation

// The helper never receives an executable, an absolute file path, or an argument list.
// Decode a bounded data message, whitelist the current subscription schema, then
// reconstruct machine-wide settings. Unknown capabilities fail closed.
struct TunnelMessage: Codable {
    static let maxSize = 32 * 1024 * 1024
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
    static func validate(_ value: Any, _ path: String = "", depth: Int = 0) throws {
        try check(depth <= 12)
        if let obj = value as? Object {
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
    func validated() throws -> Data {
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
        for srv in servers { try Self.check(["udp","tcp","tls","https","local"].contains(srv["type"] as? String ?? "")) }
        for rule in policies {
            try Self.check(["route","hijack-dns","sniff","reject"].contains(rule["action"] as? String ?? "route"))
        }
        var names = Set<String>()
        for set in sets {
            guard let name = set["path"] as? String, set["type"] as? String == "local",
                  set["format"] as? String == "binary", let bytes = rules[name] else { throw Invalid.request }
            try Self.check((0..<32).contains(where:{name == "rules-\($0).srs"}) && names.insert(name).inserted)
            try Self.check(bytes.starts(with:[83,82,83]) && bytes.count <= 16_777_216)
        }
        let clean: Object = [
            "log":["level":"error"], "route":route, "dns":dns, "outbounds":obs,
            "inbounds":[
                ["type":"tun","tag":"tun-in","stack":"gvisor","address":["172.19.0.1/30"],"auto_route":true,"strict_route":false] as Object,
                ["type":"mixed","tag":"mixed-in","listen":"127.0.0.1","listen_port":7897] as Object
            ],
            "experimental":["clash_api":["external_controller":"127.0.0.1:19097","secret":token,"default_mode":mode]]
        ]
        return try JSONSerialization.data(withJSONObject:clean)
    }
}
