import SwiftUI
import AppKit

@main @MainActor struct Preview {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let dst = URL(fileURLWithPath: CommandLine.arguments[1])
        let icon = URL(fileURLWithPath:CommandLine.arguments[2]).appendingPathComponent("Contents/Resources/SingBar.icns")
        app.applicationIconImage = NSImage(contentsOf:icon)
        let m = Model(Store(root: dst.appendingPathComponent("unused"),bin:dst))
        let captureScreens = !CommandLine.arguments.contains("--lifecycle") && !CommandLine.arguments.contains("--updates")
        if captureScreens {
            func capture<V:View>(_ view:V,_ name:String,dark:Bool = false) throws {
                let host = NSHostingView(rootView:view)
                host.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                host.frame = NSRect(origin:.zero,size:host.fittingSize)
                host.layoutSubtreeIfNeeded()
                precondition(host.bounds.width <= 520 && host.bounds.height < 500)
                let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                host.cacheDisplay(in:host.bounds,to:image)
                try image.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent(name+".png"))
            }
            let next = AppRelease(version:AppVersion("1.22.0")!,size:36_000_000)
            try capture(ReleaseDetails(current:"1.21.0",result:.success(next),close:{})
                .background(Color(nsColor:.windowBackgroundColor)),"app-update")
            for update in [true,false] {
                let card = InstallCard(version:next.version.description,previous:update ? "1.21.0" : nil,
                    location:update ? "~/Applications/SingBar.app" : "/Applications/SingBar.app",
                    running:update,progress:nil,cancel:{},install:{})
                try capture(card.background(Color(nsColor:.windowBackgroundColor)),
                            update ? "upgrade" : "install",dark:update)
            }
            let onboarding = Desktop(model:m).dash
            precondition(onboarding.showingSetup)
            m.serviceReady = false; m.serviceInstalled = false; m.proxySupported = false
            for dark in [false,true] {
                m.setLink(dark ? .system : .local)
                let scene = NSHostingView(rootView:MainWindow(model:m,dash:onboarding))
                scene.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                scene.frame = NSRect(x:0,y:0,width:dark ? 944 : 1100,height:dark ? 624 : 706)
                scene.layoutSubtreeIfNeeded()
                let image = scene.bitmapImageRepForCachingDisplay(in:scene.bounds)!
                scene.cacheDisplay(in:scene.bounds,to:image)
                try image.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent(dark ? "welcome-small.png" : "welcome.png"))
            }
            m.serviceReady = true; m.serviceInstalled = true; m.proxySupported = true
        }
        if captureScreens {
            TailnetExample.checkAnswers()
            for dark in [false,true] {
                let state = TailnetBrowser.State()
                state.results = ["build":.success("100.70.0.38"),"git":.success("100.70.0.4"),
                                 "database":.success("100.70.0.3")]
                let view = TailnetBrowser(names:TailnetExample.names(),api:Controller(port:0,token:""),
                    guidance:"规则模式下，交给代理的短名会通过内网 DNS 解析，设备更换 IP 后无需改订阅。",state:state)
                let panel = NSHostingView(rootView:view)
                panel.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                panel.frame = NSRect(origin:.zero,size:panel.fittingSize)
                panel.layoutSubtreeIfNeeded()
                precondition(panel.bounds.width <= 690 && panel.bounds.height < 590)
                let bitmap = panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
                panel.cacheDisplay(in:panel.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])!.write(
                    to:dst.appendingPathComponent(dark ? "tailnet-dark.png" : "tailnet.png"))
            }
        }
        let dash = Dashboard()
        let groups = ["节点选择","工作网络","开发工具","家庭网络","备用线路","自动优选","流媒体","搜索服务"]
        let exits = ["新加坡 01","直连","日本 02","香港 01"]
        let entries = groups.enumerated().map { i,name in
            Group(tag:name,type:i == 4 ? "fallback" : i == 5 ? "url-test":"select",
                  members:exits,url:nil,probes:nil,interval:60)
        }
        let now = Date()
        m.profile = Profile(groups:entries,primary:groups[0],nodeCount:11,ruleCount:42,updated:now.timeIntervalSince1970-120)
        if captureScreens {
            for nodes in [false,true] {
                var profile = m.profile!
                if nodes { profile = Profile(groups:[entries[0]],primary:groups[0],nodeCount:8,ruleCount:1,updated:0) }
                profile.format = "Clash"
                profile.nodesOnly = nodes
                profile.generatedGroup = nodes
                profile.generatedRoute = nodes
                profile.probeReplaced = !nodes
                if !nodes { profile.ruleSets = .init(count:3,entries:10240,remote:2) }
                profile.local = nodes
                let summary = ImportSummary(profile:profile,previous:nodes ? m.profile : nil,
                    replacing:nodes,online:nodes,stale:false,busy:false,
                    saveTitle:nodes ? "替换订阅" : "仅保存",connectTitle:nodes ? nil : "保存并连接本机代理",
                    canConnect:true,cancel:{},confirm:{_ in})
                let panel = NSHostingView(rootView:summary)
                panel.appearance = NSAppearance(named:nodes ? .darkAqua : .aqua)
                panel.frame = NSRect(origin:.zero,size:panel.fittingSize)
                panel.layoutSubtreeIfNeeded()
                precondition(panel.bounds.width <= 550 && panel.bounds.height < 580)
                let bitmap = panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
                panel.cacheDisplay(in:panel.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])!.write(
                    to:dst.appendingPathComponent(nodes ? "replace-preview.png" : "import-preview.png"))
            }
        }
        m.sources = [.init(key:UUID(),name:"日常网络",current:"example"),.init(key:UUID(),name:"旅行备用",current:"second")]
        m.profile?.format = "Clash"
        m.canUndo = true
        m.profile?.quota = ["upload":4294967296,"download":34359738368,"total":107374182400,"expire":Int64(now.timeIntervalSince1970)+86400*21]
        m.current = Dictionary(uniqueKeysWithValues:groups.enumerated().map { ($1,exits[$0%4]) })
        m.nodeDelays = [exits[0]:31,exits[1]:4,exits[2]:74,exits[3]:68]
        m.preferences = Preferences()
        m.phase = .on
        let urls = ["github.com","developer.apple.com","www.youtube.com","api.openai.com","music.apple.com","example.org","fonts.googleapis.com","www.wikipedia.org"]
        let apps = ["Safari","Xcode","Safari","ChatGPT","Music","Terminal","Safari","Safari"]
        let counts = [42,34,22,7,6,4,3,1]
        let fmt = ISO8601DateFormatter()
        dash.traffic.current = urls.enumerated().map { i,url in
            let v = i%4
            let data: JSON = ["metadata":["host":url,"destinationPort":"443","processPath":"/Applications/\(apps[i]).app/Contents/MacOS/\(apps[i])","network":"tcp","type":"tun"],
             "rule":"domain_suffix=\(url) => route(\(groups[v]))", "id":UUID().uuidString, "chains":[v == 1 ? "DIRECT":exits[v],groups[v]],
             "start":fmt.string(from:now.addingTimeInterval(Double(-18-i*13))),
             "download":Double(counts[i])*1048576,"upload":Double(counts[7-i])*21838]
            let json:JSON = ["connections":[data],"downloadTotal":0,"uploadTotal":0]
            var row = try! Frame(bytes:JSONSerialization.data(withJSONObject:json)).rows[0]
            row.rate = Transfer(down:[1704321,689990,459270,328310,66000,34000,0,0][i],
                                up:[512000,120000,87000,79000,43000,36000,0,0][i])
            return row
        }
        for i in 0...60 {
            let x = Double(i)
            let down = 2.8 + 1.05*sin(x*0.47) + 0.45*sin(x*1.3) + 5.6*exp(-pow((x-24)/4,2)) + 3.8*exp(-pow((x-51)/4,2))
            let up = 0.57 + 0.23*cos(x*0.53) + 1.45*exp(-pow((x-38)/3,2)) + 0.17*cos(x*1.25)
            let rate = Transfer(down:down*1048576,up:up*1048576)
            let leaders = [0.52,0.21,0.14,0.08,0.04].enumerated().map { index,fraction in
                Contribution(row:dash.traffic.current[index],rate:.init(down:rate.down*fraction,up:rate.up*fraction))
            }
            dash.traffic.samples.append(.init(time:now.addingTimeInterval(x-60),rate:rate,leaders:leaders))
        }
        dash.traffic.last = now
        dash.traffic.totals = .init(down:2.37*1073741824,up:312.8*1048576)
        if CommandLine.arguments.contains("--lifecycle") {
            try await lifecycle(model:m,samples:dash.traffic)
            return
        }
        for compact in [false,true] {
            liveUpdates(model:m,rows:dash.traffic.current,at:now,compact:compact)
        }
        if CommandLine.arguments.contains("--updates") { return }
        let example = try ReplayDemo.make()
        for (name,page) in [("overview",Page.overview),("connectivity",.overview),("timeout-small",.overview),
                            ("apps",.overview),("apps-small",.overview),
                            ("inspector",.overview),("flows",.flows),("flow-small",.flows),("all-flows",.flows),("transferring",.flows),("related",.flows),("related-small",.flows),("policies",.policies),("settings",.settings),
                            ("settings-small",.settings),("switch-source",.settings),("pending",.settings),("pending-small",.settings),
                            ("replay",.overview),("verified",.overview),("narrow",.overview)] {
            dash.page = page
            m.active = nil
            m.connectivity = nil
            if name == "connectivity" {
                let sample:JSON = ["id":"sample","metadata":["host":"www.gstatic.com","destinationPort":443,
                    "network":"tcp","type":"mixed/test"],"chains":[exits[0],groups[0]],
                    "rule":"domain_suffix=gstatic.com => route(\(groups[0]))"]
                let packet:JSON = ["connections":[sample],"downloadTotal":0,"uploadTotal":0]
                let row = try Frame(bytes:JSONSerialization.data(withJSONObject:packet)).rows[0]
                m.connectivity = Connectivity(outcome:.reached(186,row),time:now)
                let panel = NSHostingView(rootView:Panel(model:m))
                panel.appearance = NSAppearance(named:.aqua)
                panel.frame = NSRect(origin:.zero,size:panel.fittingSize)
                panel.layoutSubtreeIfNeeded()
                let rep = panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
                panel.cacheDisplay(in:panel.bounds,to:rep)
                try rep.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent("connectivity-menu.png"))
            }
            if name == "timeout-small" { m.connectivity = Connectivity(outcome:.timeout,time:now) }
            if name == "switch-source" {
                m.phase = .on
                m.active = Session(reading:m.store.root,store:m.store,id:"example",settings:m.preferences,token:"")
                precondition(m.canSwitchSource)
                let panel = NSHostingView(rootView:Panel(model:m))
                panel.appearance = NSAppearance(named:.aqua)
                panel.frame = NSRect(origin:.zero,size:panel.fittingSize)
                panel.layoutSubtreeIfNeeded()
                let rep = panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
                panel.cacheDisplay(in:panel.bounds,to:rep)
                try rep.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent("switch-menu.png"))
            }
            dash.rankApplications = name.hasPrefix("apps")
            m.pendingUpdate = nil
            if name.hasPrefix("pending") {
                m.phase = .on
                let next = Profile(groups:entries,primary:groups[0],nodeCount:13,ruleCount:45,updated:now.timeIntervalSince1970)
                m.pendingUpdate = SubscriptionUpdate(id:"example",running:m.profile,next:next)
            }
            if name == "inspector" { dash.inspecting = dash.traffic.current[0] }
            if name != "inspector" { dash.inspecting = nil }
            if page == .flows { dash.selected = name == "all-flows" ? nil : dash.traffic.current[0].id }
            if name == "transferring" {
                dash.selected = nil
                dash.filter = .transferring
            }
            if name.hasPrefix("related") {
                dash.showRelated(.application("Safari"))
                if name == "related-small" { dash.focus(dash.traffic.current[0]) }
            }
            if name == "replay" || name == "settings" { m.phase = .off }
            if name == "verified",let row = example.contributors.first?.row,let group = example.exampleGroup {
                let ticket = RouteChange(target:row,group:group,previous:group.members[0],selected:group.members[1],since:now)
                example.change = ticket
                ReplayDemo.simulate(example,ticket:ticket)
            }
            if name == "narrow" { example.change = nil; m.phase = .on; m.profile?.groups.removeAll { $0.tag == "开发工具" }; m.profile?.groups.append(example.exampleGroup!)
                m.current["开发工具"] = "新加坡 01"; dash.traffic = example.traffic; dash.showPeak() }
            dash.example = m.online || page == .settings ? nil : example
            let view = NSHostingView(rootView:MainWindow(model:m,dash:dash))
            view.appearance = NSAppearance(named:["verified","related-small","settings-small","pending-small","apps-small","timeout-small"].contains(name) ? .darkAqua : .aqua)
            let narrow = name == "narrow" || name.hasSuffix("-small")
            view.frame = NSRect(x:0,y:0,width:narrow ? 944 : 1100,height:narrow ? 624 : 706)
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { fatalError("bitmap") }
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent(name+".png"))
        }
        // No live user data or system network changes. Exercise first-use empty states.
        m.preferences.link = .local
        m.phase = .on
        for small in [false,true] {
            let local = Dashboard()
            let host = NSHostingView(rootView:MainWindow(model:m,dash:local))
            host.appearance = NSAppearance(named:small ? .darkAqua : .aqua)
            host.frame = NSRect(x:0,y:0,width:small ? 944 : 1100,height:small ? 624 : 706)
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent(small ? "local-dark.png" : "local.png"))
        }
        m.phase = .off
        let device = Dashboard(monitorDevice:true)
        var total = Transfer.zero
        for i in 0...60 {
            let x = Double(i)
            total = total + Transfer(down:(1.0+sin(x/4)+4.3*exp(-pow((x-30)/2,2)))*1048576,
                                     up:(1.2+cos(x/1.7))*131072)
            device.traffic.appendDevice(["en0":total],at:now.addingTimeInterval(x-60))
        }
        let view = NSHostingView(rootView:MainWindow(model:m,dash:device))
        view.appearance = NSAppearance(named:.aqua)
        view.frame = NSRect(x:0,y:0,width:944,height:624)
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent("device.png"))
        m.offerTrial("端口 7897 已占用。可保留原代理，用临时端口试连。")
        for name in ["trial","trial-small","trial-menu"] {
            let menu = name == "trial-menu"
            let small = name == "trial-small"
            let host:NSView = menu ? NSHostingView(rootView:Panel(model:m)) : NSHostingView(rootView:MainWindow(model:m,dash:device))
            host.appearance = NSAppearance(named:small ? .darkAqua : .aqua)
            host.frame = NSRect(origin:.zero,size:menu ? host.fittingSize : NSSize(width:small ? 944 : 1100,height:small ? 624 : 706))
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:dst.appendingPathComponent(name + ".png"))
        }
    }
}

