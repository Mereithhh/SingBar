import SwiftUI

@MainActor final class ReleaseCheck:ObservableObject {
    @Published var result:Result<AppRelease,Error>?
    func run() async {
        guard result == nil else { return }
        do {
            let release = try await AppRelease.check()
            if !Task.isCancelled { result = .success(release) }
        } catch {
            if !Task.isCancelled { result = .failure(error) }
        }
    }
}

struct UpdatePanel:View {
    @StateObject private var check = ReleaseCheck()
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        ReleaseDetails(current:AppVersion.current,result:check.result,close:{ dismiss() })
            .task { await check.run() }
    }
}

struct ReleaseDetails:View {
    let current:String
    let result:Result<AppRelease,Error>?
    let close:()->Void
    private var update:AppRelease? {
        guard case .success(let release) = result, let installed = AppVersion(current),
              release.version > installed else { return nil }
        return release
    }
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            HStack(spacing:14) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:54,height:54)
                VStack(alignment:.leading,spacing:5) {
                    Text("SingBar").font(.title2.bold())
                    Text("当前版本 " + current).foregroundStyle(.secondary)
                }
                Spacer()
                if result == nil { ProgressView().controlSize(.small) }
            }
            if let update {
                Label("新版本 \(update.version.description) 可用",systemImage:"arrow.down.circle.fill")
                    .font(.headline).foregroundStyle(Palette.green)
                Text("用浏览器下载并打开安装包，双击 SingBar，确认更新到原来的位置。")
                Text("下载不会断开连接。更新会退出旧版并中断连接，请先保存工作。").foregroundStyle(.secondary)
            } else {
                switch result {
                case nil: Text("正在向 GitHub 查询最新正式版…")
                case .success(let release):
                    Text(AppVersion(current) == release.version ? "已是最新正式版。" :
                        "GitHub 最新正式版为 \(release.version.description)，请核对当前构建。")
                case .failure(let error):
                    Text((error as? Failure)?.message ?? "无法检查更新，请检查网络或直接打开 GitHub 发布页。")
                }
            }
            Divider()
            HStack {
                SwiftUI.Link("查看发布说明",destination:update?.page ?? AppRelease.latest)
                Spacer()
                Button("关闭",action:close).keyboardShortcut(.cancelAction)
                if let update {
                    Button("下载 DMG · " + ByteCountFormatter.string(fromByteCount:Int64(update.size),countStyle:.file)) {
                        NSWorkspace.shared.open(update.download)
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }.fixedSize(horizontal:false,vertical:true).padding(24).frame(width:472).tint(Palette.green)
    }
}
