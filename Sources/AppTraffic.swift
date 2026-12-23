import Foundation

// Group by exactly the name used by the connection list. Resolve each
// repeated bundle path just once per pass and discard the scratch table.
struct AppNames {
    private var cache = [String:String]()
    mutating func name(_ row:Connection) -> String {
        if row.process.isEmpty { return row.matchedApp ?? "" }
        if let name = cache[row.process] { return name }
        let name = row.app
        if cache.count < 256 { cache[row.process] = name }
        return name
    }
}

struct AppTraffic:Identifiable,Equatable {
    let id:String
    var title:String { id.isEmpty ? "未识别应用" : id }
    var scope:FlowScope { id.isEmpty ? .unidentified : .application(id) }
    var count = 0
    var measured = 0
    var speed = Transfer.zero
    var exits = Set<String>()
    private mutating func add(_ row:Connection) {
        count += 1
        exits.insert(row.exit)
        if let rate = row.rate {
            measured += 1
            speed = speed + rate
        }
    }
    static func rank(_ rows:[Connection],down:Bool) -> [AppTraffic] {
        var groups = [String:AppTraffic]()
        var names = AppNames()
        for row in rows {
            let name = names.name(row)
            groups[name,default:AppTraffic(id:name)].add(row)
        }
        return ordered(groups.values,down:down)
    }
    private mutating func updateRate(_ rate:Transfer?) {
        if let rate { speed = speed + rate }
        else { measured -= 1 }
    }
    // Counter patches preserve membership and exits. Rows outside moving
    // have a measured zero, including transfers that just finished. Start
    // from zero each time so floating point errors cannot accumulate.
    static func refresh(_ previous:[AppTraffic],traffic:Traffic,down:Bool) -> [AppTraffic] {
        // With many active connections a linear pass is cheaper than matching
        // each changed row back to a group.
        guard let moving = traffic.moving, (previous.count + moving.count) * 3 < traffic.current.count else {
            return rank(traffic.current,down:down)
        }
        var groups = [String:AppTraffic](minimumCapacity:previous.count)
        for item in previous {
            groups[item.id] = AppTraffic(id:item.id,count:item.count,measured:item.count,exits:item.exits)
        }
        var names = AppNames()
        for index in moving {
            let row = traffic.current[index]
            let name = names.name(row)
            groups[name,default:AppTraffic(id:name)].updateRate(row.rate)
        }
        guard groups.count == previous.count else { return rank(traffic.current,down:down) }
        return ordered(groups.values,down:down)
    }
    static func ordered(_ groups:some Sequence<AppTraffic>,down:Bool) -> [AppTraffic] {
        func amount(_ item:AppTraffic) -> Double {
            item.measured == 0 ? -1 : down ? item.speed.down : item.speed.up
        }
        return groups.sorted { a,b in
            let x = amount(a), y = amount(b)
            if x != y { return x > y }
            if a.speed.total != b.speed.total { return a.speed.total > b.speed.total }
            return a.id < b.id
        }
    }
}
