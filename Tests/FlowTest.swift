import Foundation
import Combine

extension ReplayTest {
    static func idleSamples() throws {
        let base = Date(timeIntervalSince1970:1_800_000_000)
        func row(_ id:String,bytes:Int = 100,rule:String = "final",app:String = "",start:Int = -1) -> JSON {
            ["id":id,"download":bytes,"upload":100,"chains":["A"],"rule":rule,
             "start":base.addingTimeInterval(Double(start)).ISO8601Format(),
             "metadata":["host":"app.example.org","processPath":app,"destinationPort":"443"]]
        }
        let dash = Dashboard()
        let initial = [row("a"),row("b")]
        var table = 0, readings = 0
        let full = dash.objectWillChange.sink { table += 1 }
        let sample = dash.feed.$revision.dropFirst().sink { _ in readings += 1 }
        defer { full.cancel(); sample.cancel() }
        func tick(_ n:Int,_ values:[JSON],_ total:Double = 200) throws {
            dash.receive(try frame(base.addingTimeInterval(Double(n)),values,total))
        }
        try tick(0,initial)
        try tick(1,initial)
        dash.traffic.identify(["a":AppMatch(name:"Safari",start:dash.traffic.current[0].started)])
        dash.open(.flows)
        dash.search = "Safari"
        precondition(dash.rows.count == 1 && dash.applications.count == 2)
        let prior = table, baseline = readings
        try tick(2,initial)
        try tick(3,initial)
        try tick(3,initial)
        precondition(table == prior && readings == baseline+2)
        precondition(dash.timeline.count == 3 && dash.displayedSample?.time == base.addingTimeInterval(3))
        precondition(dash.rows[0].matchedApp == "Safari" && dash.rows[0].rate == .zero)
        let changed = [row("a",rule:"domain=app.example.org"),row("b",app:"Safari")]
        try tick(4,changed)
        precondition(table > prior && dash.rows.count == 2 && dash.applications.count == 1)
        precondition(dash.traffic.current[0].rule == "domain=app.example.org")
        try tick(5,changed)
        try tick(6,[row("a",bytes:110),row("b")],210)
        precondition(dash.rows.first?.rate?.down == 10 && dash.contributors.first?.id == "a")
        let quiet = [row("a",bytes:110)]
        try tick(7,quiet,210)
        precondition(dash.traffic.recent.first?.id == "b" && dash.rows[0].rate == .zero)
        try tick(8,quiet,210)
        try tick(9,quiet,215) // short-lived traffic can affect only the totals
        precondition(dash.traffic.rate?.down == 5 && dash.contributors.isEmpty)
        try tick(10,quiet,215)
        let lastBeforePause = dash.traffic.latest!
        dash.traffic.interrupt()
        try tick(11,quiet,215)
        precondition(dash.traffic.rate == nil)
        try tick(12,quiet,215)
        precondition(!dash.traffic.latest!.follows(lastBeforePause))
        try tick(16,quiet,215)
        precondition(dash.traffic.rate == nil)
        try tick(17,quiet,215)
        dash.open(.overview)
        dash.pin(base.addingTimeInterval(17))
        let viewed = dash.pinned
        for n in 18...907 { try tick(n,quiet,215) }
        precondition(dash.traffic.recent.count == 1 && dash.pinned == viewed && viewed != nil)
        try tick(908,quiet,215)
        precondition(dash.traffic.recent.isEmpty && dash.pinned == viewed)
        for n in 909...918 { try tick(n,quiet,215) }
        precondition(dash.replay == nil && dash.traffic.samples.count <= 901 && dash.traffic.rate == .zero)
        try tick(919,[row("a",bytes:110,start:100)],215)
        precondition(dash.traffic.current.first?.matchedApp == nil && dash.traffic.current.first?.rate == nil)
        try tick(920,[])
        try tick(921,[])
        let before = table
        try tick(922,[])
        precondition(table == before && dash.traffic.latest?.time == base.addingTimeInterval(922))
        try tick(923,initial)
        try tick(924,initial)
        let target = dash.traffic.current[0]
        dash.inspecting = target
        let detail = table, detailTicks = readings
        try tick(925,initial)
        precondition(table == detail && readings == detailTicks+1 && dash.inspecting == target)
        precondition(dash.displayedSample?.time == base.addingTimeInterval(925))
        dash.inspecting = nil
        let group = Group(tag:"Group",type:"select",members:["A","B"],url:nil,probes:nil,interval:nil)
        dash.change = RouteChange(target:target,group:group,previous:"A",selected:"B",since:base.addingTimeInterval(925))
        let pending = table
        for n in 926...955 { try tick(n,initial) }
        precondition(table == pending && dash.change?.timedOut(at:dash.traffic.last) == false)
        try tick(956,initial)
        precondition(table > pending && dash.change?.timedOut(at:dash.traffic.last) == true)
        let expired = table
        try tick(957,initial)
        precondition(table == expired)
        print("idle clock, unchanged lists, counter and metadata changes, attribution, interruption, replay and expiry OK")
    }

