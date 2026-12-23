import AppKit
import Combine

// Optional graphical test only. Use an isolated core that rejects all outbound traffic.
@main @MainActor enum BrowserWindowTest {
    static func main() async throws {
        umask(0o077)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let args = CommandLine.arguments
        let store = Store(root:URL(fileURLWithPath:args[2]),bin:URL(fileURLWithPath:args[1]).appendingPathComponent("Contents"))
        try store.prepare()
        let id = String(repeating:"1",count:24)
        let snapshot = try store.directory(id)
        try FileManager.default.createDirectory(at:snapshot,withIntermediateDirectories:false)
        let json:JSON = ["inbounds":[["type":"tun"],["type":"mixed","listen":"127.0.0.1","tag":"mixed-in"]],
                         "outbounds":[["type":"direct","tag":"unused"]],
                         "route":["rules":[["action":"reject"]]]]
        try write(try JSONSerialization.data(withJSONObject:json),snapshot.appendingPathComponent("profile.json"))
        let model = Model(store,ports:(Int(args[3])!,Int(args[4])!))
        let instance = try Session(store:store,id:id,settings:Preferences(link:.local),port:model.ports.0,apiPort:model.ports.1)
        _ = try await instance.start()
        model.active=instance
        model.phase = .on
        defer { instance.stop() }
        let original=NSRunningApplication.runningApplications(withBundleIdentifier:"com.google.Chrome")
        model.browser.open(model)
        model.browser.open(model)
        for await opening in model.browser.$opening.values where !opening { break }
        guard let chrome=model.browser.child,chrome.isRunning else { throw Failure(model.error ?? "child missing") }
        let folder = chrome.currentDirectoryURL!
        precondition(folder.lastPathComponent == UUID(uuidString:folder.lastPathComponent)?.uuidString)
        precondition(folder.deletingLastPathComponent().lastPathComponent == "com.mereith.SingBar.browser")
        guard !original.contains(where:{$0.processIdentifier==chrome.processIdentifier}) else {throw Failure("Chrome reused existing process")}
        print("Signed temporary Chrome running as separate process; proxy verified; double open deduplicated")
        if !args.contains("--immediate") {
            let events = NSWorkspace.shared.notificationCenter.notifications(named:NSWorkspace.didLaunchApplicationNotification)
            if NSRunningApplication(processIdentifier:chrome.processIdentifier)?.isFinishedLaunching != true {
                for await _ in events {
                    if NSRunningApplication(processIdentifier:chrome.processIdentifier)?.isFinishedLaunching == true { break }
                }
            }
            print("Chrome registered a separate macOS application")
        }
        model.disconnect()
        await instance.waitForExit()
        await model.browser.waitForCleanup()
        print("Chrome exit:",!chrome.isRunning,"profile removed:",!FileManager.default.fileExists(atPath:folder.path))
        precondition(!chrome.isRunning && model.browser.child == nil && !FileManager.default.fileExists(atPath:folder.path))
        precondition(original.allSatisfy{!$0.isTerminated})
    }
}
