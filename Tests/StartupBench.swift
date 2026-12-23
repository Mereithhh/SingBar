import AppKit

// Isolate the cost of opening an already imported library. Both builds read
// the very same, core-validated local snapshots created by the current importer.
@main @MainActor struct StartupBench {
    static func main() async throws {
        umask(0o077)
        let args = CommandLine.arguments
        let dir = URL(fileURLWithPath:args[1])
        let bin = URL(fileURLWithPath:args[2]).appendingPathComponent("Contents")
        for (nodes,groups) in [(10,4),(500,10),(10,500)] {
            let store = Store(root:dir.appendingPathComponent("\(nodes)-\(groups)"),bin:bin)
            if args[3] == "prepare" {
                try store.prepare()
                var items:[JSON] = (0..<groups).map {
                    ["type":"selector","tag":"Group \($0)","outbounds":["A0","A1"],"default":"A1"]
                }
                items += (0..<nodes).map {
                    ["type":"shadowsocks","tag":"A\($0)","server":"192.0.2.8","server_port":10000+$0,
                     "method":"aes-128-gcm","password":"fixture"] as JSON
                }
                let bytes = try JSONSerialization.data(withJSONObject:["outbounds":items])
                let id = try await store.update(link:String(decoding:bytes,as:UTF8.self))
                try store.add(id,name:"Sample",initial:Preferences(choices:["Group 0":"A0"],link:.local))
                continue
            }
            var times = [Double]()
            for tick in 0..<35 {
                autoreleasepool {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let model = Model(store)
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start
                    precondition(model.link == .local && model.profile?.nodeCount == nodes)
                    precondition(model.current.count == groups && model.current["Group 0"] == "A0")
                    precondition(model.current["Group \(groups-1)"] == "A1")
                    if tick >= 3 { times.append(Double(elapsed)/1e6) }
                }
            }
            times.sort()
            print(args[3],"nodes=\(nodes) groups=\(groups)", String(format:"ms median=%.3f p95=%.3f",times[16],times[30]))
        }
    }
}
