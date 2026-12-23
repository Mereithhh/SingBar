import SwiftUI

enum Palette {
    static let ocean = Color(red:0.025,green:0.17,blue:0.20)
    static let action = Color(red:0.015,green:0.49,blue:0.42)
    static let green = Color(nsColor:NSColor(name:nil) { appearance in
        appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            ? NSColor(srgbRed:0.31,green:0.84,blue:0.73,alpha:1)
            : NSColor(srgbRed:0.01,green:0.48,blue:0.41,alpha:1)
    })
    static let mint = Color(red:0.34,green:0.94,blue:0.75)
    static let orange = Color(red:1,green:0.73,blue:0.40)
    static let exits: [Color] = [green, Color(red:0.33,green:0.57,blue:0.92),
                                Color(red:0.96,green:0.64,blue:0.29),Color.secondary]
    static let surface = Color(nsColor:.controlBackgroundColor)
    static let muted = Color.primary.opacity(0.055)
}
extension View {
    func panelSurface() -> some View {
        self.background(Palette.surface, in: RoundedRectangle(cornerRadius:16,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:16,style:.continuous).stroke(Color.primary.opacity(0.075)))
    }
    func captionLabel() -> some View {
        self.font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary)
    }
}
final class ChartCursor: ObservableObject {
    @Published var ratio: Double?
}
// Keep the graph as native paths. Pointer updates only move the marker overlay.
private struct Curves: View, Equatable {
    let data: ArraySlice<Sample>
    let stop: Date
    let seconds: Int
    let mode: Dashboard.ChartMode
    let limit: Double
    var body: some View {
        GeometryReader { bounds in
            let size = CGSize(width:bounds.size.width,height:max(0,bounds.size.height-2))
            Path { grid in
                for y in [0,size.height/2,size.height] {
                    grid.move(to:CGPoint(x:0,y:y))
                    grid.addLine(to:CGPoint(x:size.width,y:y))
                }
            }.stroke(.white.opacity(0.14),style:StrokeStyle(lineWidth:1,dash:[4,4]))
            if mode != .up { trace(size,down:true) }
            if mode != .down { trace(size,down:false) }
        }
    }
    private func trace(_ size:CGSize,down:Bool) -> some View {
        let color = down ? Palette.mint : Palette.orange
        var path = Path(), fill = Path()
        var previousX = 0.0
        func amount(_ i:Int) -> Double { down ? data[i].rate.down : data[i].rate.up }
        for i in data.indices {
            let sample = data[i]
            let value = down ? sample.rate.down : sample.rate.up
            let start = i == data.startIndex || !sample.follows(data[i-1])
            // Keep both endpoints of flat runs and every gap. Hit testing
            // and replay still use the complete, unmodified time series.
            if !start, i+1 < data.endIndex, amount(i-1) == value, amount(i+1) == value,
               data[i+1].follows(sample) { continue }
            let x = 1 + sample.time.timeIntervalSince(stop)/Double(seconds)
            let point = CGPoint(x:x*size.width,y:size.height*(1-value/limit))
            if start {
                if i != data.startIndex { fill.addLine(to:.init(x:previousX,y:size.height)); fill.closeSubpath() }
                path.move(to:point)
                fill.move(to:CGPoint(x:point.x,y:size.height))
            } else { path.addLine(to:point) }
            fill.addLine(to:point)
            previousX = point.x
        }
        if !data.isEmpty { fill.addLine(to:.init(x:previousX,y:size.height)); fill.closeSubpath() }
        return ZStack(alignment:.topLeading) {
            fill.fill(LinearGradient(colors:[color.opacity(0.3),color.opacity(0.018)],startPoint:.top,endPoint:.bottom))
            path.stroke(color,style:StrokeStyle(lineWidth:1.9,lineCap:.round,lineJoin:.round))
        }.frame(width:size.width,height:size.height,alignment:.topLeading)
    }
}