    static func liveNotifications() throws {
        let t = Date(timeIntervalSince1970:1_800_000_000)
        let dash = Dashboard()
        let item:JSON = ["id":"kept","start":"same","metadata":["host":"app.example.org"]]
        dash.receive(try frame(t,[item],0))
        dash.open(.flows)
        dash.selected = "kept"
        var window = 0, meters = 0, ticks = 0
        let root = dash.objectWillChange.sink { window += 1 }
        let partial = dash.meters.objectWillChange.sink { meters += 1 }
        let clock = dash.feed.$revision.dropFirst().sink { _ in ticks += 1 }
        defer { root.cancel(); partial.cancel(); clock.cancel() }
        func counter(_ second:Int,_ down:Double?) {
            let bytes = Transfer(down:down ?? 256,up:0)
            dash.receive(.counters(.init(time:t.addingTimeInterval(Double(second)),totals:bytes,
                changes:down == nil ? [] : [.init(index:0,bytes:bytes)])))
        }
        for n in 1...256 {
            counter(n,Double(n))
            precondition(dash.chosen?.rate?.down == 1 && dash.rows.first?.bytes.down == Double(n))
        }
        counter(257,nil) // report the change to zero once
        precondition(dash.chosen?.rate == .zero && meters == 257 && window == 0)
        counter(258,nil)
        counter(258,nil)
        precondition(window == 0 && meters == 257 && ticks == 258)
        let prior = dash.traffic.latest!
        dash.traffic.interrupt()
        counter(259,nil); counter(260,nil)
        let resumed = dash.traffic.latest!
        precondition(!resumed.follows(prior))
        counter(261,nil)
        precondition(dash.traffic.latest!.follows(resumed))
        let beforeClose = window
        try dash.receive(frame(t.addingTimeInterval(262),[],256))
        precondition(window > beforeClose && dash.chosen?.active == false && dash.rows.isEmpty)
        print("256 live counter patches, no root refresh, final zero, idle clock and socket close OK")
    }

    static func lookup() throws {
        func row(_ id:String,port:Any,kind:String = "tun",process:String = "") -> JSON {
            let metadata:JSON = ["sourceIP":"127.0.0.1","sourcePort":port,"network":"tcp",
                                 "destinationIP":"198.51.100.1","destinationPort":"443","type":kind,"process":process]
            return ["id":id,"start":"2026-12-09T01:00:00Z","metadata":metadata]
        }
        let data:JSON = ["connections":[row("A",port:"50123"),row("B",port:50123,process:"Test"),
            row("C",port:50124),row("D",port:"50125",kind:"mixed/http"),
            row("E",port:50126,kind:"unrecognized"),row("F",port:"bad")],"uploadTotal":0,"downloadTotal":0]
        let bytes = try JSONSerialization.data(withJSONObject:data)
        let normal = try Frame(bytes:bytes), requested = try Frame(bytes:bytes,lookupPort:17897)
        precondition(normal.lookup == nil && normal.rows == requested.rows && normal.rows.count == 6)
        let targets = requested.lookup!.targets
        precondition(targets.count == 3 && targets.first { $0.key.sourcePort == 50123 }?.value.id == "")
        precondition(targets.first { $0.key.targetPort == 17897 }?.value.id == "D")
        precondition(targets.first { $0.value.id == "C" }?.key.targetPort == 443)
        print("attribution index is opt-in, handles numeric and text ports and excludes ambiguous peers OK")
    }

