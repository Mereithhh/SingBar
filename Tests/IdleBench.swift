import SwiftUI
import Combine
import Darwin

struct Counters {
    var cpu:Double
    var size:Double
    var wakeups:Int
    init(_ pid:pid_t = getpid()) {
        var r = rusage_info_v4()
        let status = withUnsafeMutablePointer(to:&r) {
            $0.withMemoryRebound(to:rusage_info_t?.self,capacity:1) {
                proc_pid_rusage(pid,RUSAGE_INFO_V4,$0)
            }
        }
        precondition(status == 0)
        var scale = mach_timebase_info_data_t()
        // proc_pid_rusage reports Mach ticks. CPU is milliseconds per wall second.
        let statusTime = mach_timebase_info(&scale)
        precondition(statusTime == KERN_SUCCESS)
        cpu = Double(r.ri_user_time+r.ri_system_time)*Double(scale.numer)/Double(scale.denom)/1e6
        size = Double(r.ri_phys_footprint)/1048576
        wakeups = Int(r.ri_interrupt_wkups)
    }
}
@main @MainActor enum Measure {
    static func main() async throws {
        let args = CommandLine.arguments
        let dir = URL(fileURLWithPath:args[1])
        guard let port = Int(readLine() ?? ""), let count = Int(readLine() ?? ""), let token = readLine(),
              let core = Int32(readLine() ?? ""), let proxy = Int(readLine() ?? "") else { fatalError() }
        let api = Controller(port:port,token:token,proxyPort:proxy,directTags:["DIRECT"])
        NSApplication.shared.setActivationPolicy(.accessory)
        let model = Model(Store(root:dir.appendingPathComponent("empty"),bin:dir))
        model.phase = .on
        let dash = Dashboard()
        let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:706),styleMask:[.borderless],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue-1)
        panel.contentView = NSHostingView(rootView:MainWindow(model:model,dash:dash))
        // Simulate Dashboard visibility explicitly in a background NSWindow.
        // The compositor may occlude it. This does not measure display FPS.
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        panel.displayIfNeeded()
        dash.bind(api)
        dash.open(.overview)
        dash.visible = true
        var notifications = 0
#if LEGACY_LIVE || LEGACY_COUNTERS
        let observer = dash.objectWillChange.sink { notifications += 1 }
#else
        let observer = dash.feed.$revision.dropFirst().sink { _ in notifications += 1 }
#endif
        var windowUpdates = 0
        let root = dash.objectWillChange.sink { windowUpdates += 1 }
        let span = Int(ProcessInfo.processInfo.environment["TICKS"] ?? "6")!
        func delay(_ seconds:Double) async throws {
            try await Task.sleep(for:.seconds(seconds))
        }
        func phase(_ name:String, _ seconds:Double) async throws {
            let samples = dash.traffic.samples.count, previous = dash.traffic.last, ids = dash.traffic.current.map(\.id)
            let before = Counters(), first = Counters(core)
            let events = notifications
            let refreshes = windowUpdates
            let then = Date()
            try await delay(seconds)
            let elapsed = Date().timeIntervalSince(then)
            let end = Counters(), last = Counters(core)
            let n = dash.traffic.samples.count - samples
            if dash.visible {
                precondition(dash.running && dash.samplingError == nil && dash.traffic.current.count == count && n > 0)
            } else { precondition(!dash.running && n == 0 && dash.traffic.last == previous) }
            let same = ids == dash.traffic.current.map(\.id)
            print(String(format:"n=%d %@ same=%d active=%d ticks=%d notifications=%d " +
                         "clientCPU=%.3f coreCPU=%.3f clientMiB=%.1f coreMiB=%.1f wakes=%d root=%d",
                         count,name,same ? 1:0,panel.occlusionState.contains(.visible) ? 1:0,
                         n,notifications-events,(end.cpu-before.cpu)/elapsed,(last.cpu-first.cpu)/elapsed,
                         end.size,last.size,end.wakeups-before.wakeups,windowUpdates-refreshes))
            fflush(stdout)
        }
        try await delay(3.6)
        try await phase("overview",Double(span)+0.1)
        dash.rankApplications = true
        try await delay(2.1)
        try await phase("apps",Double(span)+0.1)
        dash.open(.flows)
        try await delay(1.1)
        try await phase("flows",Double(span)+0.1)
        dash.visible = false
        panel.orderOut(nil)
        try await delay(0.5)
        try await phase("hidden",2.6)
        dash.closeWindow()
        panel.contentView = nil
        panel.close()
        try await delay(0.4)
        let closed = Double(ProcessInfo.processInfo.environment["SINGBAR_CLOSED_SECONDS"] ?? "") ?? 2.6
        precondition(closed.isFinite && closed > 0)
        try await phase("closed",closed)
        withExtendedLifetime((observer,root)) {}
    }
}
