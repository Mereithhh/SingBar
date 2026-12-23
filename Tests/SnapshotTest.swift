import Foundation

extension ReplayTest {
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
