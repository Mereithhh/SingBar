import Foundation

// The sheet owns the candidate until an explicit save. Its directory has
// the same private permissions and process lease as a temporary core run.
final class ImportPreview {
    struct Request:Identifiable {
        let id = UUID()
        let link:String
        let mode:String
        let replacing:Bool
        let selected:SavedSource?
    }
    let request:Request
    let profile:Profile
    let names:TailnetNames?
    let id:String
    private let staging:Store

    init(store:Store,request:Request) async throws {
        self.request = request
        let scratch = Store(root:try store.temporaryDirectory(),bin:store.bin)
        do {
            try Task.checkCancellation()
            let id = try await scratch.update(link:request.link,mode:request.mode)
            try Task.checkCancellation()
            self.profile = try scratch.profile(id)
            names = profile.format == "双格式" ? scratch.tailnetNames(id) : nil
            self.id = id
            self.staging = scratch
        } catch {
            try? Store.fm.removeItem(at:scratch.root)
            throw error
        }
    }
    func discard() { try? Store.fm.removeItem(at:staging.root) }
    deinit { discard() }

    @MainActor func take(in store:Store,link:String?,mode:String,replacing:Bool) throws -> String {
        let selected = store.index?.selected
        try require(link == request.link && mode == request.mode && replacing == request.replacing &&
                    staging.root.deletingLastPathComponent().path == store.root.path &&
                    selected == request.selected && (!replacing || selected != nil) &&
                    (selected != nil || !Store.fm.fileExists(atPath:store.indexURL.path)),
                    "订阅或导入内容已变，请重新预览")
        // Move only the validated snapshot. Neither cancellation nor deinit
        // can remove it from the library after this single-use handoff.
        let source = try staging.directory(id)
        try Store.fm.moveItem(at:source,to:store.directory(id))
        return id
    }
}
