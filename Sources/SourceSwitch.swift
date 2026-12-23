import Foundation

// Bind the confirmation to both exact revisions and to the live session.
// A refresh, changed selection or reconnect invalidates an open prompt.
struct SourceSwitch {
    weak var session:Session?
    let source:SavedSource
    let target:SavedSource
    let original:Preferences
    let stored:Preferences?
    let startup:Startup
    var requested:Preferences {
        var value = stored ?? Preferences()
        value.link = original.link
        return value
    }
    var explanation:String {
        let launch = startup == Startup() ? "" : "\n切换成功后，启动时会显示主窗口且不自动连接。"
        return "从「\(source.name)」切换到「\(target.name)」。\n沿用并记住「\(original.link.rawValue)」，使用目标订阅的\(requested.routing.title)模式和节点选择。\n\n校验通过后会断开现有连接，关闭临时浏览器。若新代理启动失败，将尝试恢复一次原订阅。" + launch
    }

    static func preferences(_ target:SavedSource,in store:Store) throws -> Preferences? {
        let url = store.preferencesFile(target.key)
        guard Store.fm.fileExists(atPath:url.path) else { return nil }
        guard let prefs = try? load(Preferences.self,url) else { throw Failure("无法读取目标订阅的线路偏好") }
        return prefs
    }
    func validate(in store:Store) throws {
        let index = store.index
        let saved = try Self.preferences(target,in:store)
        try require(index?.selected == source && index?.others?.contains(target) == true &&
                    (index?.startup ?? Startup()) == startup && target.current != source.current &&
                    target.id != source.id && stored == saved, "订阅或偏好已变动，请重新确认")
    }
    // The old selection and its launch preferences remain authoritative
    // until the new controller and SOCKS listener have both responded.
    func activate(in store:Store) throws {
        try validate(in:store)
        let file = store.preferencesFile(target.key)
        if stored != requested { try save(requested,file) }
        do { try store.selectSource(target.id) }
        catch {
            if stored != requested {
                if let stored { try save(stored,file) }
                else { try Store.fm.removeItem(at:file) }
            }
            throw Failure("未能保存新订阅的选择")
        }
    }
}

extension Model {
    var canSwitchSource:Bool {
        online && !usingTrial && !pending && !syncing && !joined && !applying && !managingService &&
        active?.id == sources.first?.current && active?.settings.link == preferences.link
    }
    func switchRequest(_ target:SavedSource) -> SourceSwitch? {
        guard canSwitchSource, let session = active, let source = sources.first,
              sources.dropFirst().contains(target) else { return nil }
        do {
            let saved = try SourceSwitch.preferences(target,in:store)
            let request = SourceSwitch(session:session,source:source,target:target,original:preferences,
                                       stored:saved,startup:startup)
            try request.validate(in:store)
            return request
        } catch { self.error = explain(error); return nil }
    }
}
