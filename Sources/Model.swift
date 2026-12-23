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
    @Published var phase = Phase.off { didSet { if oldValue != phase { clearConnectivity() } } }
    @Published var profile: Profile?
    @Published var sources: [SavedSource] = []
    @Published var preferences: Preferences { didSet { if oldValue.routing != preferences.routing { clearConnectivity() } } }
    @Published private(set) var startup = Startup()
    @Published var current: [String: String] = [:] { didSet { if oldValue != current { clearConnectivity() } } }
    @Published var connectivity:Connectivity?
    @Published var connectivityTask:Task<Void,Never>?
    var testingGroup:String?
    @Published var latencies: [String: Int] = [:]
    @Published var nodeDelays: [String:Int] = [:]
    @Published var checking = false
    @Published var syncing = false
    @Published private(set) var connectAfterImport = false
    @Published var managingService = false
    @Published var serviceInstalled = Tunnel.installed
    @Published var serviceReady = Tunnel.available
    @Published var proxySupported = Tunnel.supportsSystemProxy
    @Published var canUndo = false
    @Published var pendingUpdate:SubscriptionUpdate?
    var pending:Bool { pendingUpdate != nil }
    @Published var notice: String?
    @Published var error: String? { didSet { trialCandidate = nil } }
    private(set) var trialCandidate:SavedSource?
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
    let browser = BrowserWindow()
    @Published var offline = false
    @Published var unavailable = false
    var statusText: String {
        guard online else { return phase.rawValue }
        return offline ? "网络不可用" : unavailable ? "线路未响应" : usingTrial ? "临时代理就绪" : link.connectedTitle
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
    func setup(automatic:Bool = false) {
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pathChanged(offline:false); self?.refreshIfNeeded() }
        }
        if automatic && startup.connect != nil {
            // Bring up the cached profile first. The subscription host may
            // itself be unreachable until the local engine has started.
            nextAuto = Date().addingTimeInterval(60)
            connectAtLaunch(tunnelReady:serviceReady,conflict:link.usesService && conflictsWithTunnel)
        }
        refreshIfNeeded()
    }
    var startsInMenuBar:Bool { startup.menuOnly && profile != nil && !sources.isEmpty }
    var canEditStartup:Bool {
        profile != nil && !sources.isEmpty && !joined && !usingTrial && !phase.busy && !syncing && !managingService && !applying && !pending
    }
    @discardableResult func setStartup(_ value:Startup) -> Bool {
        guard canEditStartup, value.connect == nil || (value.connect == link && readyForStartup) else { return false }
        return saveStartup(value)
    }
    private func saveStartup(_ value:Startup) -> Bool {
        guard let source = sources.first else { return false }
        do {
            if value.connect != nil && startup.connect == nil {
                // Older or newly selected profiles can lack a preferences file.
                // A missing file must never imply consent for a default tunnel.
                try save(preferences,store.preferencesFile(source.key))
            }
            try store.setStartup(value,for:source.current)
            startup = value
            return true
        } catch { self.error = explain(error); return false }
    }
    private func clearAutomaticConnection() -> Bool {
        guard startup.connect != nil else { return true }
        return saveStartup(Startup(menuOnly:startup.menuOnly))
    }
    func connectAtLaunch(tunnelReady:Bool,conflict:Bool) {
        guard let approved = startup.connect, !joined, phase == .off, canToggle,
              let id = sources.first?.current, store.index?.current == id else { return }
        guard approved == link, let saved = try? load(Preferences.self,store.prefsURL), saved == preferences else {
            error = "无法确认启动配置，未自动连接"
            return
        }
        // No path from startup to install, repair, or a privilege prompt.
        if approved.usesService {
            guard tunnelReady && (approved != .system || proxySupported) else {
                error = "未自动连接，请在「订阅与设置」中检查整机服务"; return
            }
        }
        guard canUseFixedConnection(approved,conflict:conflict) else { return }
        startConnection(id:id)
    }
    var controller: Controller? { active?.api }
    var readyForStartup:Bool { !link.usesService || (serviceReady && (link != .system || proxySupported)) }
    var needsProxyUpgrade:Bool { link == .system && serviceInstalled && !proxySupported }
    var welcomeAction:String {
        switch link {
        case .local: return "连接本机代理"
        case .system: return needsProxyUpgrade ? "升级服务并启用系统代理" : serviceInstalled ? "启用系统代理" : "授权并启用系统代理"
        case .tun: return serviceInstalled ? "连接整机" : "授权并连接整机"
        }
    }
    var canToggle: Bool { !managingService && phase != .stopping && (phase != .off || (profile != nil && !applying && !syncing)) }
    var actionTitle: String {
        switch phase {
        case .on: return usingTrial ? "结束试连" : link == .local ? "关闭本机代理" : "断开连接"
        case .starting, .testing: return "取消"
        case .stopping: return "正在断开"
        case .off:
            if managingService { return "正在处理…" }
            if needsProxyUpgrade { return "升级服务并连接" }
            return link.usesService && !serviceInstalled ? "授权并连接" : "连接"
        }
    }
    var updateText: String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier:"Asia/Singapore")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter.string(from:Date(timeIntervalSince1970:profile?.updated ?? 0))
    }
    var online: Bool { phase == .on }
    var link: Link { phase == .testing ? .tun : active?.settings.link ?? preferences.link }
    var endpoint:String { "127.0.0.1:\(controller?.proxyPort ?? ports.0)" }
    var usingTrial:Bool { active?.temporary == true }
    var canTryLocal:Bool { canChangeSource && profile != nil && !sources.isEmpty && active == nil }
    func offerTrial(_ message:String) {
        error = message
        trialCandidate = sources.first
    }
    private func canUseFixedConnection(_ mode:Link,conflict:Bool) -> Bool {
        if mode.usesService && conflict {
            offerTrial("Clash Verge 正在运行。可先试连，退出 Clash Verge 后再接管流量。")
            return false
        }
        for port in [ports.0,ports.1] where !LocalPort.available(port) {
            offerTrial("端口 \(port) 已占用。可保留原代理，用临时端口试连。")
            return false
        }
        if mode == .system && SystemProxy.current().map({ !SystemProxy.busy($0) }) != true {
            offerTrial("系统代理不可接管。可保留原设置，先用本机端口试连。")
            return false
        }
        return true
    }
    func tryLocal(_ source:SavedSource) {
        guard canTryLocal, sources.first == source, store.index?.selected == source else { return }
        startConnection(id:source.current,transition:.trial)
    }
    func copyProxy(socks:Bool = false) {
        guard trialCandidate == nil else { return }
        copyValue((socks ? "socks5://" : "http://") + endpoint)
        notice = socks ? "已复制 SOCKS5 代理地址" : "已复制 HTTP 代理地址"
    }
    var primary: Group? { profile?.sorted.first }
    var subtitle: String {
        if online && offline { return "等待网络恢复" }
        if trialCandidate != nil { return "可试连，不改系统设置" }
        if phase == .testing { return "12 秒内自动断开" }
        if phase == .starting { return link == .tun ? "正在创建整机隧道" : link == .system ? "正在核对系统代理" : "正在检查本地端口" }
        if phase == .stopping { return "正在关闭内核" }
        if usingTrial { return endpoint + " · 仅本次有效" }
        if link == .system {
            if online { return "跟随系统设置的应用 · HTTP 和 HTTPS" }
            if needsProxyUpgrade { return "首次使用需升级整机服务" }
            return serviceReady ? "断开后自动撤下系统代理" : "需安装或修复整机服务"
        }
        if online { return link == .tun ? "整机 TUN  ·  " + endpoint : "仅已配置代理的应用生效" }
        return link == .tun ? (serviceReady ? "整机服务已就绪" : serviceInstalled ? "整机服务待修复" : "首次需安装整机服务") : "应用需自行指定 " + endpoint
    }
    func reload() {
        let idx = store.index
        if startup != (idx?.startup ?? Startup()) { startup = idx?.startup ?? Startup() }
        sources = idx?.sources ?? []
        canUndo = idx?.previous != nil
        if let id = active?.id ?? idx?.current, let new = try? store.profile(id) {
            profile = new
            if active == nil {
                latencies = [:]; nodeDelays = [:]
                current = (try? new.selections(in:store.directory(id),preferences:preferences)) ?? [:]
            }
        } else { profile = nil; current = [:]; latencies = [:]; nodeDelays = [:] }
        if let active, let id = idx?.current, active.id != id {
            pendingUpdate = SubscriptionUpdate(id:id,running:profile,next:try? store.profile(id))
        } else { pendingUpdate = nil }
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
        guard link != preferences.link, clearAutomaticConnection() else { return }
        if trialCandidate != nil { error = nil }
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
        clearConnectivity()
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
        // Installing before the handoff keeps the local proxy up if the user declines.
        guard (phase == .off || (!remove && (joined || canSwitchToTunnel))) && !managingService else { return }
        managingService = true
        error = nil; notice = nil
        Task {
            do {
                try await Tunnel.manage(store:store,remove:remove)
                serviceInstalled = Tunnel.installed
                serviceReady = Tunnel.available
                proxySupported = Tunnel.supportsSystemProxy
                managingService = false
                notice = remove ? "整机服务已卸载" : "整机服务已安装"
                if serviceReady { completion?() }
                else if !remove { error = "服务已安装，尚未就绪，请检查系统设置中的后台项目" }
            } catch {
                managingService = false
                serviceReady = Tunnel.available
                serviceInstalled = Tunnel.installed
                proxySupported = Tunnel.supportsSystemProxy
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
        guard canUseFixedConnection(.tun,conflict:conflictsWithTunnel) else { return }
        guard ensureService(retry:afterApproval { $0.testTunnel() }) else { return }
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
    private var conflictsWithTunnel:Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier?.lowercased().contains("clash-verge") == true
        }
    }
    private var afterStop: (() -> Void)?
    private var approvalRevision = 0
    func afterApproval(_ action:@escaping (Model) -> Void) -> () -> Void {
        let revision = approvalRevision
        return { [weak self] in
            guard let self, self.approvalRevision == revision else { return }
            action(self)
        }
    }
    var canSwitchToTunnel:Bool {
        online && link == .local && !usingTrial && !joined && !pending && !managingService && !syncing && !applying
    }
    func switchToTunnel() {
        guard canSwitchToTunnel, let session = active else { return }
        guard !conflictsWithTunnel else { error = "请先退出 Clash Verge，当前本机代理已保留"; return }
        guard ensureService(retry:afterApproval { [weak session] model in
            guard let session, model.active === session else { return }
            model.switchToTunnel()
        }) else { return }
        handoff()
    }
    typealias Launch = @MainActor (Session) async throws -> [String:JSON]
    func handoff(_ launch:Launch? = nil) {
        guard canSwitchToTunnel, let id = active?.id, store.index?.current == id else { return }
        stopCurrent { [weak self] in
            guard let self, self.store.index?.current == id else { return }
            self.startConnection(id:id,transition:.upgrade,launch:launch)
        }
    }
    var canApplyUpdate:Bool {
        online && pending && !usingTrial && !syncing && !applying && !joined && !managingService
    }
    func applyUpdate(_ id:String,launch:Launch? = nil) {
        guard canApplyUpdate, let original = active, pendingUpdate?.id == id,
              original.settings.link == preferences.link else { return }
        reconnect(id,settings:preferences,original:original,transition:.update(original.id),launch:launch)
    }
    func switchSource(_ request:SourceSwitch,launch:Launch? = nil) {
        guard canSwitchSource, let original = active, original === request.session, request.original == preferences,
              request.source == sources.first, sources.dropFirst().contains(request.target) else {
            error = "连接或订阅已改变，请重新确认"
            return
        }
        reconnect(request.target.current,settings:request.requested,original:original,
                  transition:.switchSource(request),launch:launch)
    }
    private func reconnect(_ id:String,settings:Preferences,original:Session,transition:Transition,launch:Launch?) {
        let saved = preferences
        syncing = true
        error = nil; notice = nil
        Task { [self] in
            defer { syncing = false }
            do {
                if case .switchSource(let request) = transition { try request.validate(in:store) }
                try await store.preflight(id,settings:settings,ports:ports)
                guard online, active === original, !joined, !managingService else { return }
                try require(!applying && saved == preferences,"线路选择已改变，请重新确认")
                if case .switchSource(let request) = transition {
                    try request.validate(in:store)
                } else {
                    let index = store.index
                    try require(index?.current == id && index?.previous == original.id,"配置已改变，请重新确认")
                }
                try require(!saved.link.usesService || !conflictsWithTunnel,"请先退出 Clash Verge")
                stopCurrent { [weak self] in
                    self?.startConnection(id:id,transition:transition,launch:launch)
                }
            } catch {
                if online && active === original { self.error = explain(error) + "，已保留当前连接" }
            }
        }
    }
    func toggle() {
        if joined { endLegacy?(); return }
        if phase == .testing { diagnostic?.cancel(); active?.stop(); return }
        if phase == .on || phase == .starting { disconnect(); return }
        guard phase == .off, canToggle, let id = store.index?.current else { return }
        guard canUseFixedConnection(link,conflict:link.usesService && conflictsWithTunnel) else { return }
        if link == .system {
            proxySupported = Tunnel.supportsSystemProxy
            if needsProxyUpgrade && Tunnel.installed {
                manageService(then:afterApproval { m in
                    guard m.proxySupported else { m.error = "升级未完成，请在设置中检查整机服务"; return }
                    m.toggle()
                })
                return
            }
        }
        if link.usesService && !ensureService(retry:afterApproval { $0.toggle() }) { return }
        startConnection(id:id)
    }
    private enum Transition {
        case normal, trial, upgrade, update(String), switchSource(SourceSwitch), recovery(reason:String,restoring:String)
    }
    private func startConnection(id:String,transition:Transition = .normal,launch:Launch? = nil) {
        guard phase == .off else { return }
        notice = nil
        error = nil
        phase = .starting
        var requested = preferences
        let temporary:Bool
        if case .trial = transition { temporary = true; requested.link = .local }
        else { temporary = false }
        if case .upgrade = transition { requested.link = .tun }
        if case .switchSource(let request) = transition { requested = request.requested }
        func failed(_ problem:Error) {
            let message = explain(problem)
            guard phase == .starting else { finish(); return }
            switch transition {
            case .upgrade:
                finish()
                startConnection(id:id,transition:.recovery(reason:"整机切换失败（\(message)）",restoring:"本机代理"))
            case .switchSource(let request):
                finish()
                guard store.index?.selected == request.source else {
                    self.error = "订阅列表已改变，未自动重连"
                    return
                }
                startConnection(id:request.source.current,
                    transition:.recovery(reason:"切换失败（\(message)）",restoring:"原订阅「\(request.source.name)」"))
            case .update(let old):
                var reason = "新配置启动失败（\(message)）"
                do {
                    let idx = store.index
                    try require(idx?.current == id && idx?.previous == old,"版本已改变")
                    try store.promote(old)
                } catch { reason += "，未能保存回退，下次连接前请检查订阅" }
                nextAuto = Date().addingTimeInterval(3600)
                finish()
                startConnection(id:old,transition:.recovery(reason:reason,restoring:"上版配置"))
                refreshIfNeeded()
            case .recovery(let reason,let target):
                finish()
                self.error = "\(reason)，\(target)恢复失败（\(message)）"
            case .normal, .trial:
                finish()
                self.error = message
            }
        }
        do {
            if case .switchSource(let request) = transition { try request.validate(in:store) }
            let session = try Session(store:store,id:id,settings:requested,port:ports.0,apiPort:ports.1,temporary:temporary)
            active = session
            session.onExit = { [weak self, weak session] in
                guard let self, let session, self.active === session else { return }
                if self.phase == .on {
                    self.error = session.proxyLost ? "系统代理设置有变化，已断开以保留新的设置" : "内核意外退出，已断开。请重新连接或回退订阅"
                }
                if self.phase != .starting { self.finish() }
            }
            Task { [self] in
                do {
                    let state:[String:JSON]
                    if let launch { state = try await launch(session) }
                    else {
                        try require(!session.settings.link.usesService || !conflictsWithTunnel,"请先退出 Clash Verge")
                        state = try await session.start()
                    }
                    guard session === active && phase == .starting else { return }
                    if case .switchSource(let request) = transition {
                        try require(session.isRunning && session.ready, "目标代理尚未就绪")
                        try request.activate(in:store)
                        preferences = request.requested
                        query = ""; filtering = false
                        latencies = [:]; nodeDelays = [:]
                        nextAuto = .distantPast
                    }
                    // Recovery may succeed even if the index could not be written.
                    if sources.first?.current != id { current = [:]; reload() }
                    if case .upgrade = transition {
                        _ = clearAutomaticConnection()
                        preferences.link = .tun
                        persist()
                    }
                    phase = .on
                    if case .recovery(let reason,let target) = transition {
                        self.error = "\(reason)，已恢复\(target)"
                    } else if temporary {
                        self.notice = "试连中 · 仅指定 \(endpoint) 的应用走此代理，结束后地址失效。"
                    } else if self.profile?.probeReplaced == true {
                        self.notice = "已替换自定义测速地址，自动选线结果可能不同"
                    } else if case .update = transition {
                        self.notice = "已应用新配置并重新连接"
                    } else if case .switchSource(let request) = transition {
                        self.notice = "已切换到「\(request.target.name)」并重新连接"
                    }
                    displayState(state)
                    network.start { [weak self] lost in self?.pathChanged(offline:lost) }
                    check(force:false,initial:true)
                    if case .switchSource = transition { refreshIfNeeded() }
                } catch {
                    guard session === active else { return }
                    session.stop()
                    await session.waitForExit()
                    guard session === active else { return }
                    if phase == .starting { failed(error) }
                    else { finish() }
                }
            }
        } catch { failed(error) }
    }
    func disconnect() {
        afterStop = nil
        stopCurrent()
    }
    private func stopCurrent(then completion:(() -> Void)? = nil) {
        guard let s = active, phase != .stopping else { return }
        afterStop = completion
        phase = .stopping
        browser.close()
        probes?.cancel()
        s.stop()
        if !s.isRunning { finish() }
    }
    func finish() {
        browser.close()
        let following = afterStop
        afterStop = nil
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
        if usingTrial { notice = nil }
        active = nil
        phase = .off
        reload()
        following?()
    }
    func refreshIfNeeded() {
        refreshTimer?.invalidate()
        let saved = store.index.flatMap { try? store.profile($0.current) }
        guard saved?.local != true, saved != nil || Store.fm.fileExists(atPath:store.root.appendingPathComponent("source.json").path) else { return }
        let hours = min(168,max(1,saved?.refreshHours ?? 12))
        let due = max(nextAuto, Date(timeIntervalSince1970:(saved?.updated ?? 0) + Double(hours) * 3600))
        if due <= Date() && !managingService && !phase.busy && !syncing && !joined { update(automatic:true); return }
        let timer = Timer(fire:max(due,Date().addingTimeInterval(60)), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refreshIfNeeded() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }
    func saveWithoutConnecting() {
        connectAfterImport = false
        approvalRevision += 1
    }
    func update(link:String? = nil, mode:String = "auto", adding:String? = nil, connect:Bool = false,
                automatic:Bool = false, preview:ImportPreview? = nil) {
        guard !syncing && !joined && !phase.busy && !managingService, adding == nil || link != nil else { return }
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
                preview?.discard()
                let start = saved && connectAfterImport && phase == .off && initial == preferences
                connectAfterImport = false
                syncing = false
                if start { toggle() }
                refreshIfNeeded()
            }
            do {
                let prior = sources.first?.current
                let running = active?.id
                let id:String
                if let preview {
                    id = try preview.take(in:store,link:link,mode:mode,replacing:adding == nil)
                } else {
                    id = try await store.update(link:link,mode:mode,running:running)
                }
                do {
                    if let adding {
                        try store.add(id,name:adding,activate:activate,initial:initial)
                        if activate { preferences = store.prefs; query = ""; filtering = false }
                    } else {
                        try store.promote(id, keeping:active?.id, replacingSource:link != nil)
                    }
                } catch {
                    if prior != id && running != id { try? Store.fm.removeItem(at:store.directory(id)) }
                    throw error
                }
                reload()
                saved = sources.first?.current == id && profile != nil
                if adding != nil && !activate {
                    notice = "已保存为备用订阅，当前连接保持不变"
                } else {
                    nextAuto = .distantPast
                    if pending { notice = nil }
                    else if prior == id || running == id {
                        if !automatic { notice = online ? "配置未变，已保留当前连接" : "已检查，配置未变" }
                    }
                    else {
                        notice = adding != nil ? "已保存并选中订阅，尚未连接" : "订阅已更新"
                        if profile?.probeReplaced == true { notice? += " · 已替换自定义测速地址" }
                    }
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
