import SwiftUI

extension View {
    func sourceSwitchAlert(_ model:Model,request:Binding<SourceSwitch?>) -> some View {
        let shown = Binding(get:{ request.wrappedValue != nil },set:{ if !$0 { request.wrappedValue = nil } })
        return alert("切换订阅并重新连接？",isPresented:shown,presenting:request.wrappedValue) { plan in
            Button("取消",role:.cancel) {}
            Button("切换并重连") { model.switchSource(plan) }
        } message: { plan in Text(plan.explanation) }
    }
}

struct SourceMenu:View {
    @ObservedObject var model:Model
    let manage:()->Void
    private final class Prompt:ObservableObject { @Published var request:SourceSwitch? }
    @StateObject private var prompt = Prompt()

    var body:some View {
        let name = model.sources.first?.name ?? "默认订阅"
        let reconnect = model.online
        Menu {
            Label(name,systemImage:"checkmark").disabled(true)
            Divider()
            ForEach(model.sources.dropFirst()) { source in
                Button(reconnect ? "切换到「\(source.name)」…" : source.name) {
                    if reconnect {
                        prompt.request = model.switchRequest(source)
                    } else {
                        model.changeSource { try model.store.selectSource(source.id) }
                    }
                }.disabled(reconnect ? !model.canSwitchSource : !model.canChangeSource)
            }
            Divider()
            Button("管理订阅…",action:manage)
        } label: {
            Label(name,systemImage:"square.stack").lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .help("当前订阅「\(name)」，点按切换或管理")
        .accessibilityLabel("切换订阅，当前为\(name)")
        .sourceSwitchAlert(model,request:$prompt.request)
    }
}
