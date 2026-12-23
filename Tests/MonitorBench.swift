import AppKit
import SwiftUI

// Deterministic snapshots. No connection, user profile or browsing data is read.
@main @MainActor struct MonitorBench {
    static func make(_ count: Int) throws -> Data {
        var data = [JSON]()
        for i in 0..<count {
            let meta: JSON = ["host":"h\(i).example.org","sourceIP":"192.0.2.20","sourcePort":String(10000+i),
                             "destinationIP":"198.51.100.1","destinationPort":"443","processPath":"",
                             "type":"tun","network":"tcp","dnsMode":"normal"]
            let row: JSON = ["id":String(format:"f16ce110-77da-401c-bbe1-%012d",i),"metadata":meta,
                             "rule":"domain_suffix=example.org","rulePayload":"","start":"2026-12-23T03:00:00.331+08:00",
                             "chains":i%3 == 0 ? ["DIRECT"] : ["Exit \(i%7)","Group \(i%2)"],
                             "upload":(i*2459)%4093,"download":(i*1237)%28601]
            data.append(row)
        }
        return try JSONSerialization.data(withJSONObject:["connections":data,"downloadTotal":778833,"uploadTotal":333])
    }
    static func decode(_ bytes:Data) throws -> Frame {
#if REFERENCE
        return try Frame(JSONSerialization.jsonObject(with:bytes) as! JSON)
#else
        return try Frame(bytes:bytes)
#endif
    }
    static func summary(_ dash:Dashboard) -> [Connection] {
#if LIVE
        return dash.contributors.map(\.row)
#elseif REFERENCE
        return Array(dash.rows.prefix(24))
#else
        return dash.overviewRows
#endif
    }
    static func median(_ repetitions:Int, _ task:() throws -> Int) rethrows -> String {
        var samples = [Double]()
        var check = 0
        for i in 0...(repetitions+2) {
            let start = DispatchTime.now().uptimeNanoseconds
            check &+= try autoreleasepool(invoking:task)
            if i>2 { samples.append(Double(DispatchTime.now().uptimeNanoseconds-start)/1000) }
        }
        precondition(check > 0)
        return String(format:"%.1f",samples.sorted()[samples.count/2])
    }
    static func main() async throws {
        for size in [50,1000,5000] {
            let dash = Dashboard()
            let bytes = try make(size)
            let repeats = max(12, min(200, 30000 / size))
            let parse = try median(repeats) {
                let f = try decode(bytes)
                return f.rows.count + f.rows[0].host.count
            }
            let frame = try decode(bytes)
            dash.traffic.append(frame)
            let sort = median(repeats) {
                let top = summary(dash)
                return 1 + top.count + Int(top.first?.bytes.total ?? 0)
            }
            let bucket = median(repeats) { dash.traffic.breakdown.count }
            let complete = try median(repeats) {
                dash.traffic.append(try decode(bytes))
                let top = summary(dash)
                return dash.traffic.breakdown.count + top.count + Int(top.first?.bytes.total ?? 0)
            }
#if LIVE
            precondition(summary(dash).isEmpty) // all byte counts were unchanged
            let label = "live"
#else
            for key in [Dashboard.SortKey.total,.host,.route,.up,.down,.start] {
                dash.sortBy = key
                for d in [true,false] {
                    dash.descending = d
                    precondition(summary(dash) == Array(dash.rows.prefix(24)))
                }
            }
            let label = "top24"
#endif
            print("n=\(size) bytes=\(bytes.count) median_us parse=\(parse) \(label)=\(sort) exits=\(bucket) end_to_end=\(complete)")
        }
    }
}