struct ThroughputChart: View {
    @ObservedObject var dash: Dashboard
    @ObservedObject var meters: MeterUpdates
    let scope: String
    private func metric(_ name: String, _ value: Double?, _ color: Color, _ mode: Dashboard.ChartMode) -> some View {
        let alpha = dash.chartMode == .both || dash.chartMode == mode ? 1.0 : 0.42
        return Button {
            dash.chartMode = dash.chartMode == mode ? .both : mode
            if dash.replay != nil { dash.replay?.selected = nil }
        } label: {
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:5) {
                    Image(systemName: mode == .down ? "arrow.down" : "arrow.up").foregroundStyle(color.opacity(alpha))
                    Text(name).foregroundStyle(.white.opacity(0.72 * alpha))
                }.font(.system(size:12,weight:.semibold))
                Text(value.map { Transfer.display($0,speed:true) } ?? "—")
                    .foregroundStyle(.white.opacity(alpha))
                    .font(.system(size:22,weight:.semibold,design:.rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth:.infinity, alignment:.leading)
        }.buttonStyle(.plain).help("点击单独查看" + name + "速度")
    }
    var body: some View {
        let rate = dash.displayedSample?.rate
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                Circle().fill(dash.paused || dash.replay != nil ? Palette.orange : Palette.mint).frame(width:7,height:7)
                Text(dash.replay == nil ? (dash.paused ? "已暂停" : scope) : "流量回放").font(.system(size:14,weight:.semibold))
                SampleTime(dash:dash,feed:dash.feed)
                Spacer()
                HStack(spacing:2) {
                    ForEach([60,300,900],id:\.self) { n in
                        Button {
                            dash.seconds = n
                            if let pin = dash.replay, pin.end.timeIntervalSince(pin.time) > Double(n) {
                                dash.replay?.end = min(dash.traffic.last ?? pin.end,pin.time.addingTimeInterval(Double(n)/2))
                            }
                        } label: {
                            Text(n == 60 ? "1 分" : n == 300 ? "5 分" : "15 分")
                                .font(.system(size:11,weight:.medium)).frame(width:42,height:22)
                                .background(.white.opacity(dash.seconds == n ? 0.20 : 0),in:Capsule())
                        }.buttonStyle(.plain)
                    }
                }.padding(2).background(.white.opacity(0.09),in:Capsule())
            }
            HStack(spacing:10) {
                metric("下载", rate?.down, Palette.mint, .down)
                metric("上传", rate?.up, Palette.orange, .up)
            }
            TimelineData(dash:dash,feed:dash.feed)
        }.padding(19).foregroundStyle(.white)
            .background(LinearGradient(colors:[Palette.ocean,Color(red:0.035,green:0.25,blue:0.27)],
                                       startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:16))
    }
}

// Idle ticks advance only the clock and the plot. Range buttons and rate
// labels listen to the dashboard when their values actually change.
private struct SampleTime:View {
    @ObservedObject var dash:Dashboard
    @ObservedObject var feed:TrafficFeed
    var body:some View {
        if let sample = dash.displayedSample {
            Text(TimeText.clock(sample.time)).font(.system(size:11,design:.monospaced)).foregroundStyle(.white.opacity(0.78))
        }
    }
}

private struct TimelineData:View {
    @ObservedObject var dash:Dashboard
    @ObservedObject var feed:TrafficFeed
    var body:some View {
        let data = dash.timeline
        let mode = dash.chartMode
        let maxValue = data.reduce(0.0) { result,p in
            max(result,mode == .up ? 0 : p.rate.down,mode == .down ? 0 : p.rate.up)
        }
        TimelinePlot(dash:dash,data:data,stop:dash.chartEnd,maxValue:maxValue,limit:max(1024,maxValue*1.12))
    }
}

// Local pointer movement updates the crosshair and readout. The parent owns
// the range and extrema, which only change with the time window or new data.
private struct TimelinePlot: View {
    @ObservedObject var dash:Dashboard
    @StateObject private var cursor = ChartCursor()
    let data:ArraySlice<Sample>
    let stop:Date
    let maxValue:Double
    let limit:Double
    var body:some View {
        let hovered = dash.pinned ?? cursor.ratio.flatMap { ratio in
            data.nearest(stop.addingTimeInterval((ratio-1)*Double(dash.seconds)))
        }
        VStack(alignment:.leading,spacing:10) {
            Curves(data:data,stop:stop,seconds:dash.seconds,mode:dash.chartMode,limit:limit)
                .equatable()
                .overlay {
                    if let sample = hovered ?? dash.displayedSample {
                        GeometryReader { bounds in
                            let px = x(sample,stop)*bounds.size.width
                            let h = max(0,bounds.size.height-2)
                            if hovered != nil {
                                Rectangle().fill(.white.opacity(0.4)).frame(width:1,height:h).position(x:px,y:h/2)
                            }
                            if dash.chartMode != .up {
                                Circle().fill(Palette.mint).frame(width:7,height:7)
                                    .position(x:px,y:h*(1-sample.rate.down/limit))
                            }
                            if dash.chartMode != .down {
                                Circle().fill(Palette.orange).frame(width:7,height:7)
                                    .position(x:px,y:h*(1-sample.rate.up/limit))
                            }
                        }
                    }
                }
            .overlay {
                if data.isEmpty {
                    Text(dash.paused ? "采样已暂停" : (dash.onDevice && dash.traffic.last != nil && dash.traffic.device.names.isEmpty ? "没有可用的网络接口" : "正在采集流量…"))
                        .font(.system(size:12)).foregroundStyle(.white.opacity(0.65))
                }
            }
            .overlay {
                GeometryReader { bounds in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            if dash.replay == nil { cursor.ratio = min(1,max(0,p.x/max(1,bounds.size.width))) }
                        case .ended: cursor.ratio = nil
                        }
                    }.gesture(DragGesture(minimumDistance:0).onChanged { value in
                        cursor.ratio = nil
                        let ratio = min(1,max(0,value.location.x/max(1,bounds.size.width)))
                        dash.pin(stop.addingTimeInterval((ratio-1)*Double(dash.seconds)))
                    }).help("点击或拖动曲线，按当时的速率查看连接")
                }
            }
            HStack {
                Text("−\(dash.seconds/60) 分钟")
                Spacer()
                if dash.replay == nil, let sample = hovered {
                    Text("\(TimeText.clock(sample.time))  ↓ \(Transfer.display(sample.rate.down,speed:true))  ↑ \(Transfer.display(sample.rate.up,speed:true))")
                        .foregroundStyle(Palette.mint).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                } else if !data.isEmpty {
                    Button { dash.showPeak() } label: {
                        Label("峰值 " + Transfer.display(maxValue,speed:true),systemImage:"waveform.path.ecg")
                    }.buttonStyle(.plain).foregroundStyle(Palette.mint)
                        .help("定位到峰值时刻，也可拖动曲线回看")
                }
                Spacer()
                Text(dash.replay != nil ? TimeText.clock(stop) : dash.paused ? "暂停" : "现在")
            }.font(.system(size:10.5)).foregroundStyle(.white.opacity(0.65))
        }.onChange(of:dash.seconds) { _,_ in cursor.ratio = nil }
    }
    private func x(_ sample: Sample, _ end: Date) -> Double {
        1 + sample.time.timeIntervalSince(end)/Double(dash.seconds)
    }
}

