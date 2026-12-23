import Foundation

extension ReplayTest {
    static func releaseMetadata() throws {
        precondition(AppVersion("1.9.10")! < AppVersion("1.10.0")!)
        precondition(AppVersion("2.0.0")! > AppVersion("1.99.99")!)
        for invalid in ["","1.2","1..3","1.0.0-beta","1.0.-1","01.0.0","1.2.3/other","1.2.3.4"] {
            precondition(AppVersion(invalid) == nil)
        }
        let url = "https://github.com/Mereithhh/SingBar/releases/download/v1.10.0/SingBar-macOS.dmg"
        let file:JSON = ["name":"SingBar-macOS.dmg","size":120,"state":"uploaded","browser_download_url":url]
        let record:JSON = ["draft":false,"prerelease":false,"tag_name":"v1.10.0","assets":[file]]
        func decode(_ change:JSON) -> AppRelease? {
            let input = record.merging(change) { _,value in value }
            return try? AppRelease.parse(JSONSerialization.data(withJSONObject:input))
        }
        precondition(decode([:])?.download.absoluteString == url)
        for change:JSON in [["draft":true],["prerelease":true],["assets":[]],["assets":[file,file]],
                            ["tag_name":"v2.0.0"],["tag_name":"v1.10.0-rc.1"]] {
            precondition(decode(change) == nil)
        }
        for bad:JSON in [["size":0],["state":"open"],["browser_download_url":"https://example.org/a"],
                         ["name":"other.dmg"],["browser_download_url":url+"?extra=1"]] {
            precondition(decode(["assets":[file.merging(bad) { _,v in v }]]) == nil)
        }
    }

    // The app fixtures contain an inert executable and an ad hoc signature.
    // All paths (including backup and simulated trash) stay inside the sandbox.
    static func installation(_ parent:Store) throws {
        let fm = Store.fm
        let root = parent.root.appendingPathComponent("install")
        let system = root.appendingPathComponent("system"), user = root.appendingPathComponent("user")
        let source = root.appendingPathComponent("image/SingBar.app")
        let destination = user.appendingPathComponent("SingBar.app")
        let second = system.appendingPathComponent("SingBar.app")
        let backup = root.appendingPathComponent("retired.app")
        func command(_ tool:String,_ arguments:[String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath:tool)
            p.arguments = arguments
            try p.run()
            p.waitUntilExit()
            try require(p.terminationStatus == 0,"fixture creation")
        }
        try fm.createDirectory(at:system,withIntermediateDirectories:true)
        let c = root.appendingPathComponent("fixture.c")
        try write(Data("int main(void){return 0;}".utf8),c)
        let exe = root.appendingPathComponent("fixture")
        try command("/usr/bin/clang",[c.path,"-o",exe.path])
        func fixture(_ folder:URL,_ version:String) throws {
            let contents = folder.appendingPathComponent("Contents")
            let bin = contents.appendingPathComponent("MacOS")
            try fm.createDirectory(at:bin,withIntermediateDirectories:true)
            try fm.copyItem(at:exe,to:bin.appendingPathComponent("SingBar"))
            let info = ["CFBundleIdentifier":AppInstall.identifier,"CFBundleExecutable":"SingBar",
                        "CFBundlePackageType":"APPL","CFBundleShortVersionString":version]
            let plist = try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
            try write(plist,contents.appendingPathComponent("Info.plist"))
            try command("/usr/bin/codesign",["--force","--sign","-",folder.path])
        }
        func plan() throws -> AppInstall { try AppInstall(source:source,system:system,personal:user) }
        func retire(_ url:URL) throws { try fm.moveItem(at:url,to:backup) }
        try fixture(source,"1.10.0")
        precondition(!AppInstall.isInstaller(source))
        let fresh = try plan()
        precondition(fresh.previous == nil && fresh.destination.path == second.path)
        _ = try fresh.stage().publish(retire:retire)
        precondition((try? plan()) == nil && !fm.fileExists(atPath:backup.path))
        try fm.removeItem(at:second)
        try fixture(destination,"1.9.0")
        let upgrade = try plan()
        precondition(upgrade.previous == AppVersion("1.9.0") && upgrade.destination.path == destination.path)
        let staged = try upgrade.stage()
        try fixture(second,"1.8.0")
        precondition((try? plan()) == nil)
        do { _ = try staged.publish(retire:retire); fatalError("second copy") } catch {}
        try fm.removeItem(at:second)
        let broken = try upgrade.stage()
        // Corrupt the staged executable after preflight. Verification at the
        // installed path must restore the original directory, with its inode.
        try write(Data("modified".utf8),broken.app.appendingPathComponent("Contents/MacOS/SingBar"))
        do {
            _ = try broken.publish(retire:retire)
            fatalError("rollback skipped")
        } catch { precondition(explain(error).contains("已恢复旧版")) }
        precondition((try? plan()) == upgrade && !fm.fileExists(atPath:backup.path))
        _ = try upgrade.stage().publish(retire:retire)
        precondition((try? AppInstall.version(at:backup)) == upgrade.previous)
        precondition((try? AppInstall.version(at:destination)) == upgrade.version)
        precondition((try? AppInstall(source:backup,system:system,personal:user)) == nil)
        try fm.removeItem(at:destination)
        try fm.createSymbolicLink(at:destination,withDestinationURL:backup)
        precondition((try? plan()) == nil)
        try fm.removeItem(at:destination)
        try write(Data("unrelated file".utf8),destination)
        precondition((try? plan()) == nil)
        try fm.removeItem(at:destination)
        try fm.moveItem(at:backup,to:destination)
        try write(Data("modified".utf8),source.appendingPathComponent("Contents/MacOS/SingBar"))
        precondition((try? plan().stage()) == nil)
        precondition((try? AppInstall.version(at:destination)) == upgrade.previous)
        let lock = try parent.acquireLock()
        precondition((try? parent.acquireLock()) == nil)
        close(lock)
        close(try parent.acquireLock())
        print("app update: metadata, signed copies, both folders, stale plan, rollback, tamper and app lock passed")
    }
}
