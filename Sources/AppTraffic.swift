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

struct AppTraffic:Identifiable {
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
        func amount(_ item:AppTraffic) -> Double {
            item.measured == 0 ? -1 : down ? item.speed.down : item.speed.up
        }
        return groups.values.sorted { a,b in
            let x = amount(a), y = amount(b)
            if x != y { return x > y }
            if a.speed.total != b.speed.total { return a.speed.total > b.speed.total }
            return a.id < b.id
        }
    }
}
