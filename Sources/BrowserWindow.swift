import SwiftUI
import AppKit

// No browser is launched by startup, a profile change or a reconnect.
@MainActor final class BrowserWindow:ObservableObject {
    private(set) lazy var binary = GuestChrome.installed
    @Published private(set) var opening = false
    @Published private(set) var child:Process?
    private weak var owner:Session?
    private var request:Task<Void,Never>?
    private var launched:NSObjectProtocol?
    private var completed:CheckedContinuation<Void,Never>?
    func refresh(_ model:Model) {
        let path = GuestChrome.installed
        if binary != path { binary = path; model.objectWillChange.send() }
    }
    var title:String {
        if opening { return "正在打开…" }
        return child == nil ? "打开临时 Chrome" : "显示临时 Chrome"
    }
    var hint:String {
        "独立无痕窗口，网页使用本机代理。断开时会请求关闭，请先保存工作。"
    }
    func available(_ model:Model) -> Bool {
        model.online && model.link == .local && !model.joined && binary != nil
    }
    func open(_ model:Model) {
        guard !opening, available(model), let binary, let session = model.active,
              session.ready, session.isRunning else { return }
        if let child {
            guard owner === session, let app = runningApp(child), app.activate(options:.activateAllWindows) else {
                model.error = "请先用 ⌘Q 退出上一个临时 Chrome，再重新打开"
                return
            }
            model.notice = "已切到临时 Chrome。若已关闭所有标签页，按 ⌘⇧N 新建无痕窗口。"
            return
        }
        opening = true
        owner = session
        request = Task { [weak self,weak model,session] in
            guard let self, let model else { return }
            guard !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled { opening = false; request = nil }
            }
            let trusted = await Task.detached(priority:.userInitiated) { GuestChrome.signedByGoogle(binary) }.value
            guard !Task.isCancelled, owner === session else { return }
            guard trusted else {
                model.error = "无法验证 Google Chrome 签名，请检查应用程序中的 Chrome"
                return
            }
            guard !GuestChrome.managed else {
                model.error = "Chrome 配置由组织管理，无法保证临时窗口独立，已取消打开"
                return
            }
            let version = try? await session.api.request("/version")
            let ready = await LocalPort.acceptsProxy(session.api.proxyPort)
            guard !Task.isCancelled, owner === session, model.active === session, session.isRunning,
                  available(model) else { return }
            guard version != nil && ready else {
                model.error = "本机代理未响应，请重新连接后再打开 Chrome"
                return
            }
            do {
                let guest = try GuestChrome(port:session.api.proxyPort)
                let process = guest.process(binary)
                process.terminationHandler = { [weak self, weak model, weak session] ended in
                    guest.clean()
                    Task { @MainActor in
                        guard let self, self.child === ended else { return }
                        self.child = nil
                        if let session, self.owner === session && ended.terminationStatus != 0 {
                            model?.error = "临时 Chrome 意外退出，请重新打开"
                        }
                        self.owner = nil
                        self.stopObservingLaunch()
                        self.complete()
                    }
                }
                do { try process.run(); guest.mark(process.processIdentifier) }
                catch { guest.clean(); throw error }
                child = process
            } catch {
                model.error = "未能打开临时 Chrome，请检查安装和磁盘空间"
            }
        }
    }
    private func runningApp(_ process:Process) -> NSRunningApplication? {
        guard process.isRunning, let app = NSRunningApplication(processIdentifier:process.processIdentifier),
              app.bundleIdentifier == "com.google.Chrome", process.isRunning else { return nil }
        return app
    }
    private func stopObservingLaunch() {
        if let launched { NSWorkspace.shared.notificationCenter.removeObserver(launched) }
        launched = nil
    }
    private func quitWhenReady(_ process:Process) {
        guard let app = runningApp(process), app.isFinishedLaunching else { return }
        stopObservingLaunch()
        _ = app.terminate()
    }
    func close() {
        request?.cancel()
        request = nil
        opening = false
        guard owner != nil else { return }
        owner = nil
        // A normal quit can prompt about downloads. Never force quit Chrome
        // or find a process by name: the user's main browser may also be open.
        guard let child, child.isRunning else { return }
        // Disconnect can race the interval between exec and registration.
        launched = NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.didLaunchApplicationNotification,object:nil,queue:.main
        ) { [weak self, weak child] _ in
            Task { @MainActor in
                guard let self, let child, self.child === child, self.launched != nil else { return }
                self.quitWhenReady(child)
            }
        }
        quitWhenReady(child)
    }
    private func complete() {
        completed?.resume()
        completed = nil
    }
    func waitForCleanup() async {
        guard child != nil, completed == nil else { return }
        await withCheckedContinuation { continuation in
            completed = continuation
            DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in self?.complete() }
        }
    }
}

struct BrowserButton:View {
    let model:Model
    @ObservedObject var browser:BrowserWindow
    init(_ model:Model) { self.model = model; browser = model.browser }
    var body:some View {
        Button { browser.open(model) } label: {
            Label(browser.title,systemImage:"globe")
        }.disabled(browser.opening).help(browser.hint)
    }
}
