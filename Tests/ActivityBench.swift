import Foundation

// Keep one dashboard for each run. The timed section starts with an already
// decoded counter update and ends when the app ranking or flow list is ready.
// No network, UI drawing or simulated waiting is included.
@main @MainActor struct ActivityBench {
    static func main() throws {
        print("rows,changing,page,median_us,p95_us,check")
        for count in [512,4096] {
            let entries:[JSON] = (0..<count).map { i in
                let app = i%16
                let process = app == 0 ? "" : "/Applications/App\(app).app/Contents/MacOS/Child"
                return ["id":"flow-\(i)","start":"2026-03-01T01:00:00Z","chains":["Exit \(i%3)"],
                        "metadata":["host":"host-\(i).example.org","network":"tcp","processPath":process]]
            }
            let date = Date(timeIntervalSince1970:1_800_000_000)
            let seed = try Frame(bytes:JSONSerialization.data(withJSONObject:["connections":entries,
                                      "uploadTotal":0,"downloadTotal":0]),at:date)
            for active in [1,32,count] {
                for page in ["apps","flows"] {
                    measure(seed,page:page,active:active)
                }
            }
        }
    }
    static func measure(_ seed:Frame,page:String,active:Int) {
        let dash = Dashboard()
        let count = seed.rows.count
        if page == "apps" { dash.open(.overview); dash.rankApplications = true }
        else { dash.open(.flows); dash.search = "example.org" }
        dash.receive(seed)
        var samples = [Double](), checksum = 0
        var totals = Transfer.zero
        var bytes = Array(repeating:Transfer.zero,count:count)
        for tick in 1...132 {
            let first = active == 1 ? 0 : (tick * 17) % (count - active + 1)
            let changes:[CounterUpdate.Change] = (first..<(first+active)).map { i in
                let delta = Transfer(down:Double((tick+i)%1024+1),up:Double(i%3))
                bytes[i] = bytes[i] + delta
                totals = totals + delta
                return .init(index:i,bytes:bytes[i])
            }
            let update = LiveUpdate.counters(.init(time:seed.time.addingTimeInterval(Double(tick)),totals:totals,changes:changes))
            let start = DispatchTime.now().uptimeNanoseconds
            dash.receive(update)
            if page == "apps" {
                let list = dash.applications
                precondition(list.count == 16)
                checksum += Int(list[0].speed.down) + list[0].measured
            } else {
                let list = dash.rows
                precondition(list.count == count && list.measured == count)
                checksum += Int(list[0].rate!.down + list.subtotal.down)
            }
            let end = DispatchTime.now().uptimeNanoseconds
            if tick > 12 { samples.append(Double(end-start)/1000) }
        }
        samples.sort()
        print("\(count),\(active),\(page),\(samples[60]),\(samples[114]),\(checksum)")
    }
}
