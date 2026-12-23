import Foundation
import SystemConfiguration
import CFNetwork

// The helper adds a separate, temporary service. Never edit a network
// interface's Setup: keys, save a PAC URL, or persist a proxy on disk.
enum SystemProxy {
    typealias Values = [String:Any]
    static let host = "127.0.0.1"
    static let port = 7897
    static let global = "State:/Network/Global/Proxies"
    static let primary = ["State:/Network/Global/IPv4","State:/Network/Global/IPv6"]
    static func busy(_ values:Values) -> Bool {
        ["HTTPEnable","HTTPSEnable","SOCKSEnable","ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"].contains {
            guard let value = values[$0] else { return false }
            return (value as? NSNumber)?.intValue != 0
        }
    }
    static func proposal(_ current:Values) -> Values? {
        guard !busy(current) else { return nil }
        // An empty supplemental match domain is the default proxy. configd
        // merges this with the scoped services and retains domain overrides.
        var values:Values = ["HTTPEnable":1,"HTTPProxy":host,"HTTPPort":port,
                             "HTTPSEnable":1,"HTTPSProxy":host,"HTTPSPort":port,
                             "SupplementalMatchDomains":[""],"SupplementalMatchOrders":[1]]
        var bypass = current["ExceptionsList"] as? [String] ?? []
        for name in ["localhost","127.0.0.0/8","::1","*.local"] where !bypass.contains(name) {
            bypass.append(name)
        }
        values["ExceptionsList"] = bypass
        values["ExcludeSimpleHostnames"] = current["ExcludeSimpleHostnames"] as? NSNumber ?? 1
        return values
    }
    static func matches(_ values:Values) -> Bool {
        ["HTTP","HTTPS"].allSatisfy {
            (values[$0+"Enable"] as? NSNumber)?.intValue == 1 &&
            values[$0+"Proxy"] as? String == host && (values[$0+"Port"] as? NSNumber)?.intValue == port
        } && !busy(values.filter { !["HTTPEnable","HTTPSEnable"].contains($0.key) })
    }
    static func current() -> Values? {
        SCDynamicStoreCopyProxies(nil) as? Values
    }
#if SINGBAR_HELPER
    // Lifetime is owned by configd, including when the helper is killed.
    // No peer-provided service ID, host, port, or exception list is accepted.
    static func activate() -> SCDynamicStore? {
        guard let store = SCDynamicStoreCreate(nil,"SingBar" as CFString,nil,nil),
              let current = current(), primaryIsFree(store),
              let proposed = proposal(current) else { return nil }
        let key = "State:/Network/Service/\(UUID().uuidString)/Proxies" as CFString
        guard SCDynamicStoreAddTemporaryValue(store,key,proposed as CFDictionary) else { return nil }
        return store
    }
#endif
    static func primaryIsFree(_ store:SCDynamicStore) -> Bool {
        for key in primary {
            guard let info = SCDynamicStoreCopyValue(store,key as CFString) as? Values,
                  let id = info["PrimaryService"] as? String else { continue }
            for domain in ["Setup","State"] {
                let path = "\(domain):/Network/Service/\(id)/Proxies" as CFString
                if let values = SCDynamicStoreCopyValue(store,path) as? Values, busy(values) { return false }
            }
        }
        return true
    }
    static func selected(for url:URL,settings:Values) -> Bool {
        let list = CFNetworkCopyProxiesForURL(url as CFURL,settings as CFDictionary).takeRetainedValue()
        guard let first = (list as? [Values])?.first else { return false }
        return first[kCFProxyHostNameKey as String] as? String == host &&
               first[kCFProxyPortNumberKey as String] as? Int == port
    }
    // Evaluate CFNetwork's decision locally. No external requests or DNS.
    static func effective() -> Bool {
        guard let current = current(), matches(current),
              let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? Values else { return false }
        return ["http","https"].allSatisfy { selected(for:URL(string:$0+"://example.com")!,settings:settings) }
    }
}
