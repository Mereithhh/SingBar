import Foundation

// Exact matches on fields shown in the table, separate from free-text search.
enum FlowScope:Equatable {
    case application(String)
    case unidentified
    case host(String)
    case exits(Set<String>)
    var label:String {
        switch self {
        case .application(let name): return "应用 · " + name
        case .unidentified: return "未识别应用"
        case .host(let host): return "目标 · " + host
        case .exits(let names): return "出口 · " + names.sorted().joined(separator:"、")
        }
    }
}

struct FlowQuery: Equatable {
    let filter:FlowFilter
    let scope:FlowScope?
    let search:String
    let sort:Dashboard.SortKey
    let descending:Bool
    let live:Bool
    var filtered:Bool { scope != nil || filter != .all || !search.isEmpty }
}

// The table is a permutation of row indices. Selection, disclosure and window
// updates can reuse it without copying or sorting connection records again.
struct FlowRows: RandomAccessCollection {
    let query: FlowQuery
    private let source: [Connection]
    private let order: [Int]
    let identified: Int
    let subtotal:Transfer
    let measured:Int
    var startIndex:Int { 0 }
    var endIndex:Int { order.count }
    subscript(position:Int) -> Connection { source[order[position]] }

    init(_ rows:[Connection],query q:FlowQuery,prior:FlowRows? = nil,previous:[Int] = []) {
        query = q
        source = rows
        var hits = [Int](), matched = 0
        var names = AppNames()
        var sum = Transfer.zero, samples = 0
        let summarize = q.filtered
        hits.reserveCapacity(rows.count)
        var search = FlowSearch(q.search)
        // Reuse the sampler's one-frame ID mapping. Keep neither a second
        // index nor any previous rows after this pass. Sort and sum anew.
        var included = [Bool]()
        if let prior, prior.query == q, previous.count == rows.count {
            included = Array(repeating:false,count:prior.source.count)
            for i in prior.order { included[i] = true }
        }
        for i in rows.indices {
            let row = rows[i]
            if q.filter == .direct && !row.direct { continue }
            if q.filter == .proxy && (row.direct || row.route.isEmpty) { continue }
            switch q.scope {
            case .application(let app): guard names.name(row) == app else { continue }
            case .unidentified: guard names.name(row).isEmpty else { continue }
            case .host(let host): guard row.host == host else { continue }
            case .exits(let exits): guard exits.contains(row.exit) else { continue }
            case nil: break
            }
            if !q.search.isEmpty {
                if let prior, !included.isEmpty, included.indices.contains(previous[i]),
                   row.sameSearchFields(as:prior.source[previous[i]]) {
                    if !included[previous[i]] { continue }
                } else if !search.matches(row) { continue }
            }
            hits.append(i)
            if !row.process.isEmpty || row.matchedApp != nil { matched += 1 }
            if summarize, let amount = q.live ? row.rate : row.bytes {
                sum = sum + amount
                samples += 1
            }
        }
        identified = matched
        subtotal = sum
        measured = samples
        func sorted<T:Comparable>(_ value:(Connection)->T) -> [Int] {
            var keys = hits.map { (key:value(rows[$0]),index:$0) }
            keys.sort { q.descending ? $0.key > $1.key : $0.key < $1.key }
            return keys.map(\.index)
        }
        switch q.sort {
        case .host: order = sorted { $0.host }
        case .route: order = sorted { $0.exit }
        case .start: order = sorted { $0.started }
        case .up, .down:
            order = sorted { row -> Double in
                guard let value = q.live ? row.rate : row.bytes else {
                    return q.descending ? -.infinity : .infinity
                }
                return q.sort == .down ? value.down : value.up
            }
        }
    }
}

private struct FlowSearch {
    let key:String
    private var results = [String:Bool]()
    init(_ key:String) { self.key = key }

    // Rules, chains, apps and transports recur across many connections.
    // Bound this scratch dictionary to one filter pass, never keep it in history.
    private mutating func contains(_ text:String) -> Bool {
        if text.isEmpty { return false }
        if let value = results[text] { return value }
        let value = text.localizedCaseInsensitiveContains(key)
        if results.count < 512 { results[text] = value }
        return value
    }
    mutating func matches(_ row:Connection) -> Bool {
        contains(row.path) || contains(row.rule) || contains(row.process) ||
        contains(row.matchedApp ?? "") || contains(row.transport) || contains(row.inbound) ||
        (row.direct && contains("直连")) || row.host.localizedCaseInsensitiveContains(key) ||
        row.destination.localizedCaseInsensitiveContains(key)
    }
}
