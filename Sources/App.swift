import AppKit
import SwiftUI
import Combine

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = Model(.standard)
    lazy var desktop = Desktop(model:model)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let popover = NSPopover()
    var observation: AnyCancellable?
    var migration: Migration?
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        observation = model.$phase.combineLatest(model.$error).sink { [weak model] phase,error in
            let status = phase == .on ? (model?.link.connectedTitle ?? phase.rawValue) : phase.rawValue
            let failed = phase == .off && error != nil
            let name = failed ? "exclamationmark.triangle" : phase == .on ? "network.badge.shield.half.filled" : phase.busy ? "ellipsis.circle" : "point.3.connected.trianglepath.dotted"
            let symbol = NSImage(systemSymbolName: name, accessibilityDescription: "SingBar · " + status) ?? NSImage(systemSymbolName: "network", accessibilityDescription: "SingBar")
            if phase == .on {
                button.image = symbol?.withSymbolConfiguration(.init(paletteColors: [.systemMint, .systemTeal]))
            } else { button.image = symbol }
            button.toolTip = "SingBar · " + (failed ? "未连接，点按查看原因" : status)
        }
        let demo = desktop.dash.example != nil
        if let migration {
            item.isVisible = false
            migration.follow(self)
        } else if !demo { model.setup(automatic:true) }
        desktop.installMenu()
        if migration != nil || demo || !model.startsInMenuBar { desktop.show() }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        model.browser.refresh(model)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        desktop.show()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let session = model.joined ? nil : model.active
        guard session != nil || model.browser.child != nil else { return .terminateNow }
        if session != nil { model.disconnect() }
        Task {
            await session?.waitForExit()
            await model.browser.waitForCleanup()
            sender.reply(toApplicationShouldTerminate:true)
        }
        return .terminateLater
    }
    func present() {
        guard let button = item.button, !popover.isShown else { return }
        let controller = NSHostingController(rootView: Panel(model:model,openWindow:{ [weak self] in self?.openWindow() },
            openSubscription:{ [weak self] in
                guard let self else { return }
                if self.model.sources.isEmpty { self.desktop.dash.beginSetup() }
                else { self.desktop.dash.open(.settings) }
                self.openWindow()
            }))
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 380, height: 558)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        model.query = ""
        model.filtering = false
    }
    @objc func openWindow() {
        popover.performClose(nil)
        desktop.show()
    }
    @objc func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle:"打开主窗口",action:#selector(openWindow),keyEquivalent:"").target = self
            menu.addItem(withTitle:"订阅与设置…",action:#selector(Desktop.showSettings),keyEquivalent:",").target = desktop
            menu.addItem(withTitle:"检查应用更新…",action:#selector(Desktop.showUpdates),keyEquivalent:"").target = desktop
            let action = menu.addItem(withTitle: model.actionTitle + " · " + model.link.rawValue,
                                      action: #selector(toggle), keyEquivalent: "")
            action.target = self
            action.isEnabled = model.canToggle
            menu.autoenablesItems = false
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出 SingBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
            return
        }
        if popover.isShown { popover.performClose(nil) } else { present() }
    }
    @objc func toggle() { model.toggle() }
}

@main struct Entry {
    @MainActor static func main() async {
        umask(0o077)
        do {
            let args = CommandLine.arguments
            if let cmd = args.dropFirst().first(where: { $0.hasPrefix("--") }) {
                if cmd == "--join-running", args.count == 3, let pid = pid_t(args[2]) {
                    try launch(join:pid)
                } else if cmd == "--replay-demo" {
                    try Store.standard.prepare()
                    try launch(demo:true)
                } else if cmd == "--preview", let path = args.last, args.count == 3 {
                    try preview(path)
                } else if ["--import","--refresh"].contains(cmd) {
                    try Store.standard.prepare()
                    let lock = try Store.standard.acquireLock()
                    defer { close(lock) }
                    try await Diagnostics.run(cmd, store: .standard)
                } else { try await Diagnostics.run(cmd, store: .standard) }
                return
            }
            do {
                if AppInstall.isInstaller(Bundle.main.bundleURL) {
                    let app = NSApplication.shared
                    app.setActivationPolicy(.regular)
                    let installer = try InstallWindow(plan:AppInstall(source:Bundle.main.bundleURL))
                    app.delegate = installer
                    withExtendedLifetime(installer) { app.run() }
                    return
                }
                try Store.standard.prepare()
                try launch()
            } catch {
                // Finder launches have no terminal for startup diagnostics.
                let application = NSApplication.shared
                application.setActivationPolicy(.accessory)
                application.activate(ignoringOtherApps:true)
                let alert = NSAlert()
                alert.messageText = "无法启动 SingBar"
                alert.informativeText = (error as? Failure)?.message ?? "无法访问应用数据目录，请检查当前账户的文件权限。"
                alert.runModal()
                exit(1)
            }
        } catch { print(explain(error)); exit(1) }
    }
    @MainActor static func launch(join:pid_t? = nil,demo:Bool = false) throws {
        let lock = try Store.standard.acquireLock(join == nil ? "app.lock" : "window.lock")
        defer { close(lock) }
        try Store.standard.removeAbandonedRuns()
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let appDelegate = AppDelegate()
        if demo {
            appDelegate.desktop.dash.open(.overview)
            appDelegate.desktop.dash.example = try ReplayDemo.make()
        }
        if let join { appDelegate.migration = try Migration(pid:join,store:.standard) }
        application.delegate = appDelegate
        withExtendedLifetime(appDelegate) { application.run() }
    }
    @MainActor static func preview(_ path: String) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let model = Model(.standard)
        let names = ["节点选择", "工作网络", "家庭网络", "视频服务", "自动选择", "备用线路", "远程访问", "开发工具"]
        let labels = ["新加坡 01", "自动选择", "直连", "日本 02", "新加坡 02", "香港 01", "新加坡 01", "自动选择"]
        let groups = names.enumerated().map { i, name in
            Group(tag: name, type: i < 4 ? "select" : "fallback", members: [labels[i]], url: nil, probes: nil, interval: 60)
        }
        model.profile = Profile(groups: groups, primary: names[0], nodeCount: 11, ruleCount: 42, updated: Date().timeIntervalSince1970 - 600)
        model.current = Dictionary(uniqueKeysWithValues: zip(names, labels))
        model.preferences = Preferences()
        model.phase = .on
        model.latencies = [names[4]:28,names[5]:44,names[6]:32]
        let view = NSHostingView(rootView: Panel(model: model))
        view.appearance = NSAppearance(named: .aqua)
        view.frame = NSRect(x: 0, y: 0, width: 380, height: 558)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure("预览失败") }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
