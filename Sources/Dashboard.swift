import Foundation
import Combine

enum Page: String, CaseIterable {
    case overview = "实时概览", flows = "连接与分流", policies = "策略组", rules = "分流规则", settings = "订阅与设置"
    var icon: String {
        switch self {
        case .overview: return "chart.xyaxis.line"
        case .flows: return "arrow.triangle.branch"
        case .policies: return "point.3.connected.trianglepath.dotted"
        case .rules: return "list.bullet.rectangle"
        case .settings: return "gearshape"
        }
    }
    var live: Bool { self == .overview || self == .flows }
}
enum FlowFilter: String, CaseIterable {
    case all = "全部", proxy = "代理", direct = "直连", ended = "已结束"
}
struct RouteRule: Identifiable {
    let id: Int
    let kind: String
    let payload: String
    let target: String
    func matches(_ key:String) -> Bool {
        payload != "—" && target != "—" && payload + " => " + target == key
    }
    init(_ n: Int, _ row: JSON) {
        id = n
        kind = row["type"] as? String ?? "规则"
        payload = (row["payload"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        target = row["proxy"] as? String ?? "—"
    }
}

@MainActor final class Dashboard: ObservableObject {
    @Published var page = Page.overview { didSet {
        guard oldValue != page else { return }
        replay = nil; inspecting = nil; example = nil
        search = ""; selected = nil; filter = .all; exitFilter = nil; origin = nil
        reconcile()
    } }
    @Published var traffic = Traffic()
    @Published var rules: [RouteRule] = []
    @Published var search = ""
    @Published var selected: String?
    @Published var groupID: String?
    struct FlowOrigin {
        let id:String
        let search:String
        let filter:FlowFilter
        let exit:Bucket?
        let rule:String
    }
    @Published private(set) var origin: FlowOrigin?
    @Published var matchingOnly = false
    @Published var filter = FlowFilter.all
    @Published var exitFilter: Bucket?
    @Published var seconds = 60
    @Published var paused = false { didSet { reconcile() } }
    @Published var samplingError: String?
    @Published var sortBy = SortKey.total
    @Published var descending = true
    @Published var chartMode = ChartMode.both
    @Published var replay: ReplayCursor? {
        didSet {
            if oldValue == nil && replay != nil {
                inspecting = nil
                if !locating { checkedApps = false }
            }
        }
    }
    @Published var inspecting: Connection?
    @Published var change: RouteChange?
    @Published var example:Dashboard? {
        didSet { if oldValue !== example && visible { reconcile() } }
    }
    let exampleGroup: Group?
    private let monitorDevice: Bool
    var onDevice: Bool { monitorDevice && api == nil && exampleGroup == nil }
    private(set) var sessionRevision = 0
    init(exampleGroup:Group? = nil, monitorDevice:Bool = false) {
        self.exampleGroup = exampleGroup
        self.monitorDevice = monitorDevice
    }
    enum ChartMode: String, CaseIterable { case both = "全部", down = "下载", up = "上传" }
    enum SortKey { case host, route, down, up, total, start }
    var visible = false { didSet { if visible != oldValue { reconcile() } } }
    var running: Bool { sampler != nil }
    private var api: Controller?
    private var sampler: Task<Void,Never>?
    private var ruleRequest: Task<Void,Never>?
    private var attribution: Task<Void,Never>?
    @Published private(set) var locating = false
    @Published private(set) var lookupNote: String?
    private var checkedApps = false
    private var generation = 0

    func bind(_ source: Controller?) {
        guard api?.token != source?.token else { return }
        api = source
        sessionRevision += 1
        replay = nil; inspecting = nil; change = nil; example = nil
        traffic = Traffic(); rules = []; selected = nil; samplingError = nil; exitFilter = nil; origin = nil
        search = ""
        if paused { paused = false } else { reconcile() }
    }
    func open(_ page: Page) {
        origin = nil
        matchingOnly = false
        self.page = page
        if page == .flows { filter = .all; search = ""; selected = nil; exitFilter = nil }
    }
    func focus(_ row: Connection) {
        if page != .flows { open(.flows) }
        selected = row.id
    }
    func follow(_ row:Connection, group:Group? = nil) {
        let saved = FlowOrigin(id:row.id,search:search,filter:filter,exit:exitFilter,rule:row.ruleKey)
        if let group {
            groupID = group.id
            open(.policies)
        } else {
            open(.rules)
            matchingOnly = row.ruleKey != "final" && !row.ruleKey.isEmpty
        }
        origin = saved
    }
    func returnToFlow() {
        guard let saved = origin else { return }
        open(.flows)
        search = saved.search
        filter = saved.filter
        exitFilter = saved.exit
        selected = saved.id
    }
    var matchedRules:[RouteRule] {
        guard let origin else { return [] }
        return rules.filter { $0.matches(origin.rule) }
    }
    func openExit(_ bucket: Bucket) {
        open(.flows)
        if bucket.exits == ["直连"] { filter = .direct }
        else { exitFilter = bucket }
    }
    func closeWindow() {
        sessionRevision += 1
        visible = false
        replay = nil; inspecting = nil; change = nil; example = nil
        traffic = Traffic()
        rules = []
        origin = nil
        matchingOnly = false
        selected = nil
        exitFilter = nil
        search = ""
        filter = .all
        samplingError = nil
        paused = false
    }
    func locateApps() {
        guard visible, page.live, !paused, !locating, api != nil else { return }
        reconcile(manualLookup:true)
    }
    private func locateApps(in data:Data,proxyPort:Int,manual:Bool) {
        guard !traffic.current.isEmpty else { return }
        checkedApps = true
        let missing = Set(traffic.current.compactMap { $0.process.isEmpty && $0.matchedApp == nil ? $0.id : nil })
        guard !missing.isEmpty else {
            if manual { lookupNote = "没有可补查的连接" }
            return
        }
        locating = true
        let stamp = generation
        attribution = Task { [weak self] in
            let results = await AppLookup.identify(data,missing:missing,proxyPort:proxyPort)
            guard let self, !Task.isCancelled, stamp == generation else { return }
            traffic.identify(results)
            if manual { lookupNote = results.isEmpty ? "没有新增匹配" : "本次新增 \(results.count) 条" }
            locating = false
            attribution = nil
        }
    }
    func reconcile(manualLookup:Bool = false) {
        generation += 1
        if sampler != nil { traffic.interrupt() }
        sampler?.cancel(); sampler = nil
        ruleRequest?.cancel(); ruleRequest = nil
        attribution?.cancel(); attribution = nil
        checkedApps = false
        if lookupNote != nil { lookupNote = nil }
        if locating { locating = false }
        guard visible, example == nil else { return }
        let stamp = generation
        if onDevice && page == .overview && !paused {
            sampler = Task { [weak self] in
                while !Task.isCancelled, self?.generation == stamp {
                    do {
                        let counters = try DeviceTraffic.read()
                        let now = Date()
                        self?.traffic.appendDevice(counters,at:now)
                        self?.expireHistory(at:now)
                        if self?.samplingError != nil { self?.samplingError = nil }
                    } catch {
                        self?.traffic.interrupt()
                        self?.samplingError = explain(error)
                    }
                    do { try await Task.sleep(for:.seconds(1),tolerance:.milliseconds(80)) }
                    catch { return }
                }
            }
            return
        }
        guard let api else { return }
        if page == .rules {
            ruleRequest = Task { [weak self] in
                do {
                    let json = try await api.call("/rules")
                    guard let self, generation == stamp else { return }
                    rules = (json["rules"] as? [JSON] ?? []).enumerated().map { RouteRule($0.offset+1,$0.element) }
                    samplingError = nil
                } catch { if stamp == self?.generation { self?.samplingError = "分流规则暂时无法读取" } }
            }
            return
        }
        guard page.live && !paused else { return }
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let (frame,data) = try await api.frame()
                    guard self?.generation == stamp, !Task.isCancelled else { return }
                    self?.receive(frame)
                    if let self, !checkedApps { locateApps(in:data,proxyPort:api.proxyPort,manual:manualLookup) }
                    if self?.samplingError != nil { self?.samplingError = nil }
                } catch {
                    guard self?.generation == stamp, !Task.isCancelled else { return }
                    self?.traffic.interrupt()
                    self?.samplingError = "暂时无法读取流量，正在重试"
                }
                do { try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(80)) }
                catch { return }
            }
        }
    }
    func closeSelected(_ id: String) {
        guard let api, traffic.current.contains(where: { $0.id == id }) else { return }
        Task {
            do {
                try await api.closeFlow(id)
                guard self.api?.token == api.token else { return }
                self.selected = nil
                if paused { paused = false } else { reconcile() }
            } catch { if self.api?.token == api.token { samplingError = "连接已结束或无法关闭" } }
        }
    }
    var chosen: Connection? {
        guard let selected else { return nil }
        return traffic.current.first { $0.id == selected } ?? traffic.recent.first { $0.id == selected }
    }
    var rows: [Connection] {
        if page == .overview { return sorted(traffic.current) }
        let key = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let base = filter == .ended ? traffic.recent : traffic.current
        return sorted(base.filter { row in
            if let exitFilter, !exitFilter.exits.contains(row.exit) { return false }
            if filter == .direct && !row.direct { return false }
            if filter == .proxy && (row.direct || row.route.isEmpty) { return false }
            return row.matches(key)
        })
    }
    private func sorted(_ rows: [Connection]) -> [Connection] {
        let reverse = descending
        // Compare only the selected column. Moving entire connection records on
        // every comparison retains and releases strings that the sort never uses.
        func ordered<T:Comparable>(_ value: (Connection)->T) -> [Connection] {
            func before(_ a:T,_ b:T) -> Bool { reverse ? a > b : a < b }
            var keys = rows.indices.map { (key:value(rows[$0]),index:$0) }
            keys.sort { before($0.key,$1.key) }
            return keys.map { rows[$0.index] }
        }
        switch sortBy {
        case .host: return ordered { $0.host }
        case .route: return ordered { $0.exit }
        case .down: return ordered { $0.bytes.down }
        case .up: return ordered { $0.bytes.up }
        case .total: return ordered { $0.bytes.total }
        case .start: return ordered { $0.started }
        }
    }
}
