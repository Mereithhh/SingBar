import Foundation

extension ReplayTest {
    static func incrementalSnapshots() throws {
        let now = Date()
        let zero:JSON = ["id":"empty","start":"stable","metadata":["host":"unused.example"]]
        let kept:JSON = ["id":"long","start":"stable","metadata":["host":"live.example"],"download":35]
        let prior = try frame(now,[zero,kept],35)
        let added:JSON = ["id":"new","start":"new","metadata":["host":"replacement.example"],"chains":["direct"]]
        let good:JSON = ["changes":["long":[70,0]],"removed":["empty"],"connections":[added],
                         "count":2,"downloadTotal":70,"uploadTotal":35]
        func apply(_ object:JSON) throws -> LiveUpdate {
            let data = try JSONSerialization.data(withJSONObject:object)
            return try JSONDecoder().decode(LiveSample.Changes.self,from:data)
                .update(prior.rows,recent:[],directTags:nil,at:now.addingTimeInterval(1))
        }
        var traffic = Traffic()
        traffic.append(prior)
        guard case .snapshot(let changed) = try apply(good) else { fatalError("new row") }
        traffic.append(changed)
        precondition(traffic.recent.map(\.id) == ["empty"] && traffic.current.map(\.id) == ["long","new"])
        precondition(traffic.current[0].rate?.down == 35 && traffic.current[1].direct && traffic.rate?.down == 35)
        for bad:JSON in [["changes":["unknown":[1,2]]],["removed":["long"]],["removed":["absent"]],
                         ["connections":[zero]],["changes":["long":[-1,2]]],["count":3],
                         ["changes":["long":[23]]],["changes":["long":[1,2,3]]]] {
            precondition((try? apply(good.merging(bad) { _,new in new })) == nil)
        }
        let transient = try apply(["connections":[],"removed":[],"changes":JSON(),"count":2,
                                   "downloadTotal":835,"uploadTotal":0])
        guard case .counters(let counters) = transient else { fatalError("unchanged rows") }
        precondition(counters.changes.isEmpty && counters.totals.down == 835)
        for bad in [["unknown":[1,2]],["long":[3,-1]],["long":[12]],["long":[1,2,3]]] {
            let patch:JSON = ["connections":[],"removed":[],"changes":bad,"count":2,
                              "downloadTotal":835,"uploadTotal":0]
            precondition((try? apply(patch)) == nil)
        }
        print("incremental: zero-byte replacement, changed counters, short-flow totals and invalid patches OK")
    }
    static func compareCounters() throws {
        let sorts:[Dashboard.SortKey] = [.down,.up,.route,.host,.start]
        for exits in [3,7] {
            var now = Date(timeIntervalSince1970:1_800_000_000)
            var items = [JSON]()
            for i in 0...64 {
                items.append(["id":"flow-\(i)","start":now.ISO8601Format(),"download":7,
                              "chains":["exit-\(i % exits)","group"],
                              "metadata":["host":"\(i % 2 == 0 ? "even" : "odd")-\(i).example",
                                          "processPath":i%2 == 0 ? "" : "/Applications/App\(i%7).app/Contents/MacOS/Child"]])
            }
            let fast = Dashboard(), full = Dashboard()
            let seed = try frame(now,items,555)
            var rows = Array(seed.rows.dropLast()), totals = seed.totals
            now.addTimeInterval(1)
            let ranking = Dashboard()
            let live = Dashboard()
            for dash in [fast,full,ranking,live] {
                if dash === ranking { dash.open(.overview); dash.rankApplications = true }
                else { dash.open(.flows) }
                dash.receive(seed)
                dash.receive(Frame(time:now,totals:totals,rows:rows))
                dash.traffic.identify(["flow-2":AppMatch(name:"Browser",start:rows[2].started)])
            }
            live.filter = .transferring
            for tick in 1...150 {
                now.addTimeInterval(tick == 125 ? 903 : tick % 27 == 0 ? 3.5 : 1)
                if tick % 23 == 0 {
                    for dash in [fast,full,ranking,live] { dash.traffic.interrupt() }
                }
                if tick % 13 == 1 {
                    for dash in [fast,full,live] {
                        dash.search = ["even","Browser","absent",""][tick / 13 % 4]
                        dash.sortBy = sorts[tick / 13 % sorts.count]
                        dash.displayRates = tick / 13 % 3 != 0
                        dash.descending = tick / 13 % 2 == 0
                    }
                }
                let before = fast.rows
                let saved = Array(before)
                var changes = [String:[Int64]]()
                let active = [0,1,1,2,12,32,64,0,0][tick % 9]
                for k in 0..<active {
                    let i = (61+k*5) % rows.count
                    let delta = Transfer(down:Double(k%2+1),up:Double(k%3))
                    rows[i].bytes = tick % 17 == 0 ? .zero : rows[i].bytes + delta
                    changes[rows[i].id] = [Int64(rows[i].bytes.down),Int64(rows[i].bytes.up)]
                    totals = totals + delta
                }
                if tick % 31 == 0 { totals = .zero }
                if tick % 7 == 0 { totals = totals + Transfer(down:20,up:3) }
                let patch = LiveSample.Changes(connections:[],changes:changes,removed:[],count:rows.count,
                                               uploadTotal:totals.up,downloadTotal:totals.down)
                let update = try patch.update(fast.traffic.current,recent:fast.traffic.moving ?? [],directTags:nil,at:now)
                fast.receive(update)
                ranking.receive(update)
                live.receive(update)
                full.receive(Frame(time:now,totals:totals,rows:rows))
                let transferring = full.rows.filter { ($0.rate?.total ?? 0) > 0 }
                precondition(Array(live.rows) == transferring && live.rows.measured == transferring.count)
                let bytes = transferring.reduce(Transfer.zero) { $0 + (live.displayRates ? $1.rate! : $1.bytes) }
                precondition(live.rows.subtotal == bytes)
                if tick % 11 != 0 {
                    for mode in [Dashboard.ChartMode.both,.up,.down] {
                        ranking.chartMode = mode
                        let reference = AppTraffic.rank(full.traffic.current,down:ranking.rankingDown)
                        precondition(ranking.applications == reference)
                    }
                }
                precondition(Array(before) == saved)
                precondition(fast.traffic.current == full.traffic.current && fast.traffic.recent == full.traffic.recent)
                precondition(fast.traffic.samples == full.traffic.samples && fast.traffic.totals == full.traffic.totals)
                precondition(Array(fast.rows) == Array(full.rows) && fast.rows.identified == full.rows.identified)
                precondition(fast.rows.subtotal == full.rows.subtotal && fast.rows.measured == full.rows.measured)
                let a = fast.buckets, b = full.buckets
                precondition(a.count == b.count && zip(a,b).allSatisfy {
                    $0.name == $1.name && $0.exits == $1.exits && $0.bytes == $1.bytes && $0.count == $1.count
                })
            }
            precondition(fast.traffic.recent.isEmpty)
        }
        print("300 counter updates matched full frames for rates, replay, resets, exit groups and filtered table OK")
        print("app rankings match full scans with attribution, skipped draws, resets and direction changes OK")
        print("transferring filter matches full scans, search, sorting, totals, stop and resume OK")
    }
    // Compare the live path with the original decoder, including rejection.
    @discardableResult
    static func compareSnapshot(_ bytes:Data,tags:Set<String>? = nil) -> Frame? {
        let decoder = JSONDecoder()
        decoder.userInfo[ConnectionSnapshot.tagsKey] = tags
        let reference = try? decoder.decode(ConnectionSnapshot.self,from:bytes)
        let actual = try? Frame(bytes:bytes,directTags:tags)
        precondition((reference == nil) == (actual == nil))
        if let reference, let actual {
            precondition(actual.lookup == nil && actual.rows == reference.connections)
            precondition(actual.totals == Transfer(down:reference.downloadTotal,up:reference.uploadTotal))
        }
        return actual
    }

