import Foundation
import Darwin
import Security

struct ProxyRequest {
    var id: String
    var method: String
    var scheme: String
    var host: String
    var port: Int
    var path: String
    var headers: [NameValue]
    var body: Data
    var source: FlowSource
    var startedAt: Date
}

struct ProxyResponse {
    var status: Int
    var headers: [NameValue]
    var body: Data
    var websocket: Bool = false
    var upstream: UpstreamConnection? = nil
    var error: String? = nil
}

final class ProxyServer {
    var onProcess: ((ProxyRequest) -> ProxyResponse)?
    var shouldDecrypt: ((String) -> Bool)?
    var onWSFrame: ((String, WSFrame) -> Void)?
    var log: ((String) -> Void)?

    private var listenFD: Int32 = -1
    private var running = false
    private let stateLock = NSLock()
    private var clients = Set<Int32>()
    private var listenerQueue = DispatchQueue(label: "com.flowlens.proxy.accept")
    private var currentPort: Int = 8888
    private var allowLAN = true

    var isRunning: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return running
    }

    var port: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return currentPort
    }

    // MARK: - Lifecycle

    @discardableResult
    func start(port: Int, allowLAN: Bool) -> Bool {
        stop()
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        SocketUtil.setNoSigPipe(fd)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        let bindIP = allowLAN ? "0.0.0.0" : "127.0.0.1"
        inet_pton(AF_INET, bindIP, &addr.sin_addr)
        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            return false
        }
        guard listen(fd, 128) == 0 else {
            Darwin.close(fd)
            return false
        }
        stateLock.lock()
        listenFD = fd
        running = true
        currentPort = port
        self.allowLAN = allowLAN
        stateLock.unlock()
        listenerQueue.async { [weak self] in
            self?.acceptLoop(fd)
        }
        return true
    }

    func stop() {
        stateLock.lock()
        guard running || listenFD >= 0 else { stateLock.unlock(); return }
        running = false
        let lfd = listenFD
        listenFD = -1
        let active = clients
        stateLock.unlock()
        if lfd >= 0 {
            shutdown(lfd, SHUT_RDWR)
            Darwin.close(lfd)
        }
        for c in active { shutdown(c, SHUT_RDWR) }
        clients.removeAll()
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &clientAddr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(fd, sockPtr, &len)
                }
            }
            if cfd < 0 {
                stateLock.lock()
                let stillRunning = running
                stateLock.unlock()
                if !stillRunning { break }
                continue
            }
            SocketUtil.setNoSigPipe(cfd)
            SocketUtil.setTimeout(cfd, seconds: 30)
            stateLock.lock()
            if !running {
                stateLock.unlock()
                Darwin.close(cfd)
                break
            }
            clients.insert(cfd)
            stateLock.unlock()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(cfd)
            }
        }
    }

    private func registerClient(_ fd: Int32) {
        stateLock.lock(); clients.insert(fd); stateLock.unlock()
    }

    private func finishClient(_ fd: Int32) {
        stateLock.lock(); clients.remove(fd); stateLock.unlock()
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
    }

    // MARK: - Client handling

    private func handleClient(_ fd: Int32) {
        let reader = BufferedSocketReader { SocketUtil.recvData(fd, max: $0) }
        guard let headText = reader.readHead(), let head = HTTPCodec.parseHead(headText) else {
            finishClient(fd)
            return
        }
        let parts = head.firstLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else {
            finishClient(fd)
            return
        }
        let method = parts[0].uppercased()
        let target = parts[1]

        if method == "CONNECT" {
            handleConnect(fd: fd, target: target, reader: reader)
        } else {
            handlePlainHTTP(fd: fd, method: method, target: target, headers: head.headers, reader: reader)
        }
        finishClient(fd)
    }

    private func peerIsLocal(_ fd: Int32) -> Bool {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let r = withUnsafeMutablePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                getpeername(fd, sockPtr, &len)
            }
        }
        if r != 0 { return true }
        let ip = UInt32(bigEndian: addr.sin_addr.s_addr)
        return (ip >> 24) == 127
    }

    private func readBody(headers: [NameValue], reader: BufferedSocketReader) -> Data? {
        if (headers.firstValue("transfer-encoding") ?? "").lowercased().contains("chunked") {
            return reader.readChunked()
        }
        if let cl = headers.firstValue("content-length"), let n = Int(cl), n > 0 {
            if n > 64 * 1024 * 1024 { return nil }
            return reader.readExact(n)
        }
        return Data()
    }

    private func cleanRequestHeaders(_ headers: [NameValue]) -> [NameValue] {
        headers.filter { h in
            let lower = h.name.lowercased()
            return lower != "proxy-connection" && lower != "connection" && lower != "proxy-authorization" && lower != "transfer-encoding" && lower != "content-length"
        }
    }

    // MARK: Plain HTTP

    private func handlePlainHTTP(fd: Int32, method: String, target: String, headers: [NameValue], reader: BufferedSocketReader) {
        guard let parsed = HTTPCodec.parseURLTarget(target, defaultScheme: "http") else { return }
        let host = parsed.host.isEmpty ? (headers.firstValue("host").map { HTTPCodec.parseHostPort($0, defaultPort: 80).host } ?? "") : parsed.host
        var port = parsed.port
        if port == 0 {
            port = HTTPCodec.parseHostPort(headers.firstValue("host") ?? host, defaultPort: 80).port
        }
        var path = parsed.path

        // Serve FlowLens CA / setup pages over the proxy for LAN devices
        var query = ""
        if let qIndex = path.firstIndex(of: "?") {
            query = String(path[path.index(after: qIndex)...])
            path = String(path[..<qIndex])
        }
        if path.hasPrefix("/flowlens") {
            serveLocal(fd: fd, path: path, query: query, hostHeader: headers.firstValue("host") ?? host)
            return
        }

        guard let body = readBody(headers: headers, reader: reader) else { return }
        let request = ProxyRequest(
            id: UUID().uuidString,
            method: method,
            scheme: "http",
            host: host,
            port: port == 0 ? 80 : port,
            path: parsed.path,
            headers: cleanRequestHeaders(headers),
            body: body,
            source: peerIsLocal(fd) ? .device : .remote,
            startedAt: Date()
        )
        guard let response = onProcess?(request) else { return }
        let isHead = method == "HEAD"
        if response.websocket, let up = response.upstream {
            sendWebSocketHandshake(fd: fd, status: 101, headers: response.headers)
            pumpWebSocket(flowID: request.id, clientFD: fd, clientTLS: nil, upstream: up, initialBuffer: Data())
            up.close()
            return
        }
        let data = HTTPCodec.serializeResponse(status: response.status, headers: response.headers, body: response.body, isHeadOnly: isHead)
        _ = SocketUtil.sendAll(fd, data)
    }

    private func sendWebSocketHandshake(fd: Int32, status: Int, headers: [NameValue]) {
        var head = "HTTP/1.1 \(status) \(HTTPStatus.reason(status))\r\n"
        for h in headers { head += "\(h.name): \(h.value)\r\n" }
        head += "\r\n"
        _ = SocketUtil.sendAll(fd, Data(head.utf8))
    }

    // MARK: CONNECT / TLS MITM

    private func handleConnect(fd: Int32, target: String, reader: BufferedSocketReader) {
        let hp = HTTPCodec.parseHostPort(target, defaultPort: 443)
        let host = hp.host
        let port = hp.port
        let decrypt = shouldDecrypt?(host) ?? false

        if decrypt, let identity = CertificateAuthority.shared.identity(for: host) {
            // Reply to CONNECT, then perform TLS server handshake with a forged leaf certificate.
            _ = SocketUtil.sendAll(fd, Data("HTTP/1.1 200 Connection Established\r\nProxy-Agent: FlowLens\r\n\r\n".utf8))
            guard let ctx = fl_tls_server_new(fd, identity) else { return }
            if fl_tls_handshake(ctx) != 1 {
                fl_tls_close(ctx, 0)
                return
            }
            serveMITM(ctx: ctx, fd: fd, host: host, port: port)
            fl_tls_close(ctx, 0)
            return
        }

        // Opaque tunnel (no decryption)
        guard let upstream = UpstreamConnection(host: host, port: port, useTLS: false) else {
            _ = SocketUtil.sendAll(fd, Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n".utf8))
            return
        }
        _ = SocketUtil.sendAll(fd, Data("HTTP/1.1 200 Connection Established\r\nProxy-Agent: FlowLens\r\n\r\n".utf8))
        pumpRawTunnel(clientFD: fd, upstream: upstream)
        upstream.close()
    }

    private func tlsWrite(_ ctx: OpaquePointer, _ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            var offset = 0
            while offset < data.count {
                let n = fl_tls_write(ctx, base + offset, data.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }

    private func tlsRead(_ ctx: OpaquePointer, max: Int) -> Data? {
        var buf = [UInt8](repeating: 0, count: max)
        let n = fl_tls_read(ctx, &buf, max)
        if n <= 0 { return nil }
        return Data(buf[0..<Int(n)])
    }

    private func serveMITM(ctx: OpaquePointer, fd: Int32, host: String, port: Int) {
        var requestsHandled = 0
        while requestsHandled < 200 {
            let reader = BufferedSocketReader { [weak self] maxChunk in
                self?.tlsRead(ctx, max: maxChunk)
            }
            guard let headText = reader.readHead(), let head = HTTPCodec.parseHead(headText) else { return }
            let parts = head.firstLine.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2 else { return }
            let method = parts[0].uppercased()
            var path = parts[1]
            if !path.hasPrefix("/") {
                if let parsed = HTTPCodec.parseURLTarget(path, defaultScheme: "https") {
                    path = parsed.path
                } else {
                    path = "/" + path
                }
            }
            guard let body = readBody(headers: head.headers, reader: reader) else { return }
            var reqHeaders = cleanRequestHeaders(head.headers)
            reqHeaders.removeHeader("host")
            reqHeaders.insert(NameValue("Host", port == 443 ? host : "\(host):\(port)"), at: 0)

            let request = ProxyRequest(
                id: UUID().uuidString,
                method: method,
                scheme: "https",
                host: host,
                port: port,
                path: path,
                headers: reqHeaders,
                body: body,
                source: peerIsLocal(fd) ? .device : .remote,
                startedAt: Date()
            )
            guard let response = onProcess?(request) else { return }

            if response.websocket, let up = response.upstream {
                var headOut = "HTTP/1.1 101 Switching Protocols\r\n"
                for h in response.headers { headOut += "\(h.name): \(h.value)\r\n" }
                headOut += "\r\n"
                _ = tlsWrite(ctx, Data(headOut.utf8))
                pumpWebSocket(flowID: request.id, clientFD: fd, clientTLS: ctx, upstream: up, initialBuffer: Data())
                up.close()
                return
            }

            let responseData = HTTPCodec.serializeResponse(status: response.status, headers: response.headers, body: response.body, isHeadOnly: method == "HEAD")
            if !tlsWrite(ctx, responseData) { return }
            requestsHandled += 1
        }
    }

    // MARK: Tunnels

    private func pumpRawTunnel(clientFD: Int32, upstream: UpstreamConnection) {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            while let d = SocketUtil.recvData(clientFD) {
                if !upstream.write(d) { break }
            }
            shutdown(clientFD, SHUT_RDWR)
            done.signal()
        }
        DispatchQueue.global().async {
            while let d = upstream.read() {
                if !SocketUtil.sendAll(clientFD, d) { break }
            }
            shutdown(clientFD, SHUT_RDWR)
            done.signal()
        }
        done.wait()
        done.wait()
        // Let the peer threads exit; their reads unblock once sockets are shut down.
    }

    private func pumpWebSocket(flowID: String, clientFD: Int32, clientTLS: OpaquePointer?, upstream: UpstreamConnection, initialBuffer: Data) {
        let done = DispatchSemaphore(value: 0)
        let parserUp = WSFrameParser()
        let parserDown = WSFrameParser()
        let clientRead: (Int) -> Data? = { [weak self] maxChunk in
            if let ctx = clientTLS { return self?.tlsRead(ctx, max: maxChunk) }
            return SocketUtil.recvData(clientFD, max: maxChunk)
        }
        let clientWrite: (Data) -> Bool = { [weak self] data in
            if let ctx = clientTLS { return self?.tlsWrite(ctx, data) ?? false }
            return SocketUtil.sendAll(clientFD, data)
        }

        DispatchQueue.global().async {
            while let d = clientRead(65536) {
                if !upstream.write(d) { break }
                parserUp.feed(d, direction: "up") { frame in self.onWSFrame?(flowID, frame) }
            }
            upstream.close()
            if clientTLS == nil { shutdown(clientFD, SHUT_RDWR) }
            done.signal()
        }
        DispatchQueue.global().async {
            while let d = upstream.read(max: 65536) {
                if !clientWrite(d) { break }
                parserDown.feed(d, direction: "down") { frame in self.onWSFrame?(flowID, frame) }
            }
            if clientTLS == nil { shutdown(clientFD, SHUT_RDWR) }
            done.signal()
        }
        done.wait()
        done.wait()
    }

    // MARK: Local endpoints (CA download / setup landing page)

    var localIPs: [String] {
        var results: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return results }
        defer { freeifaddrs(first) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            if let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let name = String(cString: ifa.ifa_name)
                if name != "lo0" {
                    getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    let ip = String(cString: host)
                    if !ip.hasPrefix("169.254.") && !ip.isEmpty { results.append(ip) }
                }
            }
            ptr = ifa.ifa_next
        }
        return results
    }

    private func serveLocal(fd: Int32, path: String, query: String = "", hostHeader: String) {
        let ca = CertificateAuthority.shared
        switch path {
        case "/flowlens-wifi.mobileconfig":
            var ssid = ""
            var pport = port
            for pair in query.components(separatedBy: "&") {
                let kv = pair.components(separatedBy: "=")
                guard kv.count >= 2 else { continue }
                let key = kv[0]
                let value = kv[1...].joined(separator: "=").removingPercentEncoding ?? ""
                if key == "ssid" { ssid = value } else if key == "port", let n = Int(value) { pport = n }
            }
            if ssid.isEmpty {
                _ = SocketUtil.sendAll(fd, HTTPCodec.serializeResponse(status: 400, headers: [NameValue("Content-Type", "text/plain")], body: Data("Missing ssid".utf8)))
            } else {
                _ = SocketUtil.sendAll(fd, HTTPCodec.serializeResponse(status: 200, headers: [NameValue("Content-Type", "application/x-apple-aspen-config")], body: Data(WiFiProxyProfile.make(ssid: ssid, port: pport).utf8)))
            }
        case "/flowlens-ca.cer":
            var headers: [NameValue] = [NameValue("Content-Type", "application/x-x509-ca-cert")]
            headers.append(NameValue("Content-Disposition", "attachment; filename=\"FlowLensCA.cer\""))
            _ = SocketUtil.sendAll(fd, HTTPCodec.serializeResponse(status: 200, headers: headers, body: ca.rootDER, isHeadOnly: false))
        case "/flowlens-ca.pem":
            _ = SocketUtil.sendAll(fd, HTTPCodec.serializeResponse(status: 200, headers: [NameValue("Content-Type", "application/x-pem-file")], body: Data(ca.rootPEM.utf8)))
        case "/flowlens.mobileconfig":
            _ = SocketUtil.sendAll(fd, HTTPCodec.serializeResponse(status: 200, headers: [NameValue("Content-Type", "application/x-apple-aspen-config")], body: Data(ca.mobileConfig().utf8)))
        default:
            let base = hostHeader.isEmpty ? "127.0.0.1:\(port)" : hostHeader
            let html = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <title>FlowLens CA</title><style>
            body{font-family:-apple-system,system-ui,sans-serif;background:#0b1020;color:#e8ecff;margin:0;padding:28px}
            .card{max-width:640px;margin:auto;background:#141b34;border-radius:20px;padding:24px;border:1px solid #2a355f}
            h1{margin-top:0;font-size:24px} a.btn{display:block;text-align:center;text-decoration:none;background:#4f7cff;color:#fff;padding:14px;border-radius:14px;margin:12px 0;font-weight:600}
            a.alt{background:#1e2a52;} code{background:#0b1020;padding:2px 6px;border-radius:6px}
            ol{line-height:1.6}</style></head><body><div class="card">
            <h1>FlowLens Root CA</h1>
            <p>Install this certificate on the device, then enable full trust in <b>Settings → General → About → Certificate Trust Settings</b>.</p>
            <a class="btn" href="http://\(base)/flowlens.mobileconfig">Install Profile (recommended)</a>
            <a class="btn alt" href="http://\(base)/flowlens-ca.cer">Download Certificate (.cer)</a>
            <ol><li>Allow the profile download.</li><li>Open <b>Settings → Profile Downloaded → Install</b>.</li><li>Go to <b>Settings → General → About → Certificate Trust Settings</b> and turn on <b>FlowLens Root CA</b>.</li>
            <li>Set Wi-Fi proxy → Manual → Server <code>\(base)</code>.</li></ol>
            <p>Then open FlowLens and start capturing.</p></div></body></html>
            """
            _ = SocketUtil.sendAll(fd, HTTPCodec.serializeResponse(status: 200, headers: [NameValue("Content-Type", "text/html; charset=utf-8")], body: Data(html.utf8)))
        }
    }
}

// MARK: - WebSocket frame parser

final class WSFrameParser {
    private var backlog: [UInt8] = []

    func feed(_ data: Data, direction: String, onFrame: (WSFrame) -> Void) {
        backlog.append(contentsOf: data)
        while backlog.count >= 2 {
            let b0 = backlog[0]
            let b1 = backlog[1]
            let opcode = b0 & 0x0f
            let masked = (b1 & 0x80) != 0
            var len = Int(b1 & 0x7f)
            var offset = 2
            if len == 126 {
                guard backlog.count >= 4 else { return }
                len = (Int(backlog[2]) << 8) | Int(backlog[3])
                offset = 4
            } else if len == 127 {
                guard backlog.count >= 10 else { return }
                var v = 0
                for i in 2..<10 { v = (v << 8) | Int(backlog[i]) }
                len = v
                offset = 10
            }
            guard len >= 0, len <= 8 * 1024 * 1024 else { backlog.removeAll(); return }
            var maskKey: [UInt8] = []
            if masked {
                guard backlog.count >= offset + 4 else { return }
                maskKey = Array(backlog[offset..<(offset + 4)])
                offset += 4
            }
            guard backlog.count >= offset + len else { return }
            var payload = Array(backlog[offset..<(offset + len)])
            if masked && !maskKey.isEmpty {
                for i in 0..<payload.count { payload[i] ^= maskKey[i % 4] }
            }
            backlog.removeFirst(offset + len)
            let payloadData = Data(payload)
            let text: String
            if opcode == 0x9 { text = "[ping]" }
            else if opcode == 0x8 { text = "[close]" }
            else if opcode == 0x2 { text = "[binary \(payload.count) bytes]" }
            else if opcode == 0x1 || opcode == 0x0 {
                text = String(data: payloadData, encoding: .utf8) ?? "[binary \(payload.count) bytes]"
            } else { continue }
            var frame = WSFrame()
            frame.direction = direction
            frame.isText = opcode == 0x1 || opcode == 0x0
            frame.payload = text
            frame.size = payload.count
            onFrame(frame)
        }
    }
}
