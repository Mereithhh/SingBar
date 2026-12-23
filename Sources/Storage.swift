import Foundation
import CryptoKit
import Darwin

typealias JSON = [String: Any]
struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}
func explain(_ error: Error) -> String {
    (error as? Failure)?.message ?? "操作未完成，请检查本地配置或网络"
}
func parse(_ url: URL) throws -> JSON {
    guard let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON else {
        throw Failure("配置文件无法读取")
    }
    return obj
}
func write(_ data: Data, _ url: URL) throws {
    try data.write(to: url, options: [.atomic])
    guard chmod(url.path, 0o600) == 0 else { throw Failure("无法设置文件权限") }
}
func save<T: Encodable>(_ value: T, _ url: URL) throws {
    try write(JSONEncoder().encode(value), url)
}
func load<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
    try JSONDecoder().decode(type, from: Data(contentsOf: url))
}

struct Group: Codable, Identifiable {
    let tag: String
    let type: String
    let members: [String]
    var url: String?
    let probes: [String]?
    let interval: Int?
    var id: String { tag }
    var adjustable: Bool { type == "select" }
    var ordered: Bool { type == "fallback" }
    func original(_ value: String) -> String {
        guard let i = probes?.firstIndex(of: value), members.indices.contains(i) else { return value }
        return members[i]
    }
}
struct Profile: Codable {
    struct RuleSets: Codable {
        let count:Int
        let entries:Int
        let remote:Int
    }
    var groups: [Group]
    let primary: String?
    let nodeCount: Int
    let ruleCount: Int
    let updated: TimeInterval
    var format: String?
    var nodesOnly: Bool?
    var ruleSets: RuleSets?
    var onlineRules: Bool?
    var ruleSetSummary: String? {
        guard let sets = ruleSets else { return onlineRules == true ? "本次无规则集 · 刷新时允许下载在线规则" : nil }
        let label = "\(sets.count) 个规则集，共 \(sets.entries) 条"
        guard sets.remote > 0 else {
            return label + (onlineRules == true ? " · 本次内嵌，刷新时允许下载" : " · 全部内嵌")
        }
        return label + " · \(sets.remote) 个在线来源" + (local == true ? "，本次下载" : "，随订阅更新")
    }
    var probeReplaced: Bool?
    var generatedGroup: Bool?
    var generatedRoute: Bool?
    var local: Bool?
    var quota: [String:Int64]?
    var refreshHours: Int?
    var selectorDefaults: [String:String]?
    var sorted: [Group] {
        groups.sorted { a, b in
            func priority(_ g: Group) -> Int { g.tag == primary ? 0 : g.adjustable ? 1 : g.ordered ? 2 : 3 }
            return priority(a) < priority(b)
        }
    }
    func selections(in directory:URL, preferences:Preferences) throws -> [String:String] {
        // Pre-1.12 snapshots have no selector index. Scan the profile once,
        // rather than looking through every outbound for every selector.
        var defaults = selectorDefaults ?? [:]
        if selectorDefaults == nil {
            let config = try parse(directory.appendingPathComponent("profile.json"))
            for item in config["outbounds"] as? [JSON] ?? [] {
                if let name = item["tag"] as? String,let value = item["default"] as? String {
                    defaults[name] = value
                }
            }
        }
        var result = [String:String]()
        for g in groups where g.adjustable {
            if let saved = preferences.choices[g.tag], g.members.contains(saved) { result[g.tag] = saved }
            else if let initial = defaults[g.tag], g.members.contains(initial) { result[g.tag] = initial }
            else { result[g.tag] = g.members.first }
        }
        return result
    }
}
struct SavedSource: Codable, Identifiable, Equatable {
    var key: UUID?
    var name: String
    var current: String
    var previous: String?
    var id: String { key?.uuidString ?? "legacy" }
}
// One opt-in for the currently selected source. A different selection starts
// with a visible window and never inherits a previous source's network scope.
struct Startup: Codable, Equatable {
    var menuOnly = false
    var connect: Link?
}
struct Index: Codable {
    var current: String
    var previous: String?
    var key: UUID?
    var name: String?
    var others: [SavedSource]?
    var startup: Startup?
    var selected: SavedSource { .init(key:key,name:name ?? "默认订阅",current:current,previous:previous) }
    var sources: [SavedSource] { [selected] + (others ?? []) }
    init(current:String, previous:String? = nil) {
        self.current = current
        self.previous = previous
    }
    init(selected:SavedSource,others:[SavedSource]) {
        current = selected.current
        previous = selected.previous
        key = selected.key
        name = selected.name
        self.others = others
    }
}
enum Link: String, Codable, CaseIterable {
    case local = "仅本机端口"
    case system = "系统代理"
    case tun = "整机 TUN"
    var usesService:Bool { self != .local }
    var connectedTitle:String {
        switch self {
        case .local: return "本机代理就绪"
        case .system: return "系统代理已启用"
        case .tun: return "整机已连接"
        }
    }
}
enum Routing: String, Codable, CaseIterable {
    case rule, global, direct
    var title: String { switch self { case .rule: return "规则"; case .global: return "全局"; case .direct: return "直连" } }
}
struct Preferences: Codable, Equatable {
    var choices: [String: String] = [:]
    var routing = Routing.rule
    var link = Link.tun
}

