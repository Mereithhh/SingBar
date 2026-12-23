import SwiftUI
import ServiceManagement

struct LocalTrialButton:View {
    @ObservedObject var model:Model
    let source:SavedSource
    var body:some View {
        Button("临时端口试连") { model.tryLocal(source) }
            .disabled(!model.canTryLocal || model.sources.first != source)
            .fixedSize().help("用空闲端口试连「\(source.name)」，不接管系统代理或整机流量")
    }
}

struct PreferencesPage: View {
    @ObservedObject var model: Model
    let updates:()->Void
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                SubscriptionSettings(model:model)
                TailnetSettings(model:model)
                StartupSettings(model:model)
                HStack {
                    VStack(alignment:.leading,spacing:5) {
                        Label(AppVersion.current.isEmpty ? "SingBar" : "SingBar " + AppVersion.current,systemImage:"shippingbox").font(.headline)
                        Text("仅在点击时向 GitHub 查询正式版，不自动下载安装。").captionLabel()
                    }
                    Spacer()
                    Button("检查应用更新…",action:updates)
                }.padding(18).panelSurface()
                VStack(alignment:.leading,spacing:12) {
                    Label("连接方式",systemImage:"network").font(.headline)
                    Picker("连接方式",selection:Binding(get:{model.link},set:model.setLink)) {
                        ForEach(Link.allCases,id:\.self) { mode in Text(mode.rawValue).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width:364).disabled(model.phase != .off || model.managingService)
                    SwiftUI.Group {
                        switch model.link {
                        case .system:
                            Text("支持系统代理的应用会通过本机端口访问 HTTP 和 HTTPS。已有代理或自动配置时不接管，断开后自动撤下。")
                        case .local:
                            Text(model.usingTrial ? "正在试连。可复制下方地址或打开临时 Chrome，结束后恢复「\(model.preferences.link.rawValue)」选项。" : "不改系统设置。可在应用中填写下方地址，或连接后打开临时 Chrome。")
                        case .tun:
                            Text("通过虚拟网卡接管整机流量。订阅明确指定 MagicDNS 时，连接期间会用对应的内网后缀补全短主机名。")
                        }
                    }.foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    HStack {
                        Text(model.endpoint).font(.system(size:13,design:.monospaced))
                        Button("复制 HTTP 地址") { model.copyProxy() }
                            .disabled(model.trialCandidate != nil)
                        Button("复制 SOCKS5 地址") { model.copyProxy(socks:true) }
                            .disabled(model.trialCandidate != nil)
                        Spacer()
                        Button("整机短测（自动断开）") { model.testTunnel() }
                            .disabled(model.phase != .off || model.profile == nil || model.syncing)
                    }
                    if model.canTryLocal, let source = model.sources.first, model.trialCandidate == nil {
                        Divider()
                        HStack {
                            LocalTrialButton(model:model,source:source)
                            Text("保留原代理，自动选空闲端口。不改系统设置或下次连接方式。").captionLabel()
                        }
                    }
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading).panelSurface()
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Label("整机服务",systemImage:"lock.shield").font(.headline)
                        Spacer()
                        Text(model.serviceReady ? "已就绪" : model.serviceInstalled ? "待修复" : "未安装").captionLabel()
                        if !model.serviceReady || !model.proxySupported || !Tunnel.currentEngine || !Tunnel.supportsLiveNames {
                            Button(model.serviceReady ? "升级整机服务" : model.serviceInstalled ? "修复" : "一次性授权安装") { model.manageService() }
                                .disabled(model.managingService || (model.phase != .off && !model.joined))
                        }
                        if model.serviceInstalled {
                            Button("卸载",role:.destructive) { model.manageService(remove:true) }
                                .disabled(model.managingService || model.phase != .off)
                        }
                    }
                    Text(model.serviceReady && model.proxySupported && !Tunnel.supportsLiveNames
                         ? "旧服务可继续使用。需要内网短名跟随地址变化时，断开后可选升级。升级需管理员确认一次。"
                         : "系统代理和整机 TUN 共用此服务。安装或升级需管理员批准，日常连接和断开无需重复授权。")
                        .foregroundStyle(.secondary)
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading).panelSurface()
                VStack(alignment:.leading,spacing:10) {
                    Label("本机隐私",systemImage:"lock").font(.headline)
                    Text("流量数据只留在内存中。最小化、关闭或完全遮住窗口时停止采样，断开后清空记录。")
                    Text("未连接时仅统计网卡字节数。连接后只统计经过内核的流量。短连接可能发生在两次采样之间。")
                        .foregroundStyle(.secondary)
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading).panelSurface()
            }
        }
    }
}

