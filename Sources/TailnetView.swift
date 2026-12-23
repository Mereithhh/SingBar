import SwiftUI

extension Store {
    func tailnetNames(_ id:String) -> TailnetNames? {
        guard let config = try? parse(directory(id).appendingPathComponent("profile.json")) else { return nil }
        return TailnetNames(config)
    }
}

extension TailnetNames {
    var summary:String {
        let hosts = "\(addresses.count) 个短名"
        if suffixes.isEmpty { return "订阅固定地址 · " + hosts }
        return "MagicDNS · \(suffixes.count) 个内网后缀" + (addresses.isEmpty ? "" : " · " + hosts)
    }
    // A diagnostic is a DNS lookup, never a reachability check or a scan.
    // Accept only the exact host and address range from the active profile.
    func lookup(_ name:String,via api:Controller) async throws -> String {
        guard let live, addresses[name] != nil else { throw Failure("未配置该短名") }
        let full = name + "." + live.zone
        let answer = try await api.call("/dns/query",query:[
            URLQueryItem(name:"name",value:full),URLQueryItem(name:"type",value:"A")
        ],timeout:5)
        guard let ip = address(for:name,answer:answer) else { throw Failure("未获得唯一的内网地址") }
        return ip
    }
    func address(for name:String,answer:JSON) -> String? {
        guard let live, addresses[name] != nil,
              answer["Status"] as? Int == 0, answer["TC"] as? Bool == false,
              let rows = answer["Answer"] as? [JSON], rows.count == 1, let row = rows.first,
              (row["name"] as? String)?.lowercased() == name + "." + live.zone + ".",
              row["type"] as? Int == 1, let ip = row["data"] as? String, live.network.contains(ip)
        else { return nil }
        return ip
    }
}

struct TailnetSettings:View {
    @ObservedObject var model:Model
    private final class Detail:ObservableObject {
        @Published var snapshot:(id:String,info:TailnetNames)?
        @Published var showing = false
        @Published var registered:Bool?
    }
    @StateObject private var detail = Detail()
    private var profileID:String? { model.active?.id ?? model.sources.first?.current }

    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            if let pair = detail.snapshot, pair.id == profileID {
                let names = pair.info
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Label("内网设备",systemImage:"network").font(.headline)
                        Spacer()
                        Text(names.summary).captionLabel()
                        if !names.addresses.isEmpty {
                            Button("查看设备…") { detail.showing = true }
                        }
                    }
                    Text(explanation(names)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if model.online, model.link == .tun, let ok = detail.registered {
                        Label(ok ? "Mac 已登记内网搜索后缀" : "未检测到搜索后缀，终端请使用完整域名",
                              systemImage:ok ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle(ok ? Palette.green : .orange)
                    }
                    if !names.suffixes.isEmpty {
                        Text(names.suffixes.joined(separator:"  ·  ")).font(.system(.callout,design:.monospaced))
                            .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    }
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading).panelSurface()
                .task(id:model.online && model.link == .tun) {
                    detail.registered = nil
                    guard model.online, model.link == .tun, !names.suffixes.isEmpty else { return }
                    let registered = await Task.detached(priority:.utility) { SplitDNS.registered(names.suffixes) }.value
                    if !Task.isCancelled { detail.registered = registered }
                }
                .sheet(isPresented:$detail.showing) {
                    TailnetBrowser(names:names,api:pair.id == model.active?.id && model.online && model.preferences.routing == .rule && !model.applying
                                   ? model.active?.api : nil, guidance:explanation(names))
                        .id(model.active.map(ObjectIdentifier.init))
                }
            }
        }.task(id:profileID) {
            detail.snapshot = nil
            detail.showing = false
            guard let id = profileID, model.profile?.format == "双格式" else { return }
            let store = model.store
            let loaded = await Task.detached(priority:.utility) { store.tailnetNames(id) }.value
            if !Task.isCancelled && id == profileID, let loaded { detail.snapshot = (id,loaded) }
        }
    }

    private func explanation(_ names:TailnetNames) -> String {
        (model.pending ? "当前显示运行中的配置，新订阅待应用。" : "") + modeInfo(names)
    }
    private func modeInfo(_ names:TailnetNames) -> String {
        if names.suffixes.isEmpty { return "短名使用订阅保存的地址。设备更换 IP 后需要更新订阅。" }
        let mode = model.link == .tun ? "整机 TUN 连接时会尝试为 Mac 添加搜索后缀。" : "终端等未走代理的应用请用整机 TUN。"
        if names.addresses.isEmpty { return mode + "订阅没有提供短名列表。" }
        if names.live == nil { return mode + "代理短名使用订阅地址。" }
        if model.link.usesService && !Tunnel.supportsLiveNames { return mode + "旧服务可能使用固定地址或不支持短名。升级后可跟随 IP 变化。" }
        return "规则模式下，交给代理的短名会通过内网 DNS 解析，设备更换 IP 后无需改订阅。" + mode
    }
}

