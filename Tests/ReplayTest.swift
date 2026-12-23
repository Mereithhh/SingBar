import AppKit
import Combine
import Darwin

@main @MainActor struct ReplayTest {
    static func main() async throws {
        umask(0o077)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let args = CommandLine.arguments
        let store = Store(root:URL(fileURLWithPath:args[2]),bin:URL(fileURLWithPath:args[1]).appendingPathComponent("Contents"))
        try store.prepare()
        try releaseMetadata()
        try installation(store)
        try temporaryBrowser(store.root)
        coreSnapshots()
        TailnetExample.checkAnswers()
        try snapshots()
        try incrementalSnapshots()
        try compareCounters()
        try lookup()
        try flowTable()
        try idleSamples()
        try liveNotifications()
        try applicationRates()
        try manyFlows()
        try device()
        try demo(store)
        try await onboarding(store,port:args[3])
        try await trial(store,port:args[3])
        try await systemProxy(store)
        try await launchOptions(store,port:args[3])
        try await subscription(store,port:args[3])
        try await switchSources(store,port:args[3])
        try await library(store)
        try await website(store,exitPort:Int(args[4])!)
        try await realCore(store,port:args[3])
    }
    static func temporaryBrowser(_ folder:URL) throws {
        for invalid in [-1,0,65536] {
            precondition((try? GuestChrome(port:invalid,temporary:folder)) == nil)
        }
        let live = try GuestChrome(port:17897,temporary:folder)
        defer { live.clean() }
        live.mark(getpid())
        let old = try GuestChrome(port:17897,temporary:folder)
        old.mark(pid_t.max)
        let untouched = try GuestChrome(port:17897,temporary:folder)
        defer { untouched.clean() }
        let next = try GuestChrome(port:17897,temporary:folder)
        defer { next.clean() }
        let fm = FileManager.default
        precondition(!fm.fileExists(atPath:old.profile.path))
        precondition(fm.fileExists(atPath:untouched.profile.path) && fm.fileExists(atPath:live.profile.path))
        let info = try fm.attributesOfItem(atPath:next.profile.path)
        precondition(info[.posixPermissions] as? Int == 0o700 && next.profile != live.profile)
        let process = next.process(URL(fileURLWithPath:"/usr/bin/true"))
        let options = process.arguments!
        precondition(options.contains("--user-data-dir=\(next.profile.path)") && options.contains("--incognito"))
        precondition(options.filter { $0.hasPrefix("--proxy-") } == ["--proxy-server=http://127.0.0.1:17897"])
        precondition(options.last == "about:blank" && process.environment?["HTTPS_PROXY"] == nil)
        precondition(!GuestChrome.signedByGoogle(process.executableURL!))
        print("temporary Chrome: protected profile, local-only proxy argument, stale cleanup, other profiles retained OK")
    }
    static func onboarding(_ parent:Store,port:String) async throws {
        let store = Store(root:parent.root.appendingPathComponent("first run"),bin:parent.bin)
        try store.prepare()
        let m = Model(store,ports:(17897,19098))
        let desktop = Desktop(model:m)
        let draft = ImportDraft()
        precondition(m.link == .local && !m.canToggle && desktop.dash.showingSetup)
        precondition(!m.browser.available(m) && m.browser.child == nil)
        precondition(!desktop.dash.running && draft.resolvedName([]) == "订阅 1")
        precondition(draft.resolvedName([SavedSource(name:"订阅 2",current:"b")]) == "订阅 1")
        m.update(link:"invalid://never-echo",adding:"One",connect:true)
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.error != nil && !m.error!.contains("never-echo") && m.sources.isEmpty)
        precondition(!m.connectAfterImport && m.active == nil && !m.managingService)
        let uri = "ss://aes-128-gcm:example@192.0.2.8:443#Example"
        m.setLink(.tun)
        m.update(link:uri,adding:"Saved")
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.phase == .off && m.active == nil && !m.managingService && store.prefs.link == .tun)
        m.changeSource { try store.removeSource(m.sources[0].id) }
        precondition(m.link == .local && m.sources.isEmpty)
        m.update(link:uri,adding:"Closed",connect:true)
        precondition(m.connectAfterImport)
        desktop.windowWillClose(Notification(name:NSWindow.willCloseNotification))
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.phase == .off && m.active == nil && m.sources.count == 1 && !m.connectAfterImport)
        m.changeSource { try store.removeSource(m.sources[0].id) }
        m.setLink(.tun)
        m.setLink(.local)
        let reviewed = try await ImportPreview(store:store,request:.init(link:uri,mode:"auto",replacing:false,selected:nil))
        m.update(link:uri,adding:"Home",connect:true,preview:reviewed)
        m.setLink(.tun) // An operation started in local mode cannot escalate during validation.
        precondition(m.link == .local)
        for await busy in m.$syncing.values where !busy { break }
        for await phase in m.$phase.values where phase == .on || phase == .off { break }
        precondition(m.online && m.link == .local && store.prefs.link == .local && !m.managingService)
        precondition(m.browser.available(m) == (GuestChrome.installed != nil) && m.browser.child == nil)
        precondition(Model(store).link == .local)
        let running = try parse(m.active!.directory.appendingPathComponent("config.json"))
        let ins = running["inbounds"] as! [JSON]
        precondition(ins.count == 1 && ins[0]["type"] as? String == "mixed")
        let waiting = try await m.controller!.frame()
        precondition(waiting.rows.isEmpty && waiting.totals == .zero)
        let fd = openEcho(port)
        close(fd)
        precondition(m.statusText == "本机代理就绪" && m.endpoint == "127.0.0.1:17897")
        let proxy = await LocalPort.acceptsProxy(m.ports.0)
        let wrong = await LocalPort.acceptsProxy(Int(port)!) // The test server refuses SOCKS negotiation.
        let controller = await LocalPort.acceptsProxy(m.ports.1)
        precondition(proxy && !wrong && !controller)
        let original = m.active!
        m.pendingUpdate = SubscriptionUpdate(id:"test",running:m.profile,next:m.profile)
        m.handoff { _ in fatalError("pending profile must block a handoff") }
        m.pendingUpdate = nil
        precondition(m.online && m.active === original)
        desktop.dash.confirmTunnel = true
        desktop.windowWillClose(Notification(name:NSWindow.willCloseNotification))
        precondition(!desktop.dash.confirmTunnel)
        // Same-actor submission and cancellation before yielding. Never
        // launch a real browser from the normal offline suite.
        m.browser.open(m)
        precondition(m.browser.opening == (m.browser.binary != nil))
        // Inject the privileged boundary only. Stop and restore the real local core.
        m.handoff { next in
            precondition(!original.isRunning && next.settings.link == .tun && store.prefs.link == .local)
            precondition(!m.browser.opening && m.browser.child == nil)
            throw Failure("测试未授权")
        }
        for await phase in m.$phase.values where phase == .on { break }
        precondition(m.active !== original && m.link == .local && m.error?.contains("已恢复本机代理") == true)
        precondition(m.online && m.active!.ready && store.prefs.link == .local && !m.managingService)
        close(openEcho(port))
        m.handoff { next in
            precondition(next.settings.link == .tun && store.prefs.link == .local)
            return [:] // Never call the system helper or create a real TUN in tests.
        }
        for await phase in m.$phase.values where phase == .on { break }
        precondition(m.link == .tun && !m.canSwitchToTunnel && store.prefs.link == .tun && m.statusText == "整机已连接")
        precondition(!m.browser.available(m) && m.browser.child == nil)
        m.disconnect()
        for await phase in m.$phase.values where phase == .off { break }
        precondition(m.active == nil && !m.connectAfterImport)
        let stopped = await LocalPort.acceptsProxy(m.ports.0)
        precondition(!stopped)
        m.setLink(.local)
        m.toggle()
        for await phase in m.$phase.values where phase == .on || phase == .off { break }
        precondition(m.online && m.canSwitchToTunnel)
        m.handoff { _ in fatalError("quit must cancel a queued handoff") }
        m.update(link:uri)
        precondition(!m.syncing)
        m.disconnect()
        for await phase in m.$phase.values where phase == .off { break }
        precondition(m.active == nil && store.prefs.link == .local)
        print("SOCKS5 vs TCP, pending changes, real local restart on simulated TUN failure, commit and quit OK")
        print("first run: invalid input, save only, close during check, remembered mode and automatic loopback echo OK")
    }
    static func library(_ parent:Store) async throws {
        let store = Store(root:parent.root.appendingPathComponent("library"),bin:parent.bin)
        try store.prepare()
        let uri = "ss://aes-128-gcm:example@192.0.2.8:443#Example"
        let first = try await store.update(link:uri)
        try store.promote(first)
        let m = Model(store)
        m.setLink(.local)
        m.changeSource { try store.renameSource("Home") }
        let two = "trojan://example@192.0.2.10:443?type=ws&path=%2Fws&host=example.org&sni=example.org&alpn=h2#Two"
        m.update(link:String(repeating:"# fixture\n",count:14000)+two,adding:"Work")
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.error == nil && m.sources.count == 2 && m.link == .tun)
        let work = m.sources[0]
        precondition(work.name == "Work" && m.profile?.local == true && !m.canUndo)
        let request = ImportPreview.Request(link:uri,mode:"auto",replacing:true,selected:work)
        func scratch() throws -> [String] {
            try Store.fm.contentsOfDirectory(atPath:store.root.path).filter { $0.hasPrefix("run-") }
        }
        var cancelled:ImportPreview? = try await ImportPreview(store:store,request:request)
        let candidates = try scratch()
        precondition(candidates.count == 1 && cancelled?.profile.nodeCount == 1 && store.index?.selected == work)
        let wrongMode = try? cancelled?.take(in:store,link:uri,mode:"nodes",replacing:true)
        let wrongLink = try? cancelled?.take(in:store,link:two,mode:"auto",replacing:true)
        let wrongOperation = try? cancelled?.take(in:store,link:uri,mode:"auto",replacing:false)
        precondition(wrongMode == nil && wrongLink == nil && wrongOperation == nil)
        let form = ImportDraft()
        form.review = request
        form.candidate = cancelled
        form.review = nil
        let leftovers = try scratch()
        precondition(leftovers.isEmpty && form.candidate == nil && store.index?.selected == work)
        cancelled = nil
        let interrupted = Task { try await ImportPreview(store:store,request:request) }
        interrupted.cancel()
        let late = try? await interrupted.value
        let afterCancel = try scratch()
        precondition(late == nil && afterCancel.isEmpty && store.index?.selected == work)
        let bad = try? await ImportPreview(store:store,request:.init(link:"invalid://private",mode:"auto",replacing:true,selected:work))
        let afterFailure = try scratch()
        precondition(bad == nil && afterFailure.isEmpty && store.index?.selected == work)
        let review = try await ImportPreview(store:store,request:request)
        m.update(link:uri,preview:review)
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.canUndo && m.sources[0].id == work.id && m.sources[0].current == review.id)
        print("preview: cancel, rejected mode/link/operation, failed validation, replace and cleanup OK")
        m.rollback()
        precondition(m.sources[0].current == work.current)
        m.update(link:"https://127.0.0.1/never-echo")
        for await busy in m.$syncing.values where !busy { break }
        precondition(m.error != nil && !m.error!.contains("never-echo") && m.sources[0].current == work.current)
        m.changeSource { try store.selectSource("legacy") }
        precondition(m.link == .local && m.sources[0].name == "Home" && !m.canUndo)
        m.phase = .on
        m.update(link:two,adding:"Backup")
        for await busy in m.$syncing.values where !busy { break }
        m.changeSource { try store.removeSource(work.id) }
        precondition(m.sources.count == 3 && m.sources.first?.current == first)
        m.phase = .off
        m.changeSource { try store.removeSource(work.id) }
        let path = try store.directory(work.current)
        precondition(!Store.fm.fileExists(atPath:path.path) && m.sources.count == 2)
        for source in m.sources { m.changeSource { try store.removeSource(source.id) } }
        precondition(m.sources.isEmpty && store.index == nil && m.profile == nil)
        print("large import, legacy settings, add while connected, switch, rename, rollback, failed update and delete OK")
    }
    static func frame(_ time:Date,_ rows:[JSON],_ total:Double) throws -> Frame {
        let source:JSON = ["connections":rows,"downloadTotal":total,"uploadTotal":total]
        return try Frame(bytes:JSONSerialization.data(withJSONObject:source),at:time)
    }
    static func snapshots() throws {
        let start = Date(timeIntervalSince1970:1600000000)
        func row(_ n:Int,_ down:Double,_ up:Double) -> JSON {
            ["id":String(n),"metadata":["host":"example.org","destinationPort":443,"network":"tcp","type":"mixed"] as JSON,
             "start":start.ISO8601Format(),"chains":["A","Group"],"download":down,"upload":up]
        }
        let dash = Dashboard()
        dash.receive(try frame(start,(0..<12).map { row($0,500,900) },0))
        var next = (0..<12).map { row($0,500.0+Double($0),930.0-Double($0)) }
        next[4] = row(4,1,10000000) // reset on one side invalidates this interval
        var fresh = row(12,80,2); fresh["start"] = start.addingTimeInterval(1).ISO8601Format()
        var stale = row(13,1e6,1e6); stale["start"] = start.addingTimeInterval(-1000).ISO8601Format()
        dash.receive(try frame(start.addingTimeInterval(2),next.reversed()+[fresh,stale],500))
        precondition(dash.replay == nil && dash.rankingDown && dash.contributors.first?.row.id == "12")
        dash.chartMode = .down; dash.showPeak()
        precondition(dash.contributors.map(\.id) == ["12","11","10","9","8"])
        precondition(dash.contributors.first?.rate.down == 40)
        dash.chartMode = .up
        precondition(dash.contributors.map(\.id) == ["0","1","2","3","5"])
        let pinned = dash.pinned
        dash.traffic.interrupt()
        dash.receive(try frame(start.addingTimeInterval(3),[],9999))
        dash.receive(try frame(start.addingTimeInterval(10),[],12345))
        precondition(dash.traffic.samples.count == 1 && dash.pinned == pinned)
        dash.receive(try frame(start.addingTimeInterval(11),[],12345))
        precondition(dash.timeline.count == 1 && dash.pinned == pinned)
        dash.receive(try frame(start.addingTimeInterval(903),[],12345))
        precondition(dash.pinned == nil && dash.replay == nil)
        print("download, upload, new rows, reset counters, gaps, pin and expiry OK")
        var mixed = Traffic()
        mixed.append(try frame(start,[row(0,200,0),row(1,10,0),row(2,50,0)],260))
        mixed.append(try frame(start.addingTimeInterval(1),[row(2,80,0),row(1,60,0)],340))
        precondition(mixed.recent.map(\.id) == ["0"])
        precondition(mixed.samples.last?.leaders.map(\.id) == ["1","2"])
        precondition(mixed.samples.last?.leaders.map(\.rate.down) == [50,30])
        mixed.append(try frame(start.addingTimeInterval(2),[row(0,200,0)],340))
        precondition(mixed.recent.map(\.id) == ["2","1"] && mixed.samples.last?.leaders.isEmpty == true)
        print("reordered, ended and reappearing connections share one index OK")
        let group = Group(tag:"Group",type:"select",members:["A","B"],url:nil,probes:nil,interval:nil)
        var ticket = RouteChange(target:pinned!.leaders[0].row,group:group,previous:"A",selected:"B",since:start.addingTimeInterval(1))
        var candidate = row(20,12,25); candidate["chains"] = ["C","B","Group"]
        ticket.observe(try frame(start,[candidate],20).rows)
        precondition(ticket.evidence == nil && ticket.different == nil)
        candidate["start"] = start.addingTimeInterval(2).ISO8601Format()
        var other = candidate; other["metadata"] = ["host":"example.org","destinationPort":80,"type":"mixed","network":"tcp"] as JSON
        ticket.observe(try frame(start,[other],20).rows)
        precondition(ticket.evidence == nil && ticket.different == nil)
        other = candidate; other["chains"] = ["B","C","Group"]
        ticket.observe(try frame(start,[other],20).rows)
        precondition(ticket.evidence == nil && ticket.different != nil)
        ticket.observe(try frame(start,[candidate],20).rows)
        precondition(ticket.evidence?.exit == "C")
        var known = ticket.target
        known.matchedApp = "Editor"
        var check = RouteChange(target:known,group:group,previous:"A",selected:"B",since:start.addingTimeInterval(1))
        var peer = try frame(start,[candidate],20).rows[0]
        check.observe([peer])
        precondition(check.awaitingApp && check.evidence == nil)
        peer.matchedApp = "Browser"
        check.observe([peer])
        precondition(check.evidence == nil)
        peer.matchedApp = "Editor"
        check.observe([peer])
        precondition(check.evidence?.exit == "C")
        var expired = RouteChange(target:known,group:group,previous:"A",selected:"B",since:start.addingTimeInterval(-31))
        expired.observe([peer])
        precondition(expired.evidence == nil)
        print("stale, wrong port, wrong next hop and nested group OK")
    }
    static func device() throws {
        let start = Date()
        var traffic = Traffic()
        let baseline = Transfer(down:5e9,up:30)
        let later = Transfer(down:5e9+4096,up:130)
        traffic.appendDevice(["en0":baseline],at:start)
        traffic.appendDevice(["en0":later,"en1":later],at:start.addingTimeInterval(2))
        precondition(traffic.rate == Transfer(down:2048,up:50) && traffic.latest?.ports.count == 1)
        let measured = traffic.latest!
        traffic.appendDevice(["en0":baseline],at:start.addingTimeInterval(3))
        precondition(traffic.rate == nil)
        traffic.interrupt()
        traffic.appendDevice(["en0":later],at:start.addingTimeInterval(4))
        precondition(traffic.rate == nil && traffic.totals == Transfer(down:4096,up:100))
        traffic.appendDevice(["en0":later],at:start.addingTimeInterval(5))
        precondition(!traffic.latest!.follows(measured))
        let counters = try DeviceTraffic.read()
        print("64-bit device counters, new interface, reset and pause OK, sampled ports:",counters.count)
    }
    static func demo(_ store:Store) throws {
        let model = Model(store), dash = try ReplayDemo.make()
        precondition(dash.contributors.first?.row.host == "github.com")
        guard let target = dash.contributors.first?.row,let group = dash.exampleGroup else { fatalError() }
        let time = dash.replay!.time
        dash.stepReplay(-1); precondition(dash.replay?.time != time)
        dash.stepReplay(1); precondition(dash.replay?.time == time)
        dash.switchRoute(target,model:model,group:group,from:group.members[0],to:group.members[1])
        precondition(dash.change?.evidence == nil)
        ReplayDemo.simulate(dash,ticket:dash.change!)
        precondition(dash.change?.evidence?.exit == group.members[1])
        dash.undoRoute(model:model)
        precondition(dash.change == nil && !model.applying && !FileManager.default.fileExists(atPath:store.prefsURL.path))
        dash.closeWindow()
        precondition(dash.traffic.samples.isEmpty && dash.replay == nil)
        print("offline demo, stepping, verification, undo and no preference writes OK")
    }
    static func openEcho(_ port:String,proxy:Int = 17897) -> Int32 {
        let fd = socket(AF_INET,SOCK_STREAM,0)
        var timeout = timeval(tv_sec:4,tv_usec:0)
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout.size(ofValue:timeout)))
        var addr=sockaddr_in()
        addr.sin_family=sa_family_t(AF_INET)
        addr.sin_port=UInt16(proxy).bigEndian
        addr.sin_addr=in_addr(s_addr:inet_addr("127.0.0.1"))
        let ok=withUnsafePointer(to:&addr) { p in p.withMemoryRebound(to:sockaddr.self,capacity:1) {
            Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
        } }
        precondition(ok==0)
        let request = "CONNECT 127.0.0.1:\(port) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n"
        precondition(request.withCString { Darwin.write(fd,$0,request.utf8.count) } == request.utf8.count)
        var header = [UInt8](), byte:UInt8 = 0
        while !header.suffix(4).elementsEqual([13,10,13,10]) {
            precondition(header.count<4096 && recv(fd,&byte,1,0)==1)
            header.append(byte)
        }
        precondition(String(decoding:header,as:UTF8.self).contains("200"))
        echo(fd)
        return fd
    }
    static func echo(_ fd:Int32) {
        var b:UInt8 = 34
        precondition(Darwin.write(fd,&b,1)==1 && Darwin.read(fd,&b,1)==1 && b == 34)
    }
    static func download(_ api:Controller,fd:Int32,connection:Connection) async {
        let dash = Dashboard(monitorDevice:true)
        dash.bind(api)
        dash.visible = true
        for await _ in dash.feed.$revision.values where dash.traffic.last != nil { break }
        let original = dash.traffic.totals.down
        let reader = Task.detached {
            var request:UInt8 = 68
            precondition(Darwin.write(fd,&request,1) == 1)
            var remaining = 5*1024*1024
            var buffer = [UInt8](repeating:0,count:65536)
            while remaining > 0 {
                let n = recv(fd,&buffer,buffer.count,0)
                precondition(n > 0)
                remaining -= n
            }
        }
        var ticks = 0
        for await _ in dash.feed.$revision.values {
            let frame = dash.traffic
            guard let rate = frame.rate else { continue }
            precondition(!dash.onDevice && dash.replay == nil)
            if rate.down > 0 {
                guard let leader = dash.contributors.first else { fatalError("no live download leader") }
                precondition(leader.row.id == connection.id && leader.rate.down > 0 && dash.rankingDown)
                precondition(dash.applications.first?.speed.down == leader.rate.down)
                if ticks == 0 { dash.open(.flows); dash.sortBy = .down; dash.filter = .transferring }
                precondition(dash.rows.first?.id == connection.id && dash.rows.first?.rate?.down == leader.rate.down)
                if ticks < 2 { precondition(dash.rows.subtotal.down == leader.rate.down) }
                if ticks == 1 { dash.open(.overview) }
                if ticks < 2 { dash.inspecting = leader.row }
                precondition(dash.inspecting?.id == connection.id)
                precondition(dash.inspecting?.bytes == leader.row.bytes)
                if ticks == 2 { dash.locateApps() }
                ticks += 1
            } else if ticks > 0 {
                precondition(frame.totals.down-original == 5242880 && dash.contributors.isEmpty)
                precondition(dash.applications.first?.speed == .zero)
                dash.open(.flows)
                dash.filter = .transferring
                precondition(dash.rows.isEmpty && dash.traffic.current.contains { $0.id == connection.id })
                break
            }
        }
        await reader.value
        precondition(ticks >= 3)
        let pausedAt = dash.traffic.last!, lastPoint = dash.traffic.latest!
        dash.visible = false
        echo(fd)
        precondition(!dash.running && dash.traffic.last == pausedAt)
        dash.visible = true
        for await _ in dash.feed.$revision.values where (dash.traffic.last ?? pausedAt) > pausedAt { break }
        precondition(dash.traffic.rate == nil && dash.traffic.current.contains { $0.id == connection.id })
        for await _ in dash.feed.$revision.values where dash.traffic.latest != nil { break }
        precondition(!dash.traffic.latest!.follows(lastPoint))
        dash.closeWindow()
        precondition(!dash.running && dash.traffic.current.isEmpty && dash.traffic.samples.isEmpty)
        echo(fd)
        dash.visible = true
        for await _ in dash.feed.$revision.values where dash.traffic.last != nil { break }
        precondition(dash.traffic.rate == nil && dash.traffic.current.contains { $0.id == connection.id })
        dash.closeWindow()
        dash.bind(nil)
        precondition(dash.onDevice && dash.traffic.samples.isEmpty && dash.inspecting == nil)
        print("hide, resume, close and reopen: same live socket, new baseline, no graph across gap OK")
        print("automatic live download: 5242880 bytes,",ticks,"nonzero samples, stable inspector, zero after completion OK")
    }
    static func realCore(_ store:Store,port:String) async throws {
        let id = String(repeating:"a",count:24), dir = try store.directory(id)
        try Store.fm.createDirectory(at:dir,withIntermediateDirectories:false)
        let group = Group(tag:"Group",type:"select",members:["A","B"],url:nil,probes:nil,interval:nil)
        let profile = Profile(groups:[group],primary:group.id,nodeCount:2,ruleCount:1,updated:Date().timeIntervalSince1970)
        try save(profile,dir.appendingPathComponent("meta.json"))
        let obs:[JSON] = [["type":"selector","tag":"Group","outbounds":["A","B"]],["type":"direct","tag":"A"],["type":"direct","tag":"B"]]
        let cfg:JSON = ["inbounds":[["type":"tun"],["type":"mixed","listen":"127.0.0.1","tag":"test"]],
                        "outbounds":obs,"route":["final":"Group"]]
        try write(try JSONSerialization.data(withJSONObject:cfg),dir.appendingPathComponent("profile.json"))
        try store.promote(id)
        let m = Model(store,ports:(17897,19098)),dash = Dashboard()
        m.setLink(.local); m.toggle()
        for await phase in m.$phase.values where phase == .on || phase == .off { break }
        precondition(m.online && m.current[group.id] == "A")
        defer { m.active?.stop() }
        let api = m.active!.api
        dash.bind(api)
        var cursor:String?
        func refresh(identify:Bool = false) async throws -> Frame {
            let sample = try await api.liveSample(since:cursor,previous:dash.traffic.current,
                                                  recent:dash.traffic.moving ?? [],identify:identify)
            precondition(sample.incremental == (cursor != nil && !identify))
            cursor = sample.cursor
            if ProcessInfo.processInfo.environment["SINGBAR_EXPECT_INCREMENTAL"] == "1" {
                precondition(cursor != nil)
            }
            let raw = try await api.frame(identify:identify)
            dash.receive(sample.update)
            precondition(dash.traffic.totals == raw.totals)
            let observed = dash.traffic.current.map { row -> Connection in
                var fields = row
                fields.rate = nil
                fields.matchedApp = nil
                return fields
            }
            precondition(observed.sorted { $0.id < $1.id } == raw.rows.sorted { $0.id < $1.id })
            if case .snapshot(let frame) = sample.update { return frame }
            precondition(!identify)
            return raw
        }
        _ = try await refresh()
        let first = openEcho(port); defer { close(first) }
        let bytes = try await api.request("/connections")
        let live = compareSnapshot(bytes,tags:api.directTags)
        precondition(live?.rows.count == 1)
        if let snapshot = CoreSnapshot.decode(bytes,directTags:api.directTags) {
            precondition(snapshot.rows == live?.rows && snapshot.totals == live?.totals)
            print("real /connections matched compact schema and Foundation")
        } else {
            print("real /connections used compatible Foundation decoder")
        }
        _ = try await refresh()
        dash.showPeak()
        guard let row = dash.contributors.first?.row else { fatalError("real echo missing from replay") }
        precondition(row.route == ["Group","A"] && row.direct)
        let attributed = try await refresh(identify:true)
        let names = await attributed.lookup!.identify(missing:[row.id])
        precondition(names[row.id]?.name == "replay-test")
        print("one-pass lookup matched live TCP peer to test executable OK")
        dash.switchRoute(row,model:m,group:group,from:"A",to:"B")
        for await busy in m.$applying.values where !busy { break }
        _ = try await refresh()
        precondition(m.current[group.id] == "B" && dash.change != nil && dash.change?.evidence == nil)
        let second = openEcho(port); defer { close(second) }
        _ = try await refresh()
        precondition(dash.change?.evidence?.exit == "B" && dash.contributors.first?.row.exit == "A")
        try await groupedTransfer(api,first:first,second:second)
        dash.undoRoute(model:m)
        for await busy in m.$applying.values where !busy { break }
        let state = try await api.proxies()
        precondition(state[group.id]?["now"] as? String == "A" && store.prefs.choices[group.id] == "A" && dash.change == nil)
        dash.switchRoute(row,model:m,group:group,from:"B",to:"A")
        for await busy in m.$applying.values where !busy { break }
        precondition(dash.change == nil && m.error != nil)
        // Undo leaves B open. Close only that old connection via the inspector.
        _ = try await refresh()
        guard let old = dash.traffic.current.first(where: { $0.exit == "B" }) else {
            fatalError("undo closed a live flow")
        }
        dash.focus(old)
        dash.closeSelected(old.id)
        for await (selected,error) in dash.$selected.combineLatest(dash.$samplingError).values {
            precondition(error == nil)
            if selected == nil { break }
        }
        var byte:UInt8 = 0
        let ended = recv(second,&byte,1,0)
        precondition(ended == 0 || (ended == -1 && errno == ECONNRESET))
        echo(first)
        let remaining = try await refresh()
        precondition(remaining.rows.map(\.id) == [row.id])
        if let cursor {
            _ = try await api.liveSample(since:cursor,previous:remaining.rows)
            let reset = try await api.liveSample(since:cursor,previous:remaining.rows)
            guard case .snapshot(let full) = reset.update else { fatalError("stale cursor must reset") }
            precondition(!reset.incremental && reset.cursor != nil && full.rows == remaining.rows)
            print("incremental samples matched upstream including attribution, changed routes, close and dropped response OK")
        } else {
            print("standard controller fallback matched upstream snapshots OK")
        }
        print("inspector closed only the old B connection, A still echoed OK")
        await download(api,fd:first,connection:row)
        m.disconnect()
        for await phase in m.$phase.values where phase == .off { break }
        dash.bind(nil)
        print("real sing-box: A stayed open, B verified from fresh echo, undo to A, stale switch refused OK")
    }
    static func groupedTransfer(_ api:Controller,first:Int32,second:Int32) async throws {
        let dash = Dashboard()
        let baseline = try await api.frame(identify:true)
        let names = await baseline.lookup!.identify(missing:Set(baseline.rows.map(\.id)))
        precondition(names.count == 2)
        dash.receive(baseline)
        dash.traffic.identify(names)
        let sizes = [(first,8192),(second,4096)]
        for (fd,size) in sizes {
            let bytes = [UInt8](repeating:65,count:size)
            precondition(Darwin.write(fd,bytes,size) == size)
        }
        for (fd,size) in sizes {
            var bytes = [UInt8](repeating:0,count:size)
            precondition(recv(fd,&bytes,size,MSG_WAITALL) == size && bytes.allSatisfy { $0 == 65 })
        }
        let current = try await api.frame()
        dash.receive(current)
        let group = dash.applications.first!
        let elapsed = current.time.timeIntervalSince(baseline.time)
        precondition(group.id == "replay-test" && group.count == 2 && group.measured == 2)
        precondition(group.exits == ["A","B"] && dash.applications.count == 1)
        for row in dash.traffic.current {
            let expected = row.exit == "A" ? 8192.0 : 4096.0
            precondition(abs(row.rate!.down * elapsed - expected) < 0.01)
            precondition(abs(row.rate!.up * elapsed - expected) < 0.01)
        }
        precondition(abs(group.speed.down * elapsed - 12288) < 0.01 && abs(group.speed.up * elapsed - 12288) < 0.01)
        dash.openApplication(group)
        precondition(dash.rows.count == 2 && dash.rows.subtotal == group.speed)
        print("two real exits, one app, 12 KiB in both directions and matching drill-down OK")
    }
}
