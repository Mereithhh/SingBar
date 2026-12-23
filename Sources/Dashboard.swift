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
    case all = "全部", transferring = "传输中", proxy = "代理", direct = "直连", ended = "已结束"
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

// Chart-only observations keep the live time axis moving without rebuilding
// the sidebar, lists, inspectors or their caches on unchanged samples.
@MainActor final class TrafficFeed:ObservableObject {
    // Publish the tick, not a snapshot of the whole table. Mutating one row
    // can then reuse the existing array when no view holds an older snapshot.
    @Published fileprivate(set) var revision:UInt64 = 0
    fileprivate(set) var traffic = Traffic() { didSet { revision &+= 1 } }
}

// A counter patch cannot add or remove a connection. Only the views showing
// rates, bytes or rankings need to refresh. The clock also ticks when idle.
final class MeterUpdates:ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
}

@MainActor final class Dashboard: ObservableObject {
    @Published var page = Page.overview { didSet {
        guard oldValue != page else { return }
        replay = nil; inspecting = nil; example = nil
        if page == .overview && rankApplications { namesDue = true }
        search = ""; selected = nil; filter = .all; scope = nil; origin = nil
        // The two live pages use the same sampler and attribution results.
        // Restarting it discards the current one-second measurement.
        if !(oldValue.live && page.live && api != nil && sampler != nil) { reconcile() }
    } }
    let feed = TrafficFeed()
    let meters = MeterUpdates()
    private func invalidateTraffic() {
        cachedRows = nil; cachedBuckets = nil; cachedApps = nil
    }
    var traffic:Traffic {
        get { feed.traffic }
        _modify {
            objectWillChange.send()
            invalidateTraffic()
            yield &feed.traffic
        }
    }
    @Published var displayRates = true
    var showingRates:Bool { page == .flows && filter != .ended && displayRates }
    private var cachedRows: FlowRows?
    private var cachedBuckets: [Bucket]?
    // A nil direction preserves only membership while rates need refreshing.
    private var cachedApps:(down:Bool?,items:[AppTraffic])?
    @Published var rankApplications = false {
        didSet {
            cachedApps = nil
            namesDue = rankApplications
        }
    }
    var applications:[AppTraffic] {
        let down = rankingDown
        let list:[AppTraffic]
        if let cachedApps {
            if cachedApps.down == down { return cachedApps.items }
            list = cachedApps.down == nil ? AppTraffic.refresh(cachedApps.items,traffic:traffic,down:down) :
                AppTraffic.ordered(cachedApps.items,down:down)
        } else {
            list = AppTraffic.rank(traffic.current,down:down)
        }
        cachedApps = (down,list)
        return list
    }
    func openApplication(_ item:AppTraffic) {
        let down = rankingDown
        showRelated(item.scope)
        sortBy = down ? .down : .up
        descending = true
        displayRates = true
    }
    var buckets: [Bucket] {
        if let cachedBuckets { return cachedBuckets }
        let values = traffic.breakdown
        cachedBuckets = values
        return values
    }
    @Published var rules: [RouteRule] = []
    @Published var search = ""
    @Published var selected: String?
    @Published var groupID: String?
    struct FlowOrigin {
        let id:String
        let search:String
        let filter:FlowFilter
        let scope:FlowScope?
        let rule:String
    }
    @Published private(set) var origin: FlowOrigin?
    @Published var matchingOnly = false
    @Published var filter = FlowFilter.all
    @Published var scope:FlowScope?
    @Published var seconds = 60
    @Published var paused = false { didSet { reconcile() } }
    @Published var samplingError: String?
    @Published var confirmTunnel = false
    @Published var showingUpdates = false
    @Published var sortBy = SortKey.down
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
    @Published var change: RouteChange? {
        didSet {
            if change?.awaitingApp == true && change?.evidence == nil && oldValue?.awaitingApp != true {
                checkedApps = false
            }
        }
    }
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
    enum SortKey { case host, route, down, up, start }
    var visible = false { didSet { if visible != oldValue { reconcile() } } }
    var running: Bool { sampler != nil }
    private var api: Controller?
    private var sampler: Task<Void,Never>?
    private var ruleRequest: Task<Void,Never>?
    private var attribution: Task<Void,Never>?
    @Published private(set) var locating = false
    @Published private(set) var lookupNote: String?
    private var checkedApps = false
    private var namesDue = false
    private var nextNameCheck = Date.distantPast
    private var showingApplications:Bool {
        rankApplications && page == .overview && replay == nil && inspecting == nil
    }
    // Coalesce new unlabelled sockets into the next scheduled response.
    // There is no extra timer, and an unchanged table triggers no scans.
    private func requestOrigins(at now:Date) -> Bool {
        !locating && (!checkedApps || manualLookup || (showingApplications && namesDue && now >= nextNameCheck))
    }
    private var generation = 0

