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
    let bytes: Transfer
    let started: String
    var ended: Date?
    var direct: Bool { route.last?.uppercased() == "DIRECT" }
    var exit: String { direct ? "直连" : route.last ?? "未知" }
    var path: String { route.isEmpty ? "未知" : route.joined(separator:" → ") }
    var active: Bool { ended == nil }
    var app: String {
        if process.isEmpty { return matchedApp ?? "" }
        if let bundle = process.components(separatedBy:".app/").dropLast().first {
            return (bundle as NSString).lastPathComponent
        }
        return (process as NSString).lastPathComponent
    }
    func matches(_ key: String) -> Bool {
        key.isEmpty || [host, destination, process, matchedApp ?? "", rule, path, exit, transport, inbound]
            .contains { $0.localizedCaseInsensitiveContains(key) }
    }

    fileprivate init?(_ item: ConnectionSnapshot.Row) {
        guard let uid = item.id, !uid.isEmpty, let meta = item.metadata else { return nil }
        id = uid
        let address = meta.destinationIP ?? ""
        let domain = meta.host ?? ""
        port = meta.destinationPort?.value ?? ""
        host = domain.isEmpty ? (address.isEmpty ? "未知地址" : address) : domain
        let ip = address.isEmpty ? host : address
        destination = port.isEmpty ? ip : (ip.contains(":") ? "[\(ip)]" : ip) + ":" + port
        process = meta.processPath.flatMap { $0.isEmpty ? nil : $0 } ?? meta.process ?? ""
        transport = (meta.network ?? "").uppercased()
        inbound = meta.type ?? ""
        ruleKey = item.rule ?? ""
        payload = item.rulePayload
        route = Array((item.chains ?? []).reversed())
        started = item.start ?? ""
        bytes = Transfer(down: item.download ?? 0, up: item.upload ?? 0)
    }
}

private struct ConnectionSnapshot: Decodable {
    struct Port: Decodable {
        let value: String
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
    let downloadTotal, uploadTotal:Double
    let connections:[Row]
    enum CodingKeys: String, CodingKey { case uploadTotal,downloadTotal,connections }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy:CodingKeys.self)
        downloadTotal = try values.decode(Double.self,forKey:.downloadTotal)
        uploadTotal = try values.decode(Double.self,forKey:.uploadTotal)
        // An explicit null is an empty list. A missing field is a failed sample.
        connections = try values.decode([Row]?.self,forKey:.connections) ?? []
    }
}

struct Frame {
    let time: Date
    let totals: Transfer
    let rows: [Connection]
    init(bytes:Data,at time:Date = Date()) throws {
        let data = try JSONDecoder().decode(ConnectionSnapshot.self,from:bytes)
        self.time = time
        totals = .init(down:data.downloadTotal,up:data.uploadTotal)
        rows = data.connections.compactMap(Connection.init)
    }
}
struct Bucket: Identifiable {
    let name: String
    let exits: Set<String>
    let count: Int
    let bytes: Double
    var id: String { name }
}
struct Traffic {
    private(set) var device = DeviceTraffic()
    private var recognized = [String:AppMatch]()
    private var continuous = false
    mutating func interrupt() { continuous = false }
    var samples: [Sample] = []
    var current: [Connection] = []
    var recent: [Connection] = []
    var totals = Transfer.zero
    var last: Date?
    var latest: Sample? { last == samples.last?.time ? samples.last : nil }
    var rate: Transfer? { latest?.rate }
    mutating func appendDevice(_ counters:[String:Transfer],at now:Date = Date()) {
        let interval = now.timeIntervalSince(last ?? now)
        if let last, now <= last { return }
        if let (bytes,ports) = device.measure(counters,elapsed:continuous ? interval : 0) {
            totals = totals + bytes
            samples.append(.init(time:now,rate:bytes/interval,ports:ports))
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
        buckets.sort { a,b in
            if a.bytes == b.bytes { return a.name < b.name }
            return a.bytes > b.bytes
        }
        guard buckets.count > 4 else { return buckets }
        let tail = buckets.dropFirst(3)
        return Array(buckets.prefix(3)) + [Bucket(name: "其他出口", exits:Set(tail.map(\.name)), count: tail.reduce(0) { $0+$1.count },
                                                     bytes: tail.reduce(0) { $0+$1.bytes })]
    }
    mutating func append(_ frame: Frame) {
        let delta = frame.time.timeIntervalSince(last ?? frame.time)
        if let last, frame.time <= last { return }
        // One ID lookup per old row handles both replay and recently closed connections.
        var indices = [String:Int](minimumCapacity:frame.rows.count)
        for i in frame.rows.indices { indices[frame.rows[i].id] = i }
        var previous = [Int?](repeating:nil,count:frame.rows.count)
        if last != nil && delta < 3.5 {
            var ended = [Connection]()
            for i in current.indices {
                if let j = indices[current[i].id] {
                    previous[j] = i
                } else if ended.count < 256 {
                    var row = current[i]
                    row.ended = frame.time
                    ended.append(row)
                }
            }
            if !ended.isEmpty { recent = Array((ended + recent).prefix(256)) }
        }
        if continuous, let last, delta > 0 && delta < 3.5 && frame.totals.down >= totals.down && frame.totals.up >= totals.up {
            let leaders = Contribution.collect(current,previous:previous,frame:frame,from:last,recognized:recognized)
            samples.append(.init(time:frame.time,rate:(frame.totals - totals) / delta,leaders:leaders))
        }
        continuous = true
        trimSamples(at:frame.time)
        recent.removeAll { indices[$0.id] != nil || frame.time.timeIntervalSince($0.ended ?? frame.time) > 900 }
        totals = frame.totals
        last = frame.time
        current = frame.rows
        if !recognized.isEmpty {
            recognized = recognized.filter { indices[$0.key] != nil }
            attachNames()
        }
    }
    mutating func identify(_ matches:[String:AppMatch]) {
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
    func frame() async throws -> (Frame,Data) {
        let data = try await request("/connections",timeout:3)
        return (try Frame(bytes:data),data)
    }
    func closeFlow(_ id: String) async throws {
        try require(UUID(uuidString:id) != nil, "连接编号无效")
        _ = try await call("/connections/" + id,"DELETE")
    }
}
