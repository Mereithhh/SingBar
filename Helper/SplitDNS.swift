import Foundation
import SystemConfiguration

// macOS can send interface-scoped DNS outside a TUN. Only supplement
// explicit MagicDNS suffix routes. The resolver is always the TUN peer,
// never an arbitrary address supplied by a subscription.
enum SplitDNS {
    typealias Object = [String:Any]
    static func zone(_ value:String) -> String? {
        let name = value.lowercased()
        let labels = name.split(separator:".",omittingEmptySubsequences:false)
        guard (2...253).contains(name.utf8.count), labels.count >= 2,
              let tld = labels.last, !["local","localhost","arpa"].contains(tld),
              tld.utf8.contains(where:{ (97...122).contains($0) }),
              labels.allSatisfy({ label in
                  (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                  label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else { return nil }
        return name
    }
    static func zones(_ config:Object) -> [String] {
        guard let inputs = config["inbounds"] as? [Object],
              inputs.first?["type"] as? String == "tun",
              let route = config["route"] as? Object, let actions = route["rules"] as? [Object],
              actions.contains(where:{ $0["action"] as? String == "hijack-dns" }) else { return [] }
        return suffixes(config)
    }
    static func upstream(_ server:Object) -> String? {
        guard server["type"] as? String == "udp", server["server"] as? String == "100.100.100.100",
              (server["server_port"] == nil || server["server_port"] as? Int == 53),
              let detour = server["detour"] as? String, !detour.isEmpty else { return nil }
        return server["tag"] as? String
    }
    static func suffixes(_ config:Object) -> [String] {
        guard let dns = config["dns"] as? Object, let servers = dns["servers"] as? [Object],
              let rules = dns["rules"] as? [Object] else { return [] }
        let tags = Set(servers.compactMap(upstream))
        var names = Set<String>()
        for rule in rules {
            guard rule.count == 2, let tag = rule["server"] as? String, tags.contains(tag),
                  let suffixes = rule["domain_suffix"] as? [String] else { continue }
            for value in suffixes {
                guard let name = zone(value) else { continue }
                names.insert(name)
                if names.count > 16 { return [] }
            }
        }
        return names.sorted()
    }
    static func proposal(_ zones:[String]) -> Object? {
        guard (1...16).contains(zones.count), zones.allSatisfy({ zone($0) == $0 }) else { return nil }
        // Let getaddrinfo expand a bare machine name into this zone. Keep
        // the primary resolver and the network's existing search list.
        return ["ServerAddresses":["172.19.0.2"],"SupplementalMatchDomains":zones,
                "SupplementalMatchDomainsNoSearch":0]
    }
#if !SINGBAR_HELPER
    static func registered(_ zones:[String]) -> Bool {
        guard let expected = proposal(zones),
              let store = SCDynamicStoreCreate(nil,"SingBar DNS status" as CFString,nil,nil),
              let entries = SCDynamicStoreCopyMultiple(store,nil,["State:/Network/Service/[^/]+/DNS"] as CFArray)
                  as? [String:Object] else { return false }
        return entries.values.contains { value in
            expected.allSatisfy { key,item in (value[key] as? NSObject)?.isEqual(item) == true }
        }
    }
#else
    static func activate(_ zones:[String]) -> SCDynamicStore? {
        guard let dns = proposal(zones), let store = SCDynamicStoreCreate(nil,"SingBar DNS" as CFString,nil,nil) else { return nil }
        let key = "State:/Network/Service/\(UUID().uuidString)/DNS" as CFString
        guard SCDynamicStoreAddTemporaryValue(store,key,dns as CFDictionary) else { return nil }
        return store
    }
#endif
}

// A short-name snapshot can be upgraded only when one explicit suffix,
// its resolver, and a private IP route all agree on the same exit.
struct TailnetNames:Equatable {
    typealias Object = [String:Any]
    let suffixes:[String]
    let addresses:[String:String]
    let live:Plan?

    struct Plan:Equatable {
        let zone,server:String
        let network:Network
        let offset:Int
    }

    struct Network:Equatable {
        let base:UInt32
        let bits:Int
        static func number(_ string:String) -> UInt32? {
            let bytes = string.split(separator:".",omittingEmptySubsequences:false).compactMap { UInt8($0) }
            guard bytes.count == 4, bytes.map(String.init).joined(separator:".") == string else { return nil }
            return bytes.reduce(0) { ($0 << 8) | UInt32($1) }
        }
        init?(_ value:String) {
            let parts = value.split(separator:"/",omittingEmptySubsequences:false)
            guard parts.count == 2, let base = Self.number(String(parts[0])),
                  let width = Int(parts[1]), (10...32).contains(width),
                  base >> 22 == 0x64400000 >> 22, (base << width) == 0 else { return nil }
            self.base = base
            bits = width
        }
        func contains(_ address:String) -> Bool {
            guard let ip = Self.number(address) else { return false }
            return (ip ^ base) >> (32-bits) == 0
        }
        // The core's CIDR matcher succeeds on ANY resolved address. Reject
        // the entire answer if even one address is outside the advertised net.
        var outside:[String] {
            (1...bits).map { width in
                let shift = 32-width
                let sibling = ((base >> shift) ^ 1) << shift
                let address = [24,16,8,0].map { String((sibling >> $0) & 255) }.joined(separator:".")
                return address + "/" + String(width)
            }
        }
    }

    init?(_ config:Object) {
        guard let dns = config["dns"] as? Object, let servers = dns["servers"] as? [Object] else { return nil }
        suffixes = SplitDNS.suffixes(config)
        let hosts = servers.filter { $0["type"] as? String == "hosts" }
        if hosts.count == 1, (try? TunnelMessage.validateHosts(hosts[0])) != nil,
           let rows = hosts[0]["predefined"] as? [String:[String]] {
            addresses = rows.mapValues { $0[0] }
        } else { addresses = [:] }
        guard !suffixes.isEmpty || !addresses.isEmpty else { return nil }
        live = Self.plan(config,servers:servers,zones:suffixes,hosts:addresses)
    }

    private static func plan(_ config:Object,servers:[Object],zones:[String],hosts:[String:String]) -> Plan? {
        guard zones.count == 1, let zone = zones.first, !hosts.isEmpty,
              hosts.keys.allSatisfy({ $0.utf8.count + zone.utf8.count < 253 }),
              let dns = config["dns"] as? Object, let policy = dns["rules"] as? [Object],
              let first = policy.first, first.count == 2, first["server"] as? String == "tailnet-hosts",
              first["domain"] as? [String] == hosts.keys.sorted(),
              let route = config["route"] as? Object, let rules = route["rules"] as? [Object],
              let outputs = config["outbounds"] as? [Object] else { return nil }
        let resolvers = servers.filter { SplitDNS.upstream($0) != nil }
        guard resolvers.count == 1, let resolver = resolvers.first, let tag = SplitDNS.upstream(resolver),
              let exit = resolver["detour"] as? String, !tag.isEmpty,
              outputs.contains(where:{ $0["tag"] as? String == exit && $0["type"] as? String != "direct" }),
              let index = policy.firstIndex(where:{ $0.count == 2 && $0["domain_suffix"] as? [String] == [zone]
                                                  && $0["server"] as? String == tag }), index > 0,
              rules.contains(where:{ $0.count == 2 && $0["domain_suffix"] as? [String] == [zone]
                                     && $0["outbound"] as? String == exit }) else { return nil }
        // Do not send a private name through a possibly shadowing earlier
        // policy. The inspector only issues queries in rule mode.
        for rule in policy.dropFirst().prefix(index-1) {
            if let mode = rule["clash_mode"] as? String, ["direct","global"].contains(mode) { continue }
            guard let suffixes = rule["domain_suffix"] as? [String], rule.count == 2,
                  suffixes.allSatisfy({ value in
                      let other = value.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"."))
                      return !other.isEmpty && other != zone && !zone.hasSuffix("."+other) && !other.hasSuffix("."+zone)
                  }) else { return nil }
        }
        let networks = Set(rules.filter { $0.count == 2 && $0["outbound"] as? String == exit }
            .flatMap { $0["ip_cidr"] as? [String] ?? [] }).compactMap(Network.init)
            .filter { net in hosts.values.allSatisfy(net.contains) }
        let indices = rules.indices.filter { rules[$0]["action"] as? String == "route-options" }
        guard networks.count == 1, let network = networks.first, let offset = indices.first,
              indices.count == hosts.count, indices.last == offset + hosts.count - 1 else { return nil }
        for (index,name) in zip(indices,hosts.keys.sorted()) {
            let rule = rules[index]
            guard rule.count == 3, rule["domain"] as? [String] == [name],
                  rule["override_address"] as? String == hosts[name] else { return nil }
        }
        return Plan(zone:zone,server:tag,network:network,offset:offset)
    }

    // Work on the ephemeral run copy only. Never accept extra resolver or
    // routing capabilities over the privileged helper's wire protocol.
    static func prepare(_ config:inout Object) {
        guard let dns = config["dns"] as? Object, let servers = dns["servers"] as? [Object],
              servers.contains(where:{ $0["tag"] as? String == "tailnet-hosts" }),
              let info = TailnetNames(config), let plan = info.live,
              var route = config["route"] as? Object, var rules = route["rules"] as? [Object] else { return }
        let names = info.addresses.keys.sorted()
        // Use absolute DNS names for rewritten destinations. A normal
        // fully qualified proxy request keeps its pre-existing policy.
        let full = names.map { $0 + "." + plan.zone + "." }
        for (i,host) in full.enumerated() {
            rules[plan.offset+i]["override_address"] = host
        }
        // Sniffed connections retain the original short name. Without
        // sniffing the matcher sees the expanded destination instead.
        let match:Object = ["domain":names + full]
        var resolve = match
        resolve["action"] = "resolve"
        resolve["server"] = plan.server
        resolve["strategy"] = "ipv4_only"
        let reject:Object = ["type":"logical","mode":"and","action":"reject",
                             "rules":[match,["ip_cidr":plan.network.outside]]]
        rules.insert(contentsOf:[resolve,reject],at:plan.offset + names.count)
        route["rules"] = rules
        config["route"] = route
    }
}
