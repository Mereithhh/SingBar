import SwiftUI

struct PreferencesPage: View {
    @ObservedObject var model: Model
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                SubscriptionSettings(model:model)
                VStack(alignment:.leading,spacing:12) {
                    Label("连接方式",systemImage:"network").font(.headline)
                    Picker("连接方式",selection:Binding(get:{model.link},set:model.setLink)) {
                        ForEach(Link.allCases,id:\.self) { mode in Text(mode.rawValue).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width:270).disabled(model.phase != .off)
                    Text("整机 TUN 接管系统流量。仅本机端口模式不改系统网络，支持 HTTP 与 SOCKS5。").foregroundStyle(.secondary)
                    HStack {
                        Text("127.0.0.1:7897").font(.system(size:13,design:.monospaced))
                        Button("复制地址") { copyValue("http://127.0.0.1:7897"); model.notice = "已复制本机代理地址" }
                        Spacer()
                        Button("整机短测（自动断开）") { model.testTunnel() }
                            .disabled(model.phase != .off || model.profile == nil || model.syncing)
                    }
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading).panelSurface()
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Label("整机服务",systemImage:"lock.shield").font(.headline)
                        Spacer()
                        Text(model.serviceReady ? "已就绪" : model.serviceInstalled ? "待修复" : "未安装").captionLabel()
                        if !model.serviceReady || Tunnel.previousVersion {
                            Button(model.serviceReady ? "升级整机服务" : model.serviceInstalled ? "修复" : "一次性授权安装") { model.manageService() }
                                .disabled(model.managingService || (model.phase != .off && !model.joined))
                        }
                        if model.serviceInstalled {
                            Button("卸载",role:.destructive) { model.manageService(remove:true) }
                                .disabled(model.managingService || model.phase != .off)
                        }
                    }
                    Text("首次安装需管理员批准，之后连接和断开无需授权。断开后内核退出，服务按需启动。")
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

private struct SubscriptionSettings: View {
    @ObservedObject var model:Model
    private final class Draft:ObservableObject {
        @Published var action = ""
        @Published var name = ""
        @Published var link = ""
        @Published var mode = "auto"
        @Published var content = ""
        @Published var deletion: SavedSource?
        @Published var submitted = false
        func reset(_ next:String = "", name:String = "") {
            action = next; self.name = name; mode = "auto"
            link = ""; content = ""; submitted = false
        }
    }
    @StateObject private var draft = Draft()
    private var busy:Bool { model.syncing || model.phase.busy || model.joined || model.managingService || model.applying }
    private var adding:Bool { model.sources.isEmpty || draft.action == "add" }
    private var editing:Bool { adding || !draft.action.isEmpty }
    private func submit() {
        guard !busy, !draft.link.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        let name = draft.name.isEmpty ? "订阅 \(model.sources.count+1)" : draft.name
        draft.submitted = true
        model.update(link:draft.link,mode:draft.mode,adding:adding ? name : nil)
    }
    private func take(_ text:String?,from:String) {
        guard let text, (1...2_097_152).contains(text.utf8.count) else {
            model.error = "请选择不超过 2 MiB 的 UTF-8 配置或节点文本"; return
        }
        model.error = nil
        draft.link = text
        draft.content = "\(from) · \(ByteCountFormatter.string(fromByteCount:Int64(text.utf8.count),countStyle:.file))"
    }
    private func readFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            guard let attrs = try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
                  attrs.isRegularFile == true,let size = attrs.fileSize,size <= 2_097_152,
                  let handle = try? FileHandle(forReadingFrom:url) else { take(nil,from:""); return }
            defer { try? handle.close() }
            let bytes = try? handle.read(upToCount:2_097_153)
            take(bytes.flatMap { String(data:$0,encoding:.utf8) },from:"本地文件")
        }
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
                        Button("切换") { model.changeSource { try model.store.selectSource(source.id) } }
                            .disabled(!model.canChangeSource)
                        Button { draft.deletion = source } label: { Image(systemName:"trash") }
                            .disabled(!model.canChangeSource).accessibilityLabel("删除 " + source.name)
                    }
                }
                if model.online && model.sources.count > 1 { Text("断开后可切换或移除订阅。当前连接不受更新影响。").captionLabel() }
            }
            if model.joined { Text("断开后由新版接管订阅更新。").captionLabel() }
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading).panelSurface()
            .alert(item:$draft.deletion) { item in
                Alert(title:Text("移除「\(item.name)」？"),message:Text("将删除本机保存的地址、配置、回退版本和线路偏好。"),
                      primaryButton:.destructive(Text("移除")) { model.changeSource { try model.store.removeSource(item.id) } },
                      secondaryButton:.cancel(Text("取消")))
            }
            .onChange(of:model.syncing) { _,running in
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
            if let q = p.quota { quota(q) }
            HStack {
                Text(model.pending ? "已验证新版本，重连后生效" : model.updateText + (p.local == true ? " · 本地配置" : " · 每 \(p.refreshHours ?? 12) 小时更新")).captionLabel()
                Spacer()
                if model.canUndo {
                    Button("回退上一版") { model.rollback() }.disabled(!model.canChangeSource)
                }
                if p.local != true && !model.pending {
                    Button("立即更新") { model.update() }.keyboardShortcut("r").disabled(busy)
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
            HStack {
                if draft.content.isEmpty {
                    SecureField("HTTPS 订阅地址或节点链接",text:$draft.link).onSubmit(submit)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                } else {
                    Label(draft.content,systemImage:"lock.fill")
                    Button("清空") { draft.content = ""; draft.link = "" }
                    Spacer()
                }
                Button("粘贴内容") { take(NSPasteboard.general.string(forType:.string),from:"剪贴板") }
                Button("选择文件…",action:readFile)
            }
            Picker("导入方式",selection:$draft.mode) {
                Text("自动识别").tag("auto"); Text("仅节点").tag("nodes"); Text("同源双格式").tag("pair")
            }.pickerStyle(.segmented).labelsHidden().frame(width:330)
            Text(draft.mode == "pair" ? "用于同一地址可分别返回 Clash 与 sing-box 的订阅，交叉检查策略与规则。" :
                 draft.mode == "nodes" ? "丢弃原策略、规则和 DNS。私网直连，其他流量交给「节点选择」，使用系统 DNS。" :
                 "支持 Clash、sing-box JSON、节点链接和 Base64 列表。不兼容的策略会提示你选择处理方式。").captionLabel()
            HStack {
                Button(adding ? (model.online ? "验证并保存" : "验证并启用") : "验证并替换",action:submit)
                    .buttonStyle(.borderedProminent).disabled(draft.link.isEmpty)
                if !model.sources.isEmpty { Button("取消") { draft.reset() } }
                Text("地址和凭据仅存本机，转换无需第三方服务。").captionLabel()
            }
        }
    }
}
