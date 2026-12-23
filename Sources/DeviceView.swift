import SwiftUI

struct DeviceSummary: View {
    @ObservedObject var dash:Dashboard
    var body:some View {
        let totals = dash.traffic.totals
        let fraction = totals.total > 0 ? totals.down/totals.total : 0
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("本机累计流量").font(.system(size:14,weight:.semibold))
                Spacer()
                Text("仅计采样时段").captionLabel()
            }
            Spacer(minLength:0)
            amount("已下载",totals.down,"arrow.down",Palette.green)
            amount("已上传",totals.up,"arrow.up",.orange)
            Spacer(minLength:0)
            GeometryReader { box in
                HStack(spacing:0) {
                    Rectangle().fill(Palette.green).frame(width:box.size.width*fraction)
                    Rectangle().fill(totals.total == 0 ? Palette.muted : Color.orange)
                }.clipShape(Capsule())
            }.frame(height:7)
            HStack {
                Text("下载占比")
                Spacer()
                Text(totals.total > 0 ? "\(Int((fraction*100).rounded()))%" : "—").monospacedDigit()
            }.captionLabel()
        }.padding(19).panelSurface()
    }
    private func amount(_ label:String,_ value:Double,_ icon:String,_ color:Color) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).font(.system(size:14,weight:.semibold))
                .foregroundStyle(color).frame(width:29,height:29).background(color.opacity(0.1),in:Circle())
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(Transfer.display(value)).font(.system(size:19,weight:.semibold,design:.rounded)).monospacedDigit()
        }
    }
}

struct DevicePanel: View {
    @ObservedObject var model:Model
    @ObservedObject var dash:Dashboard
    var body:some View {
        let ports = dash.displayedSample?.ports ?? []
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("网络接口").font(.system(size:14,weight:.semibold))
                Spacer()
                Text(dash.replay != nil ? "历史采样" : dash.paused ? "已暂停" : "每秒更新").captionLabel()
            }.frame(height:48).padding(.horizontal,18)
            Divider()
            ScrollView {
                VStack(spacing:0) {
                    if ports.isEmpty {
                        Text(dash.traffic.device.names.isEmpty ? "等待网络接口" : "正在计算速率…")
                            .foregroundStyle(.secondary).frame(height:68)
                    }
                    ForEach(ports) { port in
                        HStack(spacing:12) {
                            Image(systemName:"network").foregroundStyle(Palette.green).font(.system(size:18))
                                .frame(width:36,height:36).background(Palette.green.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                            Text(port.id).font(.system(size:14,weight:.medium,design:.monospaced))
                            Spacer()
                            speed("下载",port.rate.down,Palette.green)
                            speed("上传",port.rate.up,.orange)
                        }.frame(height:68)
                    }
                }.padding(.horizontal,18)
            }
            Divider()
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:5) {
                    if model.trialCandidate != nil {
                        Text("先验证订阅，再决定是否切换").fontWeight(.medium)
                        Text("试连只供指定代理的应用使用。原有隧道仍可能影响出口。").captionLabel()
                    } else {
                        Text("连接后可查看应用、域名和分流规则").fontWeight(.medium)
                        Text("当前只统计本机网卡。连接后切换为经过 SingBar 的流量。").captionLabel()
                    }
                }
                Spacer()
                Button("查看示例") {
                    do { dash.example = try ReplayDemo.make() }
                    catch { model.error = "示例数据无法加载" }
                }.buttonStyle(.borderless).disabled(model.phase.busy)
                if model.profile == nil {
                    Button("添加订阅") { dash.beginSetup() }.buttonStyle(.borderedProminent)
                } else if model.trialCandidate != nil {
                    Button("重试原连接") { model.toggle() }.disabled(!model.canToggle)
                } else if model.phase == .off {
                    Button(model.welcomeAction) { model.toggle() }
                        .buttonStyle(.borderedProminent).disabled(!model.canToggle)
                }
            }.padding(18)
        }.panelSurface()
    }
    private func speed(_ title:String,_ value:Double,_ tint:Color) -> some View {
        VStack(alignment:.trailing,spacing:4) {
            Text(title).captionLabel()
            Text(Transfer.display(value,speed:true)).font(.system(size:14,weight:.semibold,design:.rounded))
                .monospacedDigit().foregroundStyle(tint).lineLimit(1)
        }.frame(width:126,alignment:.trailing)
    }
}
