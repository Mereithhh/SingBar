import Foundation
import SystemConfiguration

// macOS can send interface-scoped DNS outside a TUN. Only supplement
// explicit MagicDNS suffix routes. The resolver is always the TUN peer,
// never an arbitrary address supplied by a subscription.
enum SplitDNS {
    typealias Object = [String:Any]
    private static func zone(_ value:String) -> String? {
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
              actions.contains(where:{ $0["action"] as? String == "hijack-dns" }),
              let dns = config["dns"] as? Object, let servers = dns["servers"] as? [Object],
              let rules = dns["rules"] as? [Object] else { return [] }
        let tags = Set(servers.compactMap { server -> String? in
            guard server["type"] as? String == "udp", server["server"] as? String == "100.100.100.100",
                  (server["server_port"] as? Int ?? 53) == 53,
                  let detour = server["detour"] as? String, !detour.isEmpty else { return nil }
            return server["tag"] as? String
        })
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
#if SINGBAR_HELPER
    static func activate(_ zones:[String]) -> SCDynamicStore? {
        guard let dns = proposal(zones), let store = SCDynamicStoreCreate(nil,"SingBar DNS" as CFString,nil,nil) else { return nil }
        let key = "State:/Network/Service/\(UUID().uuidString)/DNS" as CFString
        guard SCDynamicStoreAddTemporaryValue(store,key,dns as CFDictionary) else { return nil }
        return store
    }
#endif
}
