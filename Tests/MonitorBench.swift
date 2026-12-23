import AppKit
import SwiftUI

// Same fixture for both releases. No real profile, proxy or production traffic.
// Repeating three changing frames exercises reordering and counter resets.
@main @MainActor struct MonitorBench {
    static func make(_ count:Int, epoch:Int) throws -> Data {
        var rows = [JSON]()
        for n in 0..<count {
            let i = (n * 73 + epoch) % count
            let meta:JSON = ["host":"h\(i).example.org","destinationIP":"198.51.100.1","destinationPort":"443",
                             "processPath":i%4 == 0 ? "/Applications/Test.app/Contents/MacOS/test" : "",
                             "network":"tcp","sourceIP":"192.0.2.3","sourcePort":String(i+1024),"type":"tun"]
            let row:JSON = ["metadata":meta,"id":String(format:"f16ce110-77da-401c-bbe1-%012d",i),
                            "chains":i%3 == 0 ? ["DIRECT"] : ["Exit \(i%7)","Group \(i%2)"],
                            "rule":"domain_suffix=example.org","start":"2026-12-23T03:00:00.331+08:00",
                            "download":1000*i+epoch*(i%57),"upload":20*i+epoch*(i%37)]
            rows.append(row)
        }
        return try JSONSerialization.data(withJSONObject:["connections":rows,"downloadTotal":9000000+epoch*count*57,
                                                           "uploadTotal":400000+epoch*count*37],options:.sortedKeys)
    }
    static func measure(_ repetitions:Int, _ task:(Int)throws->Int) rethrows -> String {
        var list = [Double](), check = 0
        for i in 0..<(repetitions+3) {
            let t = DispatchTime.now().uptimeNanoseconds
            check &+= try autoreleasepool { try task(i) }
            let us = Double(DispatchTime.now().uptimeNanoseconds-t)/1000
            if i >= 3 { list.append(us) }
        }
        precondition(check > 0)
        list.sort()
        return String(format:"%.2f/%.2f",list[repetitions/2],list[Int(Double(repetitions)*0.95)])
    }
    static func dashboard() -> Dashboard {
        let dash = Dashboard()
        dash.open(.flows)
        dash.sortBy = .down
        dash.descending = true
#if !LEGACY_TABLE
        dash.displayRates = false // match 1.7.1's cumulative column
#endif
        return dash
    }
    static func main() throws {
        // Generate fixtures in a separate process. Foundation allocations for
        // building thousands of dictionaries must not contaminate UI memory.
        let dir = URL(fileURLWithPath:CommandLine.arguments[1])
        let prepare = CommandLine.arguments.contains("--prepare")
        if !prepare { print("microseconds, median/p95 after three warm-ups") }
        for count in [50,1000,5000] {
            let files = (1...3).map { dir.appendingPathComponent("\(count)-\($0).data") }
            if prepare {
                for (i,file) in files.enumerated() { try make(count,epoch:i+1).write(to:file) }
                continue
            }
            let sources = try files.map { try Data(contentsOf:$0) }
#if !LEGACY_TABLE
            // Isolate the MainActor frame merge from JSON decoding. Reuse the
            // same input, with no names, a few matches and every missing name.
            let start = Date(timeIntervalSince1970:1800000000)
            let firstFrame = try Frame(bytes:sources[0],at:start)
            let nextFrame = try Frame(bytes:sources[1],at:start.addingTimeInterval(1))
            for limit in [0,12,count] {
                var base = Traffic()
                base.append(firstFrame)
                let matches = base.current.filter { $0.process.isEmpty }.prefix(limit)
                base.identify(Dictionary(uniqueKeysWithValues:matches.map {
                    ($0.id,AppMatch(name:"Browser",start:$0.started))
                }))
                let timing = measure(80) { _ in
                    var traffic = base
                    traffic.append(nextFrame)
                    return traffic.current.count + (traffic.latest?.leaders.count ?? 0)
                }
                print("n=\(count) matched=\(matches.count) merge=\(timing)")
            }
            if CommandLine.arguments.contains("--merge-only") { continue }
#endif
            let dash = dashboard()
            let iterations = 32
            var tick = 0
            func next() throws -> Frame {
                tick += 1
                let time = Date(timeIntervalSince1970:1800000000+Double(tick))
                return try Frame(bytes:sources[tick%3],at:time)
            }
            let parse = try measure(iterations) { _ in try next().rows.count }
            let overview = try measure(iterations) { i in
                let f = try Frame(bytes:sources[i%3],at:Date(timeIntervalSince1970:1800010000+Double(i)))
                dash.receive(f)
                return dash.traffic.breakdown.count + dash.contributors.count
            }
            tick = 20000
            let first = measure(iterations) { n in
                dash.search = n%2 == 0 ? "group 1" : "GROUP 0"
                return dash.rows.count
            }
            dash.search = "group 1"
            let queried = try measure(iterations) { i in
                dash.receive(try next())
                let rows = dash.rows
                precondition(rows.count > count/4)
                return rows.count + (rows.first?.id.count ?? 0)
            }
            let matches = dash.rows.map(\.id)
            let selection = measure(iterations) { n in
                dash.selected = matches[(n*359)%matches.count]
                return dash.rows.count + (dash.chosen?.host.count ?? 0)
            }
            print("n=\(count) parse=\(parse) overview=\(overview) new_search=\(first) refresh_search=\(queried) select=\(selection)")
#if RENDER
            if count == 5000 { try render(dash,matches:matches) }
#endif
        }
    }

#if RENDER
    static func footprint() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/4)
        let code = withUnsafeMutablePointer(to:&info) {
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        precondition(code == KERN_SUCCESS)
        return String(format:"%.1f",Double(info.phys_footprint)/1048576)
    }
    static func render(_ dash:Dashboard,matches:[String]) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let start = footprint()
        let model = Model(Store(root:root.appendingPathComponent("empty"),bin:root))
        model.phase = .on
        let host = NSHostingView(rootView:MainWindow(model:model,dash:dash))
        host.appearance = NSAppearance(named:.aqua)
        host.frame = NSRect(x:0,y:0,width:1100,height:706)
        let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        func draw(_ n:Int) {
            dash.selected = matches[n*359%matches.count]
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in:host.bounds,to:bitmap)
        }
        draw(0)
        let first = footprint()
        func signature() -> [UInt8] {
            // A sparse sample detects stale renders without encoding a second full-size image.
            let pixels = bitmap.bitmapData!
            return stride(from:0,to:bitmap.bytesPerRow * bitmap.pixelsHigh,by:157).map { pixels[$0] }
        }
        let a = signature()
        draw(1)
        precondition(a != signature(), "selection did not redraw")
        let time = measure(24) { n in draw(n); return bitmap.pixelsWide }
        print("physical footprint MiB before window / after first draw / after selections",start,first,footprint())
        print("n=5000 offscreen_selection=\(time) pixel_width=\(bitmap.pixelsWide)")
    }
#endif
}
