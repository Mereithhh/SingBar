import SwiftUI
import AppKit

struct QueryField: View {
    @Binding var text: String
    var prompt = "域名、应用、规则或出口"
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing:7) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt,text:$text).textFieldStyle(.plain).focused($focused)
                .onExitCommand { text = ""; focused = false }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("清除搜索")
            } else { Text("⌘F").font(.system(size:11)).foregroundStyle(.tertiary) }
        }.padding(.horizontal,10).frame(height:32).background(Palette.muted,in:RoundedRectangle(cornerRadius:9))
         .background(Button("") { focused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true))
    }
}

struct FlowList: View {
    @ObservedObject var dash: Dashboard
    @ObservedObject var meters: MeterUpdates
    var online: Bool
    private var categories:some View {
        Picker("连接分类",selection:$dash.filter) {
            ForEach(FlowFilter.allCases,id:\.self) { f in Text(f.rawValue).tag(f) }
        }.labelsHidden()
    }
    private func header(_ label: String, _ key: Dashboard.SortKey) -> some View {
        Button {
            if dash.sortBy == key { dash.descending.toggle() }
            else { dash.sortBy = key; dash.descending = key != .host && key != .route }
        } label: {
            HStack(spacing:3) {
                Text(label)
                if dash.sortBy == key { Image(systemName:dash.descending ? "arrow.down" : "arrow.up").font(.system(size:9)) }
            }
        }.buttonStyle(.plain)
    }
    var body: some View {
        let rows = dash.rows
        let compact = dash.chosen != nil
        let live = dash.showingRates
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                ViewThatFits(in:.horizontal) {
                    categories.pickerStyle(.segmented).fixedSize()
                    categories.pickerStyle(.menu).frame(width:110)
                }.layoutPriority(1)
                 .help("「传输中」只列出最近一次采样有上传或下载的连接")
                if dash.filter != .ended {
                    Picker("流量单位",selection:$dash.displayRates) {
                        Text("实时").tag(true)
                        Text("累计").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Spacer(minLength:0)
                QueryField(text:$dash.search,prompt:compact ? "搜索" : "域名、应用、规则或出口")
                    .frame(minWidth:118,maxWidth:260)
            }.padding(14)
            if rows.query.filtered { subtotal(rows) }
            HStack(spacing:10) {
                header("目的地",.host).frame(maxWidth:.infinity,alignment:.leading)
                if !compact { Text("命中规则").frame(maxWidth:.infinity,alignment:.leading) }
                header("实际出口",.route).frame(width:compact ? 92 : 126,alignment:.leading)
                header(live ? "下载速率" : "累计下载",.down).frame(width:86,alignment:.trailing)
                header(live ? "上传速率" : "累计上传",.up).frame(width:86,alignment:.trailing)
                if !compact { header("开始时间",.start).frame(width:64,alignment:.trailing) }
            }.captionLabel().padding(.horizontal,18).frame(height:30).background(Palette.muted)
            if rows.isEmpty {
                VStack(spacing:9) {
                    Image(systemName:online ? "waveform.path.ecg" : "cable.connector.slash").font(.system(size:23))
                    Text(emptyMessage(rows))
                        .font(.system(size:13,weight:.medium))
                }.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(rows) { row in
                            Button { dash.focus(row) } label: {
                                FlowCell(row:row,compact:compact,live:live,selected:row.id == dash.selected)
                                    .equatable()
                            }
                                .buttonStyle(.plain).help(row.host + " · " + row.path)
                                .contextMenu {
                                    Button("查看分流详情") { dash.focus(row) }
                                    RelatedActions(dash:dash,item:row)
                                    Divider()
                                    Button("复制地址") { copyValue(row.host) }
                                    Button("复制出口链") { copyValue(row.path) }
                                }
                                .overlay(alignment:.bottom) { Divider().padding(.horizontal,18) }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text(dash.filter == .transferring ? "传输中 \(rows.count) / \(dash.traffic.current.count) 条" : "\(rows.count) 条")
                Spacer()
                if dash.filter == .ended {
                    Text("最近 15 分钟 · 最多 256 条")
                } else {
                    Text("已识别应用 \(rows.identified) 条")
                    Text(dash.lookupNote ?? (dash.paused ? "暂停采样" : live && dash.traffic.rate == nil ? "等待连续采样" : "每秒采样"))
                }
            }.captionLabel().frame(height:33).padding(.horizontal,16)
        }.panelSurface()
    }
    private func emptyMessage(_ rows:FlowRows) -> String {
        if !online { return "连接后查看每条请求的去向" }
        if dash.paused { return "已暂停采样" }
        if dash.filter == .ended { return "暂无已结束的采样连接" }
        if dash.filter == .transferring {
            if dash.traffic.rate == nil { return "等待连续采样" }
            if rows.query.search.isEmpty && rows.query.scope == nil { return "最近一次采样没有正在传输的连接" }
        }
        return rows.query.filtered ? "没有匹配的连接" : "等待新连接"
    }
    private func subtotal(_ rows:FlowRows) -> some View {
        HStack(spacing:8) {
            if let scope = rows.query.scope {
                Button { dash.scope = nil } label: {
                    HStack(spacing:6) {
                        Text(scope.label).lineLimit(1).truncationMode(.middle)
                        Image(systemName:"xmark.circle.fill")
                    }.foregroundStyle(Palette.green)
                }.buttonStyle(.plain).help(scope.label + " · 清除筛选")
            }
            Spacer(minLength:0)
            if rows.query.live && rows.measured < rows.count {
                Text("\(rows.measured)/\(rows.count) 条有速率").foregroundStyle(.secondary)
            } else { Text("筛选合计").foregroundStyle(.secondary) }
            Text("↓ " + (rows.measured == 0 ? "—" : Transfer.display(rows.subtotal.down,speed:rows.query.live)))
                .foregroundStyle(Palette.green)
            Text("↑ " + (rows.measured == 0 ? "—" : Transfer.display(rows.subtotal.up,speed:rows.query.live)))
                .foregroundStyle(.primary)
        }.font(.system(size:12,weight:.medium)).monospacedDigit().lineLimit(1)
            .padding(.horizontal,16).padding(.bottom,10)
            .help("只合计列表中可测量的连接。应用按识别出的名称匹配，可能漏掉短连接或未识别的应用。")
    }
}

// With a long-lived table, unchanged rows can keep their labels, icons and
// formatted rates. Selection and display mode are part of the value too.
private struct FlowCell:View,Equatable {
    let row:Connection
    let compact:Bool
    let live:Bool
    let selected:Bool
    private func amount(_ value:Double?,color:Color) -> some View {
        // Dim only the glyphs. Per-cell view opacity adds a transparency
        // layer for every idle rate in a mostly stationary connection list.
        let ink:Color = live ? ((value ?? 0) > 0 ? color : .primary.opacity(0.54)) : .primary
        return Text(value.map { Transfer.display($0,speed:live) } ?? "—")
            .foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.8).frame(width:86,alignment:.trailing)
    }
    var body:some View {
        let value = live ? row.rate : row.bytes
        return HStack(spacing:10) {
            HStack(spacing:9) {
                Image(systemName:row.direct ? "arrow.up.right" : "arrow.triangle.branch")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(row.direct ? Color.secondary : Palette.green)
                    .frame(width:26,height:26)
                    .background(row.direct ? Palette.muted : Palette.green.opacity(0.10),in:RoundedRectangle(cornerRadius:8))
                VStack(alignment:.leading,spacing:2) {
                    Text(row.host).font(.system(size:12.5,weight:.medium)).lineLimit(1).truncationMode(.middle)
                    Text([row.app,row.transport,row.inbound].filter { !$0.isEmpty }.joined(separator:" · "))
                        .font(.system(size:10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !compact {
                Text(row.rule).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,alignment:.leading).help(row.rule)
            }
            Text(row.exit).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(row.direct ? Color.secondary : Palette.green)
                .frame(width:compact ? 92 : 126,alignment:.leading)
            amount(value?.down,color:Palette.green)
            amount(value?.up,color:.orange)
            if !compact {
                Text(TimeText.timestamp(row.started)).foregroundStyle(.secondary).frame(width:64,alignment:.trailing)
            }
        }.font(.system(size:11.5)).monospacedDigit().lineLimit(1)
            .padding(.horizontal,18).frame(height:48)
            .background(selected ? Palette.green.opacity(0.11) : .clear).contentShape(Rectangle())
    }
}

func copyValue(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text,forType:.string)
}
struct RelatedActions:View {
    let dash:Dashboard
    let item:Connection
    var body:some View {
        if !item.app.isEmpty {
            Button("只看此应用") { dash.showRelated(.application(item.app),ended:!item.active) }
        }
        if item.host != "未知地址" {
            Button("只看此目标") { dash.showRelated(.host(item.host),ended:!item.active) }
        }
        if !item.route.isEmpty {
            Button("只看此出口") { dash.showRelated(.exits([item.exit]),ended:!item.active) }
        }
    }
}
struct SelectedFlow: View {
    @ObservedObject var dash:Dashboard
    @ObservedObject var meters:MeterUpdates
    let model:Model
    var body:some View {
        if let item = dash.chosen { FlowDetails(dash:dash,model:model,item:item) }
    }
}
private struct FlowDetails: View {
    @ObservedObject var dash: Dashboard
    @ObservedObject var model: Model
    let item: Connection
    private var groups:[Group] {
        item.route.compactMap { name in model.profile?.groups.first { $0.tag == name } }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("分流详情").font(.headline)
                Spacer()
                Button { dash.selected = nil } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("收起详情")
            }
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.host).font(.system(size:14,weight:.semibold)).lineLimit(2)
                            .truncationMode(.middle).textSelection(.enabled).help(item.host)
                        let app = item.app.isEmpty ? (dash.locating ? "正在识别…" : "未识别应用") : item.app
                        Text([app,item.transport,item.inbound].filter { !$0.isEmpty }.joined(separator:" · "))
                            .captionLabel().lineLimit(2).textSelection(.enabled)
                            .help(item.matchedApp == nil ? app : app + " · 系统匹配")
                    }
                    if item.active, let rate = item.rate {
                        detail(dash.paused ? "暂停时速率" : "实时速率","↓ " + Transfer.display(rate.down,speed:true) +
                               "     ↑ " + Transfer.display(rate.up,speed:true))
                    }
                    Menu("查看相关连接") {
                        RelatedActions(dash:dash,item:item)
                    }.fixedSize()
                    detail("命中规则",item.explanation)
                    Button { dash.follow(item) } label: {
                        Label(item.ruleKey == "final" ? "查看分流规则" : "定位规则",systemImage:"list.bullet.rectangle")
                    }.buttonStyle(.borderless)
                    detail("出口链",item.path)
                    if groups.contains(where:\.adjustable) {
                        RouteControls(model:model,dash:dash,row:item)
                    }
                    ForEach(groups) { group in
                        Button {
                            dash.follow(item,group:group)
                            model.inspect()
                        } label: {
                            HStack {
                                Text(group.adjustable ? "查看" : group.ordered ? "按序" : "测速").captionLabel()
                                Text(group.tag).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Image(systemName:"chevron.right")
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(Palette.green).help("查看策略组 · " + group.tag)
                    }
                    Divider()
                    detail("连接地址",item.destination)
                    detail("开始时间",TimeText.timestamp(item.started))
                    detail("传输量","↓ " + Transfer.display(item.bytes.down) + "     ↑ " + Transfer.display(item.bytes.up))
                    DisclosureGroup("规则原文") {
                        Text(item.rule).textSelection(.enabled).font(.system(size:11,design:.monospaced))
                    }.font(.system(size:12))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if item.active {
                Button("断开这条连接",role:.destructive) { dash.closeSelected(item.id) }
                    .controlSize(.large).disabled(dash.paused)
            } else { Label("连接已结束",systemImage:"clock").foregroundStyle(.secondary) }
        }.padding(17).frame(width:242).panelSurface()
    }
    private func detail(_ label: String,_ value: String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).captionLabel()
            Text(value).font(.system(size:12.5,weight:.medium)).lineLimit(6)
                .textSelection(.enabled).fixedSize(horizontal:false,vertical:true).help(value)
        }
    }
}
