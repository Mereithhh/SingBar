import Foundation
import Darwin

// Match only complete, connected sockets. The mixed inbound's peer is the
// local proxy, whereas TUN preserves the original destination on the socket.
struct SocketKey: Hashable {
    let network: String
    let source: String
    let sourcePort: UInt16
    let target: String
    let targetPort: UInt16

    init?(network:String, source:String, sourcePort:UInt16, target:String, targetPort:UInt16) {
        guard network == "TCP" || network == "UDP", sourcePort > 0, targetPort > 0,
              !source.isEmpty, !target.isEmpty else { return nil }
        self.network = network
        self.source = source
        self.sourcePort = sourcePort
        self.target = target
        self.targetPort = targetPort
    }

    init?(metadata meta:JSON,proxyPort:Int) {
        func port(_ key:String) -> UInt16 {
            if let text = meta[key] as? String { return UInt16(text) ?? 0 }
            if let number = meta[key] as? Int { return UInt16(exactly:number) ?? 0 }
            return 0
        }
        let kind = (meta["type"] as? String ?? "").prefix { $0 != "/" }
        let transport = (meta["network"] as? String ?? "").uppercased()
        let local = meta["sourceIP"] as? String ?? ""
        if kind == "tun" {
            self.init(network:transport,source:local,sourcePort:port("sourcePort"),
                      target:meta["destinationIP"] as? String ?? "",targetPort:port("destinationPort"))
        } else if local == "127.0.0.1", transport == "TCP", ["mixed","http","socks"].contains(kind) {
            self.init(network:transport,source:local,sourcePort:port("sourcePort"),
                      target:local,targetPort:UInt16(exactly:proxyPort) ?? 0)
        } else { return nil }
    }

    init?(socket:socket_info) {
        let proto: String
        let info: in_sockinfo
        if socket.soi_kind == SOCKINFO_TCP, socket.soi_proto.pri_tcp.tcpsi_state == TSI_S_ESTABLISHED {
            proto = "TCP"; info = socket.soi_proto.pri_tcp.tcpsi_ini
        } else if socket.soi_kind == SOCKINFO_IN, socket.soi_protocol == IPPROTO_UDP {
            proto = "UDP"; info = socket.soi_proto.pri_in
        } else { return nil }
        let v4 = info.insi_vflag & UInt8(INI_IPV4) != 0
        guard v4 || info.insi_vflag & UInt8(INI_IPV6) != 0 else { return nil }
        func address<T>(_ value:T) -> String {
            var storage = value
            var text = [CChar](repeating:0,count:Int(INET6_ADDRSTRLEN))
            return withUnsafeBytes(of:&storage) { bytes in
                guard inet_ntop(v4 ? AF_INET : AF_INET6,bytes.baseAddress,&text,socklen_t(text.count)) != nil else { return "" }
                return String(cString:text)
            }
        }
        self.init(network:proto,
            source:v4 ? address(info.insi_laddr.ina_46.i46a_addr4) : address(info.insi_laddr.ina_6),
            sourcePort:UInt16(bigEndian:UInt16(truncatingIfNeeded:info.insi_lport)),
            target:v4 ? address(info.insi_faddr.ina_46.i46a_addr4) : address(info.insi_faddr.ina_6),
            targetPort:UInt16(bigEndian:UInt16(truncatingIfNeeded:info.insi_fport)))
    }
}

struct AppMatch {
    let name: String
    let start: String
}

enum AppLookup {
    // Source addresses are decoded only for a requested attribution snapshot.
    // Reuse the controller response. No extra HTTP call or socket history.
    static func identify(_ data:Data,missing:Set<String>,proxyPort:Int) async -> [String:AppMatch] {
        guard !Task.isCancelled, !missing.isEmpty,
              let frame = try? JSONSerialization.jsonObject(with:data) as? JSON,
              let entries = frame["connections"] as? [JSON] else { return [:] }
        var targets = [SocketKey:(id:String,start:String)]()
        for item in entries {
            guard let id = item["id"] as? String, !id.isEmpty,
                  let meta = item["metadata"] as? JSON,
                  let key = SocketKey(metadata:meta,proxyPort:proxyPort) else { continue }
            // Duplicate tuples can occur while a port is being reused.
            let unique = targets[key] == nil && missing.contains(id)
            targets[key] = (unique ? id : "",item["start"] as? String ?? "")
        }
        let names = resolve(Set(targets.compactMap { $0.value.id.isEmpty ? nil : $0.key }))
        var matches = [String:AppMatch]()
        for (socket,name) in names {
            if let hit = targets[socket], !hit.id.isEmpty { matches[hit.id] = AppMatch(name:name,start:hit.start) }
        }
        return matches
    }
    // One on-demand pass, restricted to our own account. Retain only names for
    // the requested tuples. A socket shared by multiple processes is ambiguous.
    static func resolve(_ requested:Set<SocketKey>) -> [SocketKey:String] {
        guard !requested.isEmpty else { return [:] }
        let uid = getuid()
        let capacity = proc_listpids(UInt32(PROC_UID_ONLY),uid,nil,0)
        guard capacity > 0 && capacity < 4_194_304 else { return [:] }
        var ids = [pid_t](repeating:0,count:Int(capacity)/MemoryLayout<pid_t>.stride+32)
        let bytes = ids.withUnsafeMutableBytes { proc_listpids(UInt32(PROC_UID_ONLY),uid,$0.baseAddress,Int32($0.count)) }
        guard bytes > 0 && bytes < ids.count*MemoryLayout<pid_t>.stride else { return [:] }
        var candidates = [SocketKey:pid_t]()
        var handles = [proc_fdinfo](repeating:proc_fdinfo(),count:128)
        var socket = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.stride)
        for pid in ids.prefix(Int(bytes)/MemoryLayout<pid_t>.stride) where pid > 0 {
            if Task.isCancelled { return [:] }
            var used = Int32(0)
            repeat {
                used = handles.withUnsafeMutableBytes { proc_pidinfo(pid,PROC_PIDLISTFDS,0,$0.baseAddress,Int32($0.count)) }
                if used < (handles.count-1)*MemoryLayout<proc_fdinfo>.stride { break }
                guard handles.count < 65536 else { return [:] }
                handles = .init(repeating:proc_fdinfo(),count:handles.count*2)
            } while true
            guard used > 0 else { continue }
            for fd in handles.prefix(Int(used)/MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
                guard proc_pidfdinfo(pid,fd.proc_fd,PROC_PIDFDSOCKETINFO,&socket,size) == size,
                      let key = SocketKey(socket:socket.psi), requested.contains(key) else { continue }
                candidates[key] = (candidates[key] ?? pid) == pid ? pid : 0
            }
        }
        var names = [pid_t:String]()
        return candidates.compactMapValues { pid in
            guard pid > 0 else { return nil }
            if let name = names[pid] { return name }
            var buf = [CChar](repeating:0,count:Int(MAXPATHLEN)*4)
            guard proc_pidpath(pid,&buf,UInt32(buf.count)) > 0 else { return nil }
            let path = String(cString:buf)
            let outer = path.components(separatedBy:".app/").first ?? path
            let name = (outer as NSString).lastPathComponent
            guard !name.isEmpty else { return nil }
            names[pid] = name
            return name
        }
    }
}
