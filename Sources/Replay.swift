import Foundation

extension Connection {
    var startDate:Date? {
        try? Date.ISO8601FormatStyle(includingFractionalSeconds:started.contains(".")).parse(started)
    }
    var explanation:String {
        if ruleKey == "final" { return "未命中特定规则，使用默认出口" }
        let condition = ruleKey.components(separatedBy:" => ").first ?? ""
        if condition.isEmpty { return "内核未提供匹配条件" }
        for (prefix,description) in [("domain_suffix=","域名后缀匹配"),("domain=","域名匹配"),
                                     ("domain_keyword=","域名包含"),("rule_set=","命中规则集"),
                                     ("ip_cidr=","地址匹配网段"),("clash_mode=","匹配路由模式")] {
            if condition.hasPrefix(prefix), !condition.contains(" ") {
                return description + " " + condition.dropFirst(prefix.count)
            }
        }
        return "命中 " + condition
    }
}

// Keep only the largest transfers in each direction. No per-second copies
// of the entire connection list, raw controller responses or socket tables.
struct Contribution: Equatable, Identifiable {
    let row:Connection
    let rate:Transfer
    var id:String { row.id }
    static let limit = 5
    static func collect(_ before:[Connection],previous:[Int],rows:inout [Connection],from start:Date,to end:Date,
                        recognized:[String:AppMatch]) -> [Contribution] {
        let delta = end.timeIntervalSince(start)
        typealias Entry = (index:Int,order:Double,bytes:Transfer)
        var down = [Entry](), up = [Entry]()
        func insert(_ index:Int,_ amount:Double,_ bytes:Transfer,into top:inout [Entry]) {
            guard amount > 0, top.count < limit || amount > top[limit-1].order else { return }
            let pos = top.firstIndex { $0.order < amount } ?? top.count
            top.insert((index,amount,bytes),at:pos)
            if top.count > limit { top.removeLast() }
        }
        for i in rows.indices {
            let bytes:Transfer
            let prior = previous[i]
            if prior >= 0, before[prior].started == rows[i].started {
                let old = before[prior].bytes
                guard rows[i].bytes.down >= old.down && rows[i].bytes.up >= old.up else { continue }
                bytes = rows[i].bytes - old
            } else {
                // A newly observed, long-lived connection may predate our baseline.
                guard let born = rows[i].startDate, born >= start, born <= end else { continue }
                bytes = rows[i].bytes
            }
            rows[i].rate = bytes/delta
            guard bytes.total > 0 else { continue }
            insert(i,bytes.down,bytes,into:&down)
            insert(i,bytes.up,bytes,into:&up)
        }
        var kept = Set<Int>()
        return (down + up).compactMap { i,_,bytes in
            guard kept.insert(i).inserted else { return nil }
            var row = rows[i]
            if let app = recognized[row.id], app.start == row.started { row.matchedApp = app.name }
            return Contribution(row:row,rate:bytes/delta)
        }
    }
}

struct ReplayCursor {
    let time: Date
    var end: Date
    var selected:String?
}

struct RouteChange {
    let target: Connection
    let group: Group
    let previous: String
    let selected: String
    let since: Date
    private(set) var evidence: Connection?
    private(set) var different: Connection?
    private(set) var awaitingApp = false
    func matches(_ row:Connection) -> Bool {
        row.port == target.port && row.transport == target.transport && row.inbound == target.inbound &&
        row.host.caseInsensitiveCompare(target.host) == .orderedSame
    }
    mutating func observe(_ rows:[Connection]) {
        guard evidence == nil, target.host != "未知地址", !target.port.isEmpty else { return }
        for row in rows where row.id != target.id && matches(row) {
            guard let start = row.startDate, start > since, start.timeIntervalSince(since) <= 30,
                  !row.route.isEmpty else { continue }
            if !target.app.isEmpty {
                if row.app.isEmpty { awaitingApp = true; continue }
                if row.app != target.app { continue }
            }
            if let i = row.route.firstIndex(of:group.tag), row.route.indices.contains(i+1),
               row.route[i+1] == selected {
                evidence = row
                return
            }
            if different == nil { different = row }
        }
    }
}

