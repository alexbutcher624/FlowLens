import Foundation
import Darwin

/// Tiny HTTP helper server that hands out the root CA profile, the Wi-Fi proxy
/// profile and the CA files over `http://127.0.0.1:8899/...`.
///
/// Runs on raw BSD sockets instead of Network.framework so binding is
/// synchronous: `start()` either returns a live, listening port or 0. That makes
/// the certificate install flow deterministic — when Safari is handed the URL
/// the server is guaranteed to be answering.
///
/// It listens on all interfaces, so the same URLs also answer on the device's
/// LAN address (useful for a QR code / installing from a Mac).
final class SetupServer {
    static let shared = SetupServer()

    private let stateLock = NSLock()
    private var listenFD: Int32 = -1
    private var running = false
    private var stopRequested = false
    private var portValue: Int = 0

    private init() {}

    var port: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return portValue
    }

    var isRunning: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return running
    }

    // MARK: - Lifecycle

    /// Starts the helper server (idempotent) and returns the port it is listening
    /// on, or 0 if no port could be bound.
    @discardableResult
    func start() -> Int {
        stateLock.lock()
        if running, portValue != 0 {
            let p = portValue
            stateLock.unlock()
            return p
        }
        if running == false && stopRequested {
            // A previous listener is still winding down; it releases the socket
            // within a few hundred ms (poll timeout). Give it that moment.
            stateLock.unlock()
            let deadline = Date().addingTimeInterval(1.0)
            while Date() < deadline {
                stateLock.lock()
                let still = running
                stateLock.unlock()
                if !still { break }
                usleep(15_000)
            }
            stateLock.lock()
        }
        stateLock.unlock()

        for candidate in [8899, 8900, 8901, 8902, 8903, 8904, 8905, 8906, 8920, 8921] {
            guard let fd = Self.openListener(port: UInt16(candidate)) else { continue }
            stateLock.lock()
            listenFD = fd
            portValue = candidate
            running = true
            stopRequested = false
            stateLock.unlock()

            let thread = Thread { [weak self] in self?.acceptLoop(fd: fd) }
            thread.name = "com.flowlens.setup.accept"
            thread.qualityOfService = .utility
            thread.start()
            return candidate
        }
        return 0
    }

    func stop() {
        stateLock.lock()
        stopRequested = true
        stateLock.unlock()
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            stateLock.lock()
            let still = running
            stateLock.unlock()
            if !still { break }
            usleep(20_000)
        }
    }

    // MARK: - Socket setup

    private static func openListener(port: UInt16) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        // Never let a dead peer kill the app with SIGPIPE.
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: in_addr_t(0)) // INADDR_ANY — loopback + LAN

        let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else { close(fd); return nil }
        guard Darwin.listen(fd, 32) == 0 else { close(fd); return nil }
        return fd
    }

    // MARK: - Accept loop

    private func acceptLoop(fd: Int32) {
        defer {
            close(fd)
            stateLock.lock()
            if listenFD == fd { listenFD = -1 }
            running = false
            portValue = 0
            stateLock.unlock()
        }

        while true {
            stateLock.lock()
            let stop = stopRequested
            stateLock.unlock()
            if stop { break }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 250)
            if ready <= 0 { continue }

            var addr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &addr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.accept(fd, sa, &len)
                }
            }
            if cfd < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                usleep(25_000)
                continue
            }
            handleClient(cfd)
            close(cfd)
        }
    }

    // MARK: - Request handling

    private func handleClient(_ fd: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noPipe, socklen_t(MemoryLayout<Int32>.size))

        // Read until end of headers (max 32 KB).
        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let terminator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        while request.count < 32_768 {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { break }
            request.append(buffer, count: n)
            if request.range(of: terminator) != nil { break }
        }
        guard !request.isEmpty else { return }

        let text = String(data: request, encoding: .utf8) ?? ""
        let response = response(forRequest: text)
        Self.writeAll(fd: fd, data: response)
        shutdown(fd, SHUT_WR)
    }

    private static func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { raw -> Void in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            let total = data.count
            while sent < total {
                let n = send(fd, base + sent, total - sent, 0)
                if n <= 0 {
                    if errno == EINTR { continue }
                    break
                }
                sent += n
            }
        }
    }

    // MARK: - Routing

    private func response(forRequest text: String) -> Data {
        let firstLine = text.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.components(separatedBy: " ")
        let method = parts.count > 0 ? parts[0].uppercased() : "GET"
        let target = parts.count > 1 ? parts[1] : "/"
        let comps = target.components(separatedBy: "?")
        let path = comps.first ?? "/"
        let query = comps.count > 1 ? comps[1] : ""

        if method == "HEAD" {
            let full = response(forRequest: "GET \(target) HTTP/1.1\r\n\r\n")
            return stripBody(full)
        }

        let ca = CertificateAuthority.shared
        _ = ca.ensureCA()

        switch path {
        case "/flowlens.mobileconfig":
            return profileReply(body: ca.mobileConfig(), filename: "FlowLens.mobileconfig")

        case "/flowlens-wifi.mobileconfig":
            let params = Self.parseQuery(query)
            guard let ssid = params["ssid"], !ssid.isEmpty else {
                return reply(status: 400, type: "text/plain; charset=utf-8", body: "Missing ssid")
            }
            var p = 8888
            if let raw = params["port"], let n = Int(raw) { p = n }
            return profileReply(body: WiFiProxyProfile.make(ssid: ssid, port: p), filename: "FlowLens-WiFi.mobileconfig")

        case "/flowlens-ca.cer":
            let head = "HTTP/1.1 200 OK\r\n"
                + "Content-Type: application/x-x509-ca-cert\r\n"
                + "Content-Disposition: attachment; filename=\"FlowLensCA.cer\"\r\n"
                + "Content-Length: \(ca.rootDER.count)\r\n"
                + "Connection: close\r\nCache-Control: no-store\r\n\r\n"
            return Data(head.utf8) + ca.rootDER

        case "/flowlens-ca.pem":
            return reply(status: 200, type: "application/x-pem-file", body: ca.rootPEM, filename: "FlowLensCA.pem")

        case "/health":
            return reply(status: 200, type: "text/plain; charset=utf-8", body: "ok \(port)")

        case "/favicon.ico":
            return Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8)

        default:
            return reply(status: 200, type: "text/html; charset=utf-8", body: Self.page(port: port, lan: ProxyServer().localIPs.first))
        }
    }

    private func profileReply(body: String, filename: String) -> Data {
        let data = Data(body.utf8)
        var head = "HTTP/1.1 200 OK\r\n"
        head += "Content-Type: application/x-apple-aspen-config\r\n"
        head += "Content-Disposition: attachment; filename=\"\(filename)\"\r\n"
        head += "Content-Length: \(data.count)\r\n"
        head += "Connection: close\r\n"
        head += "Cache-Control: no-store, no-cache, must-revalidate\r\n"
        head += "Pragma: no-cache\r\n"
        head += "\r\n"
        return Data(head.utf8) + data
    }

    private func reply(status: Int, type: String, body: String, filename: String? = nil) -> Data {
        let data = Data(body.utf8)
        var head = "HTTP/1.1 \(status) \(HTTPStatus.reason(status))\r\n"
        head += "Content-Type: \(type)\r\n"
        if let filename { head += "Content-Disposition: attachment; filename=\"\(filename)\"\r\n" }
        head += "Content-Length: \(data.count)\r\n"
        head += "Connection: close\r\nCache-Control: no-store\r\n\r\n"
        return Data(head.utf8) + data
    }

    private func stripBody(_ data: Data) -> Data {
        if let range = data.range(of: Data([0x0D, 0x0A, 0x0D, 0x0A])) {
            var head = String(data: data.subdata(in: 0..<range.lowerBound), encoding: .utf8) ?? ""
            // Fix Content-Length to 0 for HEAD
            let lines = head.components(separatedBy: "\r\n").map { line -> String in
                line.hasPrefix("Content-Length:") ? "Content-Length: 0" : line
            }
            head = lines.joined(separator: "\r\n") + "\r\n\r\n"
            return Data(head.utf8)
        }
        return data
    }

    private static func parseQuery(_ query: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in query.components(separatedBy: "&") where !pair.isEmpty {
            let kv = pair.components(separatedBy: "=")
            let key = (kv.first ?? "").removingPercentEncoding ?? ""
            let rawValue = kv.count > 1 ? kv[1...].joined(separator: "=") : ""
            let value = rawValue.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? rawValue
            if !key.isEmpty { out[key] = value }
        }
        return out
    }

    // MARK: - Setup web page

    private static func page(port: Int, lan: String?) -> String {
        let lanLine: String
        if let lan, !lan.isEmpty, lan != "127.0.0.1" {
            lanLine = "<p class=\"hint\">On another device: <code>http://\(lan):\(port)/</code></p>"
        } else {
            lanLine = ""
        }
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>FlowLens Setup</title><style>
        :root{color-scheme:dark}
        body{font-family:-apple-system,system-ui,sans-serif;background:#070b16;color:#e8ecff;margin:0;padding:24px}
        .card{max-width:620px;margin:auto;background:linear-gradient(160deg,#141c3a,#0d1326);border-radius:24px;padding:26px;border:1px solid #26315a}
        h1{margin:0 0 8px;font-size:26px;letter-spacing:-.4px}
        p{color:#9aa6c9;line-height:1.55}
        a.btn{display:block;text-align:center;text-decoration:none;background:linear-gradient(135deg,#5b7cfa,#8b5cf6);color:#fff;padding:16px;border-radius:16px;margin:14px 0;font-weight:700;font-size:17px}
        a.alt{background:#1a2445;border:1px solid #2e3b68}
        ol{line-height:1.75;color:#c3ccea;padding-left:20px} code{background:#0a1022;padding:2px 6px;border-radius:6px}
        .hint{font-size:13px;color:#7c88ad}
        </style></head><body><div class="card">
        <h1>FlowLens Root CA</h1>
        <p>Install the root certificate profile, then turn on full trust in Settings.</p>
        <a class="btn" href="/flowlens.mobileconfig">Install Root CA Profile</a>
        <a class="btn alt" href="/flowlens-ca.cer">Download certificate (.cer)</a>
        <ol><li>Tap <b>Install Root CA Profile</b> and allow the download.</li>
        <li>Open <b>Settings → Profile Downloaded → Install</b> (enter your passcode, Install again).</li>
        <li>Open <b>Settings → General → About → Certificate Trust Settings</b> and switch on <b>FlowLens Root CA</b>.</li></ol>
        \(lanLine)
        </div></body></html>
        """
    }
}
