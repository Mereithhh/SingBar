import SwiftUI

struct InstallCard:View {
    let version:String
    let previous:String?
    let location:String
    let running:Bool
    let progress:String?
    let cancel,install:()->Void
    private var action:String {
        if running { return "退出旧版并更新" }
        return previous == nil ? "安装并打开" : "更新并打开"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:19) {
            HStack(spacing:14) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:58,height:58)
                VStack(alignment:.leading,spacing:6) {
                    Text(previous == nil ? "安装 SingBar" : "更新 SingBar").font(.title.bold())
                    Text(previous.map { "版本 \($0)  →  \(version)" } ?? "版本 " + version)
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack(spacing:10) {
                Image(systemName:"folder.fill").foregroundStyle(Palette.green).font(.title2)
                VStack(alignment:.leading,spacing:5) {
                    Text(previous == nil ? "安装位置" : "保留原安装位置").font(.headline)
                    Text(location).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
                .background(Palette.green.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
            if running {
                Label("旧版正在运行。退出会断开代理并关闭临时浏览器，请等下载结束并保存工作。",systemImage:"exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            Text(previous == nil ? "安装后将打开 SingBar。你可以先体验离线示例，再添加自己的订阅。" :
                    "保留订阅和整机服务。新版通过校验后，旧版会移入废纸篓。若已开启自动连接，新版打开时会按原设置连接。")
                .fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack(spacing:10) {
                if let progress {
                    ProgressView().controlSize(.small)
                    Text(progress).foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消",action:cancel).keyboardShortcut(.cancelAction)
                Button(action,action:install).buttonStyle(.borderedProminent)
            }.disabled(progress != nil)
        }.fixedSize(horizontal:false,vertical:true).padding(26).frame(width:494).tint(Palette.green)
    }
}

// A separate application delegate runs before model.setup() or auto-connect.
// Only this installer may request a graceful quit, after explicit confirmation.
@MainActor final class InstallWindow:NSObject,NSApplicationDelegate,NSWindowDelegate {
    private let plan:AppInstall
    private let owner:NSRunningApplication?
    private let window = NSWindow(contentRect:.zero,styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private var busy = false
    private var exitObserver:DispatchSourceProcess?
    private var waiter:CheckedContinuation<Bool,Never>?

    private static func running(_ plan:AppInstall) throws -> NSRunningApplication? {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier:AppInstall.identifier)
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated }
        if let app = others.first {
            try require(others.count == 1 && plan.previous != nil &&
                        app.bundleURL?.standardizedFileURL.path == plan.destination.standardizedFileURL.path,
                        "另一份 SingBar 正在运行。请先确认安装位置并手动退出另一份。")
        }
        return others.first
    }
    init(plan:AppInstall) throws {
        self.plan = plan
        owner = try Self.running(plan)
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        window.title = "SingBar"
        window.delegate = self
        window.isReleasedWhenClosed = false
        render(nil)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    private func render(_ progress:String?) {
        let card = InstallCard(version:plan.version.description,previous:plan.previous?.description,
            location:(plan.destination.path as NSString).abbreviatingWithTildeInPath,
            running:owner != nil,progress:progress,cancel:{ NSApp.terminate(nil) },
            install:{ [weak self] in Task { await self?.install() } })
        let content = NSHostingView(rootView:card)
        window.contentView = content
        window.setContentSize(content.fittingSize)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply { busy ? .terminateCancel : .terminateNow }
    func windowShouldClose(_ sender:NSWindow) -> Bool { !busy }

    private func finishWaiting(_ exited:Bool) {
        exitObserver?.cancel()
        exitObserver = nil
        waiter?.resume(returning:exited)
        waiter = nil
    }
    private func requestExit(_ app:NSRunningApplication) async -> Bool {
        if app.isTerminated { return true }
        return await withCheckedContinuation { continuation in
            waiter = continuation
            let observer = DispatchSource.makeProcessSource(identifier:app.processIdentifier,eventMask:.exit,queue:.main)
            exitObserver = observer
            observer.setEventHandler { [weak self] in self?.finishWaiting(true) }
            observer.resume()
            if !app.terminate() { finishWaiting(app.isTerminated); return }
            DispatchQueue.main.asyncAfter(deadline:.now()+20) { [weak self] in
                self?.finishWaiting(app.isTerminated)
            }
        }
    }
    private func commit(_ staged:AppInstall.Staged) async throws -> URL? {
        try Store.standard.prepare()
        let windowLock = try Store.standard.acquireLock("window.lock")
        defer { close(windowLock) }
        try plan.recheck()
        if let active = try Self.running(plan) {
            try require(active == owner,"运行中的应用已改变，请重新确认。")
            render("正在等待旧版退出…")
            try require(await requestExit(active),"旧版未退出，原应用尚未替换。请退出旧版后重试。")
        }
        let lock = try Store.standard.acquireLock()
        defer { close(lock) }
        render("正在校验安装结果…")
        return try await Task.detached(priority:.userInitiated) {
            try staged.publish { try Store.fm.trashItem(at:$0,resultingItemURL:nil) }
        }.value
    }
    private func install() async {
        guard !busy else { return }
        busy = true
        render("正在复制并校验…")
        var installed = false
        do {
            let plan = self.plan
            let staged = try await Task.detached(priority:.userInitiated) { try plan.stage() }.value
            if let backup = try await commit(staged) {
                NSWorkspace.shared.activateFileViewerSelecting([backup])
            }
            installed = true
            render("正在打开…")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            _ = try await NSWorkspace.shared.openApplication(at:plan.destination,configuration:configuration)
        } catch {
            let alert = NSAlert()
            alert.messageText = installed ? "已安装，未能自动打开" : "未完成安装"
            alert.informativeText = installed ? "请从安装位置打开 SingBar，并查看 macOS 的提示。" :
                (error as? Failure)?.message ?? "请检查磁盘空间和文件夹权限，或用 Finder 安装到原来的位置。"
            alert.runModal()
            if installed { NSWorkspace.shared.activateFileViewerSelecting([plan.destination]) }
        }
        busy = false
        NSApp.terminate(nil)
    }
}
