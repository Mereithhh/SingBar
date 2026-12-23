import Foundation

struct AppVersion:Comparable,CustomStringConvertible {
    private let numbers:[Int]
    init?(_ string:String) {
        let pieces = string.split(separator:".",omittingEmptySubsequences:false)
        guard pieces.count == 3 else { return nil }
        numbers = pieces.compactMap { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }), description == string else { return nil }
    }
    var description:String { numbers.map(String.init).joined(separator:".") }
    static func < (a:Self,b:Self) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
    static var current:String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}

struct AppRelease {
    static let latest = URL(string:"https://github.com/Mereithhh/SingBar/releases/latest")!
    static let endpoint = URL(string:"https://api.github.com/repos/Mereithhh/SingBar/releases/latest")!
    let version:AppVersion
    let size:Int
    var page:URL { URL(string:"https://github.com/Mereithhh/SingBar/releases/tag/v\(version)")! }
    // The browser owns the download. Never use an arbitrary response URL.
    var download:URL { Self.url(version) }
    private static func url(_ version:AppVersion) -> URL {
        URL(string:"https://github.com/Mereithhh/SingBar/releases/download/v\(version)/SingBar-macOS.dmg")!
    }

    private struct Record:Decodable {
        struct Asset:Decodable {
            let name,state,browser_download_url:String
            let size:Int
        }
        let tag_name:String
        let draft,prerelease:Bool
        let assets:[Asset]
    }
    static func parse(_ data:Data) throws -> AppRelease {
        let release = try JSONDecoder().decode(Record.self,from:data)
        let matches = release.assets.filter { $0.name == "SingBar-macOS.dmg" }
        guard !release.draft, !release.prerelease, release.tag_name.hasPrefix("v"),
              let version = AppVersion(String(release.tag_name.dropFirst())),
              matches.count == 1, let file = matches.first, file.state == "uploaded", file.size > 0,
              file.browser_download_url == url(version).absoluteString else {
            throw Failure("暂时无法确认正式安装包，请查看发布页。")
        }
        return AppRelease(version:version,size:file.size)
    }
    private final class NoRedirects:NSObject,URLSessionTaskDelegate {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
            completionHandler(nil)
        }
    }
    static func check() async throws -> AppRelease {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url:endpoint)
        request.setValue("SingBar",forHTTPHeaderField:"User-Agent")
        request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        let (bytes,response) = try await session.bytes(for:request,delegate:NoRedirects())
        guard let reply = response as? HTTPURLResponse, reply.url == endpoint else { throw URLError(.badServerResponse) }
        if [403,429].contains(reply.statusCode) { throw Failure("GitHub 暂时限制了检查请求，请稍后再试或直接看发布页。") }
        try require(reply.statusCode == 200,"GitHub 暂时无法提供版本信息，请稍后再试。")
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512*1024 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try parse(data)
    }
}
