import Foundation
import SystemConfiguration

// Only alive while a system proxy session is negotiating or connected.
// Observe configd notifications instead of polling continuously.
@MainActor final class ProxyMonitor {
    private final class Callback {
        let changed:@MainActor () -> Void
        init(_ changed:@escaping @MainActor () -> Void) { self.changed = changed }
    }
    private let store:SCDynamicStore
    private var waiting:CheckedContinuation<Void,Error>?
    private var timeout:Task<Void,Never>?
    private var connected = false
    private var stopped = false
    private let lost:() -> Void
    private let selected:() -> Bool
    private let allowed:(SCDynamicStore) -> Bool
    init(selected:@escaping () -> Bool = SystemProxy.effective,
         allowed:@escaping (SCDynamicStore) -> Bool = SystemProxy.primaryIsFree,
         lost:@escaping () -> Void) throws {
        self.lost = lost
        self.selected = selected
        self.allowed = allowed
        var notify:(@MainActor () -> Void)?
        let callback = Callback { notify?() }
        var context = SCDynamicStoreContext(version:0,info:Unmanaged.passUnretained(callback).toOpaque(),
            retain:{ ptr in UnsafeRawPointer(Unmanaged<Callback>.fromOpaque(ptr).retain().toOpaque()) },
            release:{ ptr in Unmanaged<Callback>.fromOpaque(ptr).release() },copyDescription:nil)
        let created = withExtendedLifetime(callback) {
            SCDynamicStoreCreate(nil,"SingBar monitor" as CFString,{ _,_,ptr in
                guard let ptr else { return }
                let callback = Unmanaged<Callback>.fromOpaque(ptr).takeUnretainedValue()
                Task { @MainActor in callback.changed() }
            },&context)
        }
        let keys = [SystemProxy.global] + SystemProxy.primary
        let patterns = ["Setup:/Network/Service/[^/]+/Proxies","State:/Network/Service/[^/]+/Proxies"]
        guard let created, SCDynamicStoreSetNotificationKeys(created,keys as CFArray,patterns as CFArray),
              SCDynamicStoreSetDispatchQueue(created,.main) else { throw Failure("无法监测系统代理，已取消连接") }
        store = created
        notify = { [weak self] in self?.changed() }
    }
    func activate(peer:Int32) async throws {
        guard !stopped, !connected, waiting == nil else { throw CancellationError() }
        try require(allowed(store),"当前网络已设置代理，请先关闭原代理或改用仅本机端口")
        var activate:UInt8 = 2
        try require(Darwin.write(peer,&activate,1) == 1,"系统服务未响应")
        try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            timeout = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(3)) } catch { return }
                self?.changed(final:true)
            }
            changed()
        }
    }
    func changed(final:Bool = false) {
        guard !stopped else { return }
        let available = allowed(store)
        let ready = available && selected()
        if let waiting {
            guard ready || final || !available else { return }
            self.waiting = nil
            timeout?.cancel()
            connected = ready
            if ready { waiting.resume() }
            else { waiting.resume(throwing:Failure("系统未采用临时代理，请检查其他代理或改用仅本机端口")) }
        } else if connected && !ready {
            stop()
            lost()
        }
    }
    func stop() {
        guard !stopped else { return }
        stopped = true
        SCDynamicStoreSetDispatchQueue(store,nil)
        timeout?.cancel()
        waiting?.resume(throwing:Failure("系统代理启动中断，请检查网络设置"))
        waiting = nil
    }
}
