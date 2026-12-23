import AppKit
import SwiftUI

// Same fixture for both releases. No real profile, proxy or production traffic.
// Repeating three changing frames exercises reordering and counter resets.
@main @MainActor struct MonitorBench {
    static func make(_ count:Int, epoch:Int,core:Bool = false,lookup:Bool = false,varied:Bool = false) throws -> Data {
        var rows = [JSON]()
        for n in 0..<count {
            let i = (n * 73 + epoch) % count
            var meta:JSON = ["host":"h\(i).example.org","destinationIP":"198.51.100.1","destinationPort":"443",
                             "processPath":i%4 == 0 ? "/Applications/Test.app/Contents/MacOS/test" : "",
                             "network":"tcp","sourceIP":"192.0.2.3","sourcePort":String(i+1024),"type":"tun"]
            if core { meta["dnsMode"] = "normal"; meta["type"] = "mixed/mixed-in" }
            if core && lookup { meta["sourceIP"] = "127.0.0.1" }
            var row:JSON = ["metadata":meta,"id":String(format:"f16ce110-77da-401c-bbe1-%012d",i),
                            "chains":i%3 == 0 ? ["DIRECT"] : ["Exit \(i%7)","Group \(i%2)"],
                            "rule":"domain_suffix=example.org","start":"2026-12-23T03:00:00.331+08:00",
                            "download":1000*i+epoch*(i%57),"upload":20*i+epoch*(i%37)]
            if core {
                row["rulePayload"] = ""
                let suffix = varied ? "h\(i).example.org" : "example.org"
                row["rule"] = "domain_suffix=\(suffix) => route(开发工具)"
            }
            rows.append(row)
        }
        var frame:JSON = ["connections":rows,"downloadTotal":9000000+epoch*count*57,"uploadTotal":400000+epoch*count*37]
        if core {
            frame["memory"] = 4718592
            let data = try JSONSerialization.data(withJSONObject:frame,options:[.sortedKeys,.withoutEscapingSlashes])
            // Match Go's encoding of > inside a rule action.
            let text = String(decoding:data,as:UTF8.self).replacingOccurrences(of:">",with:"\\u003e")
            return Data((text+"\n").utf8)
        }
        return try JSONSerialization.data(withJSONObject:frame,options:.sortedKeys)
    }
    static func measure(_ repetitions:Int, _ task:(Int)throws->Int) rethrows -> String {
        try measure(repetitions,setup:{ _ in },task)
    }
    static func measure(_ repetitions:Int, setup:(Int)throws->Void,
                        _ task:(Int)throws->Int) rethrows -> String {
        var list = [Double](), check = 0
        for i in 0..<(repetitions+3) {
            try setup(i)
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
    static func main() async throws {
        // Generate fixtures in a separate process. Foundation allocations for
        // building thousands of dictionaries must not contaminate UI memory.
        let dir = URL(fileURLWithPath:CommandLine.arguments[1])
#if RENDER
        if CommandLine.arguments.contains("--live") {
            try await live(dir)
            return
        }
#endif
        let prepare = CommandLine.arguments.contains("--prepare")
        if !prepare { print("microseconds, median/p95 after three warm-ups") }
        for count in [50,1000,5000] {
            let files = (1...3).map { dir.appendingPathComponent("\(count)-\($0).data") }
            if prepare {
                for (i,file) in files.enumerated() {
                    try make(count,epoch:i+1,core:CommandLine.arguments.contains("--core"),
                             lookup:CommandLine.arguments.contains("--lookup"),
                             varied:CommandLine.arguments.contains("--varied")).write(to:file)
                }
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
#if !LEGACY_TABLE
            if CommandLine.arguments.contains("--lookup") {
                let lookup = try measure(iterations) { i in
                    let frame = try Frame(bytes:sources[i%3],lookupPort:17897)
                    precondition(frame.lookup?.targets.count == count)
                    return frame.rows.count
                }
                print("n=\(count) lookup_parse=\(lookup)")
            }
#endif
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
#if !LEGACY_TABLE
            if CommandLine.arguments.contains("--lookup") {
                var frame:Frame?
                let filtered = try measure(iterations,setup:{ i in
                    frame = try Frame(bytes:sources[i%3],at:Date(timeIntervalSince1970:1800100000+Double(i)))
                }) { _ in
                    dash.receive(frame!)
                    return dash.rows.count
                }
                print("n=\(count) filtered_merge=\(filtered)")
            }
#endif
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
    // The Python driver moves real loopback bytes before every timed sample.
    // This measures one refresh (including an offscreen draw), not frame rate.
    static func live(_ dir:URL) async throws {
        guard let port = Int(readLine() ?? ""), let count = Int(readLine() ?? ""), let token = readLine() else {
            throw Failure("Missing local benchmark controller")
        }
#if LEGACY_TABLE
        let api = Controller(port:port,token:token)
#else
        let api = Controller(port:port,token:token,directTags:["DIRECT"])
#endif
        NSApplication.shared.setActivationPolicy(.prohibited)
        let model = Model(Store(root:dir.appendingPathComponent("empty"),bin:dir))
        model.phase = .on
        let dash = Dashboard()
        let env = ProcessInfo.processInfo.environment
        let search = env["SINGBAR_FLOW_SEARCH"]
        let ticks = Int(env["SINGBAR_TICKS"] ?? "") ?? 32
        precondition(ticks > 0)
        dash.open(search == nil ? .overview : .flows)
        if let search { dash.search = search }
        let host = NSHostingView(rootView:MainWindow(model:model,dash:dash))
        host.appearance = NSAppearance(named:.aqua)
        host.frame = NSRect(x:0,y:0,width:1100,height:706)
        let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        var fetch = [Double](), merge = [Double](), applied = [Double](), full = [Double]()
        var startCPU = 0.0
        func cpu() -> Double {
            var u = rusage()
            precondition(getrusage(RUSAGE_SELF,&u) == 0)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1e3 +
                Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e3
        }
#if !LEGACY_TABLE && !LEGACY_LIVE
        var cursor:String?
        var increments = 0, transferred = 0
#endif
        for i in 0..<(ticks+4) {
            if i == 4 { startCPU = cpu() }
            print("sample")
            fflush(stdout)
            precondition(readLine() == "ready")
            let t = DispatchTime.now().uptimeNanoseconds
#if LEGACY_TABLE
            let (frame,_) = try await api.frame()
#elseif LEGACY_LIVE
            let frame = try await api.frame()
#else
#if LEGACY_COUNTERS
            let step = try await api.liveSample(since:cursor,previous:dash.traffic.current)
            let frame = step.frame
#else
            let step = try await api.liveSample(since:cursor,previous:dash.traffic.current,recent:dash.traffic.moving ?? [])
            let frame = step.update
#endif
            cursor = step.cursor
            if i >= 4 {
                if step.incremental { increments += 1 }
                transferred += step.responseBytes
            }
#endif
            let parsed = DispatchTime.now().uptimeNanoseconds
            autoreleasepool {
                dash.receive(frame)
                precondition(dash.traffic.current.count == count)
#if !LEGACY_TABLE && !LEGACY_LIVE
                if search == nil { _ = dash.buckets } else { _ = dash.rows.count }
#endif
                let merged = DispatchTime.now().uptimeNanoseconds
                if i >= 4 {
                    merge.append(Double(merged-parsed)/1e6)
                    applied.append(Double(merged-t)/1e6)
                }
                host.layoutSubtreeIfNeeded()
                host.cacheDisplay(in:host.bounds,to:bitmap)
            }
            let done = DispatchTime.now().uptimeNanoseconds
            if i >= 4 {
                fetch.append(Double(parsed-t)/1e6)
                full.append(Double(done-t)/1e6)
            }
        }
        let cpuPerTick = (cpu()-startCPU)/Double(ticks)
        let active = Int(env["SINGBAR_ACTIVE"] ?? "") ?? 1
        precondition(dash.traffic.totals.down >= Double((ticks+4)*active*8192) && !dash.contributors.isEmpty)
        if search != nil { precondition(!dash.rows.isEmpty) }
#if !LEGACY_TABLE && !LEGACY_LIVE
        print("incremental=\(increments)/\(ticks) mean_body_bytes=\(transferred / ticks)")
#endif
        func result(_ times:[Double]) -> String {
            let a = times.sorted()
            return String(format:"%.3f/%.3f",a[a.count/2],a[Int(Double(a.count)*0.95)])
        }
        print("n=\(count) active=\(active) ms median/p95 request_and_parse=\(result(fetch)) merge=\(result(merge)) through_update=\(result(applied)) through_draw=\(result(full)) footprint_MiB=\(footprint()) cpu_ms=\(String(format:"%.3f",cpuPerTick))")
    }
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