    func bind(_ source: Controller?) {
        if confirmTunnel { confirmTunnel = false }
        guard api?.token != source?.token else { return }
        api = source
        sessionRevision += 1
        replay = nil; inspecting = nil; change = nil; example = nil
        traffic = Traffic(); rules = []; selected = nil; samplingError = nil; scope = nil; origin = nil
        search = ""
        if paused { paused = false } else { reconcile() }
    }
    @Published private(set) var showingSetup = false
    func beginSetup() {
        open(.settings)
        showingSetup = true
    }
    func open(_ page: Page) {
        if showingSetup { showingSetup = false }
        origin = nil
        matchingOnly = false
        self.page = page
        if page == .flows { filter = .all; search = ""; selected = nil; scope = nil }
    }
    func showRelated(_ field:FlowScope,ended:Bool = false) {
        open(.flows)
        scope = field
        if ended { filter = .ended }
    }
    func focus(_ row: Connection) {
        if page != .flows { open(.flows) }
        selected = row.id
    }
    func follow(_ row:Connection, group:Group? = nil) {
        let saved = FlowOrigin(id:row.id,search:search,filter:filter,scope:scope,rule:row.ruleKey)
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
        scope = saved.scope
        selected = saved.id
    }
    var matchedRules:[RouteRule] {
        guard let origin else { return [] }
        return rules.filter { $0.matches(origin.rule) }
    }
    func openExit(_ bucket: Bucket) {
        open(.flows)
        if bucket.exits == ["直连"] && traffic.current.allSatisfy({ $0.direct == ($0.exit == "直连") }) { filter = .direct }
        else { scope = .exits(bucket.exits) }
    }
    func closeWindow() {
        if showingUpdates { showingUpdates = false }
        if confirmTunnel { confirmTunnel = false }
        rankApplications = false
        sessionRevision += 1
        visible = false
        replay = nil; inspecting = nil; change = nil; example = nil
        traffic = Traffic()
        rules = []
        origin = nil
        matchingOnly = false
        selected = nil
        scope = nil
        search = ""
        filter = .all
        samplingError = nil
        paused = false
    }
    func locateApps() {
        guard visible, page.live, !paused, !locating, api != nil else { return }
        // Inspect the next scheduled response. A second request would break
        // the current rate interval and force the chart to restart.
        manualLookup = true
        lookupNote = "等待下一次采样…"
    }
    private func locateApps(in lookup:AppLookup,manual:Bool) {
        guard !traffic.current.isEmpty else {
            if manual { lookupNote = "没有活动连接" }
            return
        }
        checkedApps = true
        let missing = Set(traffic.current.compactMap { $0.process.isEmpty && $0.matchedApp == nil ? $0.id : nil })
        guard !missing.isEmpty else {
            if manual { lookupNote = "没有可补查的连接" }
            return
        }
        locating = true
        let stamp = generation
        attribution = Task { [weak self] in
            let results = await lookup.identify(missing:missing)
            guard let self, !Task.isCancelled, stamp == generation else { return }
            traffic.identify(results)
            refreshInspection()
            if manual { lookupNote = results.isEmpty ? "没有新增匹配" : "本次新增 \(results.count) 条" }
            locating = false
            attribution = nil
        }
    }
    private var manualLookup = false
    func reconcile() {
        generation += 1
        manualLookup = false
        namesDue = false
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
            var cursor:String?
            while !Task.isCancelled {
                do {
                    let identify = self?.requestOrigins(at:Date()) ?? false
                    let sample = try await api.liveSample(since:cursor,previous:self?.traffic.current ?? [],
                                                          recent:self?.traffic.moving ?? [],identify:identify)
                    guard self?.generation == stamp, !Task.isCancelled else { return }
                    let frame = sample.update
                    let newer = frame.time > (self?.traffic.last ?? .distantPast)
                    self?.receive(frame)
                    cursor = newer ? sample.cursor : nil
                    if let self, let lookup = frame.lookup, !locating {
                        namesDue = false
                        if !traffic.current.isEmpty { nextNameCheck = frame.time.addingTimeInterval(5) }
                        locateApps(in:lookup,manual:manualLookup)
                        manualLookup = false
                    }
                    if self?.samplingError != nil { self?.samplingError = nil }
                } catch {
                    guard self?.generation == stamp, !Task.isCancelled else { return }
                    cursor = nil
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
    private func checkDeadline(at time:Date) {
        if let change, change.evidence == nil, !change.timedOut(at:traffic.last), change.timedOut(at:time) {
            objectWillChange.send()
        }
    }
    func receive(_ update:LiveUpdate) {
        switch update {
        case .snapshot(let frame): receive(frame)
        case .counters(let patch):
            if let last = traffic.last, patch.time <= last { return }
            checkDeadline(at:patch.time)
            if traffic.idle(patch) {
                feed.traffic.appendIdleSample(at:patch.time)
            } else {
                let buckets = cachedBuckets.flatMap { traffic.updating($0,with:patch) }
                let selection = page == .flows && filter != .ended && filter != .transferring ? cachedRows?.selection : nil
                let apps = showingApplications ? cachedApps?.items : nil
                meters.objectWillChange.send()
                invalidateTraffic()
                feed.traffic.appendCounters(patch)
                cachedBuckets = buckets
                if let apps { cachedApps = (nil,apps) }
                if let selection, selection.query == flowQuery {
                    cachedRows = FlowRows(traffic.current,refreshing:selection)
                }
            }
            expireHistory(at:patch.time)
            refreshInspection()
        }
    }
    func receive(_ frame:Frame) {
        if let last = traffic.last, frame.time <= last { return }
        if traffic.unchanged(frame) {
            checkDeadline(at:frame.time)
            feed.traffic.appendIdleSample(at:frame.time)
            expireHistory(at:frame.time)
            refreshInspection()
            return
        }
        let prior = page == .flows && filter != .ended && filter != .transferring && !search.isEmpty ? cachedRows : nil
        let previous = traffic.append(frame)
        if showingApplications, !namesDue, frame.lookup == nil, let previous {
            namesDue = previous.indices.contains { previous[$0] < 0 && frame.rows[$0].process.isEmpty }
        }
        if let prior, let previous, !prior.query.search.isEmpty, prior.query == flowQuery {
            cachedRows = FlowRows(traffic.current,query:prior.query,prior:prior,previous:previous)
        }
        expireHistory(at:frame.time)
        refreshInspection()
    }
    private var flowQuery:FlowQuery {
        FlowQuery(filter:page == .overview ? .all : filter,
                              scope:page == .overview ? nil : scope,
                              search:page == .overview ? "" : search.trimmingCharacters(in:.whitespacesAndNewlines),
                              sort:sortBy, descending:descending, live:showingRates)
    }
    var rows: FlowRows {
        let query = flowQuery
        if let cachedRows, cachedRows.query == query { return cachedRows }
        let result = FlowRows(query.filter == .ended ? traffic.recent : traffic.current,query:query,
                              moving:query.filter == .transferring ? traffic.moving : nil)
        cachedRows = result
        return result
    }
}