protocol LoginService {
    var status:SMAppService.Status { get }
    func register() throws
    func unregister() throws
}
extension SMAppService:LoginService {}

@MainActor final class LoginItem:ObservableObject {
    @Published private(set) var status = SMAppService.Status.notRegistered
    @Published private(set) var problem:String?
    let readOnly = (try? Bundle.main.bundleURL.resourceValues(forKeys:[.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    private let app:LoginService?
    init(_ app:LoginService? = Bundle.main.bundleURL.pathExtension == "app" ? SMAppService.mainApp : nil) {
        self.app = app
    }
    func inspect() {
        guard let app else { return }
        if status != app.status { problem = nil }
        status = app.status
    }
    func set(_ enable:Bool) {
        guard let app, !readOnly else { return }
        problem = nil
        do {
            if enable { try app.register() }
            else { try app.unregister() }
        } catch {
            problem = "更改失败，请在系统设置中检查登录项。"
        }
        inspect()
        if status == .requiresApproval || (status == .enabled) == enable { problem = nil }
    }
}

private struct StartupSettings:View {
    @ObservedObject var model:Model
    @StateObject private var login = LoginItem()
    private var automatic:Bool { model.startup.connect == model.preferences.link }
    private var connectionHint:String {
        if model.profile == nil { return "先添加订阅。" }
        if model.usingTrial { return "试连不影响启动设置，结束后可修改。" }
        if model.pending { return "订阅已更新，重连后可设置。" }
        if model.joined { return "当前连接结束后可设置。" }
        if !model.readyForStartup { return "请先安装、更新或修复下方的整机服务。启动时不会请求授权。" }
        if model.link == .system { return "自动启用 HTTP 和 HTTPS 系统代理。系统已有代理时跳过，不覆盖原设置。" }
        return model.link == .tun
            ? "使用已授权的整机服务接管 Mac 流量。切换订阅或连接方式后需重新开启。"
            : "只启动本机端口。切换订阅或连接方式后需重新开启。"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("启动",systemImage:"power").font(.headline)
                Spacer()
                if login.status == .requiresApproval || login.problem != nil {
                    Button("打开系统登录项") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Toggle(isOn:Binding(get:{login.status == .enabled},set:login.set)) {
                VStack(alignment:.leading,spacing:4) {
                    Text("登录 Mac 时打开 SingBar")
                    if login.readOnly { Text("请先将 SingBar 拖进「应用程序」并从那里打开。").captionLabel() }
                    else if login.status == .requiresApproval { Text("请在系统设置中允许 SingBar 登录时打开。").captionLabel() }
                    else if let problem = login.problem { Text(problem).captionLabel() }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.disabled(login.readOnly || login.status == .requiresApproval)
            Divider()
            Toggle(isOn:Binding(get:{model.startup.menuOnly},set:{ enabled in
                var next = model.startup
                next.menuOnly = enabled
                model.setStartup(next)
            })) {
                VStack(alignment:.leading,spacing:4) {
                    Text("启动时仅显示菜单栏图标")
                    Text("点击图标可打开主窗口。窗口打开前不采样流量图。").captionLabel()
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.disabled(!model.canEditStartup)
            Divider()
            Toggle(isOn:Binding(get:{automatic},set:{ enabled in
                var next = model.startup
                next.connect = enabled ? model.link : nil
                model.setStartup(next)
            })) {
                VStack(alignment:.leading,spacing:4) {
                    Text("启动时自动连接 · " + model.preferences.link.rawValue)
                    Text(connectionHint).captionLabel().fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.disabled(!model.canEditStartup || (!automatic && !model.readyForStartup))
        }.toggleStyle(.switch).controlSize(.small).padding(18)
            .frame(maxWidth:.infinity,alignment:.leading).panelSurface()
            .onAppear(perform:login.inspect)
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in login.inspect() }
    }
}

private struct SubscriptionSettings: View {
    @ObservedObject var model:Model
    @StateObject private var draft = ImportDraft()
    private var busy:Bool { model.syncing || model.phase.busy || model.joined || model.managingService || model.applying }
    private var adding:Bool { model.sources.isEmpty || draft.action == "add" }
    private var editing:Bool { adding || !draft.action.isEmpty }
    private func submit(_ preview:ImportPreview? = nil) {
        guard !busy, !draft.link.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        let name = draft.resolvedName(model.sources)
        draft.submitted = true
        model.update(link:draft.link,mode:draft.mode,adding:adding ? name : nil,preview:preview)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("订阅",systemImage:"square.stack.3d.up").font(.headline)
                if model.syncing { ProgressView().controlSize(.small); Text("正在校验…").captionLabel() }
                Spacer()
                if !editing {
                    Button { draft.reset("add") } label: { Label("添加订阅",systemImage:"plus") }
                        .disabled(busy).buttonStyle(.borderedProminent)
                }
            }
            if editing {
                editor.disabled(busy)
            } else {
                if let source = model.sources.first, let p = model.profile {
                    current(source,p)
                }
                ForEach(model.sources.dropFirst()) { source in
                    Divider()
                    HStack {
                        Image(systemName:"circle").foregroundStyle(.secondary)
                        Text(source.name).lineLimit(1)
                        Spacer()
                        if model.online {
                            Button("切换并重连…") { draft.switching = model.switchRequest(source) }
                                .disabled(!model.canSwitchSource)
                        } else {
                            Button("切换") { model.changeSource { try model.store.selectSource(source.id) } }
                                .disabled(!model.canChangeSource)
                        }
                        Button { draft.deletion = source } label: { Image(systemName:"trash") }
                            .disabled(!model.canChangeSource).accessibilityLabel("删除 " + source.name)
                    }
                }
                if model.online && model.sources.count > 1 && !model.joined {
                    Text(model.pending ? "请先应用当前订阅的更新，或断开后切换。" :
                         "切换会断开现有连接，保留当前连接方式。移除订阅需先断开。").captionLabel()
                }
            }
            if model.joined { Text("断开后由新版接管订阅更新。").captionLabel() }
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading).panelSurface()
            .onChange(of:model.sources.first?.id) { _,_ in draft.selectionChanged() }
            .sourceSwitchAlert(model,request:$draft.switching)
            .alert(item:$draft.deletion) { item in
                Alert(title:Text("移除「\(item.name)」？"),message:Text("将删除本机保存的地址、配置、回退版本和线路偏好。"),
                      primaryButton:.destructive(Text("移除")) { model.changeSource { try model.store.removeSource(item.id) } },
                      secondaryButton:.cancel(Text("取消")))
            }
            .alert(item:$draft.reconnect) { update in
                Alert(title:Text("应用新配置并重连？"),
                      message:Text("\(update.summary)\n当前连接会中断，正在下载的文件可能需要重新下载。新配置启动失败时，将尝试恢复一次上版配置。"),
                      primaryButton:.default(Text("应用并重连")) { model.applyUpdate(update.id) },
                      secondaryButton:.cancel(Text("稍后再说")))
            }
            .onReceive(model.$syncing) { running in
                if !running && draft.submitted {
                    draft.submitted = false
                    if model.error == nil { draft.reset() }
                }
            }
    }
    @ViewBuilder private func current(_ source:SavedSource,_ p:Profile) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(Palette.green)
                Text(source.name).font(.system(size:16,weight:.semibold)).lineLimit(1)
                Text(p.format ?? "双格式").captionLabel()
                if p.nodesOnly == true { Text("仅节点").captionLabel() }
                Spacer()
                Button("重命名") { draft.reset("rename",name:source.name) }.disabled(!model.canChangeSource)
                Button("替换") { draft.reset("replace") }.disabled(busy || model.pending)
                Button { draft.deletion = source } label: { Image(systemName:"trash") }
                    .disabled(!model.canChangeSource).accessibilityLabel("删除 " + source.name)
            }
            Text("\(p.nodeCount) 个节点 · \(p.groups.count) 个策略组 · \(p.ruleCount) 条规则")
            if let summary = p.ruleSetSummary { Text(summary).captionLabel() }
            if p.probeReplaced == true {
                Text("原测速地址已替换为 www.gstatic.com/generate_204，自动选线结果可能不同。").captionLabel()
            }
            if let q = p.quota { quota(q) }
            if let update = model.pendingUpdate {
                Divider()
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:5) {
                        Label("新配置已校验",systemImage:"checkmark.seal.fill").font(.headline).foregroundStyle(Palette.green)
                        Text(update.summary).monospacedDigit()
                        Text("可等下载结束再重连。下次连接会使用新配置。").captionLabel()
                    }
                    Spacer()
                    Button("应用并重连…") { draft.reconnect = update }
                        .disabled(!model.canApplyUpdate).buttonStyle(.borderedProminent)
                }
            } else {
                HStack {
                    Text(model.updateText + (p.local == true ? " · 本地配置" : " · 每 \(p.refreshHours ?? 12) 小时更新")).captionLabel()
                    Spacer()
                    if model.canUndo {
                        Button("回退上一版") { model.rollback() }.disabled(!model.canChangeSource)
                    }
                    if p.local != true {
                        Button("立即更新") { model.update() }.keyboardShortcut("r").disabled(busy)
                    }
                }
            }
        }.padding(14).background(Palette.green.opacity(0.065),in:RoundedRectangle(cornerRadius:12))
    }
    private func quota(_ q:[String:Int64]) -> some View {
        let used = (q["upload"] ?? 0) + (q["download"] ?? 0), total = q["total"] ?? 0
        let fmt = DateFormatter()
        fmt.timeZone = TimeZone(identifier:"Asia/Singapore")
        fmt.dateFormat = "yyyy/MM/dd HH:mm"
        return VStack(spacing:6) {
            HStack {
                if q["upload"] != nil || q["download"] != nil {
                    Text("已用 " + ByteCountFormatter.string(fromByteCount:used,countStyle:.binary) +
                         (total > 0 ? " / " + ByteCountFormatter.string(fromByteCount:total,countStyle:.binary) : ""))
                }
                Spacer()
                if let exp = q["expire"], exp > 0 && exp < 253402300800 {
                    let date = Date(timeIntervalSince1970:Double(exp))
                    Text(date < Date() ? "已到期" : fmt.string(from:date) + " 到期")
                        .foregroundStyle(date < Date() ? Color.orange : Color.secondary)
                }
            }.font(.system(size:12)).monospacedDigit()
            if total > 0 && (q["upload"] != nil || q["download"] != nil) {
                ProgressView(value:min(1,Double(used)/Double(total))).tint(used >= total ? .orange : Palette.green)
            }
        }.help("来自服务商上次更新的用量，时间为新加坡时间")
    }
    @ViewBuilder private var editor: some View {
        if adding || draft.action == "rename" {
            TextField("订阅名称，例如「日常」",text:$draft.name).textFieldStyle(.roundedBorder).controlSize(.large)
        }
        if draft.action == "rename" {
            HStack {
                Button("保存名称") {
                    model.changeSource { try model.store.renameSource(draft.name) }
                    if model.error == nil { draft.reset() }
                }.buttonStyle(.borderedProminent).disabled(!model.canChangeSource)
                Button("取消") { draft.reset() }
            }
        } else {
            ImportFields(model:model,draft:draft,
                         saveTitle:adding ? (model.online ? "保存为备用" : "保存并选中") : "替换订阅") { preview,_ in
                submit(preview)
            }
            HStack {
                Button(adding ? (model.online ? "验证并保存" : "验证并选中") : "验证并替换") { submit() }
                    .buttonStyle(.borderedProminent).disabled(draft.link.isEmpty)
                if !model.sources.isEmpty { Button("取消") { draft.reset() } }
                Text("地址和凭据仅存本机，转换无需第三方服务。").captionLabel()
            }
        }
    }
}
