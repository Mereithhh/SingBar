import Foundation

struct SubscriptionUpdate:Identifiable {
    let id:String
    let summary:String
    init(id:String, running:Profile?, next:Profile?) {
        self.id = id
        guard let running, let next else { summary = "无法读取配置详情"; return }
        let counts = [("节点",running.nodeCount,next.nodeCount),
                      ("策略组",running.groups.count,next.groups.count),
                      ("规则",running.ruleCount,next.ruleCount)]
        let differences = counts.compactMap { label,before,after in
            before == after ? nil : "\(label) \(before) → \(after)"
        }
        summary = differences.isEmpty ? "节点、策略组和规则数量未变" : differences.joined(separator:"  ·  ")
    }
}

extension Store {
    // Use the requested settings and installed service version, without
    // opening a port, contacting the service or changing any routes.
    func preflight(_ id:String,settings:Preferences,ports:(Int,Int)) async throws {
        try await Task.detached(priority:.userInitiated) {
            _ = try profile(id)
            let (dir,_,_) = try makeRun(id:id,settings:settings,port:ports.0,apiPort:ports.1)
            defer { try? Self.fm.removeItem(at:dir) }
            if settings.link.usesService { _ = try Tunnel.checkedPacket(directory:dir,short:false,system:settings.link == .system) }
        }.value
    }
}
