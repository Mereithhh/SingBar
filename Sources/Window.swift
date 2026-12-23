import SwiftUI
import AppKit

struct MainWindow: View {
    @ObservedObject var model: Model
    @ObservedObject var dash: Dashboard
    private var example:Dashboard? { dash.example }
    private var showConnectivity:Bool {
        model.online && example == nil && (dash.page == .policies ||
            (dash.page == .overview && dash.replay == nil && dash.inspecting == nil))
    }
    var body: some View {
        content.sheet(isPresented:$dash.showingUpdates) { UpdatePanel() }
    }
    @ViewBuilder private var content:some View {
        if dash.showingSetup && model.sources.isEmpty && example == nil {
            Welcome(model:model,dash:dash)
        } else {
            dashboard.onAppear {
                if dash.showingSetup { dash.open(.overview) }
            }
        }
    }
    private var dashboard:some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            VStack(alignment:.leading,spacing:16) {
                HStack(spacing:10) {
                    if dash.origin != nil {
                        Button { dash.returnToFlow() } label: {
                            Label("返回连接",systemImage:"chevron.left")
                        }.buttonStyle(.borderless).keyboardShortcut("[",modifiers:.command)
                    }
                    Text(example != nil ? "离线示例" : dash.replay != nil ? "流量回放" : dash.page.rawValue)
                        .font(.system(size:23,weight:.semibold))
                    Spacer()
                    if dash.page == .overview {
                        if example != nil {
                            Text("示例数据 · 不改变网络").captionLabel()
                            Button("退出示例") { dash.example = nil }.keyboardShortcut(.cancelAction)
                        } else if dash.replay != nil {
                            Button { dash.replay = nil } label: {
                                Label("返回实时",systemImage:"waveform.path.ecg")
                            }.keyboardShortcut(.cancelAction)
                        }
                    }
                    if showConnectivity {
                        ConnectivityButton(model:model)
                    }
                    if dash.page.live && model.online {
                        Button { dash.locateApps() } label: {
                            Label(dash.locating ? "识别中…" : "识别应用",systemImage:"app.dashed")
                        }.buttonStyle(.borderless).disabled(dash.paused || dash.locating || dash.traffic.current.isEmpty || dash.filter == .ended)
                            .help("补查当前账户的活动连接。显示应用排行时，新连接最多每 5 秒自动补查一次。")
                    }
                    if example == nil && (dash.page == .overview || (dash.page == .flows && model.online)) {
                        Button { dash.paused.toggle() } label: {
                            Label(dash.paused ? "继续采样" : "暂停",systemImage:dash.paused ? "play.fill" : "pause.fill")
                        }.buttonStyle(.borderless).foregroundStyle(.secondary).controlSize(.small)
                            .help("仅暂停图表和连接列表采样")
                    }
                    if dash.page != .settings && example == nil {
                        Picker("路由模式",selection:Binding(get:{model.preferences.routing},set:model.setMode)) {
                            ForEach(Routing.allCases,id:\.self) { option in Text(option.title).tag(option) }
                        }.pickerStyle(.segmented).controlSize(.large).labelsHidden().frame(width:180)
                            .disabled(model.phase.busy || model.applying)
                    }
                }.frame(height:36)
                if let note = model.error ?? dash.samplingError ?? model.notice {
                    HStack(spacing:8) {
                        Image(systemName:(model.error ?? dash.samplingError) == nil ? "checkmark.circle" : "exclamationmark.triangle")
                        Text(note).lineLimit(2)
                        Spacer()
                        if let source = model.trialCandidate {
                            LocalTrialButton(model:model,source:source).buttonStyle(.borderedProminent).tint(Palette.green)
                        }
                        Button { model.error = nil; model.notice = nil; dash.samplingError = nil }
                            label: { Image(systemName:"xmark") }.buttonStyle(.plain).accessibilityLabel("关闭提示")
                    }.font(.system(size:12,weight:.medium)).foregroundStyle((model.error ?? dash.samplingError) == nil ? Palette.green : .orange)
                }
                if showConnectivity {
                    ConnectivityResult(model:model,choose:dash.page == .overview ? {
                        dash.groupID = model.profile?.primary
                        dash.open(.policies)
                        model.inspect()
                    } : nil)
                }
                if let ticket = dash.change, dash.replay == nil, dash.inspecting == nil {
                    ChangeReceipt(model:model,dash:dash,ticket:ticket,compact:true)
                }
                switch dash.page {
                case .overview:
                    Overview(model:model,dash:example ?? dash) { dash.confirmTunnel = true }
                case .flows:
                    HStack(spacing:12) {
                        FlowList(dash:dash,meters:dash.meters,online:model.online)
                        if dash.selected != nil { SelectedFlow(dash:dash,meters:dash.meters,model:model) }
                    }
                case .policies: PoliciesPage(model:model,dash:dash)
                case .rules: RulesPage(dash:dash,online:model.online)
                case .settings: PreferencesPage(model:model,updates:{ dash.showingUpdates = true })
                }
            }.padding(.horizontal,22).padding(.top,9).padding(.bottom,22)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .background(Color(nsColor:.windowBackgroundColor))
        }.frame(minWidth:944,minHeight:624)
            .font(.system(size:13)).tint(Palette.green)
            .onChange(of:model.sources.first?.id) { _,_ in
                dash.groupID = nil; dash.change = nil; dash.example = nil
            }
            .onChange(of:model.phase) { _,_ in dash.example = nil }
            .alert("切换到整机 TUN？",isPresented:$dash.confirmTunnel) {
                Button("保留本机代理",role:.cancel) {}
                Button(model.serviceInstalled ? "切换并重连" : "授权安装并切换") { model.switchToTunnel() }
                    .disabled(!model.canSwitchToTunnel)
            } message: {
                Text("整台 Mac 的流量将按当前路由模式分流，已有连接会中断。请先退出其他隧道客户端。"
                     + (model.serviceInstalled ? "" : "首次安装服务需要管理员批准，取消授权会保留本机代理。"))
            }
    }
    private var sidebar: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:9) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:36,height:36)
                Text("SingBar").font(.system(size:20,weight:.bold,design:.rounded))
            }.padding(.leading,5).padding(.bottom,19)
            ForEach(Array(Page.allCases.enumerated()),id:\.element) { i,page in
                Button {
                    dash.open(page)
                    if page == .policies { model.inspect() }
                } label: {
                    HStack(spacing:10) {
                        Image(systemName:page.icon).font(.system(size:14,weight:.medium)).frame(width:18)
                        Text(page.rawValue).font(.system(size:13,weight:dash.page == page ? .semibold : .regular))
                        Spacer()
                        if page == .flows && model.online && dash.page.live {
                            Text(String(dash.traffic.current.count)).font(.system(size:11,weight:.medium,design:.rounded))
                        }
                        if page == .settings && model.pending {
                            Circle().fill(Palette.green).frame(width:7,height:7)
                                .help("新配置已校验，点此查看").accessibilityLabel("订阅有更新")
                        }
                    }.padding(.horizontal,11).frame(height:36)
                        .foregroundStyle(dash.page == page ? Palette.green : Color.primary.opacity(0.78))
                        .background(dash.page == page ? Palette.green.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:9))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character(String(i+1))),modifiers:.command)
            }
            Spacer()
            if example != nil {
                VStack(alignment:.leading,spacing:6) {
                    Label("离线示例",systemImage:"play.circle").fontWeight(.semibold)
                    Text("此处只使用示例连接，切换和撤销不会修改实际策略。").captionLabel()
                }.padding(10)
            } else if let profile = model.profile {
                VStack(alignment:.leading,spacing:7) {
                    if model.sources.count > 1 {
                        SourceMenu(model:model) { dash.open(.settings) }.captionLabel()
                    } else {
                        Button { dash.open(.settings) } label: {
                            Label(model.sources.first?.name ?? "默认订阅",systemImage:"square.stack")
                                .lineLimit(1).captionLabel()
                        }.buttonStyle(.plain).help("管理订阅")
                    }
                    Text("主策略").captionLabel()
                    Button {
                        dash.groupID = profile.primary
                        dash.open(.policies)
                        model.inspect()
                    } label: {
                        HStack(spacing:4) {
                            Text(model.current[profile.primary ?? ""] ?? "选择线路")
                                .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                            Spacer()
                            Image(systemName:"chevron.right").font(.caption)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Text("\(profile.nodeCount) 个节点 · \(profile.ruleCount) 条规则").captionLabel()
                }.padding(10)
            }
            Divider().padding(.vertical,10)
            HStack(spacing:7) {
                Circle().fill(model.online ? (model.offline || model.unavailable ? Color.orange : Palette.green) : Color.secondary)
                    .frame(width:8,height:8)
                Text(model.statusText).fontWeight(.semibold)
            }.padding(.horizontal,8)
            if example != nil {
                Text("拖动曲线查看当时的连接").captionLabel().padding(.vertical,9)
            } else if model.phase == .off {
                Picker("连接方式",selection:Binding(get:{model.link},set:model.setLink)) {
                    ForEach(Link.allCases,id:\.self) { link in Text(link.rawValue).tag(link) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth:.infinity).padding(.vertical,6)
            } else if model.online && model.link == .local {
                Menu {
                    if model.browser.available(model) {
                        BrowserButton(model)
                        Divider()
                    }
                    Button("复制 HTTP 地址") { model.copyProxy() }
                    Button("复制 SOCKS5 地址") { model.copyProxy(socks:true) }
                    if !model.usingTrial {
                        Divider()
                        Button("改用整机 TUN…") { dash.confirmTunnel = true }.disabled(!model.canSwitchToTunnel)
                    }
                } label: {
                    Text(model.endpoint).font(.system(size:11,design:.monospaced))
                }.frame(height:34).help("复制应用代理地址或切换连接方式")
            } else {
                Text(model.subtitle).font(.system(size:11)).foregroundStyle(.secondary)
                    .lineLimit(2).frame(height:34).padding(.horizontal,7)
            }
            Button { model.toggle() } label: {
                Label(model.actionTitle,systemImage:model.phase.busy ? "xmark" : "power")
                    .font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
                    .frame(maxWidth:.infinity).frame(height:38)
                    .background(model.online ? Palette.ocean : Palette.action,in:RoundedRectangle(cornerRadius:11))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).keyboardShortcut(.return,modifiers:.command).disabled(!model.canToggle || example != nil)
        }.padding(.horizontal,13).padding(.top,12).padding(.bottom,20).frame(width:183)
            .background(Color(nsColor:.windowBackgroundColor).overlay(Color.primary.opacity(0.035)))
    }
}

