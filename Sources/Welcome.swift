import SwiftUI

struct Welcome:View {
    @ObservedObject var model:Model
    @ObservedObject var dash:Dashboard
    @StateObject private var draft = ImportDraft()

    private var busy:Bool { !model.canChangeSource }
    private func submit(connect:Bool,preview:ImportPreview? = nil) {
        guard !busy, draft.ready, model.sources.isEmpty else { return }
        model.update(link:draft.link,mode:draft.mode,adding:draft.resolvedName([]),connect:connect,preview:preview)
    }
    private var primary:String {
        if model.link == .local { return "校验并连接本机代理" }
        if !model.serviceInstalled { return "校验后授权并连接整机" }
        return "校验并连接整机"
    }
    var body:some View {
        HStack(spacing:0) {
            introduction
            VStack(alignment:.leading,spacing:19) {
                HStack {
                    Text("添加第一个订阅").font(.system(size:24,weight:.semibold))
                    Spacer()
                    Button("更多设置") { dash.open(.settings) }
                        .buttonStyle(.borderless).disabled(busy)
                }
                VStack(alignment:.leading,spacing:12) {
                    ImportFields(model:model,draft:draft,saveTitle:"仅保存",
                                 connectTitle:model.link == .local ? "保存并连接本机代理" :
                                     model.serviceInstalled ? "保存并连接整机" : "保存后授权并连接整机") {
                        submit(connect:$1,preview:$0)
                    }
                    TextField("订阅名称（可选）",text:$draft.name)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                }.disabled(busy)
                Divider()
                VStack(alignment:.leading,spacing:10) {
                    Text("连接方式").font(.headline)
                    mode(.local,icon:"cable.connector",hint:model.browser.binary == nil
                         ? "不改系统网络。在应用内指定 HTTP 或 SOCKS5 代理 \(model.endpoint)。"
                         : "可直接打开临时 Chrome。其他应用需指定代理 \(model.endpoint)。")
                    mode(.tun,icon:"desktopcomputer",hint:model.serviceReady
                         ? "接管系统流量。已安装整机服务，连接时无需再次授权。"
                         : model.serviceInstalled ? "整机服务不可用，请先在更多设置中修复。"
                         : "接管系统流量。首次连接需要管理员批准，日常连接复用授权。")
                }.disabled(busy)
                if let error = model.error {
                    Label(error,systemImage:"exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                } else {
                    Label("配置在本机转换。订阅地址和节点凭据以明文保存在当前账户下。",systemImage:"internaldrive")
                        .captionLabel().fixedSize(horizontal:false,vertical:true)
                }
                HStack(spacing:14) {
                    if model.syncing {
                        ProgressView().controlSize(.small)
                        Text(model.connectAfterImport ? "校验通过后连接…" : "正在校验订阅…")
                        Spacer()
                        if model.connectAfterImport {
                            Button("改为仅保存") { model.saveWithoutConnecting() }
                        }
                    } else {
                        Button("仅保存") { submit(connect:false) }
                            .controlSize(.large).disabled(busy || !draft.ready)
                        Spacer()
                        Button { submit(connect:true) } label: {
                            Label(primary,systemImage:"power").fontWeight(.semibold).padding(.horizontal,6)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                            .keyboardShortcut(.return,modifiers:.command)
                            .disabled(busy || !draft.ready || (model.link == .tun && model.serviceInstalled && !model.serviceReady))
                    }
                }.frame(height:36)
            }.padding(.horizontal,36).padding(.vertical,18).frame(maxWidth:690)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(minWidth:944,minHeight:624)
            .font(.system(size:13)).tint(Palette.green).background(Palette.surface)
    }
    private func mode(_ link:Link,icon:String,hint:String) -> some View {
        let selected = model.link == link
        return Button { model.setLink(link) } label: {
            HStack(spacing:12) {
                Image(systemName:icon).frame(width:22).font(.system(size:18))
                    .foregroundStyle(selected ? Palette.green : Color.secondary)
                VStack(alignment:.leading,spacing:4) {
                    Text(link.rawValue).fontWeight(.semibold)
                    Text(hint).captionLabel().fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:2)
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Palette.green : Color.secondary).font(.system(size:16))
            }.padding(.horizontal,14).padding(.vertical,11)
                .background(selected ? Palette.green.opacity(0.075) : Color.clear,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(selected ? Palette.green : .primary.opacity(0.14)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var introduction:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:48,height:48)
                Text("SingBar").font(.system(size:27,weight:.bold,design:.rounded))
            }
            Spacer()
            Text("按应用看网速\n按连接查分流").font(.system(size:28,weight:.semibold)).lineSpacing(5)
            Text("内置 sing-box。常用 Clash 订阅在本机转换，导入前可以先看结果。")
                .foregroundStyle(.white.opacity(0.8)).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
            Signal(online:true).frame(height:86).padding(.horizontal,-32)
            Spacer()
            Button {
                do {
                    let example = try ReplayDemo.make()
                    dash.open(.overview)
                    dash.example = example
                } catch { model.error = "示例数据无法加载" }
            } label: {
                Label("体验离线示例",systemImage:"play.circle.fill").fontWeight(.semibold)
                    .frame(maxWidth:.infinity,minHeight:38)
                    .background(.white.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Palette.mint).disabled(busy)
            Button("仅查看本机流量") { dash.open(.overview) }
                .buttonStyle(.plain).frame(maxWidth:.infinity).disabled(busy)
        }.padding(.horizontal,32).padding(.vertical,36).frame(width:317)
            .frame(maxHeight:.infinity).foregroundStyle(.white)
            .background(LinearGradient(colors:[Palette.ocean,Color(red:0.035,green:0.27,blue:0.29)],
                                       startPoint:.topLeading,endPoint:.bottomTrailing))
    }
}