    static func flowTable() throws {
        let t = Date(timeIntervalSince1970:1_800_000_000)
        let dash = Dashboard()
        dash.open(.flows)
        func flow(_ id:Int,_ down:Int,_ up:Int,_ tag:String = "出口",start:Int = -10,app:String = "") -> JSON {
            let metadata:JSON = ["destinationIP":"2001:db8::1","destinationPort":443,"host":"Host\(id).example.org",
                                 "type":"tun","network":"tcp","process":app]
            return ["id":String(id),"start":t.addingTimeInterval(Double(start)).ISO8601Format(),
                    "metadata":metadata,"download":down,"upload":up,"chains":[tag,"Group"],"rule":"final"]
        }
        let initial = [flow(1,10000,100,app:"Safari"),flow(2,20,40,"本地网络"),flow(3,50,80),flow(4,1,1)]
        let second = [flow(2,1020,41,"本地网络"),flow(1,10010,200,app:"Safari"),flow(3,50,80),flow(5,80,1,start:1),
                      flow(6,8000,100),flow(4,0,22)]
        func receive(_ offset:Int,_ values:[JSON]) throws {
            let json:JSON = ["connections":values,"downloadTotal":20000+1500*offset,"uploadTotal":2000+100*offset]
            dash.receive(try Frame(bytes:JSONSerialization.data(withJSONObject:json),
                                   at:t.addingTimeInterval(Double(offset)),directTags:["本地网络"]))
        }
        try receive(0,initial)
        precondition(dash.rows.allSatisfy { $0.rate == nil })
        dash.filter = .transferring
        precondition(dash.rows.isEmpty)
        dash.filter = .all
        precondition(dash.sortBy == .down && dash.descending && dash.showingRates)
        try receive(2,second)
        precondition(dash.rows.map(\.id) == ["2","5","1","3","6","4"])
        precondition(dash.rows[0].rate == Transfer(down:500,up:0.5) && dash.rows[3].rate == .zero)
        precondition(dash.rows[4].rate == nil && dash.rows[5].rate == nil)
        precondition(dash.rows.identified == 1 && dash.buckets.reduce(0){ $0 + $1.count } == 6)
        dash.filter = .transferring
        precondition(dash.rows.map(\.id) == ["2","5","1"] && dash.rows.measured == 3)
        dash.displayRates = false
        precondition(dash.rows.map(\.id) == ["1","2","5"])
        dash.scope = .application("Safari")
        precondition(dash.rows.count == 1 && dash.rows.subtotal.down == 10010)
        dash.displayRates = true
        dash.scope = nil
        dash.filter = .all
        dash.sortBy = .up
        precondition(dash.rows.first?.id == "1")
        dash.descending = false
        precondition(dash.rows.first?.id == "3" && dash.rows.last?.rate == nil)
        dash.displayRates = false
        dash.descending = true
        dash.sortBy = .down
        precondition(dash.rows.first?.id == "1")
        dash.filter = .direct
        precondition(dash.rows.map(\.id) == ["2"])
        dash.filter = .proxy
        precondition(dash.rows.count == 5)
        dash.search = " Safari "
        precondition(dash.rows.map(\.id) == ["1"])
        dash.search = "HOST5"
        precondition(dash.rows.map(\.id) == ["5"])
        dash.search = "Terminal"
        precondition(dash.rows.isEmpty)
        let earlier = dash.traffic.current.first { $0.id == "5" }!
        dash.traffic.identify(["5":AppMatch(name:"Terminal",start:earlier.started)])
        precondition(dash.rows.map(\.id) == ["5"] && dash.rows.identified == 1)
        dash.search = ""
        dash.filter = .all
        dash.showPeak()
        let saved = dash.pinned
        dash.inspecting = earlier
        try receive(4,[flow(5,30,10,"替代",start:3),flow(2,1020,41,"本地网络")])
        precondition(dash.pinned == saved && dash.inspecting == nil)
        precondition(dash.rows.count == 2 && dash.rows.identified == 0 && dash.rows[1].exit == "替代")
        precondition(dash.buckets.reduce(0){ $0 + $1.count } == 2)
        dash.filter = .ended
        precondition(!dash.showingRates && dash.rows.count == 4 && dash.rows.allSatisfy { !$0.active && $0.rate == nil })
        dash.filter = .all
        dash.displayRates = true
        dash.traffic.interrupt()
        try receive(6,[flow(2,9999,1000,"本地网络")])
        precondition(dash.rows.count == 1 && dash.rows[0].rate == nil)
        let empty = try Frame(bytes:Data(#"{"downloadTotal":0,"uploadTotal":0,"connections":null}"#.utf8))
        precondition(empty.rows.isEmpty)
        precondition((try? Frame(bytes:Data(#"{"downloadTotal":0,"uploadTotal":0}"#.utf8))) == nil)
        let observed = dash.traffic.current.first!
        dash.traffic.identify([observed.id:AppMatch(name:"Local App",start:observed.started)])
        try receive(8,[flow(3,12,1),flow(2,10000,1020,"本地网络")])
        precondition(dash.traffic.current[1].app == "Local App")
        precondition(dash.traffic.latest!.leaders.first { $0.id == "2" }?.row.app == "Local App")
        dash.traffic.interrupt()
        try receive(18,[flow(2,12000,1200)])
        precondition(dash.traffic.current[0].app == "Local App" && dash.traffic.current[0].rate == nil)
        try receive(19,[flow(2,1,1,start:19)])
        precondition(dash.traffic.current[0].app.isEmpty && dash.traffic.knownApp(observed) == nil)
        let sameName = "/Applications/Safari.app/Contents/MacOS/Safari"
        try receive(20,[flow(1,10,2,app:sameName),flow(2,1,5,app:"Safari"),flow(3,1,5,app:"Safari Beta")])
        try receive(21,[flow(1,20,4,app:sameName),flow(2,5,6,"本地网络",app:"Safari"),flow(3,51,5,app:"Safari Beta"),
                        flow(4,1,8),flow(5,10,30,app:"Safari")])
        let peer = dash.traffic.current[3]
        dash.traffic.identify([peer.id:AppMatch(name:"Safari",start:peer.started)])
        dash.showRelated(.application("Safari"))
        precondition(dash.rows.map(\.id) == ["1","2","4","5"] && dash.rows.measured == 2)
        precondition(dash.rows.subtotal == Transfer(down:14,up:3))
        dash.filter = .direct
        precondition(dash.rows.map(\.id) == ["2"] && dash.rows.subtotal == Transfer(down:4,up:1))
        let chosen = dash.rows[0]
        dash.follow(chosen)
        dash.returnToFlow()
        precondition(dash.scope == .application("Safari") && dash.filter == .direct && dash.rows.count == 1)
        dash.filter = .all
        dash.search = "Host1"
        precondition(dash.rows.measured == 1 && dash.rows.subtotal == Transfer(down:10,up:2))
        dash.showRelated(.host(chosen.host))
        precondition(dash.rows.count == 1 && dash.rows[0].id == "2" && dash.selected == nil)
        dash.showRelated(.exits(["直连","本地网络"]))
        dash.displayRates = false
        precondition(dash.rows.measured == 1 && dash.rows.subtotal == Transfer(down:5,up:6))
        try receive(22,[])
        dash.showRelated(.application("Safari"),ended:true)
        precondition(dash.rows.measured == 4 && dash.rows.subtotal == Transfer(down:36,up:48))
        dash.closeWindow()
        precondition(dash.scope == nil && dash.rows.isEmpty)
        print("exact app name, target, exit, search, measured coverage, ended totals and return navigation OK")
        print("live rates, unknown vs idle, filters, custom direct tags, selection, cache invalidation and replay identity OK")
    }

    static func applicationRates() throws {
        let dash = Dashboard()
        dash.rankApplications = true
        let epoch = Date(timeIntervalSince1970:1_800_000_000)
        let path = "/Applications/Safari.app/Contents/MacOS/Safari"
        func row(_ id:String,_ app:String,_ exit:String,_ n:Int,_ up:Int = 0,host:String = "example.org") -> JSON {
            ["id":id,"start":epoch.addingTimeInterval(-10).ISO8601Format(),
             "metadata":["host":host,"network":"tcp","processPath":app,"destinationPort":"443"],
             "chains":[exit,"Policy"],"rule":"final","download":n,"upload":up]
        }
        func receive(_ n:Int,_ rows:[JSON]) throws {
            dash.receive(try frame(epoch.addingTimeInterval(Double(n)),rows,Double(n)*2000))
        }
        let base = [row("a",path,"One",0),row("b","Safari","Two",0),row("c","Other","Two",0),
                    row("d","","Three",0),row("e","","One",0)]
        try receive(0,base)
        precondition(dash.applications.allSatisfy { $0.measured == 0 })
        let live = [row("a",path,"One",60),row("b","Safari","Two",70),row("c","Other","Two",100,80),
                    row("d","","Three",20),row("e","","One",4),row("f","Safari","Two",100)]
        try receive(1,live)
        let safari = dash.applications[0]
        precondition(safari.id == "Safari" && safari.speed.down == 130 && safari.measured == 2)
        precondition(safari.exits == ["One","Two"] && safari.count == 3)
        dash.chartMode = .up
        precondition(dash.applications.first?.id == "Other")
        dash.openApplication(safari)
        precondition(dash.page == .flows && dash.sortBy == .up && dash.showingRates)
        precondition(dash.rows.count == safari.count && dash.rows.measured == safari.measured && dash.rows.subtotal == safari.speed)
        let unnamed = dash.applications.first { $0.id.isEmpty }!
        dash.openApplication(unnamed)
        precondition(dash.rows.count == 2 && dash.rows.subtotal.down == 24)
        dash.traffic.identify(["d":AppMatch(name:"Safari",start:dash.rows.first!.started)])
        precondition(dash.rows.count == 1 && dash.applications.first { $0.id == "Safari" }!.speed.down == 150)
        dash.scope = nil
        dash.search = "safari"
        precondition(dash.rows.count == 4)
        try receive(2,live)
        precondition(dash.rows.measured == 4 && dash.rows.subtotal == .zero)
        try receive(3,live)
        precondition(dash.rows.subtotal == .zero && dash.traffic.latest?.leaders.isEmpty == true)
        // With identical order and counts a process and a route can still change.
        var changed = live
        changed[0] = row("a","Terminal","One",60)
        changed[2] = row("c","Other","Safari proxy",100,80)
        try receive(4,changed)
        precondition(Set(dash.rows.map(\.id)) == ["b","c","d","f"])
        changed[1] = row("b","Safari","One",120,400)
        try receive(5,changed.reversed())
        precondition(dash.rows.first?.id == "b" && dash.rows.subtotal == Transfer(down:50,up:400))
        // A changed query, newly matched host and a closed connection.
        dash.search = "new.example"
        changed[1] = row("b","Safari","One",170,410,host:"new.example")
        try receive(6,Array(changed.dropLast()))
        precondition(dash.rows.map(\.id) == ["b"] && dash.rows.subtotal.down == 50)
        precondition(dash.applications.reduce(0) { $0 + $1.count } == 5)
        dash.closeWindow()
        precondition(!dash.rankApplications && dash.applications.isEmpty)
        print("app aggregation, incomplete rates, exits, attribution, drill-down, idle, reorder and filtered refresh OK")
    }

    static func manyFlows() throws {
        let start = Date(timeIntervalSince1970:1_800_000_000)
        let old = start.addingTimeInterval(-60).ISO8601Format()
        let fresh = start.addingTimeInterval(1).ISO8601Format()
        func row(_ n:Int,changed:Bool) -> JSON {
            let id = changed && n%100 == 0 ? n+5000 : n
            let isNew = id >= 5000
            let reset = changed && !isNew && n%67 == 0
            let download = (isNew ? 0 : 1000) + (changed ? n%127 : 0)
            let upload = (isNew ? 0 : 2000) + (changed ? n%173 : 0)
            return ["id":String(id),"metadata":["host":"example.org","destinationPort":"443"],
                    "download":reset ? 0 : download,"upload":upload,
                    "start":isNew ? fresh : old,
                    "chains":["test","route"]]
        }
        let dash = Dashboard()
        let order = (0..<5000).map { ($0*73+17)%5000 }
        dash.receive(try frame(start,(0..<5000).map { row($0,changed:false) },20_000_000))
        dash.receive(try frame(start.addingTimeInterval(2),order.map { row($0,changed:true) },21_000_000))
        precondition(dash.traffic.recent.count == 50 && dash.traffic.rate == Transfer(down:500000,up:500000))
        let valid = order.filter { $0%100 == 0 || $0%67 != 0 }
        for down in [false,true] {
            let mod = down ? 127 : 173
            let reference = valid.sorted { $0%mod > $1%mod }.prefix(5).map { String($0%100 == 0 ? 5000+$0 : $0) }
            dash.chartMode = down ? .down : .up
            precondition(dash.contributors.map(\.id) == reference)
        }
        precondition(dash.traffic.current.filter { $0.rate != nil }.count == valid.count)
        print("5000 changing rows, stable ties, turnover, reset, bidirectional leaders and short-flow residual OK")
    }
}
