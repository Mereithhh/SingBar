import Foundation
import Darwin
import SystemConfiguration

@main enum TunnelService {
    private static let base = "/Library/PrivilegedHelperTools/com.mereith.SingBar"
    static func main() {
        guard geteuid() == 0, let arg = CommandLine.arguments.last,
              let uid = UInt32(arg), uid >= 501 else { exit(1) }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--await-socket" {
            exit(waitForSocket(uid) ? 0 : 1)
        }
        guard CommandLine.arguments.count == 2 else { exit(1) }
        umask(0o077)
        let peer = accept_owner(uid)
        guard peer >= 0 else { exit(1) }
        defer { close(peer) }
        do { try serve(peer) } catch { return } // Never log paths, tokens or configuration.
    }
    // launchctl bootstrap returns before launchd has finished creating its socket.
    private static func waitForSocket(_ uid: UInt32) -> Bool {
        let path = "/var/run/com.mereith.SingBar.tun.sock"
        let directory = (path as NSString).deletingLastPathComponent
        let fd = open(directory,O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        let changed = DispatchSemaphore(value:0)
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.attrib],queue:.global())
        src.setEventHandler { changed.signal() }
        src.setCancelHandler { close(fd) }
        src.resume()
        defer { src.cancel() }
        let deadline = DispatchTime.now() + .seconds(8)
        repeat {
            if let attrs = try? FileManager.default.attributesOfItem(atPath:path),
               attrs[.type] as? FileAttributeType == .typeSocket,
               attrs[.ownerAccountID] as? UInt32 == uid,
               attrs[.posixPermissions] as? Int == 0o600 { return true }
        } while changed.wait(timeout:deadline) == .success && DispatchTime.now() < deadline
        return false
    }
    private static func receive(_ count: Int, _ peer: Int32) throws -> Data {
        var data = Data(count:count)
        try data.withUnsafeMutableBytes { buf in
            var pos = 0
            while pos < count {
                let n = Darwin.read(peer,buf.baseAddress!.advanced(by:pos),count-pos)
                if n < 0 && errno == EINTR { continue }
                try TunnelMessage.check(n>0)
                pos += n
            }
        }
        return data
    }
    private static func stage(_ peer: Int32, in dir: URL) throws -> (short:Bool,system:Bool,zones:[String]) {
        let header = try receive(4,peer).reduce(0) { $0 * 256 + Int($1) }
        let (count,system) = try TunnelMessage.decodeLength(header)
        let message = try JSONDecoder().decode(TunnelMessage.self,from:receive(count,peer))
        let config = try message.validated(system:system,prepareForRun:true)
        try config.write(to:dir.appendingPathComponent("config.json"),options:.withoutOverwriting)
        for (name,data) in message.rules {
            try data.write(to:dir.appendingPathComponent(name),options:.withoutOverwriting)
        }
        let zones = system ? [] : SplitDNS.zones(try JSONSerialization.jsonObject(with:config) as? TunnelMessage.Object ?? [:])
        return (message.shortTest,system,zones)
    }
    private static func serve(_ peer: Int32) throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath:base).appendingPathComponent("session")
        // A previous power loss can leave a private snapshot behind.
        if fm.fileExists(atPath:dir.path) { try fm.removeItem(at:dir) }
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:dir) }
        let (short,system,zones) = try stage(peer,in:dir)
        let ready = try receive(1,peer)
        try TunnelMessage.check(ready == Data([1]))
        let core = Process()
        core.currentDirectoryURL = dir
        core.executableURL = URL(fileURLWithPath:base+"/SingBarCore")
        core.arguments = ["run","-c","config.json"]
        core.standardInput = FileHandle.nullDevice
        core.standardOutput = FileHandle.nullDevice
        core.standardError = FileHandle.nullDevice
        core.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","HOME":"/var/empty"]
        try core.run()
        signal(SIGTERM,SIG_IGN)
        var ack: UInt8 = 1
        signal(SIGPIPE,SIG_IGN)
        if Darwin.write(peer,&ack,1) == 1 {
            if system {
                // The client checks the authenticated controller and performs
                // a SOCKS handshake before granting this final activation.
                if (try? receive(1,peer)) == Data([2]), core.isRunning, let proxy = SystemProxy.activate() {
                    withExtendedLifetime(proxy) {
                        _ = watch_tunnel(peer,core.processIdentifier,short ? 1 : 0)
                    }
                }
            } else {
                let dns = SplitDNS.activate(zones)
                withExtendedLifetime(dns) {
                    _ = watch_tunnel(peer,core.processIdentifier,short ? 1 : 0)
                }
            }
        }
        if core.isRunning {
            core.terminate()
            DispatchQueue.global().asyncAfter(deadline:.now()+4) {
                if core.isRunning { kill(core.processIdentifier,SIGKILL) }
            }
        }
        core.waitUntilExit()
    }
}
