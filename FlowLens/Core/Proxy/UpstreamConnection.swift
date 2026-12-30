import Foundation
import Security
import Compression
import Darwin

// MARK: - Raw socket helpers

enum SocketUtil {
    static func setNoSigPipe(_ fd: Int32) {
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    }

    static func setTimeout(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, size)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, size)
    }

    static func connect(host: String, port: Int, timeoutMs: Int32 = 10000) -> Int32? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &res)
        guard status == 0, let first = res else { return nil }
        defer { freeaddrinfo(first) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if fd >= 0 {
                setNoSigPipe(fd)
                let flags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
                let r = Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
                var ok = (r == 0)
                if !ok && errno == EINPROGRESS {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pr = poll(&pfd, 1, timeoutMs)
                    if pr > 0 {
                        var err: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
                        ok = (err == 0)
                    }
                }
                if ok {
                    _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
                    setTimeout(fd, seconds: 30)
                    return fd
                }
                Darwin.close(fd)
            }
            cursor = info.pointee.ai_next
        }
        return nil
    }

    static func recvData(_ fd: Int32, max: Int = 131072) -> Data? {
        var buf = [UInt8](repeating: 0, count: max)
        let n = recv(fd, &buf, max, 0)
        if n > 0 { return Data(buf[0..<n]) }
        return nil
    }

    static func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        var sent = 0
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            while sent < data.count {
                let n = send(fd, base + sent, data.count - sent, 0)
                if n > 0 { sent += n; continue }
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    if poll(&pfd, 1, 5000) > 0 { continue }
                }
                return false
            }
            return true
        }
    }
}

// MARK: - Inflate helpers (gzip / deflate)

enum Inflate {
    static func rawInflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(streamPtr) }
        let chunkSize = 65536
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dst.deallocate() }
        var out = Data()
        let result: Data? = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            streamPtr.pointee.src_ptr = base
            streamPtr.pointee.src_size = data.count
            var spins = 0
            while spins < 4096 {
                spins += 1
                streamPtr.pointee.dst_ptr = dst
                streamPtr.pointee.dst_size = chunkSize
                let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                let status = compression_stream_process(streamPtr, flags)
                let produced = chunkSize - streamPtr.pointee.dst_size
                if produced > 0 { out.append(dst, count: produced) }
                if status == COMPRESSION_STATUS_END { return out }
                if status == COMPRESSION_STATUS_ERROR { return out.isEmpty ? nil : out }
                if produced == 0 && status == COMPRESSION_STATUS_OK {
                    if streamPtr.pointee.src_size == 0 { return out.isEmpty ? nil : out }
                }
                if out.count > 32 * 1024 * 1024 { return out }
            }
            return out.isEmpty ? nil : out
        }
        return result
    }

    static func gunzip(_ data: Data) -> Data? {
        guard data.count > 18, data[0] == 0x1f, data[1] == 0x8b, data[2] == 0x08 else { return nil }
        let flg = data[3]
        var offset = 10
        if flg & 0x04 != 0 {
            guard offset + 2 <= data.count else { return nil }
            let xlen = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            offset += 2 + xlen
        }
        if flg & 0x08 != 0 {
            while offset < data.count && data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flg & 0x10 != 0 {
            while offset < data.count && data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flg & 0x02 != 0 { offset += 2 }
        guard offset < data.count - 8 else { return nil }
        let payload = data.subdata(in: offset..<(data.count - 8))
        return rawInflate(payload)
    }

    static func inflate(_ data: Data) -> Data? {
        // zlib-wrapped deflate (RFC 1950) starts with 0x78
        if let first = data.first, first == 0x78 {
            let stripped = data.dropFirst(2).dropLast(4)
            if let r = rawInflate(Data(stripped)) { return r }
        }
        return rawInflate(data)
    }
}

// MARK: - Upstream connection (TCP or TLS to remote server)

final class UpstreamConnection {
    private var fd: Int32 = -1
    private var tls: OpaquePointer?
    let host: String
    let isTLS: Bool
    private var isClosed = false
    private let lock = NSLock()

    init?(host: String, port: Int, useTLS: Bool) {
        guard let sock = SocketUtil.connect(host: host, port: port) else { return nil }
        self.host = host
        self.isTLS = useTLS
        self.fd = sock
        if useTLS {
            guard let ctx = fl_tls_client_new(sock, host) else {
                Darwin.close(sock)
                self.fd = -1
                return nil
            }
            self.tls = ctx
            let ok = fl_tls_handshake(ctx) == 1
            if !ok {
                fl_tls_close(ctx, 1)
                self.tls = nil
                self.fd = -1
                return nil
            }
        }
    }

    deinit { close() }

    func read(max: Int = 65536) -> Data? {
        if let t = tls {
            var buf = [UInt8](repeating: 0, count: max)
            let n = fl_tls_read(t, &buf, max)
            if n <= 0 { return nil }
            return Data(buf[0..<Int(n)])
        }
        guard fd >= 0 else { return nil }
        return SocketUtil.recvData(fd, max: max)
    }

    @discardableResult
    func write(_ data: Data) -> Bool {
        if let t = tls {
            if data.isEmpty { return true }
            let ok = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
                var offset = 0
                while offset < data.count {
                    let n = fl_tls_write(t, base + offset, data.count - offset)
                    if n <= 0 { return false }
                    offset += n
                }
                return true
            }
            return ok
        }
        guard fd >= 0 else { return false }
        return SocketUtil.sendAll(fd, data)
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        if isClosed { return }
        isClosed = true
        if let t = tls {
            fl_tls_close(t, 1)
            tls = nil
            fd = -1
        } else if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
            fd = -1
        }
    }
}

