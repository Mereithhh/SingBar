import SwiftUI

// A fixed chart position keeps a drag active across live and history views.
struct Overview: View {
    @ObservedObject var model:Model
    @ObservedObject var dash:Dashboard
    let switchScope:() -> Void
    var body:some View {
        GeometryReader { area in
            let side = max(300,min(352,area.size.width * 0.37))
            let playing = dash.replay != nil
            let device = dash.onDevice
            let rows = playing ? dash.contributors : []
            let selected = playing ? (rows.first { $0.id == dash.replay?.selected } ?? rows.first)?.row : dash.inspecting
            let details = !device && (playing || selected != nil)
            VStack(spacing:16) {
                HStack(spacing:14) {
                    ThroughputChart(dash:dash,meters:dash.meters,scope:device ? "本机网络" : model.link == .local ? "本机代理" : model.link.rawValue)
                    if device { DeviceSummary(dash:dash).frame(width:side) }
                    else if details { Color.clear.frame(width:side) }
                    else { Exits(dash:dash,meters:dash.meters).frame(width:side) }
                }.frame(height:247)
                if device {
                    DevicePanel(model:model,dash:dash)
                } else {
                    TrafficRanking(dash:dash,meters:dash.meters,model:model,selected:selected?.id,wide:!details,switchScope:switchScope)
                        .padding(.trailing,details ? side+14 : 0)
                }
            }.frame(width:area.size.width,height:area.size.height,alignment:.top)
                .overlay(alignment:.trailing) {
                    if details {
                        TrafficInspector(model:model,dash:dash,item:selected).frame(width:side)
                    }
                }
        }
    }
}

