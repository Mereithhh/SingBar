import Foundation

struct Transfer: Equatable {
    let down: Double
    let up: Double
    var total: Double { down + up }
    static let zero = Transfer(down: 0, up: 0)
    static func +(a: Self, b: Self) -> Self { .init(down: a.down+b.down, up: a.up+b.up) }
    static func -(a: Self, b: Self) -> Self { .init(down: max(0,a.down-b.down), up: max(0,a.up-b.up)) }
    static func /(a: Self, b: Double) -> Self { .init(down: a.down/b, up: a.up/b) }
    static func display(_ value: Double, speed: Bool = false) -> String {
        let n = max(0,value)
        let step = n >= 1_073_741_824 ? 3 : n >= 1_048_576 ? 2 : n >= 1024 ? 1 : 0
        let f = n / [1.0,1024,1_048_576,1_073_741_824][step]
        let unit = ["B","KB","MB","GB"][step]
        return String(format: step == 0 || f >= 100 ? "%.0f" : f >= 10 ? "%.1f" : "%.2f", f) + " " + unit + (speed ? "/s" : "")
    }
}
struct Sample: Equatable {
    let time: Date
    let rate: Transfer
    var leaders: [Contribution] = []
    var ports: [DeviceTraffic.Port] = []
    var startsSegment = false
    func follows(_ previous:Sample) -> Bool {
        !startsSegment && time.timeIntervalSince(previous.time) < 3.5
    }
}
extension ArraySlice where Element == Sample {
    func lowerBound(_ time:Date) -> Index {
        var low = startIndex, high = endIndex
        while low < high {
            let mid = (low+high)/2
            if self[mid].time < time { low = mid+1 } else { high = mid }
        }
        return low
    }
    func nearest(_ time:Date) -> Sample? {
        let index = lowerBound(time)
        let next = index < endIndex ? self[index] : nil
        let previous = index > startIndex ? self[index-1] : nil
        let l = previous.map { time.timeIntervalSince($0.time) } ?? .infinity
        let r = next.map { $0.time.timeIntervalSince(time) } ?? .infinity
        guard Swift.min(l,r) < 3.5 else { return nil }
        return l <= r ? previous : next
    }
}

struct Connection: Identifiable, Equatable {
    let id: String
    let host: String
    let destination: String
    let port: String
    let process: String
    var matchedApp: String?
    let transport: String
    let inbound: String
    let ruleKey: String
    private let payload: String?
    var rule: String {
        if let payload, !payload.isEmpty { return ruleKey.isEmpty ? payload : ruleKey + " · " + payload }
        return ruleKey.isEmpty ? "未返回规则" : ruleKey
    }
    let route: [String]
    var bytes: Transfer
    // nil means no valid interval, different from an observed idle connection.
    var rate: Transfer?
    let started: String
    var ended: Date?
    let direct: Bool
    var exit: String {
        if direct && route.last?.uppercased() == "DIRECT" { return "直连" }
        return route.last ?? "未知"
    }
    var path: String { route.isEmpty ? "未知" : route.joined(separator:" → ") }
    var active: Bool { ended == nil }
    var app: String {
        if process.isEmpty { return matchedApp ?? "" }
        if let bundle = process.components(separatedBy:".app/").dropLast().first {
            return (bundle as NSString).lastPathComponent
        }
        return (process as NSString).lastPathComponent
    }
    // All inputs to FlowSearch and the scope filters, apart from the query.
    // Transfer counters change every second and don't affect text matches.
    func sameSearchFields(as other:Connection) -> Bool {
        host == other.host && destination == other.destination && process == other.process &&
        matchedApp == other.matchedApp && transport == other.transport && inbound == other.inbound &&
        ruleKey == other.ruleKey && payload == other.payload && route == other.route && direct == other.direct
    }
    init?(_ item: ConnectionSnapshot.Row, directTags:Set<String>?) {
        guard let uid = item.id, !uid.isEmpty, let meta = item.metadata else { return nil }
        id = uid
        let address = meta.destinationIP ?? ""
        let domain = meta.host ?? ""
        port = meta.destinationPort?.value ?? ""
        host = domain.isEmpty ? (address.isEmpty ? "未知地址" : address) : domain
        let ip = address.isEmpty ? host : address
        destination = port.isEmpty ? ip : (ip.utf8.contains(58) ? "[\(ip)]" : ip) + ":" + port
        process = meta.processPath.flatMap { $0.isEmpty ? nil : $0 } ?? meta.process ?? ""
        switch meta.network {
        case "tcp": transport = "TCP"
        case "udp": transport = "UDP"
        default: transport = (meta.network ?? "").uppercased()
        }
        inbound = meta.type ?? ""
        ruleKey = item.rule ?? ""
        payload = item.rulePayload
        route = Array((item.chains ?? []).reversed())
        if let tag = route.last { direct = directTags?.contains(tag) ?? (tag.uppercased() == "DIRECT") }
        else { direct = false }
        started = item.start ?? ""
        bytes = Transfer(down: item.download ?? 0, up: item.upload ?? 0)
    }
}