extension Preview {
    // Use the actual SwiftUI views. The incremental window must update on
    // its own and match another window receiving the entire table instead.
    static func liveUpdates(model:Model,rows:[Connection],at now:Date,compact:Bool) {
        for scene in ["overview","apps","flows","details","transferring","inspector"] {
            autoreleasepool {
                let fast = Dashboard(), full = Dashboard()
                var input = rows
                for i in input.indices { input[i].rate = nil }
                var totals = input.reduce(Transfer.zero) { $0 + $1.bytes }
                @MainActor func mount(_ dash:Dashboard) -> NSHostingView<MainWindow> {
                    dash.receive(Frame(time:now,totals:totals,rows:input))
                    if ["flows","details","transferring"].contains(scene) { dash.open(.flows) }
                    if scene == "apps" { dash.rankApplications = true }
                    if scene == "details" { dash.selected = input[0].id }
                    if scene == "transferring" { dash.filter = .transferring }
                    if scene == "inspector" { dash.inspecting = input[0] }
                    let host = NSHostingView(rootView:MainWindow(model:model,dash:dash))
                    host.appearance = NSAppearance(named:compact ? .darkAqua : .aqua)
                    host.frame = NSRect(x:0,y:0,width:compact ? 944 : 1100,height:compact ? 624 : 706)
                    return host
                }
                @MainActor func pixels(_ host:NSView) -> Data {
                    autoreleasepool {
                        host.layoutSubtreeIfNeeded()
                        let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                        host.cacheDisplay(in:host.bounds,to:bitmap)
                        return Data(bytes:bitmap.bitmapData!,count:bitmap.bytesPerRow*bitmap.pixelsHigh)
                    }
                }
                let live = mount(fast), reference = mount(full)
                var last = pixels(live)
                precondition(last == pixels(reference),scene)
                for (i,delta) in [Transfer(down:1024,up:0),Transfer(down:9000000,up:4200),
                                  Transfer(down:0,up:100000),.zero,.zero].enumerated() {
                    let time = now.addingTimeInterval(Double(i+1))
                    input[0].bytes = input[0].bytes + delta
                    totals = totals + delta
                    let patch = CounterUpdate(time:time,totals:totals,
                        changes:delta == .zero ? [] : [.init(index:0,bytes:input[0].bytes)])
                    fast.receive(.counters(patch))
                    full.receive(Frame(time:time,totals:totals,rows:input))
                    let updated = pixels(live)
                    precondition(updated == pixels(reference),"stale \(scene) at \(i)")
                    let showsClock = ["overview","apps","inspector"].contains(scene)
                    if i < 4 || showsClock { precondition(updated != last,"unchanged \(scene) at \(i)") }
                    last = updated
                }
                print("Live pixels match full snapshots:",scene,compact ? "narrow dark" : "wide light")
            }
        }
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
    static func lifecycle(model:Model, samples:Traffic) async throws {
        let desktop = Desktop(model:model)
        let dash = desktop.dash
        model.joined = true // no Dock activation during the test
        print("window process footprint in MiB before:",footprint())
        for cycle in 1...3 {
            dash.traffic = samples
            dash.paused = true
            dash.visible = true
            weak var host:NSView?
            weak var reference:NSWindow?
            do {
                let panel = desktop.prepareWindow()
                reference = panel
                host = panel.contentView
                panel.orderBack(nil)
                panel.displayIfNeeded()
                try await Task.sleep(for:.seconds(1))
                print("cycle",cycle,"open:",footprint(),"visible:",panel.occlusionState.contains(.visible))
                panel.close()
            }
            try await Task.sleep(for:.seconds(1))
            print("cycle",cycle,"closed:",footprint(),"released view:",host == nil,
                  "released window:",reference == nil,"retained rows:",dash.traffic.current.count)
            precondition(host == nil && reference == nil && dash.traffic.current.isEmpty && dash.traffic.samples.isEmpty)
            precondition(!dash.visible && !dash.running && !dash.paused)
        }
    }
}
