import Foundation
import Darwin

struct Controller {
    let port: Int
    let token: String
    var proxyPort = 7897
    var directTags: Set<String>? = nil
    private static let http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func call(_ path: String, _ method: String = "GET", body: JSON? = nil,
              query: [URLQueryItem] = [], timeout: Double = 2) async throws -> JSON {
        let bytes = try await request(path,method,body:body,query:query,timeout:timeout)
        if bytes.isEmpty { return [:] }
        return try JSONSerialization.jsonObject(with: bytes) as? JSON ?? [:]
    }
    func request(_ path: String, _ method: String = "GET", body: JSON? = nil,
                 query: [URLQueryItem] = [], timeout: Double = 2) async throws -> Data {
        try await response(path,method,body:body,query:query,timeout:timeout).0
    }
    func response(_ path:String, _ method:String = "GET", body:JSON? = nil,
                  query:[URLQueryItem], timeout:Double) async throws -> (Data,HTTPURLResponse) {
        var parts = URLComponents()
        parts.scheme = "http"
        parts.host = "127.0.0.1"
        parts.port = port
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query
        guard let url = parts.url else { throw Failure("组名无效") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.httpMethod = method
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (bytes, response) = try await Self.http.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { throw Failure("内核拒绝请求") }
        return (bytes,http)
    }

    func proxies() async throws -> [String: JSON] {
        guard let list = try await call("/proxies")["proxies"] as? [String: JSON] else {
            throw Failure("无法读取策略组")
        }
        return list
    }
    func select(_ group: String, _ name: String) async throws {
        _ = try await call("/proxies/" + group, "PUT", body: ["name": name])
    }
    func mode(_ value: Routing) async throws {
        _ = try await call("/configs", "PATCH", body: ["mode": value.rawValue])
        let actual = try await call("/configs")["mode"] as? String
        try require(actual?.lowercased() == value.rawValue, "模式切换未生效")
    }
    func delay(_ tag: String, url: String) async -> Int? {
        let r = try? await call("/proxies/" + tag + "/delay", query:
            [URLQueryItem(name: "timeout", value: "4500"), URLQueryItem(name: "url", value: url)], timeout: 6)
        guard let ms = r?["delay"] as? Int, ms > 0 else { return nil }
        return ms
    }
}

enum LocalPort {
    // Ask only for SOCKS5 method selection. No destination, DNS request or
    // traffic to a provider is necessary to tell a listener from a working proxy.
    static func acceptsProxy(_ port: Int) async -> Bool {
        guard (1...65535).contains(port) else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var one: Int32 = 1
        var timeout = timeval(tv_sec:0,tv_usec:250_000)
        let size = socklen_t(MemoryLayout<timeval>.size)
        guard setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,size) == 0,
              setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,size) == 0,
              fcntl(fd,F_SETFL,O_NONBLOCK) == 0 else { return false }
        var address = loopback(port)
        let rc = withUnsafePointer(to:&address) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
                Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            guard errno == EINPROGRESS else { return false }
            var socket = pollfd(fd:fd,events:Int16(POLLOUT),revents:0)
            guard poll(&socket,1,250) == 1, socket.revents == Int16(POLLOUT) else { return false }
        }
        guard fcntl(fd,F_SETFL,0) == 0 else { return false }
        let hello:[UInt8] = [5,1,0]
        var answer:[UInt8] = [0,0]
        guard send(fd,hello,3,0) == 3, recv(fd,&answer,2,MSG_WAITALL) == 2 else { return false }
        return answer == [5,0]
    }
    private static func loopback(_ port:Int) -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return addr
    }
    // Let macOS choose two distinct loopback ports. Hold both sockets until
    // the pair is complete. The core still has to bind and pass its handshake.
    static func temporaryPair(avoiding fixed:(Int,Int)) throws -> (Int,Int) {
        var sockets = [Int32]()
        defer { for fd in sockets { close(fd) } }
        func next() throws -> Int {
            let failure = Failure("无法分配临时本机端口，请重试")
            let fd = socket(AF_INET,SOCK_STREAM,0)
            guard fd >= 0 else { throw failure }
            sockets.append(fd)
            var addr = loopback(0)
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ok = withUnsafeMutablePointer(to:&addr) { pointer in
                pointer.withMemoryRebound(to:sockaddr.self,capacity:1) {
                    Darwin.bind(fd,$0,length) == 0 && getsockname(fd,$0,&length) == 0
                }
            }
            let port = Int(UInt16(bigEndian:addr.sin_port))
            guard ok, port > 1023, port != fixed.0, port != fixed.1 else { throw failure }
            return port
        }
        return try (next(),next())
    }
    static func available(_ port: Int) -> Bool {
        guard (1...65535).contains(port) else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        // Match the Go listener's socket options. TIME_WAIT is not a live listener.
        var reuse: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return false }
        var addr = loopback(port)
        return withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
}