struct ConnectionSnapshot: Decodable {
    static let tagsKey = CodingUserInfoKey(rawValue:"SingBar.directTags")!
    static let lookupKey = CodingUserInfoKey(rawValue:"SingBar.lookupPort")!
    struct Port: Decodable {
        let value: String
        init(value:String) { self.value = value }
        init(from decoder:Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { value = s }
            else { value = String(try c.decode(Int.self)) }
        }
    }
    struct Meta:Decodable {
        let destinationIP, host, processPath, process, network, type: String?
        let destinationPort: Port?
    }
    struct Row: Decodable {
        let id, rule, rulePayload, start:String?
        let chains:[String]?
        let metadata: Meta?
        let download, upload:Double?
    }
    private struct Origin:Decodable {
        struct Peer:Decodable { let sourceIP:String; let sourcePort:Port }
        let metadata:Peer
    }
    private(set) var lookup:AppLookup?
    let downloadTotal, uploadTotal:Double
    let connections:[Connection]
    enum CodingKeys: String, CodingKey { case uploadTotal,downloadTotal,connections }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy:CodingKeys.self)
        downloadTotal = try values.decode(Double.self,forKey:.downloadTotal)
        uploadTotal = try values.decode(Double.self,forKey:.uploadTotal)
        let proxyPort = decoder.userInfo[Self.lookupKey] as? Int
        if proxyPort != nil { lookup = AppLookup() }
        // An explicit null is an empty list. A missing field is a failed sample.
        if try values.decodeNil(forKey:.connections) { connections = []; return }
        var rows = try values.nestedUnkeyedContainer(forKey:.connections)
        let tags = decoder.userInfo[Self.tagsKey] as? Set<String>
        var result = [Connection]()
        result.reserveCapacity(rows.count ?? 0)
        while !rows.isAtEnd {
            if let proxyPort {
                // Reuse the parsed document for optional origin fields without
                // keeping source IPs or raw controller data in traffic history.
                let decoder = try rows.superDecoder()
                let item = try Row(from:decoder)
                guard let row = Connection(item,directTags:tags) else { continue }
                result.append(row)
                if let peer = try? Origin(from:decoder).metadata,
                   let port = UInt16(peer.sourcePort.value),
                   let key = SocketKey(row:row,source:peer.sourceIP,port:port,
                                       target:item.metadata?.destinationIP,proxyPort:proxyPort) {
                    lookup?.add(key,row:row)
                }
            } else if let row = Connection(try rows.decode(Row.self),directTags:tags) {
                result.append(row)
            }
        }
        connections = result
    }
}