// MARK: - HTTP fetch

struct FetchedResponse {
    var status: Int
    var headers: [NameValue]
    var body: Data
    var upstream: UpstreamConnection?
    var error: String?
    var websocket: Bool = false
}

enum HTTPFetcher {
    static func buildRequest(method: String, scheme: String, host: String, port: Int, path: String, headers: [NameValue], body: Data) -> Data {
        var head = "\(method) \(path.isEmpty ? "/" : path) HTTP/1.1\r\n"
        var hasHost = false
        for h in headers {
            let lower = h.name.lowercased()
            if lower == "content-length" || lower == "transfer-encoding" || lower == "connection" || lower == "proxy-connection" { continue }
            if lower == "accept-encoding" { continue }
            if lower == "host" { hasHost = true }
            head += "\(h.name): \(h.value)\r\n"
        }
        if !hasHost {
            let defaultPort = scheme == "https" ? 443 : 80
            head += "Host: \(host)\(port == defaultPort ? "" : ":\(port)")\r\n"
        }
        head += "Accept-Encoding: identity\r\n"
        let sendBody = !(body.isEmpty && (method == "GET" || method == "HEAD" || method == "DELETE" || method == "OPTIONS"))
        if sendBody { head += "Content-Length: \(body.count)\r\n" }
        head += "Connection: close\r\n\r\n"
        var data = Data(head.utf8)
        if sendBody { data.append(body) }
        return data
    }

    static func fetch(method: String, scheme: String, host: String, port: Int, path: String, headers: [NameValue], body: Data, extraHosts: [String] = []) -> FetchedResponse {
        let useTLS = scheme == "https"
        var conn: UpstreamConnection?
        if let direct = UpstreamConnection(host: host, port: port, useTLS: useTLS) {
            conn = direct
        } else if !extraHosts.isEmpty {
            for fallback in extraHosts {
                if let alt = UpstreamConnection(host: fallback, port: port, useTLS: useTLS) {
                    conn = alt
                    break
                }
            }
        }
        guard let upstream = conn else {
            return FetchedResponse(status: 502, headers: [NameValue("Content-Type", "text/plain")], body: Data("FlowLens could not connect to \(host):\(port)".utf8), upstream: nil, error: "Connection failed: \(host):\(port)")
        }

        let requestData = buildRequest(method: method, scheme: scheme, host: host, port: port, path: path, headers: headers, body: body)
        guard upstream.write(requestData) else {
            upstream.close()
            return FetchedResponse(status: 502, headers: [], body: Data(), upstream: nil, error: "Failed to send request")
        }

        let reader = BufferedSocketReader { upstream.read(max: $0) }
        guard let headText = reader.readHead(), let parsed = HTTPCodec.parseHead(headText), let status = HTTPCodec.parseStatus(parsed.firstLine) else {
            upstream.close()
            return FetchedResponse(status: 502, headers: [], body: Data(), upstream: nil, error: "Invalid response from upstream")
        }

        var headersOut = parsed.headers
        let isWebSocketUpgrade = status == 101 || (headersOut.containsHeader("upgrade") && (headersOut.firstValue("upgrade") ?? "").lowercased() == "websocket")

        var bodyOut = Data()
        if !isWebSocketUpgrade {
            if method != "HEAD" && status != 204 && status != 304 && status >= 200 {
                if (headersOut.firstValue("transfer-encoding") ?? "").lowercased().contains("chunked") {
                    bodyOut = reader.readChunked() ?? Data()
                    headersOut.removeHeader("transfer-encoding")
                } else if let cl = headersOut.firstValue("content-length"), let n = Int(cl) {
                    bodyOut = reader.readExact(n) ?? Data()
                } else {
                    bodyOut = reader.readUntilEOF()
                }
            }
            let encoding = (headersOut.firstValue("content-encoding") ?? "").lowercased()
            if encoding.contains("gzip") {
                if let decoded = Inflate.gunzip(bodyOut) {
                    bodyOut = decoded
                    headersOut.removeHeader("content-encoding")
                }
            } else if encoding.contains("deflate") {
                if let decoded = Inflate.inflate(bodyOut) {
                    bodyOut = decoded
                    headersOut.removeHeader("content-encoding")
                }
            }
            headersOut.removeHeader("content-length")
        }

        if isWebSocketUpgrade {
            return FetchedResponse(status: status, headers: headersOut, body: Data(), upstream: upstream, error: nil, websocket: true)
        }
        upstream.close()
        return FetchedResponse(status: status, headers: headersOut, body: bodyOut, upstream: nil, error: nil)
    }
}
