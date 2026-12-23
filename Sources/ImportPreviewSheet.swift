import SwiftUI

struct ImportPreviewSheet:View {
    @ObservedObject var model:Model
    @ObservedObject var draft:ImportDraft
    let request:ImportPreview.Request
    let saveTitle:String
    let connectTitle:String?
    let confirm:(ImportPreview,Bool)->Void

    var body:some View {
        VStack {
            if let preview = draft.candidate, preview.request.id == request.id {
                ImportSummary(profile:preview.profile,previous:request.replacing ? model.profile : nil,
                              replacing:request.replacing,online:model.online,
                              stale:model.sources.first != request.selected || (request.replacing && model.pending),
                              busy:model.syncing || model.applying || model.joined || model.managingService || model.phase.busy,
                              saveTitle:saveTitle,connectTitle:connectTitle,
                              canConnect:model.link == .local || !model.serviceInstalled || model.serviceReady,
                              cancel:{ draft.review = nil },confirm:{ confirm(preview,$0) },names:preview.names)
            } else {
                VStack(spacing:18) {
                    if let error = draft.previewError {
                        Label("暂时无法导入",systemImage:"exclamationmark.triangle").font(.headline)
                        Text(error).fixedSize(horizontal:false,vertical:true)
                        Text("订阅和当前连接没有改变。").captionLabel()
                    } else {
                        ProgressView().controlSize(.small)
                        Text("正在转换并校验…").font(.headline)
                        Text("确认前不会加入订阅列表或建立连接。").captionLabel()
                    }
                    Button(draft.previewError == nil ? "取消" : "返回修改") { draft.review = nil }
                        .keyboardShortcut(.cancelAction).controlSize(.large)
                }.padding(32).frame(width:490)
            }
        }.task(id:request.id) {
            do {
                let candidate = try await ImportPreview(store:model.store,request:request)
                guard !Task.isCancelled, draft.review?.id == request.id else { candidate.discard(); return }
                draft.candidate = candidate
            } catch {
                if !Task.isCancelled, draft.review?.id == request.id { draft.previewError = explain(error) }
            }
        }.onDisappear {
            if draft.review?.id == request.id { draft.review = nil }
        }
    }
}

struct ImportSummary:View {
    let profile:Profile
    let previous:Profile?
    let replacing:Bool
    let online:Bool
    let stale:Bool
    let busy:Bool
    let saveTitle:String
    let connectTitle:String?
    let canConnect:Bool
    let cancel:()->Void
    let confirm:(Bool)->Void
    var names:TailnetNames? = nil

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text(replacing ? "替换前预览" : "导入预览").font(.system(size:22,weight:.semibold))
                Spacer()
                Label("配置有效 · 未测试联网",systemImage:"checkmark.circle.fill").foregroundStyle(Palette.green)
            }
            HStack(spacing:0) {
                count("节点",profile.nodeCount,previous?.nodeCount)
                Divider()
                count("策略组",profile.groups.count,previous?.groups.count)
                Divider()
                count("规则",profile.ruleCount,previous?.ruleCount)
            }.frame(height:84).background(Palette.ocean,in:RoundedRectangle(cornerRadius:13))
            VStack(alignment:.leading,spacing:12) {
                item("来源",(profile.local == true ? "本地内容" : "远程订阅") + " · " +
                     (profile.format ?? "双格式") + (profile.nodesOnly == true ? " · 仅节点" : ""))
                item("策略组",profile.generatedGroup == true
                     ? (profile.groups.count == 1 ? "新建一个手动选择组" : "保留原分组，另加一个手动选择组")
                     : "沿用配置中的分组和成员")
                item("分流",profile.generatedRoute == true ? "私网直连，其他流量走所选节点" : "按导入的规则分流，规则数含默认出口")
                if let summary = profile.ruleSetSummary { item("规则集",summary) }
                item("DNS",names?.summary ?? (profile.format == "双格式" ? "使用同源 sing-box 配置" : "使用系统 DNS"))
                if let names, !names.suffixes.isEmpty {
                    item("整机 TUN","连接时尝试添加内网搜索后缀，断开后撤销")
                }
                if profile.probeReplaced == true { item("测速","测速地址改为 www.gstatic.com/generate_204") }
            }
            if stale {
                warning("当前订阅已变动，请返回后重新预览。")
            } else if profile.nodesOnly == true {
                warning("仅导入节点。原策略组、规则和 DNS 不会导入。")
            }
            Text(replacing ? (online ? "替换后当前连接继续使用旧配置，下次连接生效。" :
                             "替换后可以回退到当前版本。原文件不会被修改。") :
                     "确认后保存这次校验的配置，不会重复下载或改写原文件。")
                .captionLabel().fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack(spacing:12) {
                Button("返回修改",action:cancel).keyboardShortcut(.cancelAction)
                Spacer()
                if let connectTitle {
                    Button(saveTitle) { confirm(false) }.disabled(stale || busy)
                    Button(connectTitle) { confirm(true) }.buttonStyle(.borderedProminent)
                        .disabled(stale || busy || !canConnect)
                } else {
                    Button(saveTitle) { confirm(false) }.buttonStyle(.borderedProminent).disabled(stale || busy)
                }
            }.controlSize(.large)
        }.padding(26).frame(width:530).font(.system(size:13)).tint(Palette.green)
            .background(Palette.surface)
    }
    private func count(_ title:String,_ number:Int,_ prior:Int?) -> some View {
        VStack(spacing:3) {
            Text(title).foregroundStyle(Palette.mint).font(.system(size:12,weight:.medium))
            HStack(spacing:6) {
                if let prior, prior != number {
                    Text(String(prior)).foregroundStyle(.white.opacity(0.75))
                    Image(systemName:"arrow.right").font(.caption)
                }
                Text(String(number)).fontWeight(.semibold)
            }.font(.system(size:21,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.foregroundStyle(.white).padding(.horizontal,6).frame(maxWidth:.infinity)
    }
    private func item(_ name:String,_ description:String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:12) {
            Text(name).foregroundStyle(.secondary).frame(width:58,alignment:.leading)
            Text(description).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func warning(_ text:String) -> some View {
        Label(text,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange)
            .fixedSize(horizontal:false,vertical:true)
    }
}
