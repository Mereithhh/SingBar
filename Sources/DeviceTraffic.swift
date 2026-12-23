import Darwin
import Foundation

// Interface totals only. No packet capture, socket enumeration or helper.
// if_data on getifaddrs uses 32-bit byte counters on macOS.
struct DeviceTraffic {
    struct Port: Identifiable, Equatable {
        let id: String
        let rate: Transfer
    }
    private var previous = [String:Transfer]()
    private(set) var names = [String]()
    static func read() throws -> [String:Transfer] {
        var mib:[Int32] = [CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0]
        var size = 0
        let failure = Failure("暂时无法读取本机网卡，正在重试")
        guard sysctl(&mib,6,nil,&size,nil,0) == 0, size > 0 else { throw failure }
        var bytes = Data(count:size+4096)
        size = bytes.count
        return try bytes.withUnsafeMutableBytes { (buffer:UnsafeMutableRawBufferPointer) in
            guard sysctl(&mib,6,buffer.baseAddress,&size,nil,0) == 0, size <= buffer.count else { throw failure }
            var values = [String:Transfer]()
            var offset = 0
            var name = [CChar](repeating:0,count:Int(IFNAMSIZ))
            while offset+4 <= size {
                let length = Int(buffer.loadUnaligned(fromByteOffset:offset,as:UInt16.self))
                guard length >= 4, length <= size-offset else { throw failure }
                defer { offset += length }
                guard buffer[offset+3] == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size else { continue }
                let info = buffer.loadUnaligned(fromByteOffset:offset,as:if_msghdr2.self)
                guard info.ifm_flags & IFF_UP != 0, info.ifm_flags & IFF_RUNNING != 0,
                      if_indextoname(UInt32(info.ifm_index),&name) != nil else { continue }
                let key = String(cString:name)
                // Omit tunnels, bridges, peer-to-peer and loopback to avoid counting traffic twice.
                guard key.hasPrefix("en"), key.count > 2, key.dropFirst(2).allSatisfy(\.isNumber) else { continue }
                let stats = info.ifm_data
                guard stats.ifi_ibytes > 0 || stats.ifi_obytes > 0 else { continue }
                values[key] = .init(down:Double(stats.ifi_ibytes),up:Double(stats.ifi_obytes))
            }
            return values
        }
    }
    mutating func measure(_ next:[String:Transfer],elapsed:TimeInterval) -> (Transfer,[Port])? {
        defer { previous = next }
        names = next.keys.sorted()
        guard elapsed > 0, elapsed < 3.5 else { return nil }
        var delta = Transfer.zero
        var ports = [Port]()
        for key in names {
            guard let before = previous[key], let now = next[key],
                  now.down >= before.down, now.up >= before.up else { continue }
            let bytes = now - before
            delta = delta + bytes
            ports.append(Port(id:key,rate:bytes/elapsed))
        }
        return ports.isEmpty ? nil : (delta,ports)
    }
}
