import Foundation
import CryptoKit
import Darwin

enum Tunnel {
    static let label = "com.mereith.SingBar.tun"
    static let directory = "/Library/PrivilegedHelperTools/com.mereith.SingBar"
    static let plist = "/Library/LaunchDaemons/" + label + ".plist"
    static let endpoint = "/var/run/" + label + ".sock"
    static let service = directory + "/SingTunnel"
    // Keep the legacy owner format readable by 1.17 during a rolling
    // upgrade. Proxy capability needs a separate root-owned marker.
    static let revision = "2"
    static var installed: Bool { installedRevision != nil }
    // Older helpers keep serving full snapshots. Switching to the new
    // monitoring engine is optional and never prompts on a reconnect.
    static var currentEngine: Bool {
        FileManager.default.isExecutableFile(atPath:directory + "/SingBarCore")
    }
    static var supportsSystemProxy:Bool { supports("proxy-v1") }
    static var supportsLiveNames:Bool { supports("names-v1") }
    private static func supports(_ capability:String) -> Bool {
        guard installedRevision == revision,
              let attr = try? FileManager.default.attributesOfItem(atPath:directory + "/" + capability),
              attr[.ownerAccountID] as? Int == 0, attr[.type] as? FileAttributeType == .typeRegular else { return false }
        return true
    }
    private static var installedRevision: String? {
        guard let attr = try? FileManager.default.attributesOfItem(atPath:directory),
              attr[.ownerAccountID] as? Int == 0, attr[.type] as? FileAttributeType == .typeDirectory,
              let text = try? String(contentsOfFile:directory + "/owner",encoding:.utf8)
        else { return nil }
        guard FileManager.default.isExecutableFile(atPath:service) else { return nil }
        return ["1",revision].first { text == "\(getuid())-\($0)" }
    }
    static var available: Bool {
        guard installed, let attr = try? FileManager.default.attributesOfItem(atPath:endpoint) else { return false }
        return attr[.type] as? FileAttributeType == .typeSocket && attr[.ownerAccountID] as? UInt32 == getuid()
    }
    static func job(uid: uid_t) throws -> Data {
        let job: JSON = [
            "Label":label,"ProgramArguments":[service,String(uid)],
            "UserName":"root","GroupName":"wheel","ProcessType":"Interactive",
            "RunAtLoad":false,"KeepAlive":false,"ThrottleInterval":1,"ExitTimeOut":6,
            "Sockets":["Control":["SockPathName":endpoint,"SockPathOwner":Int(uid),
                                  "SockPathMode":384,"SockType":"stream"] as JSON]
        ]
        return try PropertyListSerialization.data(fromPropertyList:job,format:.xml,options:0)
    }
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of:"'",with:"'\\''") + "'" }
    // No config, credentials or user-specified command is accepted by the installed job.
    static func command(store: Store, uninstall: Bool) throws -> String {
        let uid = getuid()
        try require(uid >= 501,"请在当前 Mac 用户账户下操作")
        var lines = ["set -eu","umask 022","d=\(directory)","job=\(plist)","label=\(label)",
            #"if [ -e "$d" ]; then [ ! -L "$d" ] && [ "$(/usr/bin/stat -f %u "$d")" = 0 ] && [ -f "$d/owner" ] || exit 3; fi"#,
            "if [ -f \"$d/owner\" ]; then [ \"$(/usr/bin/cut -d- -f1 \"$d/owner\")\" = '\(uid)' ] || exit 4; fi",
            #"if [ -e "$job" ]; then [ ! -L "$job" ] && [ -f "$d/owner" ] || exit 3; fi"#]
        if uninstall {
            lines += [#"if /bin/launchctl print "system/$label" >/dev/null 2>&1; then /bin/launchctl bootout "system/$label"; fi"#,
                      #"/bin/rm -f "$job""#, #"/bin/rm -rf "$d""#]
        } else {
            let agent = store.bin.appendingPathComponent("Helpers/SingTunnel")
            lines += [#"stage=$(/usr/bin/mktemp -d /Library/PrivilegedHelperTools/.SingBar.XXXXXXXX)"#,
                      "backing=0; committed=0; started=0; wasLoaded=0",
                      #"cleanup() {"#,
                      #"  rc=$?; trap - EXIT; set +e"#,
                      #"  if [ "$backing" = 1 ] && [ "$committed" = 0 ]; then"#,
                      #"    if [ "$started" = 1 ]; then /bin/launchctl bootout "system/$label" >/dev/null 2>&1; fi"#,
                      #"    if [ ! -d "$stage/new" ]; then /bin/rm -rf "$d"; /bin/rm -f "$job"; fi"#,
                      #"    if [ -d "$stage/old" ]; then /bin/mv "$stage/old" "$d" || exit 7; fi"#,
                      #"    if [ -f "$stage/old.plist" ]; then /bin/mv "$stage/old.plist" "$job" || exit 7; fi"#,
                      #"    if [ "$wasLoaded" = 1 ] && [ -f "$job" ]; then /bin/launchctl bootstrap system "$job"; fi"#,
                      #"  fi"#,
                      #"  /bin/rm -rf "$stage"; exit "$rc""#,
                      #"}"#,
                      #"trap cleanup EXIT"#,
                      #"/bin/mkdir "$stage/new""#]
            for file in [agent,store.core] {
                let hash = SHA256.hash(data:try Data(contentsOf:file,options:.mappedIfSafe)).map {String(format:"%02x",$0)}.joined()
                let target = "\"$stage/new/\(file.lastPathComponent)\""
                lines += ["(/bin/cp -c \(quote(file.path)) \(target) 2>/dev/null || /bin/cp \(quote(file.path)) \(target))",
                          "[ \"$(/usr/bin/shasum -a 256 \(target) | /usr/bin/cut -c1-64)\" = '\(hash)' ]",
                          "/usr/sbin/chown root:wheel \(target)", "/bin/chmod 755 \(target)"]
            }
            let b64 = try job(uid:uid).base64EncodedString()
            lines += ["printf %s '\(uid)-\(revision)' > \"$stage/new/owner\"",
                      #": > "$stage/new/proxy-v1""#,
                      #": > "$stage/new/names-v1""#,
                      "printf %s '\(b64)' | /usr/bin/base64 -D > \"$stage/job.plist\"",
                      #"/usr/bin/plutil -lint "$stage/job.plist" >/dev/null"#,
                      #"if /bin/launchctl print "system/$label" >/dev/null 2>&1; then /bin/launchctl bootout "system/$label"; wasLoaded=1; fi"#,
                      "backing=1",
                      #"if [ -d "$d" ]; then /bin/mv "$d" "$stage/old"; fi"#,
                      #"if [ -f "$job" ]; then /bin/mv "$job" "$stage/old.plist"; fi"#,
                      #"/bin/mv "$stage/new" "$d""#,
                      #"/usr/bin/install -o root -g wheel -m 644 "$stage/job.plist" "$job""#,
                      #"/bin/launchctl bootstrap system "$job""#,
                      "started=1",
                      "\(service) --await-socket \(uid)",
                      "[ \"$(/usr/bin/stat -f %u \(endpoint))\" = '\(uid)' ]",
                      "committed=1"]
        }
        return "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/sh -c " + quote(lines.joined(separator:"\n"))
    }
    static func script(_ command: String, remove: Bool) -> Data {
        let escaped = command.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
            .replacingOccurrences(of:"\n",with:"\\n")
        let prompt = remove ? "从此 Mac 卸载 SingBar 整机服务。" : "为当前账户安装或更新 SingBar 整机服务。选择系统代理或整机 TUN 时使用，日常连接无需重复授权。"
        return Data("do shell script \"\(escaped)\" with administrator privileges with prompt \"\(prompt)\"\n".utf8)
    }
    static func manage(store: Store, remove: Bool) async throws {
        try await Task.detached(priority:.userInitiated) {
            let input = script(try command(store:store,uninstall:remove),remove:remove)
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
            p.arguments = ["-"]; p.standardInput = pipe
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","HOME":FileManager.default.homeDirectoryForCurrentUser.path]
            try p.run()
            try pipe.fileHandleForWriting.write(contentsOf:input)
            try pipe.fileHandleForWriting.close()
            p.waitUntilExit()
            try require(p.terminationStatus == 0 && (remove ? !installed : installed),"系统授权取消或服务安装未完成")
        }.value
    }
    // Preflight can check the sanitized configuration without decoding a
    // second copy of the entire rule library from the wire format.
    typealias Packet = (payload:Data, configuration:Data)
    static func packet(directory: URL, short: Bool, system:Bool = false,prepareForRun:Bool = false) throws -> Packet {
        let files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
        var sets = [String:Data]()
        for url in files where url.pathExtension == "srs" { sets[url.lastPathComponent] = try Data(contentsOf:url) }
        let msg = TunnelMessage(config:try Data(contentsOf:directory.appendingPathComponent("config.json")),rules:sets,shortTest:short)
        let configuration = try msg.validated(system:system,prepareForRun:prepareForRun)
        let encoded = try JSONEncoder().encode(msg)
        try require(encoded.count <= TunnelMessage.maxSize,"本地规则库过大")
        return (encoded,configuration)
    }
    static func checkedPacket(directory: URL, short: Bool, system:Bool = false,prepareForRun:Bool = false) throws -> Packet {
        try require(available,"请在设置中安装或修复整机服务")
        try require(!system || supportsSystemProxy,"请先在「订阅与设置」中升级整机服务，才能使用系统代理")
        if !supportsSystemProxy, let dns = try parse(directory.appendingPathComponent("config.json"))["dns"] as? JSON,
           let servers = dns["servers"] as? [JSON], servers.contains(where:{ $0["type"] as? String == "hosts" }) {
            throw Failure("此版本的整机服务不支持内网短名。请在「订阅与设置」中升级服务，或使用仅本机端口。")
        }
        if installedRevision == "1", let obs = try parse(directory.appendingPathComponent("config.json"))["outbounds"] as? [JSON] {
            for ob in obs {
                let known = ["selector","urltest","direct","vless","shadowsocks"].contains(ob["type"] as? String ?? "")
                try require(known && ob["network"] == nil && ob["transport"] == nil &&
                    (ob["tls"] as? JSON)?["alpn"] == nil, "该协议需要在设置中升级整机服务，也可以先使用本机端口")
            }
        }
        return try packet(directory:directory,short:short,system:system,prepareForRun:prepareForRun)
    }
    static func client(directory: URL, short: Bool, system:Bool = false) throws -> FileHandle {
        let encoded = try checkedPacket(directory:directory,short:short,system:system).payload
        try Task.checkCancellation()
        let fd = socket(AF_UNIX,SOCK_STREAM,0)
        try require(fd >= 0,"无法建立本地连接")
        let fh = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var flag: Int32 = 1
        var timeout = timeval(tv_sec:8,tv_usec:0)
        try require(fcntl(fd,F_SETFD,FD_CLOEXEC) == 0 &&
            setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&flag,socklen_t(MemoryLayout<Int32>.size)) == 0 &&
            setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size)) == 0,"本地通信不可用")
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        try require(endpoint.utf8.count < MemoryLayout.size(ofValue:addr.sun_path),"套接字路径过长")
        withUnsafeMutableBytes(of:&addr.sun_path) { $0.copyBytes(from:Array(endpoint.utf8)+[0]) }
        let code = withUnsafePointer(to:&addr) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        try require(code == 0,"整机服务不可用，请在设置中修复")
        try Task.checkCancellation()
        var size = UInt32(encoded.count | (system ? TunnelMessage.proxyFlag : 0)).bigEndian
        try fh.write(contentsOf:withUnsafeBytes(of:&size) {Data($0)})
        try fh.write(contentsOf:encoded)
        // The server waits for this final byte before starting the core.
        try Task.checkCancellation()
        try fh.write(contentsOf:Data([1]))
        var ack: UInt8 = 0
        try require(setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size)) == 0 &&
                    Darwin.read(fd,&ack,1) == 1 && ack == 1,"整机服务未接受配置，请更新订阅或修复服务")
        return fh
    }
}
