import Foundation
import Security

// Use an independent Chrome process. A window in the default profile would
// inherit the proxy settings of the already-running browser.
struct GuestChrome {
    static var installed:URL? {
        let fm = FileManager.default
        for directory in [URL(fileURLWithPath:"/Applications"),
                          fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] {
            let binary = directory.appendingPathComponent("Google Chrome.app/Contents/MacOS/Google Chrome")
            if fm.isExecutableFile(atPath:binary.path) { return binary }
        }
        return nil
    }
    static var managed:Bool {
        // Mandatory Chrome policy can override command-line settings. Do not
        // open a window if macOS already declares a conflicting policy.
        let domain = "com.google.Chrome" as CFString
        let keys = ["UserDataDir","ProxySettings","ProxyMode","ProxyServer","ProxyPacUrl","ProxyBypassList"]
        if keys.contains(where:{ CFPreferencesAppValueIsForced($0 as CFString,domain) }) { return true }
        let incognito = "IncognitoModeAvailability" as CFString
        return CFPreferencesAppValueIsForced(incognito,domain) &&
            CFPreferencesGetAppIntegerValue(incognito,domain,nil) == 1
    }
    static func signedByGoogle(_ binary:URL) -> Bool {
        var code:SecStaticCode?, requirement:SecRequirement?
        let rule = #"anchor apple generic and identifier "com.google.Chrome" and certificate leaf[subject.OU] = "EQHXZ8M8AV""#
        guard SecStaticCodeCreateWithPath(binary as CFURL,[],&code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString,[],&requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSDoNotValidateResources),requirement) == errSecSuccess
    }

    let profile:URL
    let port:UInt16
    init(port:Int,temporary:URL = FileManager.default.temporaryDirectory) throws {
        guard let number = UInt16(exactly:port), number > 0 else { throw CocoaError(.coderInvalidValue) }
        self.port = number
        let root = temporary.appendingPathComponent("com.mereith.SingBar.browser",isDirectory:true)
        let fm = FileManager.default
        if !fm.fileExists(atPath:root.path) {
            try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        let stat = try fm.attributesOfItem(atPath:root.path)
        guard stat[.type] as? FileAttributeType == .typeDirectory, stat[.ownerAccountID] as? UInt32 == getuid(),
              stat[.posixPermissions] as? Int == 0o700 else { throw CocoaError(.fileWriteNoPermission) }
        // A system shutdown or an app crash can outlive the termination handler.
        // Only reap our marked profiles once their Chrome process is gone.
        for folder in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) {
            guard UUID(uuidString:folder.lastPathComponent) != nil,
                  let info = try? folder.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
                  info.isDirectory == true, info.isSymbolicLink != true,
                  let value = try? String(contentsOf:folder.appendingPathComponent(".singbar-pid"),encoding:.utf8),
                  let pid = pid_t(value), pid > 1, kill(pid,0) < 0, errno == ESRCH else { continue }
            try? fm.removeItem(at:folder)
        }
        profile = root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:profile,withIntermediateDirectories:false,
                                               attributes:[.posixPermissions:0o700])
    }
    func mark(_ pid:pid_t) {
        try? Data(String(pid).utf8).write(to:profile.appendingPathComponent(".singbar-pid"),options:.withoutOverwriting)
    }
    func clean() {
        try? FileManager.default.removeItem(at:profile)
    }
    func process(_ binary:URL) -> Process {
        let process = Process()
        process.executableURL = binary
        process.currentDirectoryURL = profile
        process.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin",
                               "HOME":NSHomeDirectory(), "TMPDIR":NSTemporaryDirectory()]
        process.arguments = [
            "--user-data-dir=\(profile.path)", "--incognito", "--no-first-run", "--no-default-browser-check",
            "--disable-background-mode", "--proxy-server=http://127.0.0.1:\(port)", "--new-window", "about:blank"
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }
}