private struct TrafficRanking: View {
    @ObservedObject var dash:Dashboard
    @ObservedObject var meters:MeterUpdates
    @ObservedObject var model:Model
    let selected:String?
    let wide:Bool
    let switchScope:() -> Void
    var body:some View {
        let live = dash.replay == nil
        let byApp = live && wide && dash.rankApplications
        let rows = byApp ? [] : dash.contributors
        let down = dash.rankingDown
        let total = (down ? dash.displayedSample?.rate.down : dash.displayedSample?.rate.up) ?? 0
        let shown = rows.reduce(0.0) { $0 + (down ? $1.rate.down : $1.rate.up) }
        VStack(spacing:0) {
            HStack {
                if live && wide {
                    Picker("排行方式",selection:$dash.rankApplications) {
                        Text("按连接").tag(false)
                        Text("按应用").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:144)
                    if dash.paused { Text("采样已暂停").captionLabel() }
                } else {
                    Text(live ? (dash.paused ? "采样已暂停" : "实时连接") : down ? "这一秒谁在下载" : "这一秒谁在上传")
                        .font(.system(size:14,weight:.semibold))
                }
                Spacer()
                if live {
                    Picker("排行",selection:Binding(get:{down},set:{ dash.chartMode = $0 ? .down : .up })) {
                        Text("下载").tag(true)
                        Text("上传").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:124)
                    if wide {
                        Button("全部连接 ›") { dash.open(.flows) }.foregroundStyle(Palette.green)
                    }
                } else {
                    Button { dash.stepReplay(-1) } label: { Image(systemName:"chevron.left") }
                        .help("上一条采样").accessibilityLabel("上一条采样")
                    Text(dash.pinned.map { TimeText.clock($0.time) } ?? "—").monospacedDigit()
                    Button { dash.stepReplay(1) } label: { Image(systemName:"chevron.right") }
                        .help("下一条采样").accessibilityLabel("下一条采样")
                }
            }.buttonStyle(.borderless).padding(.horizontal,15).frame(height:46)
            Divider()
            if rows.isEmpty && wide && live && model.online && model.link == .local && !model.offline &&
                !dash.paused && dash.samplingError == nil && dash.traffic.current.isEmpty && total == 0 {
                let chrome = model.browser.available(model)
                VStack(spacing:12) {
                    Text(chrome ? "打开网页，看看它走哪条线路" : "正在等待应用使用代理")
                        .font(.system(size:16,weight:.semibold))
                    Text(chrome ? model.browser.hint : "在应用的代理设置中填入 \(model.endpoint)，然后重新发起请求。")
                        .foregroundStyle(.secondary).textSelection(.enabled)
                    HStack(spacing:12) {
                        if chrome {
                            BrowserButton(model).buttonStyle(.borderedProminent).controlSize(.large)
                            Menu("其他应用 · \(model.endpoint)") {
                                Button("复制 HTTP 地址") { model.copyProxy() }
                                Button("复制 SOCKS5 地址") { model.copyProxy(socks:true) }
                            }.fixedSize()
                            if !model.usingTrial {
                                Button("改用整机 TUN…",action:switchScope).disabled(!model.canSwitchToTunnel)
                            }
                        } else {
                            Button("复制 HTTP 地址") { model.copyProxy() }
                            Button("复制 SOCKS5 地址") { model.copyProxy(socks:true) }
                            if !model.usingTrial {
                                Button("改用整机 TUN…",action:switchScope)
                                    .buttonStyle(.borderedProminent).disabled(!model.canSwitchToTunnel)
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if byApp && !dash.traffic.current.isEmpty {
                ApplicationRanking(dash:dash,groups:dash.applications,down:down,total:total)
            } else if rows.isEmpty {
                VStack(spacing:7) {
                    Text(total > 0 ? "这次采样未捕获对应连接" : live ? (down ? "当前没有下载" : "当前没有上传") : "这一秒没有流量")
                    if live && model.link == .local { Text("仅统计使用 \(model.endpoint) 的应用").captionLabel() }
                }.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    VStack(spacing:3) {
                        ForEach(rows) { item in
                            let rate = down ? item.rate.down : item.rate.up
                            let fraction = rate / max(1,total,shown)
                            Button {
                                if live { dash.inspecting = item.row }
                                else { dash.replay?.selected = item.id }
                            } label: {
                                HStack(spacing:9) {
                                    Image(systemName:icon(item.row))
                                        .foregroundStyle(item.row.direct ? Color.secondary : Palette.green)
                                        .frame(width:29,height:29).background(Palette.muted,in:RoundedRectangle(cornerRadius:8))
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(item.row.host).fontWeight(.semibold).truncationMode(.middle)
                                        Text(item.row.app.isEmpty ? "未识别应用" : item.row.app).captionLabel()
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    Text(wide ? item.row.path : item.row.exit).captionLabel().truncationMode(.middle)
                                        .frame(maxWidth:wide ? 220 : 92,alignment:.trailing)
                                    if wide {
                                        Text((down ? "↑ " : "↓ ") + Transfer.display(down ? item.rate.up : item.rate.down,speed:true))
                                            .captionLabel().monospacedDigit().frame(width:99,alignment:.trailing)
                                    }
                                    VStack(alignment:.trailing,spacing:5) {
                                        Text((wide ? (down ? "↓ " : "↑ ") : "") + Transfer.display(rate,speed:true)).font(.system(size:12,weight:.medium)).monospacedDigit()
                                        GeometryReader { box in
                                            Capsule().fill(Palette.muted).overlay(alignment:.leading) {
                                                Capsule().fill(Palette.green).frame(width:box.size.width*fraction)
                                            }
                                        }.frame(height:4)
                                    }.frame(width:wide ? 128 : 89)
                                }.lineLimit(1).padding(.horizontal,10).frame(height:54)
                                    .background(selected == item.id ? Palette.green.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:9))
                                    .overlay(alignment:.leading) {
                                        if selected == item.id { Capsule().fill(Palette.green).frame(width:3,height:34) }
                                    }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help(item.row.host + " · " + item.row.path)
                        }
                    }.padding(7)
                }
            }
            Divider()
            HStack {
                if byApp {
                    Text("按应用名合计 · 点一行查看连接")
                    Spacer()
                    let measured = dash.applications.reduce(0.0) { $0 + (down ? $1.speed.down : $1.speed.up) }
                    if total - measured >= 1 {
                        Text("未捕获 " + Transfer.display(total-measured,speed:true))
                            .help("短连接或未取得连续采样的流量可能无法计入排行")
                    } else if measured - total >= 1 { Text("连接与总量采样不同步") }
                    else { Text(dash.lookupNote ?? "仅统计采样到的活动连接") }
                } else {
                    Text(down ? "下载速率前 5 条" : "上传速率前 5 条")
                    Spacer()
                    if total-shown >= 1 { Text("其余或未捕获 " + Transfer.display(total-shown,speed:true)) }
                    else if shown-total >= 1 { Text("连接与总量采样不同步") }
                    else if let first = rows.first,total > 0 {
                        let share = (down ? first.rate.down : first.rate.up) / total
                        Text("首位占 \(Int((share*100).rounded()))%")
                    }
                }
            }.captionLabel().padding(.horizontal,14).frame(height:35)
        }.panelSurface()
    }
    private func icon(_ row:Connection) -> String {
        let app = row.app.lowercased()
        if app.contains("terminal") || app == "git" || app.contains("终端") { return "terminal" }
        if app.contains("node") { return "shippingbox" }
        if app.contains("safari") { return "safari" }
        return row.direct ? "arrow.up.right" : "arrow.triangle.branch"
    }
}

private struct InspectorTime:View {
    @ObservedObject var dash:Dashboard
    @ObservedObject var feed:TrafficFeed
    let inbound:String
    var body:some View {
        Text([dash.displayedSample.map { TimeText.clock($0.time) } ?? "",inbound]
            .filter { !$0.isEmpty }.joined(separator:" · ")).captionLabel()
    }
}

private struct TrafficInspector: View {
    @ObservedObject var model:Model
    @ObservedObject var dash:Dashboard
    let item:Connection?
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            if let item {
                ScrollView {
                    VStack(alignment:.leading,spacing:6) {
                        HStack {
                            Text("这条连接为什么走这里").captionLabel()
                            Spacer()
                            if dash.replay == nil {
                                Button { dash.inspecting = nil } label: { Image(systemName:"xmark.circle") }
                                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("关闭详情")
                            }
                        }
                        Text(item.host).font(.system(size:19,weight:.semibold)).textSelection(.enabled)
                        Text(item.destination + " · " + item.transport).captionLabel().textSelection(.enabled)
                        VStack(alignment:.leading,spacing:0) {
                            step(item.app.isEmpty ? "未识别应用" : item.app) {
                                InspectorTime(dash:dash,feed:dash.feed,inbound:item.inbound)
                            }
                            step(item.explanation) {
                                DisclosureGroup("规则原文") {
                                    Text(item.rule).textSelection(.enabled).font(.system(size:11,design:.monospaced))
                                        .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,5)
                                }.font(.system(size:12))
                            }
                            step(item.path,last:true) { Text(dash.replay == nil ? "当前连接的实际出口链" : "采样时的实际出口链").captionLabel() }
                        }.padding(.top,18)
                        if dash.replay == nil && dash.exampleGroup == nil {
                            Menu("查看相关连接") {
                                RelatedActions(dash:dash,item:item)
                            }.fixedSize().padding(.top,8)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,3)
                }
                Divider()
                RouteControls(model:model,dash:dash,row:item)
            } else {
                ContentUnavailableView("没有选中连接",systemImage:"waveform.path.ecg",
                    description:Text("在曲线上拖动，查看有流量的时刻"))
            }
            if let ticket = dash.change {
                Divider()
                ChangeReceipt(model:model,dash:dash,ticket:ticket,compact:false)
            }
        }.padding(18).frame(maxHeight:.infinity,alignment:.top).panelSurface()
    }
    private func step<Content:View>(_ text:String,last:Bool=false,@ViewBuilder content:()->Content) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(text).fontWeight(.medium).foregroundStyle(last ? Palette.green : Color.primary)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            content()
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.leading,21).padding(.bottom,last ? 2 : 18)
        .overlay(alignment:.topLeading) {
            ZStack(alignment:.top) {
                if !last { Rectangle().fill(Palette.green.opacity(0.4)).frame(width:1).offset(y:7) }
                Circle().fill(last ? Palette.green : Palette.surface)
                    .overlay(Circle().stroke(Palette.green,lineWidth:1.6)).frame(width:8,height:8).padding(.top,4)
            }.frame(width:12)
        }
    }
}