struct Frame {
    let time: Date
    let totals: Transfer
    let rows: [Connection]
    let lookup:AppLookup?
    init(time:Date, totals:Transfer, rows:[Connection]) {
        self.time = time
        self.totals = totals
        self.rows = rows
        lookup = nil
    }
    init(bytes:Data,at time:Date = Date(),directTags:Set<String>? = nil,lookupPort:Int? = nil) throws {
        if let live = CoreSnapshot.decode(bytes,directTags:directTags,lookupPort:lookupPort) {
            self.time = time
            rows = live.rows
            totals = live.totals
            lookup = live.lookup
            return
        }
        let decoder = JSONDecoder()
        decoder.userInfo[ConnectionSnapshot.tagsKey] = directTags
        decoder.userInfo[ConnectionSnapshot.lookupKey] = lookupPort
        let data = try decoder.decode(ConnectionSnapshot.self,from:bytes)
        lookup = data.lookup
        self.time = time
        totals = .init(down:data.downloadTotal,up:data.uploadTotal)
        rows = data.connections
    }
}
struct Bucket: Identifiable {
    let name: String
    let exits: Set<String>
    let count: Int
    let bytes: Double
    var id: String { name }
    static func precedes(_ a:Bucket,_ b:Bucket) -> Bool {
        a.bytes == b.bytes ? a.name < b.name : a.bytes > b.bytes
    }
}
struct Traffic {
    private(set) var device = DeviceTraffic()
    private var recognized = [String:AppMatch]()
    // nil after a new table or a discontinuity. Otherwise only these rows
    // may need their rates brought back to zero on the next counter update.
    private(set) var moving:[Int]?
    private var continuous = false
    mutating func interrupt() { continuous = false }
    var samples: [Sample] = []
    var current: [Connection] = []
    var recent: [Connection] = []
    var totals = Transfer.zero
    var last: Date?
    var latest: Sample? { last == samples.last?.time ? samples.last : nil }
    var rate: Transfer? { latest?.rate }
    // The chart still advances once a second when nothing is moving. A zero
    // total alone is insufficient: sockets, names and routes can change.
    func unchanged(_ frame:Frame) -> Bool {
        guard continuous, let last, frame.time > last, frame.time.timeIntervalSince(last) < 3.5,
              let latest, latest.rate == .zero, latest.leaders.isEmpty,
              frame.totals == totals, frame.rows.count == current.count,
              !recent.contains(where:{ frame.time.timeIntervalSince($0.ended ?? frame.time) > 900 })
        else { return false }
        for i in current.indices {
            let old = current[i]
            guard old.rate == .zero, old.id == frame.rows[i].id else { return false }
            var next = frame.rows[i]
            if next.process.isEmpty, let hit = recognized[next.id], hit.start == next.started {
                next.matchedApp = hit.name
            }
            next.rate = .zero
            guard old == next else { return false }
        }
        return true
    }
    mutating func appendIdleSample(at time:Date) {
        last = time
        samples.append(.init(time:time,rate:.zero))
        trimSamples(at:time)
    }
    // A skipped interval (pause, counter reset or missing interface) leaves
    // a new baseline in last, even when the gap is shorter than 3.5 seconds.
    private mutating func record(_ sample:Sample) {
        var point = sample
        point.startsSegment = samples.last?.time != last
        samples.append(point)
    }
    func idle(_ update:CounterUpdate) -> Bool {
        guard moving?.isEmpty == true, continuous, let last,
              update.time.timeIntervalSince(last) < 3.5, update.changes.isEmpty,
              update.totals == totals, rate == .zero else { return false }
        return !expired(at:update.time)
    }
    private func expired(at time:Date) -> Bool {
        guard let ended = recent.last?.ended else { return false }
        return time.timeIntervalSince(ended) > 900
    }
    mutating func appendCounters(_ update:CounterUpdate) {
        let now = update.time
        let interval = now.timeIntervalSince(last ?? now)
        if let last, now <= last { return }
        let measured = continuous && interval > 0 && interval < 3.5 &&
            update.totals.down >= totals.down && update.totals.up >= totals.up
        if measured, let moving {
            for i in moving { current[i].rate = .zero }
        } else {
            let initial:Transfer? = measured ? .zero : nil
            for i in current.indices where current[i].rate != initial { current[i].rate = initial }
        }
        var leaders = Contribution.Leaders()
        for change in update.changes {
            let i = change.index, next = change.bytes, prior = current[i].bytes
            current[i].bytes = next
            guard measured, next.down >= prior.down, next.up >= prior.up else {
                current[i].rate = nil
                continue
            }
            let bytes = next - prior
            current[i].rate = bytes / interval
            leaders.add(i,bytes)
        }
        if measured {
            moving = update.changes.map(\.index)
            record(Sample(time:now,rate:(update.totals - totals) / interval,
                          leaders:leaders.collect(current)))
        } else { moving = nil }
        while expired(at:now) { recent.removeLast() }
        continuous = true
        totals = update.totals
        last = now
        trimSamples(at:now)
    }
    mutating func appendDevice(_ counters:[String:Transfer],at now:Date = Date()) {
        let interval = now.timeIntervalSince(last ?? now)
        if let last, now <= last { return }
        if let (bytes,ports) = device.measure(counters,elapsed:continuous ? interval : 0) {
            totals = totals + bytes
            record(.init(time:now,rate:bytes/interval,ports:ports))
        }
        continuous = true
        last = now
        trimSamples(at:now)
    }
    private mutating func trimSamples(at time:Date) {
        if let first = samples.first, time.timeIntervalSince(first.time) > 900 {
            samples.removeFirst(samples[...].lowerBound(time.addingTimeInterval(-900)))
        }
        if samples.count > 920 { samples.removeFirst(samples.count-920) }
    }
    func updating(_ buckets:[Bucket],with patch:CounterUpdate) -> [Bucket]? {
        // A merged tail may contain a new top exit. Rebuild it on demand.
        if patch.changes.isEmpty { return buckets }
        guard buckets.allSatisfy({ $0.exits.count == 1 }) else { return nil }
        var amounts = buckets.map(\.bytes)
        for change in patch.changes {
            let row = current[change.index], name = row.exit
            guard let i = buckets.firstIndex(where:{ $0.name == name }) else { return nil }
            amounts[i] += change.bytes.total - row.bytes.total
        }
        return buckets.enumerated().map { i,b in
            Bucket(name:b.name,exits:b.exits,count:b.count,bytes:amounts[i])
        }.sorted(by:Bucket.precedes)
    }
    var breakdown: [Bucket] {
        var totals = [String:(count:Int,bytes:Double)]()
        for row in current {
            let name = row.exit
            let value = totals[name] ?? (0,0)
            totals[name] = (value.count+1,value.bytes+row.bytes.total)
        }
        var buckets: [Bucket] = []
        for (name,stats) in totals {
            buckets.append(Bucket(name:name, exits:[name], count:stats.count, bytes:stats.bytes))
        }
        buckets.sort(by:Bucket.precedes)
        guard buckets.count > 4 else { return buckets }
        let tail = buckets.dropFirst(3)
        return Array(buckets.prefix(3)) + [Bucket(name: "其他出口", exits:Set(tail.map(\.name)), count: tail.reduce(0) { $0+$1.count },
                                                     bytes: tail.reduce(0) { $0+$1.bytes })]
    }
    @discardableResult mutating func append(_ frame: Frame) -> [Int]? {
        let delta = frame.time.timeIntervalSince(last ?? frame.time)
        if let last, frame.time <= last { return nil }
        moving = nil
        if last == nil && recognized.isEmpty && recent.isEmpty {
            current = frame.rows
            totals = frame.totals
            last = frame.time
            continuous = true
            return nil
        }
        // A stable set of sockets often arrives in exactly the same order.
        // Verify every ID before omitting the index. Still process every row.
        let aligned = recent.isEmpty && recognized.isEmpty && last != nil && delta < 3.5 &&
            current.count == frame.rows.count && current.indices.allSatisfy { current[$0].id == frame.rows[$0].id }
        var indices = [String:Int]()
        var previous:[Int]
        if aligned {
            previous = Array(current.indices)
        } else {
            indices.reserveCapacity(frame.rows.count)
            for i in frame.rows.indices { indices[frame.rows[i].id] = i }
            previous = [Int](repeating:-1,count:frame.rows.count)
        }
        if !aligned && last != nil && delta < 3.5 {
            var ended = [Connection]()
            for i in current.indices {
                if let j = indices[current[i].id] {
                    previous[j] = i
                } else if ended.count < 256 {
                    var row = current[i]
                    row.ended = frame.time
                    row.rate = nil
                    ended.append(row)
                }
            }
            if !ended.isEmpty { recent = Array((ended + recent).prefix(256)) }
        }
        var rows = frame.rows
        // The frame already has an ID index. Apply just the matched names
        // before collecting leaders, without rebuilding a dictionary per tick.
        if !recognized.isEmpty {
            var expired = [String]()
            for (id,hit) in recognized {
                guard let j = indices[id], rows[j].started == hit.start else {
                    expired.append(id)
                    continue
                }
                if rows[j].process.isEmpty { rows[j].matchedApp = hit.name }
            }
            for id in expired { recognized.removeValue(forKey:id) }
        }
        if continuous, let last, delta > 0 && delta < 3.5 && frame.totals.down >= totals.down && frame.totals.up >= totals.up {
            let leaders = Contribution.collect(current,previous:previous,rows:&rows,from:last,to:frame.time)
            record(.init(time:frame.time,rate:(frame.totals - totals) / delta,leaders:leaders))
        } else {
            // An empty delta can share the previous idle table. A suspended
            // Mac or a reset counter breaks that interval, even at zero.
            for i in rows.indices where rows[i].rate != nil { rows[i].rate = nil }
        }
        continuous = true
        trimSamples(at:frame.time)
        recent.removeAll { indices[$0.id] != nil || frame.time.timeIntervalSince($0.ended ?? frame.time) > 900 }
        totals = frame.totals
        last = frame.time
        current = rows
        return previous
    }
    mutating func identify(_ matches:[String:AppMatch]) {
        guard !matches.isEmpty else { return }
        recognized.merge(matches) { _,new in new }
        attachNames()
    }
    func knownApp(_ row:Connection) -> String? {
        if let hit = recognized[row.id], hit.start == row.started { return hit.name }
        return recent.first { $0.id == row.id && $0.started == row.started }?.matchedApp
    }
    private mutating func attachNames() {
        for i in current.indices where current[i].process.isEmpty {
            if let hit = recognized[current[i].id], hit.start == current[i].started {
                current[i].matchedApp = hit.name
            }
        }
    }
}
extension Controller {
    func frame(identify:Bool = false) async throws -> Frame {
        let data = try await request("/connections",timeout:3)
        return try Frame(bytes:data,directTags:directTags,lookupPort:identify ? proxyPort : nil)
    }
    func closeFlow(_ id: String) async throws {
        try require(UUID(uuidString:id) != nil, "连接编号无效")
        _ = try await call("/connections/" + id,"DELETE")
    }
}