struct TailnetBrowser:View {
    let names:TailnetNames
    let api:Controller?
    let guidance:String
    final class State:ObservableObject {
        @Published var search = ""
        @Published var pending:String?
        @Published var copied:String?
        @Published var results:[String:Result<String,Failure>] = [:]
        var task:Task<Void,Never>?
    }
    @StateObject var state = State()
    @Environment(\.dismiss) private var dismiss
    private var visible:[String] {
        let q = state.search.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return names.addresses.keys.filter {
            q.isEmpty || $0.contains(q) || (names.addresses[$0]?.contains(q) ?? false) ||
            ((try? state.results[$0]?.get())?.contains(q) ?? false)
        }.sorted()
    }

    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text("内网设备").font(.system(size:22,weight:.semibold))
                Text("\(names.addresses.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            VStack(alignment:.leading,spacing:9) {
                if let zone = names.live?.zone {
                    Label(zone,systemImage:"network").font(.system(.body,design:.monospaced))
                        .foregroundStyle(Palette.mint).lineLimit(1).truncationMode(.middle)
                }
                Text(guidance).fixedSize(horizontal:false,vertical:true).foregroundStyle(.white)
            }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                .background(Palette.ocean,in:RoundedRectangle(cornerRadius:12))
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索短名或 IP",text:$state.search).textFieldStyle(.plain)
                if !state.search.isEmpty {
                    Button { state.search = "" } label: { Image(systemName:"xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("清空搜索")
                }
            }.padding(10).background(Palette.muted,in:RoundedRectangle(cornerRadius:9))
            HStack(spacing:10) {
                Text("主机短名").frame(maxWidth:.infinity,alignment:.leading)
                Text("订阅地址").frame(width:122,alignment:.leading)
                if names.live != nil { Text("完整域名解析").frame(width:148,alignment:.leading) }
                Text("操作").frame(width:124,alignment:.trailing)
            }.captionLabel().padding(.horizontal,10)
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(visible,id:\.self) { name in
                        Divider()
                        row(name)
                    }
                }
            }.frame(height:255)
            .overlay {
                if visible.isEmpty { Text("没有匹配的设备").foregroundStyle(.secondary) }
            }
            Text(footnote).captionLabel().fixedSize(horizontal:false,vertical:true)
        }.padding(24).frame(width:676).font(.system(size:13))
        .background(Color(nsColor:.windowBackgroundColor))
        .onChange(of:api?.token) { stop() }
        .onDisappear { stop() }
    }

    private var footnote:String {
        if names.live == nil { return "当前订阅未提供唯一匹配的解析规则，短名沿用订阅地址。" }
        if api == nil { return "连接并选择规则模式后，可查询单台设备的完整域名。" }
        return "橙色地址表示与订阅不同。查询可能命中 DNS 缓存，结果不代表设备在线。"
    }
    private func row(_ name:String) -> some View {
        let address = names.addresses[name]!
        let full = names.live.map { name + "." + $0.zone } ?? name
        return HStack(spacing:10) {
            Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(full)
                .frame(maxWidth:.infinity,alignment:.leading)
            Text(address).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                .frame(width:122,alignment:.leading)
            if names.live != nil {
                SwiftUI.Group {
                    if state.pending == name { ProgressView().controlSize(.small) }
                    else if case .success(let ip) = state.results[name] {
                        Label(ip,systemImage:ip == address ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                            .font(.system(.callout,design:.monospaced)).foregroundStyle(ip == address ? Palette.green : .orange)
                            .help(ip == address ? "与订阅一致" : "地址已变化").textSelection(.enabled)
                    } else if case .failure(let error) = state.results[name] {
                        Text(error.message).foregroundStyle(.orange).font(.caption)
                    } else { Text("未查询").foregroundStyle(.tertiary) }
                }.frame(width:148,alignment:.leading)
            }
            HStack {
                if names.live != nil {
                    Button("查询") { lookup(name) }.disabled(api == nil || state.pending != nil)
                        .accessibilityLabel("查询 " + name)
                }
                Button(state.copied == name ? "已复制" : (names.live == nil ? "复制短名" : "复制域名")) {
                    copyValue(full)
                    state.copied = name
                }.help(full)
            }.controlSize(.small).frame(width:124,alignment:.trailing)
        }.padding(.horizontal,10).frame(height:42)
    }
    private func stop() {
        state.task?.cancel()
        state.task = nil
        state.pending = nil
        state.results = [:]
    }
    private func lookup(_ name:String) {
        guard let api, state.pending == nil else { return }
        state.pending = name
        state.task = Task { @MainActor in
            let result:Result<String,Failure>
            do { result = .success(try await names.lookup(name,via:api)) }
            catch { result = .failure(error as? Failure ?? Failure("查询失败，请重试")) }
            guard !Task.isCancelled else { return }
            state.results[name] = result
            state.pending = nil
        }
    }
}