struct Store {
    static let fm = FileManager.default
    static var standard: Store {
        let support = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SingBar")
        return Store(root: support, bin: Bundle.main.bundleURL.appendingPathComponent("Contents"))
    }
    let root: URL
    let bin: URL
    var core: URL { bin.appendingPathComponent("Helpers/SingBarCore") }
    var watch: URL { bin.appendingPathComponent("Helpers/SingWatch") }
    var sync: URL { bin.appendingPathComponent("Resources/sync.rb") }
    var indexURL: URL { root.appendingPathComponent("index.json") }
    func preferencesFile(_ key: UUID?) -> URL {
        root.appendingPathComponent(key.map { "prefs-\($0.uuidString).json" } ?? "prefs.json")
    }
    var prefsURL: URL { preferencesFile(index?.key) }
    var prefs: Preferences { (try? load(Preferences.self, prefsURL)) ?? Preferences() }
    var index: Index? { try? load(Index.self, indexURL) }
    static func valid(_ id: String) -> Bool {
        id.utf8.count == 24 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    func directory(_ id: String) throws -> URL {
        try require(Self.valid(id), "配置编号不正确")
        return root.appendingPathComponent(id)
    }
    func profile(_ id: String) throws -> Profile {
        let dir = try directory(id)
        var profile = try load(Profile.self,dir.appendingPathComponent("meta.json"))
        // Before 1.1 URL tests only persisted their address inside the engine configuration.
        if profile.groups.contains(where: { $0.type == "url-test" && $0.url == nil }),
           let outs = try parse(dir.appendingPathComponent("profile.json"))["outbounds"] as? [JSON] {
            for i in profile.groups.indices where profile.groups[i].type == "url-test" {
                let tag = profile.groups[i].tag
                profile.groups[i].url = outs.first { $0["tag"] as? String == tag }?["url"] as? String
            }
        }
        return profile
    }
    func prepare() throws {
        try Self.fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stat = try Self.fm.attributesOfItem(atPath: root.path)
        try require(stat[.type] as? FileAttributeType == .typeDirectory && stat[.ownerAccountID] as? UInt32 == getuid(),
                    "数据目录归属异常")
        try Self.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        if Self.fm.fileExists(atPath:indexURL.path) && index == nil {
            throw Failure("无法读取已有订阅列表，已停止启动以保护原配置。请检查数据目录中的 index.json 及其备份。")
        }
    }
    // Runs and uncommitted import previews share the same crash recovery.
    func temporaryDirectory() throws -> URL {
        let temp = root.appendingPathComponent("run-" + UUID().uuidString)
        try Self.fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        do {
            try write(Data(String(getpid()).utf8),temp.appendingPathComponent("lease"))
            return temp
        } catch {
            try? Self.fm.removeItem(at:temp)
            throw error
        }
    }
    func removeAbandonedRuns() throws {
        for dir in try Self.fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            let name = dir.lastPathComponent
            guard name.hasPrefix("run-"), UUID(uuidString: String(name.dropFirst(4))) != nil,
                  let values = try? dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let raw = try? String(contentsOf: dir.appendingPathComponent("lease"), encoding: .utf8),
                  let pid = pid_t(raw), pid > 1, kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? Self.fm.removeItem(at: dir)
        }
    }