@MainActor final class Session {
    let directory: URL
    let id: String
    let settings: Preferences
    let temporary: Bool
    let api: Controller
    private let process = Process()
    private var bridge: FileHandle?
    private var monitor: DispatchSourceRead?
    private var proxyMonitor:ProxyMonitor?
    private(set) var proxyLost = false
    private var waiters = [CheckedContinuation<Void,Never>]()
    private var handshake: Task<FileHandle, Error>?
    var isRunning: Bool { handshake != nil || bridge != nil || process.isRunning }
    let store: Store
    var onExit: (() -> Void)?
    private(set) var stopped = false
    private(set) var ready = false
    private var lease: URL { directory.appendingPathComponent("lease") }
    init(store: Store, id: String, settings: Preferences, port: Int = 7897, apiPort: Int = 19097,
         temporary:Bool = false) throws {
        try require(!temporary || settings.link == .local,"试连仅支持本机端口")
        self.temporary = temporary
        let (port,apiPort) = temporary ? try LocalPort.temporaryPair(avoiding:(port,apiPort)) : (port,apiPort)
        try require(LocalPort.available(port), "端口 \(port) 已占用，请先退出正在使用它的代理")
        try require(LocalPort.available(apiPort), "控制端口 \(apiPort) 已占用")
        self.store = store
        self.settings = settings
        self.id = id
        let (dir, token, directTags) = try store.makeRun(id: id, settings: settings, port: port, apiPort: apiPort)
        self.directory = dir
        self.api = Controller(port: apiPort, token: token, proxyPort: port, directTags:directTags)
    }
    // Read-only lifecycle for an already running release. The original process
    // retains the lease, and only an explicit disconnect may end that process.
    init(reading directory: URL, store: Store, id:String, settings:Preferences, token:String) {
        self.temporary = false
        self.directory = directory
        self.store = store
        self.id = id
        self.settings = settings
        let config = try? parse(directory.appendingPathComponent("config.json"))
        let outbounds = config?["outbounds"] as? [JSON]
        self.api = Controller(port:19097,token:token,directTags:outbounds.map(Store.directTags))
        self.ready = true
        self.stopped = true
    }
    @discardableResult func start(shortTest: Bool = false) async throws -> [String:JSON] {
        guard !stopped else { throw CancellationError() }
        let owner = getpid()
        let p = process
        p.currentDirectoryURL = directory
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": Store.fm.homeDirectoryForCurrentUser.path]
        if settings.link.usesService {
            let dir = directory
            let system = settings.link == .system
            let opening = Task.detached(priority:.userInitiated) {
                if system {
                    try require(SystemProxy.current().map { !SystemProxy.busy($0) } == true,
                                "当前网络已设置代理或自动配置，请先关闭原代理或使用仅本机端口")
                }
                return try Tunnel.client(directory:dir,short:shortTest,system:system)
            }
            handshake = opening
            let fh: FileHandle
            do { fh = try await opening.value }
            catch {
                handshake = nil
                try? Store.fm.removeItem(at:dir)
                releaseWaiters()
                throw error
            }
            handshake = nil
            // A cancellation can arrive after the service accepts the start.
            // In this case we still own a live tunnel until the peer closes.
            bridge = fh
            let source = DispatchSource.makeReadSource(fileDescriptor:fh.fileDescriptor,queue:.main)
            source.setEventHandler { [weak self] in
                Task { @MainActor in self?.bridgeClosed() }
            }
            source.setCancelHandler { try? fh.close() }
            monitor = source
            source.resume()
            if stopped {
                shutdown(fh.fileDescriptor,SHUT_WR)
                await waitForExit()
                throw CancellationError()
            }
        } else {
            p.executableURL = store.watch
            p.arguments = [String(owner), lease.path, store.core.path, "config.json"]
            guard !stopped else { throw CancellationError() }
            let dir = directory
            p.terminationHandler = { [weak self] _ in
                try? Store.fm.removeItem(at: dir)
                Task { @MainActor in self?.onExit?() }
            }
            try p.run()
        }
        let deadline = Date().addingTimeInterval(10)
        var wait: UInt64 = 30_000_000
        var sawController = false
        while isRunning && !stopped && Date() < deadline {
            if let proxies = try? await api.proxies(), !proxies.isEmpty {
                sawController = true
                if await LocalPort.acceptsProxy(api.proxyPort) {
                    try require(isRunning && !stopped, "内核启动未完成")
                    if settings.link == .system {
                        guard let bridge else { throw Failure("系统代理服务未启动") }
                        let watcher = try ProxyMonitor { [weak self] in
                            self?.proxyLost = true
                            self?.stop()
                        }
                        proxyMonitor = watcher
                        try await watcher.activate(peer:bridge.fileDescriptor)
                        try require(isRunning && !stopped,"系统代理启动中断")
                    }
                    ready = true
                    return proxies
                }
            }
            try await Task.sleep(nanoseconds: wait)
            wait = min(wait * 2, 700_000_000)
        }
        if sawController { throw Failure("本机代理端口 \(api.proxyPort) 未通过握手，请检查端口占用后重连") }
        throw Failure(settings.link == .tun ? "整机连接未启动，请检查系统授权和其他 VPN" : "内核未启动，请检查端口或回退订阅")
    }
    func stop() {
        guard !stopped else { return }
        stopped = true
        proxyMonitor?.stop()
        proxyMonitor = nil
        handshake?.cancel()
        if settings.link == .local { try? Store.fm.removeItem(at:lease) }
        if let bridge { shutdown(bridge.fileDescriptor,SHUT_WR) }
        if !isRunning { try? Store.fm.removeItem(at: directory) }
    }
    private func bridgeClosed() {
        guard bridge != nil else { return }
        proxyMonitor?.stop()
        proxyMonitor = nil
        monitor?.cancel()
        monitor = nil
        bridge = nil
        try? Store.fm.removeItem(at: directory)
        releaseWaiters()
        onExit?()
    }
    private func releaseWaiters() {
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
    func waitForExit() async {
        if handshake != nil || bridge != nil { await withCheckedContinuation { waiters.append($0) }; return }
        let p = process
        if p.isRunning { await Task.detached { p.waitUntilExit() }.value }
        if stopped { try? Store.fm.removeItem(at:directory) }
    }
}