@MainActor extension Dashboard {
    func expireHistory(at now:Date) {
        let cutoff = now.addingTimeInterval(-900)
        if let replay, replay.time < cutoff { self.replay = nil }
        if let change, change.since < cutoff { self.change = nil }
    }
    func receive(_ frame:Frame) {
        if let last = traffic.last, frame.time <= last { return }
        traffic.append(frame)
        expireHistory(at:frame.time)
        refreshInspection()
    }
    func refreshInspection() {
        if let row = inspecting {
            let updated = traffic.current.first { $0.id == row.id && $0.started == row.started }
            if updated != row { inspecting = updated }
        }
        if var ticket = change, ticket.evidence == nil, let now = traffic.last, now >= ticket.since,
           now.timeIntervalSince(ticket.since) <= 30 {
            ticket.observe(traffic.current)
            if ticket.evidence != nil || ticket.different?.id != change?.different?.id ||
                ticket.awaitingApp != change?.awaitingApp { change = ticket }
        }
    }
    var chartEnd:Date { replay?.end ?? traffic.last ?? Date() }
    var timeline:ArraySlice<Sample> {
        let all = traffic.samples[...], end = chartEnd
        let lo = all.lowerBound(end.addingTimeInterval(-Double(seconds)))
        guard replay != nil else { return all[lo...] }
        let hi = all.lowerBound(end)
        return all[lo..<(hi < all.endIndex && all[hi].time == end ? hi+1 : hi)]
    }
    var pinned:Sample? {
        guard let cursor = replay else { return nil }
        let all = traffic.samples[...], index = all.lowerBound(cursor.time)
        return index < all.endIndex && all[index].time == cursor.time ? all[index] : nil
    }
    func pin(_ date:Date) {
        guard let point = timeline.nearest(date), replay?.time != point.time else { return }
        replay = ReplayCursor(time:point.time,end:chartEnd)
    }
    func showPeak() {
        func score(_ s:Sample) -> Double {
            switch chartMode {
            case .both: return max(s.rate.down,s.rate.up)
            case .down: return s.rate.down
            case .up: return s.rate.up
            }
        }
        if let best = timeline.max(by:{ score($0) < score($1) }) { pin(best.time) }
    }
    func stepReplay(_ amount:Int) {
        guard let replay else { return }
        let range = timeline
        let next = range.lowerBound(replay.time)+amount
        if range.indices.contains(next) { pin(range[next].time) }
    }
    var displayedSample:Sample? { replay == nil ? traffic.latest : pinned }
    var rankingDown:Bool {
        guard chartMode == .both, let point = displayedSample else { return chartMode != .up }
        if replay != nil { return point.rate.down >= point.rate.up }
        return point.rate.down > 0 || point.rate.up == 0
    }
    var contributors:[Contribution] {
        guard let point = displayedSample else { return [] }
        let down = rankingDown
        func amount(_ item:Contribution) -> Double { down ? item.rate.down : item.rate.up }
        return point.leaders.filter { amount($0)>0 }.sorted { amount($0)>amount($1) }
            .prefix(Contribution.limit).map { item in
                var row = item.row
                if row.app.isEmpty {
                    row.matchedApp = traffic.knownApp(row)
                }
                return Contribution(row:row,rate:item.rate)
            }
    }
}

// An isolated preview runs through the same frame differencing and evidence
// checks as a real session. It has neither a controller nor a preferences store.
@MainActor enum ReplayDemo {
    private static let group = Group(tag:"开发工具",type:"select",members:["新加坡 01","东京 02"],url:nil,probes:nil,interval:nil)
    private static let hosts = ["github.com","registry.npmjs.org","apple.com"]
    private static let apps = ["终端 · git","Node.js · npm","Safari"]
    private static func row(_ i:Int,download:Double,upload:Double,start:String,exit:String) -> JSON {
        let meta:JSON = ["host":hosts[i],"destinationPort":"443","network":"tcp","type":"tun","process":apps[i]]
        return ["id":"demo-\(i)","metadata":meta,"download":download,"upload":upload,
                "rule":i == 2 ? "final" : "domain_suffix=\(hosts[i]) => route(\(group.tag))",
                "start":start,"chains":i == 2 ? ["DIRECT"] : [exit,group.tag]]
    }
    static func make() throws -> Dashboard {
        let dash = Dashboard(exampleGroup:group)
        let now = Date()
        let start = now.addingTimeInterval(-65).ISO8601Format()
        var down = [0.0,0,0],up = down
        for t in 0...60 {
            var rows = [JSON]()
            for i in 0...2 {
                let x = Double(t)
                let y = (x - [36.0,14,52][i])/3.6
                let speed = [0.6,1.2,0.4][i] + [10.2,5.1,4.4][i] * exp(-y*y) + 0.18*sin((x-36)*1.31)
                down[i] += speed * 1048576
                up[i] += (0.07 + 0.5*exp(-pow((x-28)/5,2))) * 1048576
                rows.append(row(i,download:down[i],upload:up[i],start:start,exit:group.members[0]))
            }
            let frame:JSON = ["connections":rows,"downloadTotal":down.reduce(0,+),"uploadTotal":up.reduce(0,+)]
            dash.receive(try Frame(bytes:JSONSerialization.data(withJSONObject:frame),at:now.addingTimeInterval(Double(t-60))))
        }
        dash.showPeak()
        return dash
    }
    static func simulate(_ dash:Dashboard,ticket:RouteChange) {
        guard dash.exampleGroup != nil, let i = hosts.firstIndex(of:ticket.target.host), i != 2 else { return }
        var fresh = row(i,download:1,upload:1,start:ticket.since.addingTimeInterval(1).ISO8601Format(),exit:ticket.selected)
        fresh["id"] = "new"
        let frame:JSON = ["connections":[fresh],"downloadTotal":1,"uploadTotal":1]
        guard let data = try? JSONSerialization.data(withJSONObject:frame),let sample = try? Frame(bytes:data) else { return }
        dash.change?.observe(sample.rows)
    }
}