enum TimeText {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier:"Asia/Singapore")
        f.locale = Locale(identifier:"zh_CN")
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    static func clock(_ date: Date) -> String { formatter.string(from: date) }
    private static let full: ISO8601DateFormatter = {
        let value = ISO8601DateFormatter()
        value.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return value
    }()
    private static let simple = ISO8601DateFormatter()
    static func timestamp(_ raw: String) -> String {
        guard let date = full.date(from:raw) ?? simple.date(from:raw) else { return "—" }
        return clock(date)
    }
}
struct Exits: View {
    @ObservedObject var dash: Dashboard
    @ObservedObject var meters: MeterUpdates
    var body: some View {
        let parts = dash.buckets
        let total = parts.reduce(0) { $0+$1.bytes }
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("出口分布").font(.system(size:14,weight:.semibold))
                Spacer()
                Text("活动连接 · 字节占比").captionLabel()
            }
            Spacer(minLength:0)
            HStack(spacing:16) {
                ZStack {
                    Circle().stroke(Palette.muted,lineWidth:13)
                    if total > 0 {
                        ForEach(Array(parts.enumerated()),id:\.offset) { i,part in
                            let start = parts.prefix(i).reduce(0) { $0+$1.bytes } / total
                            let fraction = part.bytes/total
                            let arc = Circle().trim(from:start,to:min(1,start+max(0,fraction-(parts.count > 1 ? min(fraction/3,0.008) : 0))))
                            arc.stroke(Palette.exits[i],lineWidth:13)
                                .contentShape(arc.stroke(lineWidth:20)).rotationEffect(.degrees(-90))
                                .onTapGesture { dash.openExit(part) }
                        }
                    }
                    VStack(spacing:1) {
                        Text(String(dash.traffic.current.count)).font(.system(size:25,weight:.bold,design:.rounded)).monospacedDigit()
                        Text("条连接").captionLabel()
                    }
                }.frame(width:102,height:102).padding(.horizontal,6)
                if parts.isEmpty {
                    Text("暂无活动连接").foregroundStyle(.secondary).font(.system(size:12))
                } else {
                    VStack(spacing:10) {
                        ForEach(Array(parts.enumerated()),id:\.offset) { i,part in
                            Button { dash.openExit(part) } label: {
                                HStack(spacing:5) {
                                    Circle().fill(Palette.exits[i]).frame(width:7,height:7)
                                    Text(part.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength:2)
                                    Text(total > 0 ? "\(Int((100*part.bytes/total).rounded()))%" : "—")
                                        .monospacedDigit().foregroundStyle(.secondary)
                                }.font(.system(size:11.5)).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("\(part.name) · \(part.count) 条 · \(Transfer.display(part.bytes))")
                        }
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Spacer(minLength:0)
            Divider()
            HStack(spacing:12) {
                amount("累计下载",dash.traffic.totals.down)
                Divider().frame(height:30)
                amount("累计上传",dash.traffic.totals.up)
            }
        }.padding(18).panelSurface()
    }
    private func amount(_ name: String,_ number: Double) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(name).captionLabel()
            Text(Transfer.display(number)).font(.system(size:16,weight:.semibold,design:.rounded)).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
