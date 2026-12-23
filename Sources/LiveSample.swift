import Foundation

// The dashboard holds the only baseline. The core sends cumulative counters
// so a delayed sample never requires adding a delta twice.
struct CounterUpdate {
    struct Change {
        let index:Int
        let bytes:Transfer
    }
    let time:Date
    let totals:Transfer
    let changes:[Change]
}

enum LiveUpdate {
    case snapshot(Frame), counters(CounterUpdate)
    var time:Date {
        switch self { case .snapshot(let f): return f.time; case .counters(let c): return c.time }
    }
    var lookup:AppLookup? {
        if case .snapshot(let frame) = self { return frame.lookup }
        return nil
    }
}

struct LiveSample {
    let update:LiveUpdate
    let cursor:String?
    let incremental:Bool
    let responseBytes:Int

    struct Changes:Decodable {
        let connections:[ConnectionSnapshot.Row]
        let changes:[String:[Int64]]
        let removed:[String]
        let count:Int
        let uploadTotal,downloadTotal:Double

        func update(_ prior:[Connection],recent:[Int],directTags:Set<String>?,at time:Date) throws -> LiveUpdate {
            let invalid = Failure("连接列表需要重新同步")
            guard (0...8192).contains(count), count == prior.count - removed.count + connections.count,
                  removed.count <= prior.count, changes.count <= prior.count,
                  downloadTotal >= 0, uploadTotal >= 0 else { throw invalid }
            let total = Transfer(down:downloadTotal,up:uploadTotal)
            if removed.isEmpty && connections.isEmpty {
                // Try last tick's moving rows first. New senders cost one scan,
                // never one scan per sender or a persistent second ID index.
                var pending = changes
                var applied = [CounterUpdate.Change]()
                applied.reserveCapacity(changes.count)
                func include(_ i:Int) throws {
                    guard let pair = pending.removeValue(forKey:prior[i].id) else { return }
                    guard pair.count == 2, pair[0] >= 0, pair[1] >= 0 else { throw invalid }
                    applied.append(.init(index:i,bytes:Transfer(down:Double(pair[0]),up:Double(pair[1]))))
                }
                if !pending.isEmpty && recent.count < prior.count / 2 {
                    for i in recent where prior.indices.contains(i) {
                        try include(i)
                        if pending.isEmpty { break }
                    }
                }
                if !pending.isEmpty {
                    let partial = !applied.isEmpty
                    for i in prior.indices {
                        try include(i)
                        if pending.isEmpty { break }
                    }
                    guard pending.isEmpty else { throw invalid }
                    // Preserve the full snapshot's tie order for replay.
                    if partial { applied.sort { $0.index < $1.index } }
                }
                return .counters(CounterUpdate(time:time,totals:total,changes:applied))
            }
            var pending = changes
            var gone = Set(removed)
            guard gone.count == removed.count else { throw invalid }
            var result = [Connection]()
            result.reserveCapacity(count)
            for var row in prior {
                if !gone.isEmpty, gone.remove(row.id) != nil { continue }
                if !pending.isEmpty, let pair = pending.removeValue(forKey:row.id) {
                    guard pair.count == 2, pair[0] >= 0, pair[1] >= 0 else { throw invalid }
                    row.bytes = Transfer(down:Double(pair[0]),up:Double(pair[1]))
                }
                // Traffic.append recomputes rates and applies current attribution.
                row.rate = nil
                row.matchedApp = nil
                result.append(row)
            }
            guard gone.isEmpty && pending.isEmpty else { throw invalid }
            if !connections.isEmpty {
                var seen = Set(prior.map(\.id))
                for added in connections {
                    guard let row = Connection(added,directTags:directTags),
                          seen.insert(row.id).inserted else { throw invalid }
                    result.append(row)
                }
            }
            return .snapshot(Frame(time:time,totals:total,rows:result))
        }
    }
}

extension Controller {
    func liveSample(since cursor:String?, previous:[Connection], recent:[Int] = [], identify:Bool = false) async throws -> LiveSample {
        // Lookup needs the original source ports, never kept in replay history.
        let base = identify ? nil : cursor
        var query = [URLQueryItem(name:"singbar",value:"1")]
        if let base { query.append(URLQueryItem(name:"since",value:base)) }
        let (data,http) = try await response("/connections",query:query,timeout:3)
        let now = Date()
        let next = http.value(forHTTPHeaderField:"X-SingBar-Next").flatMap { UUID(uuidString:$0) == nil ? nil : $0 }
        if let actual = http.value(forHTTPHeaderField:"X-SingBar-Base") {
            if let base, actual == base, let next, next != base,
               let change = try? JSONDecoder().decode(LiveSample.Changes.self,from:data),
               let sample = try? change.update(previous,recent:recent,directTags:directTags,at:now) {
                return LiveSample(update:sample,cursor:next,incremental:true,responseBytes:data.count)
            }
            // Never expose half a table on a malformed/mismatched update.
            try Task.checkCancellation()
            let full = try await request("/connections",timeout:3)
            return LiveSample(update:.snapshot(try Frame(bytes:full,directTags:directTags,lookupPort:identify ? proxyPort : nil)),
                              cursor:nil,incremental:false,responseBytes:data.count+full.count)
        }
        // Existing helpers and vanilla sing-box ignore the optional query.
        let sample = try Frame(bytes:data,at:now,directTags:directTags,lookupPort:identify ? proxyPort : nil)
        return LiveSample(update:.snapshot(sample),cursor:next,incremental:false,responseBytes:data.count)
    }
}
