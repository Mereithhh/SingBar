import AppKit
import Combine

@MainActor final class Model: ObservableObject {
    enum Phase: String {
        case testing = "整机短测", off = "未连接", starting = "正在连接", on = "已连接", stopping = "正在断开"
        var busy: Bool { self == .starting || self == .stopping || self == .testing }
    }
    let store: Store
    let ports: (Int, Int)
    @Published var query = ""
    @Published var filtering = false
    @Published var phase = Phase.off
    @Published var profile: Profile?
    @Published var sources: [SavedSource] = []
    @Published var preferences: Preferences
    @Published var current: [String: String] = [:]
    @Published var latencies: [String: Int] = [:]
    @Published var nodeDelays: [String:Int] = [:]
    @Published var checking = false
    @Published var syncing = false
    @Published private(set) var connectAfterImport = false
    @Published var managingService = false
    @Published var serviceInstalled = Tunnel.installed
    @Published var serviceReady = Tunnel.available
    @Published var canUndo = false
    @Published var pending = false
    @Published var notice: String?
    @Published var error: String?
    @Published var applying = false
    var active: Session?
    @Published var joined = false
    var endLegacy: (() -> Void)?
    func attach(_ existing: Session) {
        joined = true
        active = existing
        phase = .on
        preferences.link = existing.settings.link
        inspect()
    }
    private var diagnostic: Task<Void,Never>?
    var probes: Task<Void, Never>?
    var lastCheck = [String:Date]()
    var refreshPending = false
    var inspection = 0
    let network = NetworkChanges()
    @Published var offline = false
    @Published var unavailable = false
    var statusText: String {
        guard online else { return phase.rawValue }
        return offline ? "网络不可用" : unavailable ? "线路未响应" : phase.rawValue
    }
    private var refreshTimer: Timer?
    var checkTimer: Timer?
    private var nextAuto = Date.distantPast
    private var wake: NSObjectProtocol?

