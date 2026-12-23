import Foundation
import Network

// An ordinary request through the mixed listener can follow a different
// route from a latency probe sent directly through a group member.
struct Connectivity {
    static let target = URL(string:"https://www.gstatic.com/generate_204")!
    enum Outcome:Equatable {
        case reached(Int,Connection?)
        case unexpected(Int), unverified, timeout, certificate, unreachable
        case node(String,Int?), direct(String), changed
        var isNode:Bool {
            switch self { case .node,.direct,.changed: return true; default: return false }
        }
    }
    let outcome:Outcome
    let time:Date

    // Follow the live TCP selection, including nested fallback and URL-test
    // groups. A saved preference is not evidence of the current selection.
    static func leaf(_ group:String,in state:[String:JSON]) -> String? {
        var seen = Set<String>(), name = group
        while seen.insert(name).inserted,let item = state[name] {
            if item["all"] == nil && item["now"] == nil { return name }
            guard let members = item["all"] as? [String],let next = item["now"] as? String,
                  !next.isEmpty,members.contains(next) else { return nil }
            name = next
        }
        return nil
    }
    static func checkNode(_ api:Controller,group:String,groups:[Group]) async -> Outcome {
        guard let state = try? await api.proxies(),let tag = leaf(group,in:state),
              let kind = state[tag]?["type"] as? String,!Task.isCancelled else { return .changed }
        if api.directTags?.contains(tag) == true || kind.lowercased() == "direct" { return .direct(group) }
        guard !["reject","block","dns"].contains(kind.lowercased()) else { return .changed }
        // Only the selected outbound receives a delay request. The legacy
        // API returns timing, not a status code or a 204 guarantee.
        let ms = await api.delay(tag,url:target.absoluteString)
        guard !Task.isCancelled,let after = try? await api.proxies(),leaf(group,in:after) == tag else { return .changed }
        let original = groups.first { $0.probes?.contains(tag) == true }?.original(tag) ?? tag
        return .node(original,ms)
    }

    private final class Metrics:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
        private let lock = NSLock()
        private var socket:SocketKey?
        var peer:SocketKey? { lock.withLock { socket } }
        func urlSession(_ session:URLSession,task:URLSessionTask,didFinishCollecting metrics:URLSessionTaskMetrics) {
            guard let last = metrics.transactionMetrics.last, last.isProxyConnection,
                  last.resourceFetchType == .networkLoad, let source = UInt16(exactly:last.localPort ?? 0),
                  let destination = UInt16(exactly:last.remotePort ?? 0) else { return }
            lock.withLock {
                socket = SocketKey(network:"TCP",source:last.localAddress ?? "",sourcePort:source,
                                   target:last.remoteAddress ?? "",targetPort:destination)
            }
        }
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
            completionHandler(nil)
        }
    }

    static func match(_ peer:SocketKey,frame:Frame,url:URL) -> Connection? {
        guard let hit = frame.lookup?.targets[peer], !hit.id.isEmpty else { return nil }
        return frame.rows.first { row in
            row.id == hit.id && row.started == hit.start && row.host.lowercased() == url.host?.lowercased()
                && row.port == String(url.port ?? 443) && !row.route.isEmpty
        }
    }

    static func check(_ api:Controller,url:URL = target,delegate:URLSessionDelegate? = nil) async -> Outcome {
        guard let port = UInt16(exactly:api.proxyPort),port != 0, url.scheme == "https" else { return .unverified }
        var proxy = ProxyConfiguration(httpCONNECTProxy:.hostPort(host:"127.0.0.1",port:.init(rawValue:port)!))
        proxy.allowFailover = false
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = [proxy]
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 7
        let client = URLSession(configuration:config,delegate:delegate,delegateQueue:nil)
        defer { client.invalidateAndCancel() }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:6)
        request.httpMethod = "HEAD"
        let metrics = Metrics()
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            let (_,response) = try await client.data(for:request,delegate:metrics)
            let elapsed = Int((DispatchTime.now().uptimeNanoseconds-start)/1_000_000)
            guard let http = response as? HTTPURLResponse, http.url == url,
                  let peer = metrics.peer, peer.source == "127.0.0.1",
                  peer.target == "127.0.0.1", peer.targetPort == port else { return .unverified }
            guard http.statusCode == 204 else { return .unexpected(http.statusCode) }
            // The server may close the socket early. Never guess the exit
            // from a different connection or the selected group.
            let frame = try? await api.frame(identify:true)
            return .reached(elapsed,frame.flatMap { match(peer,frame:$0,url:url) })
        } catch let error as URLError {
            switch error.code {
            case .timedOut: return .timeout
            case .secureConnectionFailed,.serverCertificateHasBadDate,.serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot,.serverCertificateNotYetValid: return .certificate
            default: return .unreachable
            }
        } catch { return .unreachable }
    }
}

@MainActor extension Model {
    func testSelected(_ group:String) {
        guard !checking,let groups = profile?.groups,groups.contains(where:{ $0.tag == group }) else { return }
        runConnectivity(group:group) { await Connectivity.checkNode($0,group:group,groups:groups) }
    }
    func runConnectivity(group:String? = nil,
                         using check:@escaping (Controller) async -> Connectivity.Outcome = { await Connectivity.check($0) }) {
        guard let session = active,online,!applying,connectivityTask == nil else { return }
        testingGroup = group
        connectivity = nil
        connectivityTask = Task { [weak self] in
            let outcome = await check(session.api)
            guard let self,!Task.isCancelled,self.active === session,self.online else { return }
            self.connectivityTask = nil
            self.connectivity = Connectivity(outcome:outcome,time:Date())
            if self.testingGroup != nil {
                self.testingGroup = nil
                self.inspect()
            }
        }
    }
    func clearConnectivity() {
        testingGroup = nil
        if let connectivityTask { connectivityTask.cancel(); self.connectivityTask = nil }
        if connectivity != nil { connectivity = nil }
    }
}
