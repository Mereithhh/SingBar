import SwiftUI
import AppKit

private let teal = Color(red: 0.02, green: 0.56, blue: 0.51)
private let mint = Color(red: 0.38, green: 0.94, blue: 0.78)
private let ink = Color(red: 0.055, green: 0.145, blue: 0.18)

struct Signal: View {
    let online: Bool
    var body: some View {
        Canvas { context, size in
            for i in 0..<6 {
                let y = CGFloat(i) * 5
                var path = Path()
                path.move(to: CGPoint(x: -1, y: size.height - 13 + y))
                path.addCurve(to: CGPoint(x: size.width + 1, y: 14 + y),
                              control1: CGPoint(x: size.width * 0.60, y: size.height - 5 + y),
                              control2: CGPoint(x: size.width * 0.52, y: 4 + y))
                context.stroke(path, with: .color((online ? mint : .white).opacity(0.055 + 0.024 * Double(i))), lineWidth: 1)
            }
        }.accessibilityHidden(true)
    }
}

struct Panel: View {
    @ObservedObject var model: Model
    var openWindow: ()->Void = {}
    var openSubscription: ()->Void = {}
    @FocusState private var focus: Bool
    private var filtered: [Group] {
        let key = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (model.profile?.sorted ?? []).filter {
            key.isEmpty || $0.tag.localizedCaseInsensitiveContains(key) || $0.members.contains { $0.localizedCaseInsensitiveContains(key) }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            topBar.padding(.horizontal, 17).frame(height: 46)
            banner.padding(.horizontal, 14)
            HStack(spacing: 14) {
                if model.phase == .off {
                    Picker("连接方式", selection: Binding(get: { model.link }, set: model.setLink)) {
                        ForEach(Link.allCases, id: \.self) { link in Text(link.rawValue).tag(link) }
                    }.pickerStyle(.menu).frame(maxWidth: 138)
                } else {
                    Label(model.link == .tun ? "整机流量" : model.link == .system ? "系统代理" : "本机端口", systemImage: model.link == .tun ? "desktopcomputer" : model.link == .system ? "globe" : "cable.connector")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        .help("断开后可切换连接方式")
                }
                Spacer(minLength: 0)
                Picker("出站模式", selection: Binding(get: { model.preferences.routing }, set: model.setMode)) {
                    ForEach(Routing.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }.pickerStyle(.segmented).disabled(model.phase.busy || model.applying)
            }
            .labelsHidden().controlSize(.large).padding(.horizontal, 15).padding(.vertical, 13)
            if let message = model.error ?? model.notice {
                HStack(spacing: 7) {
                    Image(systemName: model.error != nil ? "exclamationmark.circle" : "checkmark.circle")
                    Text(message).font(.system(size: 11.5, weight: .medium)).lineLimit(2)
                    Spacer(minLength: 0)
                    if let source = model.trialCandidate {
                        LocalTrialButton(model:model,source:source).controlSize(.small)
                    }
                    Button { model.error = nil; model.notice = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("关闭提示")
                }
                .foregroundStyle(model.error != nil ? Color.orange : teal)
                .padding(.horizontal, 18).padding(.bottom, 8)
            }
            Divider().padding(.horizontal, 16)
            if model.profile != nil {
                sectionBar
                if model.connectivity != nil || model.connectivityTask != nil {
                    ConnectivityResult(model:model,compact:true).padding(.horizontal,14).padding(.bottom,6)
                }
                if filtered.isEmpty {
                    Spacer()
                    Text("未找到匹配的组或节点").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(filtered) { group in row(group) }
                        }.padding(.horizontal, 9).padding(.bottom, 5)
                    }
                }
            } else {
                Spacer()
                Image(systemName: "arrow.down.doc").font(.title).foregroundStyle(teal)
                Text("添加订阅后即可连接").font(.headline).padding(.vertical, 8)
                Button(model.syncing ? "正在校验…" : "添加订阅",action:openSubscription)
                    .disabled(model.syncing || model.phase == .testing)
                Spacer()
            }
            Divider()
            footer
        }
        .font(.system(size: 13)).tint(teal)
        .frame(width: 380, height: 558).background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.inspect() }
    }
    private var topBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 16, weight: .semibold)).foregroundStyle(teal)
            Text("SingBar").font(.system(size: 15, weight: .bold, design: .rounded))
            Button("打开主窗口",action:openWindow).buttonStyle(.plain)
                .font(.system(size:12,weight:.medium)).foregroundStyle(teal).keyboardShortcut("o")
            Spacer()
            if model.pending { Text("订阅有更新").font(.caption).foregroundStyle(.secondary) }
            Button {
                model.copyProxy()
            } label: { Image(systemName: "doc.on.doc").frame(width: 24, height: 24) }
            .buttonStyle(.plain).help("复制本机代理地址").accessibilityLabel("复制本机代理地址")
            .disabled(model.trialCandidate != nil)
            Menu {
                if model.browser.available(model) {
                    BrowserButton(model)
                    Divider()
                }
                Button("整机短测（自动断开）") { model.testTunnel() }
                    .disabled(model.phase != .off || model.profile == nil || model.syncing)
                Divider()
                Button("管理订阅",action:openSubscription)
                Button("回到上版配置") { model.rollback() }
                    .disabled(!model.canUndo || model.phase != .off || model.syncing)
                Divider()
                Button(model.online ? "断开并退出 SingBar" : "退出 SingBar") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多选项")
        }
    }
    private var banner: some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle().fill(model.online ? mint : Color.white.opacity(0.46)).frame(width: 8, height: 8)
                    Text(model.statusText).font(.system(size: 22, weight: .semibold))
                }
                Text(model.subtitle).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            }
            Spacer()
            Button { model.toggle() } label: {
                HStack(spacing: 5) {
                    if model.phase.busy { ProgressView().controlSize(.small) }
                    else { Image(systemName: "power").font(.system(size: 13, weight: .bold)) }
                    Text(model.actionTitle).fontWeight(.semibold)
                }.frame(width: 104, height: 37).foregroundStyle(ink)
                 .background(model.online ? Color.white.opacity(0.90) : mint, in: Capsule())
                 .contentShape(Capsule())
            }
            .disabled(!model.canToggle)
            .buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 18).frame(height: 95).foregroundStyle(.white)
        .background {
            ZStack {
                LinearGradient(colors: [ink, model.online ? Color(red: 0.0, green: 0.35, blue: 0.32) : Color(red: 0.14, green: 0.25, blue: 0.32)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Signal(online: model.online)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
    private var sectionBar: some View {
        HStack(spacing: 8) {
            if model.filtering {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索策略组或节点", text: $model.query).textFieldStyle(.plain).focused($focus)
                    .onExitCommand { model.filtering = false; model.query = "" }
            } else {
                Text("策略组").font(.system(size: 13, weight: .semibold))
                Text(String(model.profile?.groups.count ?? 0)).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
                Spacer()
                if model.online {
                    ConnectivityButton(model:model).font(.system(size:12))
                    Menu {
                        if let main = model.profile?.primary { NodeTestButton(model:model,group:main) }
                        Button("全部测速") { model.check(force:true) }
                    } label: {
                        Label(model.checking ? "测速中" : "节点测速",systemImage:"waveform.path.ecg")
                    }.menuStyle(.borderlessButton).fixedSize().font(.system(size:12))
                        .disabled(model.checking || model.testingGroup != nil)
                }
            }
            Button {
                model.filtering.toggle()
                model.query = ""
                focus = model.filtering
            } label: { Image(systemName: model.filtering ? "xmark.circle.fill" : "magnifyingglass").frame(width: 24, height: 24) }
                .keyboardShortcut("f").buttonStyle(.plain).accessibilityLabel(model.filtering ? "清除搜索" : "搜索策略组")
        }.padding(.horizontal, 18).frame(height: 38)
    }
    private func row(_ group: Group) -> some View {
        let primary = group.tag == model.profile?.primary
        let value = model.current[group.tag] ?? (group.ordered ? "按顺序切换" : "自动测速")
        return HStack(spacing: 9) {
            Image(systemName: primary ? "location.fill" : group.adjustable ? "slider.horizontal.3" : group.ordered ? "arrow.triangle.swap" : "bolt.fill")
                .font(.system(size: 12, weight: .medium)).frame(width: 18)
                .foregroundStyle(primary ? teal : Color.secondary)
            Text(group.tag).font(.system(size: 12.5, weight: primary ? .semibold : .regular))
                .lineLimit(1).truncationMode(.middle).help(group.tag)
            Spacer(minLength: 4)
            if let ms = model.latencies[group.tag], model.online {
                Text("\(ms) ms").font(.system(size: 10, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
            }
            if group.adjustable {
                Menu {
                    ForEach(group.members, id: \.self) { name in
                        Button { model.select(group, name) } label: {
                            if value == name { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(value).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(teal)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 153, alignment: .trailing).help(value).disabled(model.phase.busy || model.applying)
            } else {
                Text(value).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).frame(maxWidth: 144, alignment: .trailing).help(value)
            }
        }.frame(height: primary ? 37 : 33).padding(.horizontal, 9)
            .background(primary ? teal.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
    }
    private func timestamp(_ time: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Singapore")
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: time))
    }
    private var footer: some View {
        HStack(spacing: 7) {
            if let profile = model.profile {
                if model.sources.count > 1 {
                    SourceMenu(model:model,manage:openSubscription).frame(maxWidth:132,alignment:.leading)
                    Text("\(profile.nodeCount) 节点 · \(profile.ruleCount) 规则").lineLimit(1)
                        .help("当前配置版本 " + timestamp(profile.updated) + "（新加坡时间）")
                } else {
                    Text("\(profile.nodeCount) 个节点 · \(profile.ruleCount) 条规则").fontWeight(.medium)
                    Text("· " + timestamp(profile.updated)).lineLimit(1).help("当前配置版本（新加坡时间）")
                }
            }
            Spacer()
            if model.pending {
                Button("查看更新",action:openSubscription).buttonStyle(.plain).foregroundStyle(teal)
            } else if model.profile?.local == true {
                Button("管理配置",action:openSubscription).buttonStyle(.plain).foregroundStyle(teal)
            } else {
            Button { model.update() } label: {
                Label(model.syncing ? "更新中" : "更新订阅", systemImage: "arrow.clockwise")
            }.buttonStyle(.plain).foregroundStyle(teal).keyboardShortcut("r").disabled(model.profile == nil || model.syncing || model.phase.busy || model.joined)
            }
        }.font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.horizontal, 17).frame(height: 42)
    }
}