struct RulesPage: View {
    @ObservedObject var dash: Dashboard
    let online: Bool
    var body: some View {
        let matched = dash.matchedRules
        let filtered = dash.matchingOnly && !matched.isEmpty
        let rows = (filtered ? matched : dash.rules).filter { rule in
            dash.search.isEmpty || [rule.kind,rule.payload,rule.target].joined(separator:" ").localizedCaseInsensitiveContains(dash.search)
        }
        VStack(spacing:0) {
            HStack {
                Text("内核规则 · \(dash.rules.count) 条").fontWeight(.semibold)
                Spacer()
                QueryField(text:$dash.search,prompt:"查找条件或目标").frame(width:268)
            }.padding(15)
            if let origin = dash.origin {
                HStack {
                    if origin.rule == "final" {
                        Text("该连接使用默认出口，没有单独的规则序号。")
                    } else if matched.isEmpty {
                        Text(dash.rules.isEmpty ? "正在读取规则…" : "没有完全一致的条件和动作，已显示规则列表。")
                    } else {
                        Text(matched.count == 1 ? "与该连接的条件和动作一致" : "有 \(matched.count) 条相同规则，内核未返回序号")
                        Spacer()
                        Button(filtered ? "查看全部" : "仅看匹配项") { dash.search = ""; dash.matchingOnly.toggle() }
                    }
                    Spacer(minLength:0)
                }.font(.system(size:12)).foregroundStyle(Palette.green).padding(.horizontal,16).padding(.bottom,12)
            }
            HStack {
                Text("顺序").frame(width:42)
                Text("类型").frame(width:112,alignment:.leading)
                Text("匹配条件")
                Spacer()
                Text("目标").frame(width:150,alignment:.leading)
            }.captionLabel().padding(.horizontal,14).frame(height:32).background(Palette.muted)
            if !online {
                Spacer()
                Text("连接后显示当前生效的规则").foregroundStyle(.secondary)
                Spacer()
            } else if rows.isEmpty && !dash.search.isEmpty {
                Spacer()
                Text("没有匹配的规则").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(rows) { rule in
                            HStack {
                                Text(String(rule.id)).monospacedDigit().foregroundStyle(.secondary).frame(width:42)
                                Text(rule.kind).frame(width:112,alignment:.leading)
                                Text(rule.payload).lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(rule.payload)
                                Spacer()
                                Text(rule.target).lineLimit(1).foregroundStyle(Palette.green).frame(width:150,alignment:.leading)
                            }.font(.system(size:12)).padding(.horizontal,14).frame(minHeight:42)
                                .background(matched.contains { $0.id == rule.id } ? Palette.green.opacity(0.10) : .clear)
                            Divider()
                        }
                    }
                }
            }
            Divider()
            Text("按实际执行顺序显示。订阅中相邻且指向同一出口的条件可能合并。")
                .captionLabel().padding(12).frame(maxWidth:.infinity,alignment:.leading)
        }.panelSurface()
    }
}