    static func coreSnapshots() {
        let row = #"{"chains":["直连","开发工具"],"download":108,"id":"alpha","metadata":{"destinationIP":"2001:db8::1","destinationPort":"443","dnsMode":"normal","host":"app.example.org","network":"tcp","processPath":"/Applications/Test.app/Contents/MacOS/Test","sourceIP":"127.0.0.1","sourcePort":"1234","type":"mixed/mixed-in"},"rule":"domain_suffix=example.org =\u003e route(直连)","rulePayload":"","start":"2026-12-23T04:00:00Z","upload":15}"#
        func sample(_ rows:String) -> String {
            #"{"connections":["# + rows + #"],"downloadTotal":108,"memory":1000,"uploadTotal":15}"# + "\n"
        }
        let changed = row.replacingOccurrences(of:"直连",with:"Proxy 🏳️‍🌈")
            .replacingOccurrences(of:"app.example.org",with:"download.example.org")
            .replacingOccurrences(of:"Test.app",with:"Other.app")
            .replacingOccurrences(of:"domain_suffix",with:"domain_keyword")
        let tags:Set<String> = ["直连"]
        let tun = row.replacingOccurrences(of:"mixed/mixed-in",with:"tun/tun-in")
        let other = row.replacingOccurrences(of:"alpha",with:"beta")
        for body in ["",row,changed,row + "," + changed,changed + "," + row,
                     row + "," + row.replacingOccurrences(of:"=\\u003e",with:"=\\u003e\\u003e"),
                     row + "," + row.replacingOccurrences(of:"domain_suffix=example.org",with:"domain_suffix=example.com"),
                     row + "," + other,tun,tun + "," + other,
                     tun.replacingOccurrences(of:"1234",with:"65536"),
                     row.replacingOccurrences(of:"1234",with:"invalid"),
                     row.replacingOccurrences(of:"127.0.0.1",with:"127.0.0.2"),
                     row.replacingOccurrences(of:"108",with:"0"),
                     row.replacingOccurrences(of:"alpha",with:"")] {
            let data = Data(sample(body).utf8)
            let live = CoreSnapshot.decode(data,directTags:tags)
            precondition(live != nil)
            let actual = compareSnapshot(data,tags:tags)
            precondition(actual?.rows == live?.rows)
            let identified = try? Frame(bytes:data,directTags:tags,lookupPort:17897)
            precondition(identified?.lookup != nil && identified?.rows == live?.rows)
            let decoder = JSONDecoder()
            decoder.userInfo[ConnectionSnapshot.tagsKey] = tags
            decoder.userInfo[ConnectionSnapshot.lookupKey] = 17897
            let reference = try! decoder.decode(ConnectionSnapshot.self,from:data).lookup!.targets
            let compact = CoreSnapshot.decode(data,directTags:tags,lookupPort:17897)!.lookup!.targets
            precondition(reference.mapValues(\.id) == compact.mapValues(\.id))
            precondition(reference.mapValues(\.start) == compact.mapValues(\.start))
        }
        let source = sample(row)
        for (key,value) in [
            (#""443""#,"443"), (#""443""#,"null"), (#""chains":["#,#""extra":[{"other":["}"]}],"chains":["#),
            ("app.example.org",#"a\u003cb\u0026c"#), ("app.example.org",#"quoted\"name\\line\n"#),
            (#""download":108"#,#""download":-1"#), (#""memory":1000,"#,""),
            (#""upload":15"#,#""upload":1.5e2"#), (#""upload":15"#,#""upload":9007199254740993"#),
            (#""rulePayload":"""#,#""rulePayload":"另一个条件""#),
            (#""network":"tcp""#,#""network":"tcp","process":"Safari""#),
            (#""id":"alpha","#,""), (#""connections":["#,#""connections": ["#)
        ] {
            let data = Data(source.replacingOccurrences(of:key,with:value).utf8)
            precondition(CoreSnapshot.decode(data,directTags:tags) == nil)
            precondition(compareSnapshot(data,tags:tags) != nil)
        }
        let bad = row.replacingOccurrences(of:#""upload":15"#,with:#""upload":false"#)
        precondition(compareSnapshot(Data(sample(row + "," + bad + "," + row).utf8)) == nil)
        let data = Data(source.utf8)
        for n in 0..<(data.count-1) {
            let truncated = data.prefix(n)
            precondition(CoreSnapshot.decode(truncated,directTags:nil) == nil)
            compareSnapshot(truncated)
        }
        for i in data.indices {
            var mutated = data
            mutated[i] = [0,34,48,93,92,255][i%6]
            if CoreSnapshot.decode(mutated,directTags:nil) != nil { compareSnapshot(mutated) }
        }
        precondition(compareSnapshot(data + Data("junk".utf8)) == nil)
        print("core rows, order, metadata changes, Unicode, counters, schema fallback and truncation agree with JSONDecoder")
    }
}