    init(_ store: Store, ports: (Int, Int) = (7897, 19097)) {
        self.store = store
        self.ports = ports
        preferences = store.index == nil ? Preferences(link:.local) : store.prefs
        reload()
    }
    func setup() {
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pathChanged(offline:false); self?.refreshIfNeeded() }
        }
        refreshIfNeeded()
    }
    var controller: Controller? { active?.api }
    var canToggle: Bool { !managingService && phase != .stopping && (phase != .off || (profile != nil && !applying && !syncing)) }
    var actionTitle: String {
        switch phase {
        case .on: return "断开连接"
        case .starting, .testing: return "取消"
        case .stopping: return "正在断开"
        case .off: return managingService ? "正在处理…" : (link == .tun && !serviceInstalled ? "授权并连接" : "连接")
        }
    }
    var updateText: String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier:"Asia/Singapore")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter.string(from:Date(timeIntervalSince1970:profile?.updated ?? 0))
    }
    var online: Bool { phase == .on }
    var link: Link { phase == .testing ? .tun : preferences.link }
    var primary: Group? { profile?.sorted.first }
    var subtitle: String {
        if online && offline { return "等待网络恢复" }
        if phase == .testing { return "12 秒内自动断开" }
        if phase == .starting { return link == .tun ? "正在创建整机隧道" : "正在检查本地端口" }
        if phase == .stopping { return "正在关闭内核" }
        if online { return link == .tun ? "整机 TUN  ·  127.0.0.1:7897" : "仅监听 127.0.0.1:7897" }
        return link == .tun ? (serviceReady ? "整机服务已就绪" : serviceInstalled ? "整机服务待修复" : "首次需安装整机服务") : "应用需自行指定 127.0.0.1:7897"
    }
    func reload() {
        let idx = store.index
        sources = idx?.sources ?? []
        canUndo = idx?.previous != nil
        pending = active != nil && active?.id != idx?.current
        if let id = active?.id ?? idx?.current, let new = try? store.profile(id) {
            profile = new
            if active == nil {
                current = [:]
                latencies = [:]; nodeDelays = [:]
                if let dir = try? store.directory(id), let cfg = try? parse(dir.appendingPathComponent("profile.json")),
                   let outs = cfg["outbounds"] as? [JSON] {
                    for g in new.groups where g.adjustable {
                        let saved = preferences.choices[g.tag]
                        let initial = outs.first { $0["tag"] as? String == g.tag }?["default"] as? String
                        current[g.tag] = [saved, initial, g.members.first].compactMap { $0 }.first { g.members.contains($0) }
                    }
                }
            }
        } else { profile = nil; current = [:]; latencies = [:]; nodeDelays = [:] }
    }
    var canChangeSource:Bool { phase == .off && !syncing && !applying && !joined && !managingService }
    func changeSource(_ operation:() throws -> Void) {
        guard canChangeSource else { return }
        do {
            let previous = sources.first?.id
            try operation()
            preferences = store.index == nil ? Preferences(link:.local) : store.prefs
            reload()
            error = nil
            notice = nil
            if previous != sources.first?.id {
                query = ""; filtering = false
                nextAuto = .distantPast
                refreshIfNeeded()
            }
        } catch { self.error = explain(error) }
    }
    func setLink(_ link: Link) {
        guard phase == .off && !managingService && !(syncing && sources.isEmpty) else { return }
        preferences.link = link
        persist()
    }
    func setMode(_ routing: Routing) {
        guard !phase.busy && !applying && !(syncing && sources.isEmpty) else { return }
        apply { s in try await s.api.mode(routing) } commit: {
            self.preferences.routing = routing
        }
    }
    func select(_ group: Group, _ value: String, expecting previous:String? = nil,
                confirmed: (() -> Void)? = nil) {
        guard !phase.busy && !applying && group.adjustable && group.members.contains(value) else { return }
        if previous != nil && (!online || active == nil) { return }
        apply { s in
            if let previous {
                let actual = try await s.api.proxies()[group.tag]?["now"] as? String
                try require(actual == previous, "这组的选择已改变，请核对后重试")
                guard self.active === s && self.online else { throw CancellationError() }
            }
            try await s.api.select(group.tag, value)
        } commit: {
            self.preferences.choices[group.tag] = value
            self.current[group.tag] = value
            self.latencies[group.tag] = self.nodeDelays[value]
            confirmed?()
        }
    }
    private func apply(_ change: @escaping (Session) async throws -> Void, commit: @escaping () -> Void) {
        applying = true
        inspection += 1
        error = nil
        Task {
            defer { applying = false; inspect() }
            do {
                if let s = active {
                    if joined {
                        let state = try await s.api.proxies()
                        let raw = try await s.api.call("/configs")["mode"] as? String
                        guard active === s, joined, online, let raw,
                              let mode = Routing(rawValue:raw.lowercased()) else { return }
                        syncJoinedChoices(routing:mode, choices:state.compactMapValues { $0["now"] as? String },
                                          link:s.settings.link, writeBack:false)
                    }
                    try await change(s)
                    guard active === s, online else { return }
                }
                commit()
                persist()
            } catch { self.error = explain(error) }
        }
    }
    func persist() {
        guard !sources.isEmpty else { return }
        do { try save(preferences, store.prefsURL) } catch { self.error = "本次选择无法保存" }
    }
    func manageService(remove: Bool = false, then completion: (() -> Void)? = nil) {
        guard (phase == .off || (joined && !remove)) && !managingService else { return }
        managingService = true
        error = nil; notice = nil
        Task {
            do {
                try await Tunnel.manage(store:store,remove:remove)
                serviceInstalled = Tunnel.installed
                serviceReady = Tunnel.available
                managingService = false
                notice = remove ? "整机服务已卸载" : "整机服务已安装"
                if serviceReady { completion?() }
                else if !remove { error = "服务已安装，尚未就绪，请检查系统设置中的后台项目" }
            } catch {
                managingService = false
                serviceReady = Tunnel.available
                serviceInstalled = Tunnel.installed
                self.error = explain(error)
            }
        }
    }
    // Only an explicit repair may prompt again if an installed service is unavailable.
    func ensureService(available: Bool = Tunnel.available, installed: Bool = Tunnel.installed,
                       retry: @escaping () -> Void) -> Bool {
        if available {
            if !serviceInstalled { serviceInstalled = true }
            if !serviceReady { serviceReady = true }
            return true
        }
        let previouslyInstalled = serviceInstalled
        serviceInstalled = installed
        serviceReady = false
        if serviceInstalled || previouslyInstalled {
            error = "整机服务不可用，请在「设置 → 整机服务」中检查或修复"
        } else {
            manageService(then:retry)
        }
        return false
    }
    func testTunnel() {
        guard phase == .off, !applying, !syncing, let id = store.index?.current, let profile else { return }
        guard ensureService(retry:{ [weak self] in self?.testTunnel() }) else { return }
        error = nil
        notice = nil
        phase = .testing
        diagnostic = Task {
            defer { diagnostic = nil; finish(); refreshIfNeeded() }
            do {
                try await Diagnostics.tunnel(store: store, id: id, profile: profile) { self.active = $0 }
                notice = "短测通过，HTTPS 可用，网络已还原"
            } catch {
                if !Task.isCancelled { self.error = explain(error) }
                else { notice = "已取消整机短测" }
            }
        }
    }
    func toggle() {
        if joined { endLegacy?(); return }
        if phase == .testing { diagnostic?.cancel(); active?.stop(); return }
        if phase == .on || phase == .starting { disconnect(); return }
        guard phase == .off, canToggle, let id = store.index?.current else { return }
        if link == .tun && NSWorkspace.shared.runningApplications.contains(where: {
            $0.bundleIdentifier?.lowercased().contains("clash-verge") == true
        }) {
            error = "请先退出 Clash Verge，避免两个隧道同时接管流量"
            return
        }
        if link == .tun && !ensureService(retry:{ [weak self] in self?.toggle() }) { return }
        notice = nil
        error = nil
        phase = .starting
        do {
            let session = try Session(store:store,id:id,settings:preferences,port:ports.0,apiPort:ports.1)
            active = session
            session.onExit = { [weak self, weak session] in
                guard let self, let session, self.active === session else { return }
                if self.phase == .on { self.error = "内核意外退出，已断开。请重新连接或回退订阅" }
                if self.phase != .starting { self.finish() }
            }
            Task { [self] in
                do {
                    let state = try await session.start()
                    guard session === active && phase == .starting else { return }
                    phase = .on
                    if self.profile?.probeReplaced == true {
                        self.notice = "已替换自定义测速地址，自动选线结果可能不同"
                    }
                    displayState(state)
                    network.start { [weak self] lost in self?.pathChanged(offline:lost) }
                    check(force:false,initial:true)
                } catch {
                    guard session === active else { return }
                    if phase == .starting { self.error = explain(error) }
                    session.stop()
                    await session.waitForExit()
                    if session === active { finish() }
                }
            }
        } catch { self.error = explain(error); finish() }
    }
    func disconnect() {
        guard let s = active, phase != .stopping else { return }
        phase = .stopping
        probes?.cancel()
        s.stop()
        if !s.isRunning { finish() }
    }
    func finish() {
        if joined {
            preferences = store.prefs
            joined = false
            endLegacy = nil
        }
        checkTimer?.invalidate()
        network.stop()
        offline = false; unavailable = false
        refreshPending = false; lastCheck = [:]; inspection += 1
        probes?.cancel()
        checking = false
        active = nil
        phase = .off
        reload()
    }
    func refreshIfNeeded() {
        refreshTimer?.invalidate()
        let saved = store.index.flatMap { try? store.profile($0.current) }
        guard saved?.local != true, saved != nil || Store.fm.fileExists(atPath:store.root.appendingPathComponent("source.json").path) else { return }
        let hours = min(168,max(1,saved?.refreshHours ?? 12))
        let due = max(nextAuto, Date(timeIntervalSince1970:(saved?.updated ?? 0) + Double(hours) * 3600))
        if due <= Date() && !managingService && phase != .testing { update(); return }
        let timer = Timer(fire:max(due,Date().addingTimeInterval(60)), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refreshIfNeeded() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }
    func saveWithoutConnecting() { connectAfterImport = false }
    func update(link:String? = nil, mode:String = "auto", adding:String? = nil, connect:Bool = false) {
        guard !syncing && !joined && phase != .testing && !managingService else { return }
        let activate = canChangeSource
        guard adding == nil || activate || online else { return }
        let initial = adding != nil && sources.isEmpty && activate ? preferences : nil
        guard !connect || (initial != nil && link != nil) else { return }
        connectAfterImport = connect
        syncing = true
        error = nil
        notice = nil
        Task {
            var saved = false
            defer {
                let start = saved && connectAfterImport && phase == .off && initial == preferences
                connectAfterImport = false
                syncing = false
                if start { toggle() }
                refreshIfNeeded()
            }
            do {
                let id = try await store.update(link:link,mode:mode)
                do {
                    if let adding {
                        try store.add(id,name:adding,activate:activate,initial:initial)
                        if activate { preferences = store.prefs; query = ""; filtering = false }
                    } else {
                        try store.promote(id, keeping: active?.id)
                    }
                } catch {
                    try? Store.fm.removeItem(at:store.directory(id))
                    throw error
                }
                reload()
                saved = sources.first?.current == id && profile != nil
                if adding != nil && !activate {
                    notice = "订阅已保存，断开后可切换"
                } else {
                    nextAuto = .distantPast
                    notice = pending ? "新版已校验，重连后生效" : adding != nil ? "已保存并选中订阅，尚未连接" : "订阅已更新"
                    if profile?.probeReplaced == true { notice? += " · 已替换自定义测速地址" }
                }
            } catch {
                self.error = explain(error) + (profile == nil ? "" : "，已保留原配置")
                nextAuto = Date().addingTimeInterval(3600)
            }
        }
    }
    func rollback() {
        guard canChangeSource else { return }
        do {
            try store.rollback()
            reload()
            error = nil
            notice = "已切回上个版本"
            nextAuto = Date().addingTimeInterval(12 * 3600)
            refreshIfNeeded()
        } catch { self.error = explain(error) }
    }
}