struct PoliciesPage: View {
    @ObservedObject var model: Model
    @ObservedObject var dash: Dashboard
    private var groups: [Group] {
        (model.profile?.sorted ?? []).filter { group in
            dash.search.isEmpty || group.tag.localizedCaseInsensitiveContains(dash.search) ||
                group.members.contains { $0.localizedCaseInsensitiveContains(dash.search) }
        }
    }
    private var chosen: Group? { groups.first { $0.tag == dash.groupID } ?? groups.first }
    var body: some View {
        VStack(spacing:14) {
            if dash.origin != nil {
                Text("切换策略后，新连接会采用新选择。原连接可能继续使用之前的出口。")
                    .captionLabel().frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack {
                QueryField(text:$dash.search,prompt:"搜索组或节点").frame(maxWidth:330)
                Spacer()
                if let chosen,model.online {
                    NodeTestButton(model:model,group:chosen.tag,title:"单测所选").controlSize(.large)
                }
                Button(model.checking ? "测速中…" : "全部测速") { model.check(force:true) }
                    .disabled(!model.online || model.checking || model.testingGroup != nil).controlSize(.large)
            }
            HStack(spacing:14) {
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(groups) { group in
                            Button { dash.groupID = group.id } label: {
                                HStack {
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(group.tag).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                        Text(model.current[group.tag] ?? (group.ordered ? "按序切换" : "自动测速"))
                                            .captionLabel().lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    if let ms = model.latencies[group.tag] { Text("\(ms) ms").captionLabel() }
                                }.padding(.horizontal,12).frame(height:53).contentShape(Rectangle())
                                    .background(chosen?.id == group.id ? Palette.green.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:10))
                            }.buttonStyle(.plain)
                        }
                    }.padding(8)
                }.frame(width:238).panelSurface()
                VStack(alignment:.leading,spacing:0) {
                    if let group = chosen {
                        HStack {
                            Text(group.tag).font(.system(size:16,weight:.semibold))
                            Spacer()
                            Text(group.adjustable ? "手动选择" : group.ordered ? "按顺序故障切换" : "延迟优选").captionLabel()
                        }.padding(16)
                        Divider()
                        ScrollView {
                            LazyVStack(spacing:1) {
                                ForEach(group.members.filter { member in
                                    dash.search.isEmpty || group.tag.localizedCaseInsensitiveContains(dash.search) ||
                                    member.localizedCaseInsensitiveContains(dash.search)
                                },id:\.self) { member in
                                    let picked = model.current[group.tag] == member
                                    Button { model.select(group,member) } label: {
                                        HStack(spacing:10) {
                                            Image(systemName:picked ? "checkmark.circle.fill" : group.adjustable ? "circle" : "minus")
                                                .foregroundStyle(picked ? Palette.green : .secondary)
                                            Text(member).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            if let sub = model.current[member] { Text(sub).captionLabel().lineLimit(1) }
                                            if let ms = model.nodeDelays[member] { Text("\(ms) ms").monospacedDigit().foregroundStyle(Palette.green) }
                                        }.padding(.horizontal,16).frame(height:43).contentShape(Rectangle())
                                            .background(picked ? Palette.green.opacity(0.08) : .clear)
                                    }.buttonStyle(.plain).disabled(!group.adjustable || model.phase.busy || model.applying)
                                }
                            }
                        }
                    } else {
                        Text("没有匹配的策略组").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).panelSurface()
            }
        }
    }
}
