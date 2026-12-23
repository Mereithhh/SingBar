import Foundation
import Darwin
import Security

extension Store {
    func acquireLock(_ name:String = "app.lock") throws -> Int32 {
        let lock = open(root.appendingPathComponent(name).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Failure("无法写入应用数据目录，请检查当前账户的文件权限。") }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            throw Failure("已有 SingBar 正在运行。请点菜单栏图标打开窗口，升级时请先退出旧版。")
        }
        return lock
    }
}

// This installer only copies the application that macOS has already launched.
// No download, privilege request, login-item change, or helper installation.
struct AppInstall:Equatable {
    static let identifier = "com.mereith.SingBar"
    static let filename = "SingBar.app"
    static let system = URL(fileURLWithPath:"/Applications",isDirectory:true)
    static let personal = Store.fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications",isDirectory:true)
    let source:URL
    let destination:URL
    let version:AppVersion
    let previous:AppVersion?
    private let folders:[URL]
    private let original:ino_t?

    static func isInstaller(_ bundle:URL) -> Bool {
        guard bundle.lastPathComponent == filename else { return false }
        let volume = try? bundle.resourceValues(forKeys:[.volumeIsReadOnlyKey,.volumeNameKey])
        return volume?.volumeIsReadOnly == true && (bundle.path.hasPrefix("/Volumes/")
            || bundle.pathComponents.contains("AppTranslocation") || volume?.volumeName == "SingBar")
    }
    private static func identity(_ item:URL) throws -> stat? {
        var info = stat()
        if lstat(item.path,&info) == 0 { return info }
        if errno == ENOENT { return nil }
        throw Failure("无法检查安装位置，请在 Finder 中查看文件权限。")
    }
    static func version(at path:URL) throws -> AppVersion {
        guard let info = try identity(path), info.st_mode & S_IFMT == S_IFDIR,
              let data = try? Data(contentsOf:path.appendingPathComponent("Contents/Info.plist")),
              let values = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              values["CFBundleIdentifier"] as? String == identifier,
              values["CFBundleExecutable"] as? String == "SingBar",
              let number = values["CFBundleShortVersionString"] as? String,
              let version = AppVersion(number) else {
            throw Failure("无法识别同名应用或版本。请在 Finder 中核对，未覆盖任何文件。")
        }
        return version
    }
    init(source:URL,system:URL = Self.system,personal:URL = Self.personal) throws {
        self.source = source
        version = try Self.version(at:source)
        folders = [system,personal]
        var found:[URL] = []
        for folder in folders {
            if let info = try Self.identity(folder) {
                try require(info.st_mode & S_IFMT == S_IFDIR,"应用程序目录不是普通文件夹，请使用 Finder 安装。")
                let app = folder.appendingPathComponent(Self.filename)
                if try Self.identity(app) != nil { found.append(app) }
            }
        }
        try require(found.count <= 1,"系统和个人「应用程序」里各有一份 SingBar。请在 Finder 中确认要保留哪一份，未改动任一副本。")
        if let app = found.first, let info = try Self.identity(app) {
            let installed = try Self.version(at:app)
            try require(installed < version,"已安装 SingBar \(installed)。请直接打开已安装的版本。")
            try require(info.st_uid == getuid(),"现有 SingBar 属于其他账户，请用 Finder 在原位置更新。")
            destination = app
            previous = installed
            original = info.st_ino
        } else {
            let parent = Store.fm.isWritableFile(atPath:system.path) ? system : personal
            destination = parent.appendingPathComponent(Self.filename)
            previous = nil
            original = nil
        }
    }
    func recheck() throws {
        let now = try AppInstall(source:source,system:folders[0],personal:folders[1])
        try require(now == self,"安装位置或原版本已改变，请重新打开安装包。")
    }
    @discardableResult private func verify(_ bundle:URL,_ expected:AppVersion) throws -> String? {
        try require(try Self.version(at:bundle) == expected,"安装包版本不匹配。")
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/codesign")
        process.arguments = ["--verify","--deep","--strict","--all-architectures",bundle.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try require(process.terminationStatus == 0,"SingBar 签名校验失败，请检查原应用并从发布页重新下载。")
        var code:SecStaticCode?
        var details:CFDictionary?
        guard SecStaticCodeCreateWithPath(bundle as CFURL,[],&code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&details) == errSecSuccess,
              let info = details as? [String:Any] else { throw Failure("无法读取应用签名。") }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // The staging directory is private, on the destination volume. Once an
    // exchange succeeds its contents are the old app, never scratch data.
    final class Staged {
        let plan:AppInstall
        let folder:URL
        var app:URL { folder.appendingPathComponent(AppInstall.filename) }
        private var removable = true
        fileprivate init(_ plan:AppInstall,_ folder:URL) { self.plan = plan; self.folder = folder }
        deinit { if removable { try? Store.fm.removeItem(at:folder) } }

        func publish(retire:(URL)throws->Void) throws -> URL? {
            try plan.recheck()
            let destination = plan.destination
            let upgrade = plan.previous != nil
            let flag = UInt32(upgrade ? RENAME_SWAP : RENAME_EXCL)
            func move(_ from:URL,_ to:URL) -> Bool { renamex_np(from.path,to.path,flag) == 0 }
            try require(move(app,destination),"无法在原位置安装，未替换原应用。请用 Finder 完成安装。")
            removable = false
            do {
                try plan.verify(destination,plan.version)
            } catch {
                guard move(destination,app) else {
                    throw Failure("安装后校验失败，未能自动恢复。请检查 \(folder.path) 和安装位置。")
                }
                removable = true
                throw Failure(upgrade ? "安装后校验失败，已恢复旧版。" : "安装后校验失败，已撤销安装。")
            }
            if upgrade {
                do { try retire(app) } catch { return app }
                guard !Store.fm.fileExists(atPath:app.path) else { return app }
            }
            removable = true
            return nil
        }
    }
    func stage() throws -> Staged {
        try recheck()
        let parent = destination.deletingLastPathComponent()
        try Store.fm.createDirectory(at:parent,withIntermediateDirectories:true)
        let folder = parent.appendingPathComponent(".SingBar-" + UUID().uuidString,isDirectory:true)
        try Store.fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let staged = Staged(self,folder)
        let team = try previous.flatMap { try verify(destination,$0) }
        try Store.fm.copyItem(at:source,to:staged.app)
        let replacement = try verify(staged.app,version)
        try require(team == nil || team == replacement,"新版与已安装应用的签名团队不同，已停止更新。")
        return staged
    }
}
