import Foundation

struct FlowQuery: Equatable {
    let filter:FlowFilter
    let exits:Set<String>?
    let search:String
    let sort:Dashboard.SortKey
    let descending:Bool
    let live:Bool
}

// The table is a permutation of row indices. Selection, disclosure and window
// updates can reuse it without copying or sorting connection records again.
struct FlowRows: RandomAccessCollection {
    let query: FlowQuery
    private let source: [Connection]
    private let order: [Int]
    let identified: Int
    var startIndex:Int { 0 }
    var endIndex:Int { order.count }
    subscript(position:Int) -> Connection { source[order[position]] }

    init(_ rows:[Connection],query q:FlowQuery) {
        query = q
        source = rows
        var hits = [Int](), matched = 0
        hits.reserveCapacity(rows.count)
        var search = FlowSearch(q.search)
        for i in rows.indices {
            let row = rows[i]
            if let exits = q.exits, !exits.contains(row.exit) { continue }
            if q.filter == .direct && !row.direct { continue }
            if q.filter == .proxy && (row.direct || row.route.isEmpty) { continue }
            if !q.search.isEmpty && !search.matches(row) { continue }
            hits.append(i)
            if !row.process.isEmpty || row.matchedApp != nil { matched += 1 }
        }
        identified = matched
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