struct RouteControls: View {
    @ObservedObject var model:Model
    @ObservedObject var dash:Dashboard
    let row:Connection
    private final class Selection:ObservableObject {
        @Published var groupID:String?
        @Published var choice:String?
    }
    @StateObject private var pick = Selection()
    private var groups:[Group] {
        let available = dash.exampleGroup.map { [$0] } ?? model.profile?.groups ?? []
        return row.route.compactMap { name in available.first { $0.tag == name && $0.adjustable } }
    }
    var body:some View {
        let groups = groups
        VStack(alignment:.leading,spacing:9) {
            if let group = groups.first(where:{$0.id == pick.groupID}) ?? groups.first {
                if groups.count > 1 {
                    Picker("策略组",selection:Binding(get:{group.id},set:{ pick.groupID=$0; pick.choice=nil })) {
                        ForEach(groups) { Text($0.tag).tag($0.id) }
                    }
                } else { Text(group.tag).fontWeight(.semibold).lineLimit(1).help(group.tag) }
                if let current = dash.exampleGroup != nil ? (dash.change?.selected ?? group.members.first) : model.current[group.tag] {
                    Text("目前选择 · " + current).foregroundStyle(Palette.green).lineLimit(1).help(current)
                    let options = group.members.filter { $0 != current }
                    if let next = pick.choice.flatMap({ options.contains($0) ? $0 : nil }) ?? options.first {
                        Text("影响同组所有新连接，现有连接可能沿用原出口。").captionLabel().fixedSize(horizontal:false,vertical:true)
                        if dash.exampleGroup == nil {
                            Picker("切换到",selection:Binding(get:{next},set:{pick.choice=$0})) {
                                ForEach(options,id:\.self) { member in Text(member).tag(member) }
                            }.labelsHidden().frame(maxWidth:.infinity)
                        }
                        if dash.exampleGroup == nil || dash.change == nil {
                            Button { dash.switchRoute(row,model:model,group:group,from:current,to:next) } label: {
                                Text("切到 " + next).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                                    .foregroundStyle(.white).padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:37)
                                    .background(Palette.action,in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(model.applying || model.phase.busy || dash.paused).help("切到 " + next)
                        }
                    }
                } else { Text("等待内核返回当前选择").captionLabel() }
            } else {
                Label(row.direct ? "这条连接直接访问目标" : "此链路没有可手动选择的策略组",
                      systemImage:row.direct ? "arrow.up.right" : "info.circle").foregroundStyle(.secondary)
            }
        }.onChange(of:row.id) { _,_ in pick.groupID = nil; pick.choice = nil }
    }
}

struct ChangeReceipt: View {
    @ObservedObject var model:Model
    @ObservedObject var dash:Dashboard
    let ticket:RouteChange
    let compact:Bool
    private var valid:Bool { dash.exampleGroup != nil || model.current[ticket.group.tag] == ticket.selected }
    private var message:String {
        if !valid { return "这组选择已改变" }
        if let r = ticket.evidence { return (ticket.target.app.isEmpty ? "已核对目标出口 · " : "已核对应用和出口 · ") + r.exit }
        if let r = ticket.different { return "新连接走了其他路径 · " + r.exit }
        if !dash.page.live || dash.paused { return "采样暂停 · 尚未验证" }
        if ticket.timedOut(at:dash.traffic.last) { return "30 秒内未确认匹配的新连接" }
        if ticket.awaitingApp { return "同一目标出现新连接，尚未确认应用" }
        return "已选择 · 等待新连接"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Image(systemName:ticket.evidence == nil || !valid ? "clock" : "checkmark.circle.fill")
                    .foregroundStyle(ticket.evidence == nil || !valid ? Color.orange : Palette.green)
                Text(message).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(message)
                Spacer(minLength:3)
                if valid {
                    Button("撤销切换") { dash.undoRoute(model:model) }
                        .disabled(model.applying || model.phase.busy).help("恢复 " + ticket.previous)
                }
                if dash.exampleGroup == nil {
                    Button { dash.change = nil } label: { Image(systemName:"xmark.circle") }.help("收起验证结果")
                }
            }.buttonStyle(.borderless).font(.system(size:12))
            let timedOut = ticket.timedOut(at:dash.traffic.last)
            let detail = ticket.evidence?.path ?? ticket.different?.path ?? (timedOut ? "可在连接列表核对出口" : "再次访问以核对出口")
            Text(ticket.target.host + " · " + detail).captionLabel().lineLimit(compact ? 1 : 2).help(detail)
            if dash.exampleGroup != nil && ticket.evidence == nil {
                Button("模拟一次新连接") { ReplayDemo.simulate(dash,ticket:ticket) }.controlSize(.large)
            }
        }
    }
}

@MainActor extension Dashboard {
    func switchRoute(_ row:Connection,model:Model,group:Group,from current:String,to next:String) {
        guard !paused, row.route.contains(group.tag), group.adjustable, current != next,
              group.members.contains(current),group.members.contains(next) else { return }
        let ticket = { (date:Date) in
            RouteChange(target:row,group:group,previous:current,selected:next,since:date)
        }
        if exampleGroup != nil { change = ticket(Date()); return }
        let revision = sessionRevision
        model.select(group,next,expecting:current) { [weak self] in
            if self?.sessionRevision == revision { self?.change = ticket(Date()) }
        }
    }
    func undoRoute(model:Model) {
        guard let ticket = change else { return }
        if exampleGroup != nil { change = nil; return }
        model.select(ticket.group,ticket.previous,expecting:ticket.selected) { [weak self] in
            if self?.change?.since == ticket.since { self?.change = nil }
        }
    }
}
