import SwiftUI

final class ImportDraft:ObservableObject {
    @Published var action = ""
    @Published var name = ""
    @Published var link = ""
    @Published var mode = "auto"
    @Published var content = ""
    @Published var review:ImportPreview.Request? {
        didSet {
            guard oldValue?.id != review?.id else { return }
            // A dismissed SwiftUI sheet can outlive the form. Drop its
            // private files as soon as the presentation binding changes.
            candidate?.discard()
            candidate = nil
            previewError = nil
        }
    }
    @Published var candidate:ImportPreview?
    @Published var previewError:String?
    @Published var deletion: SavedSource?
    @Published var reconnect: SubscriptionUpdate?
    @Published var switching: SourceSwitch?
    @Published var submitted = false
    func selectionChanged() {
        // Another window or the menu bar can switch the selected source.
        // Never apply a rename or replacement draft to the new selection.
        if action == "rename" || action == "replace" { reset() }
        switching = nil; deletion = nil; reconnect = nil
    }
    func reset(_ next:String = "", name:String = "") {
        action = next; self.name = name; mode = "auto"
        link = ""; content = ""; submitted = false; review = nil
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
    let saveTitle:String
    var connectTitle:String? = nil
    let submit:(ImportPreview?,Bool)->Void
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
        let action = draft.action
        panel.begin { result in
            guard result == .OK, let url = panel.url, draft.action == action, draft.review == nil,
                  !model.syncing else { return }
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
                SecureField("HTTPS 订阅地址或节点链接",text:$draft.link).onSubmit { submit(nil,false) }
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
        HStack {
            Picker("导入方式",selection:$draft.mode) {
                Text("自动识别").tag("auto"); Text("在线规则").tag("online")
                Text("仅节点").tag("nodes"); Text("同源双格式").tag("pair")
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            Button {
                draft.review = .init(link:draft.link,mode:draft.mode,replacing:draft.action == "replace",
                               selected:model.sources.first)
            } label: { Label("预览导入",systemImage:"eye") }
                .disabled(!draft.ready)
                .help("校验并查看转换结果。确认前不会加入订阅列表或改变连接。")
        }.sheet(item:$draft.review) { request in
            ImportPreviewSheet(model:model,draft:draft,request:request,saveTitle:saveTitle,connectTitle:connectTitle) { preview,connect in
                draft.candidate = nil
                draft.review = nil
                submit(preview,connect)
            }
        }
        Text(draft.mode == "pair" ? "用于同一地址可分别返回 Clash 与 sing-box 的订阅，交叉检查策略与规则。" :
             draft.mode == "online" ? "仅用于可信的 Clash 配置。预览、导入和订阅刷新时会访问配置指定的公网 HTTPS 规则地址，地址可能变更。" :
             draft.mode == "nodes" ? "丢弃原策略、规则和 DNS。私网直连，其他流量交给「节点选择」，使用系统 DNS。" :
             "支持 Clash、sing-box JSON、节点链接和 Base64 列表。Clash 外部规则需选择「在线规则」。").captionLabel()
    }
}
