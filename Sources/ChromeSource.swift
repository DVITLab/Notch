import Foundation

/// What the Chrome extension (Extention/) reports: the tab to show. Chrome starts this same binary as a
/// relay (Native Messaging), and the relay reaches the running app through a Unix socket only this user can open.
/// Every message is a 4-byte little-endian length followed by JSON, on both legs.
final class ChromeSource {
    static let extensionID = "nfpamcpkcfpeplidkldenkjbfnnogepm"
    static let hostName = "local.notch"
    static var socketPath: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notch/chrome.sock").path
    }

    /// Called on the main queue with the tab to show, or nil when there is none or Chrome went away.
    var onTrack: (([String: Any]?) -> Void)?
    /// The captions track of a tab: key and [startMs, endMs, text] cues.
    var onCues: ((String, [[Any]]) -> Void)?
    /// Focus mode: Chrome plays one tab at a time. Sent to every extension that connects.
    var focus = false { didSet { clients.keys.forEach(sendFocus) } }

    private var clients: [Int32: [String: Any]?] = [:]
    private var latest: Int32?
    private var accept: DispatchSourceRead?

    func start(path: String = ChromeSource.socketPath) {
        signal(SIGPIPE, SIG_IGN)
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, Self.withAddress(path, { bind(fd, $0, $1) }) == 0 else { return }
        chmod(path, 0o600)
        listen(fd, 4)
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in
            let c = Darwin.accept(fd, nil, nil)
            if c >= 0 { self?.serve(c) }
        }
        s.resume()
        accept = s
    }

    private func serve(_ c: Int32) {
        clients[c] = .some(nil)
        sendFocus(c)
        Thread.detachNewThread { [weak self] in
            while let len = Self.read(c, 4) {
                let n = len.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
                guard n < 8_000_000, let body = Self.read(c, n) else { break }
                let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
                DispatchQueue.main.async {
                    if let q = o?["cues"] as? [String: Any] {
                        self?.onCues?(q["key"] as? String ?? "", q["list"] as? [[Any]] ?? [])
                    } else {
                        self?.receive(c, o?["track"] as? [String: Any])
                    }
                }
            }
            DispatchQueue.main.async {
                self?.clients[c] = nil
                if self?.latest == c { self?.latest = nil }
                self?.publish()
                close(c)
            }
        }
    }

    /// With several Chrome profiles, the one that reported a playing tab last wins.
    private func receive(_ c: Int32, _ t: [String: Any]?) {
        guard clients[c] != nil else { return }
        clients[c] = .some(t)
        if (t?["playing"] as? Int ?? 0) != 0 || latest == nil { latest = c }
        publish()
    }

    private func publish() {
        let pick = latest.flatMap { clients[$0] ?? nil } ?? clients.values.compactMap { $0 }.first
        onTrack?(pick)
    }

    func send(_ cmd: String, key: String, seconds: Double = 0) {
        guard let c = latest ?? clients.keys.first else { return }
        post(c, ["cmd": cmd, "key": key, "t": seconds])
    }

    private func sendFocus(_ c: Int32) { post(c, ["cmd": "focus", "on": focus]) }

    private func post(_ c: Int32, _ o: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: o) else { return }
        _ = Self.write(c, Data((0..<4).map { UInt8(body.count >> (8 * $0) & 255) }) + body)
    }

    /// Tells Chrome where the relay is. Rewritten only when the app has moved.
    static func registerHost() {
        let chrome = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Google/Chrome")
        guard let exe = Bundle.main.executablePath, FileManager.default.fileExists(atPath: chrome.path) else { return }
        let dir = chrome.appendingPathComponent("NativeMessagingHosts")
        let file = dir.appendingPathComponent(hostName + ".json")
        let o: [String: Any] = ["name": hostName, "description": "Notch", "path": exe, "type": "stdio",
                                "allowed_origins": ["chrome-extension://\(extensionID)/"]]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]),
              d != (try? Data(contentsOf: file)) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? d.write(to: file, options: .atomic)
    }

    /// Relay mode: copies bytes between Chrome (stdin/stdout) and the app.
    static func relay(path: String = ChromeSource.socketPath) -> Never {
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, withAddress(path, { connect(fd, $0, $1) }) == 0 else { exit(1) }
        func pump(_ from: Int32, _ to: Int32) {
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = Darwin.read(from, &buf, buf.count)
                if n <= 0 || !write(to, Data(buf[0..<n])) { exit(0) }
            }
        }
        Thread.detachNewThread { pump(fd, 1) }
        pump(0, fd)
        exit(0)
    }

    private static func withAddress(_ path: String, _ f: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
    private static func read(_ fd: Int32, _ n: Int) -> Data? {
        var d = Data(count: n), got = 0
        while got < n {
            let r = d.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + got, n - got) }
            if r <= 0 { return nil }
            got += r
        }
        return d
    }
    private static func write(_ fd: Int32, _ d: Data) -> Bool {
        var sent = 0
        while sent < d.count {
            let r = d.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + sent, d.count - sent) }
            if r <= 0 { return false }
            sent += r
        }
        return true
    }
}
