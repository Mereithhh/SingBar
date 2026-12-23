import AppKit

// One-time, zero-disconnect migration from the menu-only build. No second core,
// health timer or update timer is started while its owner is running.
@MainActor final class Migration {
    let existing: Session
    private let owner: NSRunningApplication
    private let lease: URL
    private var exited: DispatchSourceProcess?
    private var removed: DispatchSourceFileSystemObject?
    private var updated: DispatchSourceFileSystemObject?
    private var mainLock: Int32 = -1

    init(pid:pid_t,store:Store) throws {
        guard let process = NSRunningApplication(processIdentifier:pid), !process.isTerminated,
              process.bundleIdentifier == "com.mereith.SingBar", pid != getpid(),
              let index = store.index else { throw Failure("未找到先前的 SingBar") }
        let paths = try Store.fm.contentsOfDirectory(at:store.root,includingPropertiesForKeys:nil)
        guard let dir = paths.first(where: { path in
            guard path.lastPathComponent.hasPrefix("run-") else { return false }
            return (try? String(contentsOf:path.appendingPathComponent("lease"),encoding:.utf8)) == String(pid)
        }) else { throw Failure("先前的连接已结束") }
        let config = try parse(dir.appendingPathComponent("config.json"))
        guard let inputs = config["inbounds"] as? [JSON],
              inputs.contains(where: { $0["listen_port"] as? Int == 7897 }),
              let exp = config["experimental"] as? JSON, let api = exp["clash_api"] as? JSON,
              api["external_controller"] as? String == "127.0.0.1:19097",
              let token = api["secret"] as? String, token.count == 72 else { throw Failure("无法读取现有会话") }
        var prefs = store.prefs
        if inputs.contains(where:{ $0["type"] as? String == "tun" }) { prefs.link = .tun }
        else if prefs.link != .system { prefs.link = .local }
        existing = Session(reading:dir,store:store,id:index.current,settings:prefs,token:token)
        owner = process
        lease = dir.appendingPathComponent("lease")
    }
    func follow(_ app: AppDelegate) {
        let model = app.model
        let source = DispatchSource.makeProcessSource(identifier:owner.processIdentifier,eventMask:.exit,queue:.main)
        source.setEventHandler { [weak self,weak app] in
            guard let self, let app else { return }
            self.exited?.cancel()
            self.removed?.cancel()
            self.updated?.cancel()
            do { self.mainLock = try Store.standard.acquireLock() }
            catch { NSApp.terminate(nil); return }
            app.model.finish()
            app.model.setup()
            app.item.isVisible = true
            app.model.notice = "新版已接管，下一次连接使用整机服务"
        }
        exited = source; source.resume()
        let fd = open(lease.path,O_EVTONLY | O_CLOEXEC)
        if fd >= 0 {
            let removal = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.delete,.rename],queue:.main)
            removal.setEventHandler { [weak self] in
                guard let self else { return }
                // The menu-only app has released its lease on explicit disconnect.
                if !self.owner.isTerminated { self.owner.terminate() }
            }
            removal.setCancelHandler { close(fd) }
            removed = removal
            removal.resume()
        }
        model.endLegacy = { [weak self,weak model] in
            guard let self, let model else { return }
            if self.owner.terminate() { model.phase = .stopping }
            else { model.error = "请从原菜单栏断开连接" }
        }
        // Atomic saves replace prefs.json, so observe the containing directory.
        let folder = open(model.store.root.path,O_EVTONLY | O_CLOEXEC)
        if folder >= 0 {
            let update = DispatchSource.makeFileSystemObjectSource(fileDescriptor:folder,eventMask:.write,queue:.main)
            update.setEventHandler { [weak model] in
                guard let model, model.joined, !model.applying,
                      let disk = try? load(Preferences.self, model.store.prefsURL), disk != model.preferences else { return }
                model.inspect()
            }
            update.setCancelHandler { close(folder) }
            updated = update
            update.resume()
        }
        model.attach(existing)
    }
}
