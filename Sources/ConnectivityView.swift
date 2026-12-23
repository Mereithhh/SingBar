import SwiftUI

struct ConnectivityButton:View {
    @ObservedObject var model:Model
    var body:some View {
        Button {
            model.runConnectivity()
        } label: {
            Label(model.connectivityTask != nil ? "实测中…" : model.connectivity?.outcome.isNode == false ? "再测一次" : "实测联网",
                  systemImage:"globe")
        }.buttonStyle(.borderless)
            .disabled(model.connectivityTask != nil || model.applying)
            .help("通过当前本机代理访问 www.gstatic.com，核对 HTTPS 响应和这次请求的实际出口。")
    }
}

struct NodeTestButton:View {
    @ObservedObject var model:Model
    let group:String
    var title = "单测主节点"
    var body:some View {
        Button(title) { model.testSelected(group) }
            .disabled(!model.online || model.checking || model.applying || model.connectivityTask != nil)
            .help("只通过「\(group)」当前选中的节点向 www.gstatic.com 测速。结果会计入内核测速历史，自动组可能重新选线。")
    }
}

struct ConnectivityResult:View {
    @ObservedObject var model:Model
    var compact = false
    var choose:(()->Void)? = nil

    private var summary:(ok:Bool,title:String,detail:String) {
        guard let report = model.connectivity else {
            if let group = model.testingGroup {
                return (true,"正在单测「\(group)」所选节点","通过所选节点访问 www.gstatic.com")
            }
            return (true,"正在通过本机代理访问 www.gstatic.com","只测试这个地址，不会切换节点")
        }
        switch report.outcome {
        case .node(let name,let ms):
            if let ms { return (true,"\(name) · \(ms) ms","节点测速收到响应，未检查网页状态码") }
            return (false,"\(name) · 测速未响应","检查节点设置，或换一个节点重试")
        case .direct(let group):
            return (false,"「\(group)」当前为直连","选择代理节点后再单测")
        case .changed:
            return (false,"未能确认所选节点","请等自动选线完成，确认节点后重试")
        case .reached(let ms,let row):
            let title = "www.gstatic.com 可访问 · \(ms) ms"
            guard let row else { return (true,title,"收到 HTTPS 204 · 未捕获出口") }
            let path = row.direct ? "本次直连" : row.path
            return (true,title,compact ? path : path + "  ·  " + row.explanation)
        case .unexpected(let code):
            return (false,"网站返回 HTTP \(code)","预期返回 204，请检查是否需要登录当前网络")
        case .timeout:
            return (false,"访问 www.gstatic.com 超时","检查网络或更换节点后重试")
        case .certificate:
            return (false,"无法验证网站的安全连接","请检查系统时间、网络和证书")
        case .unverified:
            return (false,"无法确认请求经过本机代理","检查代理端口后重试")
        case .unreachable:
            return (false,"未能访问 www.gstatic.com","请检查当前线路和分流规则，或换节点重试")
        }
    }
    var body:some View {
        if model.connectivityTask != nil || model.connectivity != nil {
            let result = summary
            let ink = result.ok ? Palette.green : Color.orange
            HStack(spacing:9) {
                if model.connectivityTask != nil { ProgressView().controlSize(.small) }
                else {
                    Image(systemName:result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size:16)).foregroundStyle(ink)
                }
                VStack(alignment:.leading,spacing:3) {
                    Text(result.title).fontWeight(.semibold)
                    Text(result.detail).foregroundStyle(.secondary).help(result.detail)
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength:0)
                if !compact,choose != nil,model.connectivity?.outcome.isNode == false,let main = model.profile?.primary {
                    NodeTestButton(model:model,group:main).buttonStyle(.borderless)
                }
                if !result.ok,let choose,model.preferences.routing != .direct {
                    Button("选线路",action:choose).buttonStyle(.borderless)
                }
                if let report = model.connectivity {
                    Text(TimeText.clock(report.time)).monospacedDigit().foregroundStyle(.secondary)
                }
                Button { model.clearConnectivity() } label: {
                    Image(systemName:"xmark").frame(width:20,height:20)
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(model.connectivityTask == nil ? "关闭联网结果" : "取消联网测试")
            }.font(.system(size:compact ? 11.5 : 12))
                .padding(.vertical,8).padding(.horizontal,12)
                .background(ink.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
        }
    }
}
