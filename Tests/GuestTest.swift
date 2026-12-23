import Foundation

// Runs only in the opt-in browser test. It never opens a normal user window.
@main enum GuestTest {
    static func main() throws {
        let args = CommandLine.arguments
        let folder = URL(fileURLWithPath:args[1],isDirectory:true)
        let port = Int(args[2])!
        guard let binary = GuestChrome.installed, GuestChrome.signedByGoogle(binary), !GuestChrome.managed else {
            print("Signed Google Chrome without managed proxy, data directory or private window restrictions is required")
            exit(2)
        }
        precondition(!GuestChrome.signedByGoogle(URL(fileURLWithPath:"/usr/bin/true")))
        let guest = try GuestChrome(port:port,temporary:folder)
        defer { guest.clean() }
        let chrome = guest.process(binary)
        let target = "http://singbar.test:\(UInt16(args[3])!)/probe"
        var options = chrome.arguments!
        let initial = options.removeLast()
        precondition(initial == "about:blank")
        if args.last == "--control" {
            options.removeAll { $0.hasPrefix("--proxy-server=") }
            options.append("--no-proxy-server")
        }
        options += ["--headless","--dump-dom","--disable-background-networking",
                    "--host-resolver-rules=MAP singbar.test 127.0.0.1, MAP * ~NOTFOUND, EXCLUDE 127.0.0.1", target]
        chrome.arguments = options
        chrome.standardOutput = FileHandle.standardOutput
        try chrome.run()
        guest.mark(chrome.processIdentifier)
        DispatchQueue.global().asyncAfter(deadline:.now()+18) {
            if chrome.isRunning { chrome.terminate() }
        }
        chrome.waitUntilExit()
        precondition(chrome.terminationStatus == 0)
    }
}
