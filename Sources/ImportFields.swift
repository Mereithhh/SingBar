import SwiftUI

final class ImportDraft:ObservableObject {
    @Published var action = ""
    @Published var name = ""
    @Published var link = ""
    @Published var mode = "auto"
    @Published var content = ""
    @Published var deletion: SavedSource?
    @Published var reconnect: SubscriptionUpdate?
    @Published var submitted = false
    func reset(_ next:String = "", name:String = "") {
        action = next; self.name = name; mode = "auto"
        link = ""; content = ""; submitted = false
    }
    func resolvedName(_ sources:[SavedSource]) -> String {
        let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let taken = Set(sources.map(\.name))
        var number = 1
        while taken.contains("订阅 \(number)") { number += 1 }
        return "订阅 \(number)"
    }
    var ready:Bool { !link.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
}

struct ImportFields:View {
    @ObservedObject var model:Model
    @ObservedObject var draft:ImportDraft
    @FocusState private var addressFocused:Bool
    let submit:()->Void
    private func take(_ text:String?,from:String) {
        guard let text, (1...2_097_152).contains(text.utf8.count) else {
            draft.link = ""; draft.content = ""
            model.error = "请选择不超过 2 MiB 的 UTF-8 配置或节点文本"; return
        }
        model.error = nil
        draft.link = text
        draft.content = "\(from) · \(ByteCountFormatter.string(fromByteCount:Int64(text.utf8.count),countStyle:.file))"
    }
    private func readFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            guard let attrs = try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
                  attrs.isRegularFile == true,let size = attrs.fileSize,size <= 2_097_152,
                  let handle = try? FileHandle(forReadingFrom:url) else { take(nil,from:""); return }
            defer { try? handle.close() }
            let bytes = try? handle.read(upToCount:2_097_153)
            take(bytes.flatMap { String(data:$0,encoding:.utf8) },from:"本地文件")
        }
    }
    var body:some View {
        HStack {
            if draft.content.isEmpty {
                SecureField("HTTPS 订阅地址或节点链接",text:$draft.link).onSubmit(submit)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .focused($addressFocused).onAppear { addressFocused = true }
            } else {
                Label(draft.content,systemImage:"lock.fill")
                Button("清空") { draft.content = ""; draft.link = ""; model.error = nil }
                Spacer()
            }
            Button("粘贴内容") { take(NSPasteboard.general.string(forType:.string),from:"剪贴板") }
            Button("选择文件…",action:readFile).keyboardShortcut("o",modifiers:.command)
        }
        Picker("导入方式",selection:$draft.mode) {
            Text("自动识别").tag("auto"); Text("仅节点").tag("nodes"); Text("同源双格式").tag("pair")
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
        Text(draft.mode == "pair" ? "用于同一地址可分别返回 Clash 与 sing-box 的订阅，交叉检查策略与规则。" :
             draft.mode == "nodes" ? "丢弃原策略、规则和 DNS。私网直连，其他流量交给「节点选择」，使用系统 DNS。" :
             "支持 Clash、sing-box JSON、节点链接和 Base64 列表。不兼容的策略会提示你选择处理方式。").captionLabel()
    }
}