    func update(link:String? = nil, mode:String = "auto", running:String? = nil) async throws -> String {
        let p = Process()
        let worker = Task.detached(priority: .utility) {
            let original = link == nil ? index?.current : nil
            let pipe = Pipe()
            try require(Self.fm.isExecutableFile(atPath:"/usr/bin/ruby"),"缺少 macOS 系统 Ruby，无法转换订阅")
            try require(Self.fm.isReadableFile(atPath:sync.path) && Self.fm.isExecutableFile(atPath:core.path),
                        "应用缺少转换脚本或内核，请重新安装完整的 SingBar.app")
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
            p.arguments = ["--disable-gems",sync.path,core.path,root.path]
            var pending: (Pipe,Data)?
            if let link {
                let address = link.trimmingCharacters(in:.whitespacesAndNewlines)
                try require((1...2_097_152).contains(address.utf8.count),"请提供不超过 2 MiB 的订阅或节点")
                try require(["auto","nodes","pair","online"].contains(mode),"导入模式无效")
                let input = Pipe()
                pending = (input,Data(address.utf8))
                p.standardInput = input
                p.arguments?.append(contentsOf:["--stdin",mode])
            } else { p.standardInput = FileHandle.nullDevice }
            p.environment = ["HOME": Self.fm.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            try Task.checkCancellation()
            try p.run()
            if Task.isCancelled && p.isRunning { p.terminate() }
            if let (input,bytes) = pending {
                let writer = input.fileHandleForWriting
                _ = fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)
                do { try writer.write(contentsOf:bytes); try writer.close() }
                catch {
                    try? writer.close()
                    p.waitUntilExit()
                    throw Failure("订阅内容传输失败")
                }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            try Task.checkCancellation()
            let msg = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard p.terminationStatus == 0 && Self.valid(msg) else {
                throw Failure(msg.isEmpty || msg.count > 80 ? "订阅更新未完成" : msg)
            }
            do {
                _ = try profile(msg)
                let (candidate,_,_) = try makeRun(id:msg,settings:Preferences(),port:7897,apiPort:19097)
                defer { try? Self.fm.removeItem(at:candidate) }
                _ = try Tunnel.packet(directory:candidate,short:false)
                if let original, index?.current == original {
                    if try mergeRefresh(msg,into:original) { return original }
                    // A provider can revert a pending revision before the user reconnects.
                    if let running, running != original, index?.previous == running,
                       try mergeRefresh(msg,into:running) { return running }
                }
                return msg
            } catch {
                try? Self.fm.removeItem(at:directory(msg))
                if let failure = error as? Failure { throw failure }
                throw Failure("更新配置与整机服务不兼容")
            }
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            // Closing a preview also stops its pending subscription request.
            worker.cancel()
            if p.isRunning { p.terminate() }
        }
    }

    // Only after both validators accept a refresh. Keep the running snapshot,
    // its rollback slot and every live socket when only accounting changed.
    func mergeRefresh(_ staged:String, into current:String) throws -> Bool {
        guard staged != current, let selection = index, selection.current == current || selection.previous == current,
              !selection.sources.contains(where:{ $0.current == staged || $0.previous == staged }) else { return false }
        let old = try directory(current), new = try directory(staged)
        guard (try? sameConfiguration(old,new,legacy:selection.key == nil)) == true,
              index?.selected == selection.selected else { return false }
        do {
            try write(Data(contentsOf:new.appendingPathComponent("meta.json")),old.appendingPathComponent("meta.json"))
        } catch { throw Failure("无法保存本次订阅用量和更新时间") }
        try? Self.fm.removeItem(at:new)
        return true
    }
    private func sameConfiguration(_ a:URL,_ b:URL,legacy:Bool) throws -> Bool {
        func canonical(_ directory:URL,_ file:String) throws -> Data {
            var url = directory.appendingPathComponent(file)
            if legacy && file == "source.json" && directory == a && !Self.fm.fileExists(atPath:url.path) {
                url = root.appendingPathComponent(file)
            }
            var object = try parse(url)
            if file == "profile.json", var experimental = object["experimental"] as? JSON,
               var api = experimental["clash_api"] as? JSON, api["secret"] is String {
                api.removeValue(forKey:"secret") // Replaced by a fresh token in makeRun.
                experimental["clash_api"] = api
                object["experimental"] = experimental
            } else if file == "meta.json" {
                // Selector defaults derive from profile.json. Compare rule bytes below.
                for key in ["updated","quota","refreshHours","ruleFiles","selectorDefaults","generatedGroup","generatedRoute"] {
                    object.removeValue(forKey:key)
                }
            }
            return try JSONSerialization.data(withJSONObject:object,options:.sortedKeys)
        }
        for file in ["source.json","meta.json","profile.json"] {
            guard try canonical(a,file) == canonical(b,file) else { return false }
        }
        func rules(_ directory:URL) throws -> [String] {
            try Self.fm.contentsOfDirectory(atPath:directory.path).filter { $0.hasSuffix(".srs") }.sorted()
        }
        let files = try rules(a)
        guard try files == rules(b) else { return false }
        for name in files {
            let paths = [a,b].map { $0.appendingPathComponent(name).path }
            for path in paths {
                guard try Self.fm.attributesOfItem(atPath:path)[.type] as? FileAttributeType == .typeRegular else { return false }
            }
            guard Self.fm.contentsEqual(atPath:paths[0],andPath:paths[1]) else { return false }
        }
        return true
    }
    private func commit(_ next:Index, replacing prior:Index?) throws {
        try require(next.sources.count <= 64 && Set(next.sources.map(\.id)).count == next.sources.count,
                    "订阅列表重复或超过 64 条")
        try save(next,indexURL)
        let keep = Set(next.sources.flatMap { [$0.current,$0.previous].compactMap { $0 } })
        for source in prior?.sources ?? [] {
            for old in [source.current,source.previous].compactMap({$0}) where !keep.contains(old) && Self.valid(old) {
                try? Self.fm.removeItem(at:directory(old))
            }
        }
    }
    private func title(_ name:String) throws -> String {
        let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
        try require((1...40).contains(trimmed.count) && trimmed.utf8.count <= 256 && !trimmed.contains("://") &&
                    trimmed.rangeOfCharacter(from:.controlCharacters) == nil,"请填写 1–40 字的名称，不要填写地址")
        return trimmed
    }
    func add(_ id:String, name:String, activate:Bool = true, initial:Preferences? = nil) throws {
        _ = try profile(id)
        let prior = index
        let source = SavedSource(key:UUID(),name:try title(name),current:id)
        try require(prior?.sources.contains(where:{$0.name == source.name}) != true,"订阅名称已存在")
        if let initial {
            try require(prior == nil && activate,"订阅列表已改变，请重新添加")
            // Publish the index only after the requested connection mode is durable.
            let file = preferencesFile(source.key)
            do {
                try save(initial,file)
                try commit(Index(selected:source,others:[]),replacing:nil)
            } catch {
                try? Self.fm.removeItem(at:file)
                throw error
            }
        } else if !activate, var other = prior {
            other.others = (other.others ?? []) + [source]
            try commit(other,replacing:prior)
        } else {
            try commit(Index(selected:source,others:prior?.sources ?? []),replacing:prior)
        }
    }
    func selectSource(_ key:String) throws {
        guard let old = index,let target = old.sources.first(where:{$0.id == key}) else { throw Failure("没有该订阅") }
        _ = try profile(target.current)
        try commit(Index(selected:target,others:old.sources.filter { $0.id != key }),replacing:old)
    }
    func setStartup(_ value:Startup, for current:String) throws {
        guard var idx = index, idx.current == current else { throw Failure("当前订阅已改变，请重新设置") }
        idx.startup = value == Startup() ? nil : value
        try save(idx,indexURL)
    }
    func renameSource(_ name:String) throws {
        guard var next = index else { throw Failure("没有该订阅") }
        let label = try title(name)
        try require(next.others?.contains(where:{$0.name == label}) != true,"订阅名称已存在")
        next.name = label
        try save(next,indexURL)
    }
    func removeSource(_ key:String) throws {
        guard let prior = index, let removed = prior.sources.first(where:{$0.id == key}) else { throw Failure("没有该订阅") }
        let remain = prior.sources.filter { $0.id != key }
        if let first = remain.first {
            if prior.selected.id == key { _ = try profile(first.current) }
            var next = Index(selected:first,others:Array(remain.dropFirst()))
            if first.id == prior.selected.id { next.startup = prior.startup }
            try commit(next,replacing:prior)
        } else {
            try Self.fm.removeItem(at:indexURL)
            for id in [removed.current,removed.previous].compactMap({$0}) where Self.valid(id) {
                try? Self.fm.removeItem(at:directory(id))
            }
        }
        try? Self.fm.removeItem(at:preferencesFile(removed.key))
        if removed.key == nil { try? Self.fm.removeItem(at:root.appendingPathComponent("source.json")) }
    }
    func promote(_ id: String, keeping: String? = nil, replacingSource:Bool = false) throws {
        let prior = index
        if prior?.current == id { return }
        _ = try profile(id)
        var next = prior ?? Index(current:id)
        if replacingSource { next.startup?.connect = nil }
        next.previous = keeping == id ? prior?.current : keeping ?? prior?.current
        next.current = id
        try commit(next,replacing:prior)
    }
    func rollback() throws {
        guard let old = index?.previous else { throw Failure("没有上个版本") }
        try promote(old,replacingSource:true)
    }
    static func directTags(_ outbounds:[JSON]) -> Set<String> {
        Set(outbounds.compactMap { $0["type"] as? String == "direct" ? $0["tag"] as? String : nil })
    }
    func makeRun(id: String, settings: Preferences, port: Int, apiPort: Int) throws -> (URL, String, Set<String>) {
        let snapshot = try directory(id)
        var config = try parse(snapshot.appendingPathComponent("profile.json"))
        guard var obs = config["outbounds"] as? [JSON], var inputs = config["inbounds"] as? [JSON],
              inputs.count == 2, inputs[0]["type"] as? String == "tun", inputs[1]["type"] as? String == "mixed"
        else { throw Failure("本地快照损坏，请更新订阅") }
        for i in obs.indices where obs[i]["type"] as? String == "selector" {
            if let tag = obs[i]["tag"] as? String, let choice = settings.choices[tag],
               (obs[i]["outbounds"] as? [String])?.contains(choice) == true {
                obs[i]["default"] = choice
            }
        }
        // Preserve the subscription's process lookup policy. The dashboard
        // can identify applications on demand without taxing every new flow.
        config["outbounds"] = obs
        inputs[1]["listen_port"] = port
        if settings.link != .tun { inputs.removeFirst() }
        config["inbounds"] = inputs
        if settings.link == .local { TailnetNames.prepare(&config) }
        let token = UUID().uuidString + UUID().uuidString
        config["experimental"] = ["clash_api": ["external_controller": "127.0.0.1:\(apiPort)",
            "secret": token, "default_mode": settings.routing.rawValue]]
        let temp = try temporaryDirectory()
        do {
            try write(try JSONSerialization.data(withJSONObject: config), temp.appendingPathComponent("config.json"))
            for file in try Self.fm.contentsOfDirectory(at: snapshot, includingPropertiesForKeys: nil)
                where file.pathExtension == "srs" {
                try Self.fm.copyItem(at: file, to: temp.appendingPathComponent(file.lastPathComponent))
            }
            return (temp, token, Self.directTags(obs))
        } catch {
            try? Self.fm.removeItem(at: temp)
            throw error
        }
    }
}
