import SwiftUI

struct ApplicationRanking:View {
    @ObservedObject var dash:Dashboard
    let down:Bool
    let total:Double
    var body:some View {
        let groups = dash.applications
        let observed = groups.reduce(0.0) { $0 + (down ? $1.speed.down : $1.speed.up) }
        ScrollView {
            LazyVStack(spacing:3) {
                ForEach(groups) { item in
                    Button { dash.openApplication(item) } label: {
                        entry(item,scale:max(1,total,observed))
                    }
                    .buttonStyle(.plain)
                    .help("查看\(item.title)的 \(item.count) 条连接")
                }
            }.padding(7)
        }
    }
    private func entry(_ item:AppTraffic,scale:Double) -> some View {
        let primary = down ? item.speed.down : item.speed.up
        let secondary = down ? item.speed.up : item.speed.down
        let partial = item.measured < item.count
        let exits = item.exits.sorted().joined(separator:"、")
        return HStack(spacing:12) {
            Text(item.id.isEmpty ? "?" : String(item.title.prefix(1)).uppercased())
                .font(.system(size:15,weight:.semibold,design:.rounded)).foregroundStyle(item.id.isEmpty ? Color.secondary : Palette.green)
                .frame(width:31,height:31).background(Palette.muted,in:RoundedRectangle(cornerRadius:8))
            VStack(alignment:.leading,spacing:4) {
                Text(item.title).fontWeight(.semibold).truncationMode(.middle)
                Text(partial ? "\(item.measured)/\(item.count) 条有速率" : "\(item.count) 条连接").captionLabel()
            }.frame(maxWidth:.infinity,alignment:.leading)
            VStack(alignment:.leading,spacing:4) {
                Text(exits).truncationMode(.tail)
                Text("\(item.exits.count) 个出口").captionLabel()
            }.frame(maxWidth:.infinity,alignment:.leading).help(exits)
            Text(item.measured == 0 ? "—" : (down ? "↑ " : "↓ ") + Transfer.display(secondary,speed:true))
                .captionLabel().monospacedDigit().frame(width:98,alignment:.trailing)
            VStack(alignment:.trailing,spacing:5) {
                Text(item.measured == 0 ? "—" : (down ? "↓ " : "↑ ") + Transfer.display(primary,speed:true))
                    .font(.system(size:12,weight:.semibold)).monospacedDigit()
                GeometryReader { box in
                    Capsule().fill(Palette.muted).overlay(alignment:.leading) {
                        Capsule().fill(Palette.green).frame(width:box.size.width * primary / scale)
                    }
                }.frame(height:4)
            }.frame(width:132)
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)
        }.lineLimit(1).padding(.horizontal,12).frame(height:48).contentShape(Rectangle())
    }
}
