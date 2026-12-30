import Foundation

struct ParsedHead {
    var firstLine: String
    var headers: [NameValue]
}

enum HTTPCodec {
    static let crlfcrlf = Data([13, 10, 13, 10])

    static func parseHead(_ text: String) -> ParsedHead? {
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first, !first.isEmpty else { return nil }
        var headers: [NameValue] = []
        var pendingName: String?
        for line in lines.dropFirst() {
            if line.isEmpty { continue }
            if line.hasPrefix(" ") || line.hasPrefix("\t"), let name = pendingName, var last = headers.popLast() {
                last.value += " " + line.trimmingCharacters(in: .whitespaces)
                headers.append(last)
                _ = name
                continue
            }
            guard let idx = line.firstIndex(of: ":") else { continue }
            let name = line[..<idx].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            pendingName = name
            headers.append(NameValue(name: name, value: value))
        }
        return ParsedHead(firstLine: first, headers: headers)
    }

    static func serializeRequest(method: String, path: String, headers: [NameValue], body: Data) -> Data {
        var head = "\(method) \(path.isEmpty ? "/" : path) HTTP/1.1\r\n"
        for h in headers {
            let lower = h.name.lowercased()
            if lower == "content-length" || lower == "transfer-encoding" || lower == "connection" || lower == "proxy-connection" { continue }
            head += "\(h.name): \(h.value)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    static func serializeResponse(status: Int, headers: [NameValue], body: Data, isHeadOnly: Bool = false) -> Data {
        var head = "HTTP/1.1 \(status) \(HTTPStatus.reason(status))\r\n"
        for h in headers {
            let lower = h.name.lowercased()
            if lower == "content-length" || lower == "transfer-encoding" || lower == "connection" { continue }
            head += "\(h.name): \(h.value)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var data = Data(head.utf8)
        if !isHeadOnly { data.append(body) }
        return data
    }

    static func parseStatus(_ firstLine: String) -> Int? {
        let parts = firstLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else { return nil }
        return Int(parts[1])
    }

    static func parseURLTarget(_ target: String, defaultScheme: String) -> (scheme: String, host: String, port: Int, path: String)? {
        if target.hasPrefix("/") {
            return (defaultScheme, "", 0, target)
        }
        guard let range = target.range(of: "://") else { return nil }
        let scheme = String(target[..<range.lowerBound]).lowercased()
        let rest = target[range.upperBound...]
        let hostEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" }) ?? rest.endIndex
        let authority = String(rest[..<hostEnd])
        var path = String(rest[hostEnd...])
        if path.isEmpty { path = "/" }
        if path.hasPrefix("?") { path = "/" + path }
        var host = authority
        var port = scheme == "https" ? 443 : 80
        if let colon = authority.lastIndex(of: ":"), !authority.hasSuffix("]") {
            let portStr = String(authority[authority.index(after: colon)...])
            if let p = Int(portStr) {
                port = p
                host = String(authority[..<colon])
            }
        }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return (scheme, host, port, path)
    }

    static func parseHostPort(_ value: String, defaultPort: Int) -> (host: String, port: Int) {
        let v = value.trimmingCharacters(in: .whitespaces)
        if let colon = v.lastIndex(of: ":"), !v.hasSuffix("]") {
            if let p = Int(v[v.index(after: colon)...]) {
                let h = String(v[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                return (h, p)
            }
        }
        return (v, defaultPort)
    }
}

final class BufferedSocketReader {
    private let readChunk: (Int) -> Data?
    private var buffer = Data()
    private var closed = false

    init(_ readChunk: @escaping (Int) -> Data?) {
        self.readChunk = readChunk
    }

    func fill() -> Bool {
        if closed { return false }
        guard let d = readChunk(131072), !d.isEmpty else {
            closed = true
            return false
        }
        buffer.append(d)
        return true
    }

    /// Reads until CRLFCRLF; returns the head text without the terminating blank line.
    func readHead(maxBytes: Int = 262144) -> String? {
        while true {
            if let r = buffer.range(of: HTTPCodec.crlfcrlf) {
                let headData = buffer.subdata(in: 0..<r.lowerBound)
                buffer.removeSubrange(0..<r.upperBound)
                return String(decoding: headData, as: UTF8.self)
            }
            if buffer.count > maxBytes { return nil }
            if !fill() { return nil }
        }
    }

    func readLine() -> String? {
        while true {
            if let r = buffer.range(of: Data([13, 10])) {
                let lineData = buffer.subdata(in: 0..<r.lowerBound)
                buffer.removeSubrange(0..<r.upperBound)
                return String(decoding: lineData, as: UTF8.self)
            }
            if buffer.count > 262144 { return nil }
            if !fill() { return nil }
        }
    }

    func readExact(_ n: Int) -> Data? {
        if n <= 0 { return Data() }
        while buffer.count < n {
            if !fill() { return nil }
        }
        let data = buffer.prefix(n)
        buffer.removeFirst(n)
        return Data(data)
    }

    func readChunked() -> Data? {
        var out = Data()
        while true {
            guard let line = readLine() else { return nil }
            let sizePart = line.split(separator: ";").first.map(String.init) ?? line
            guard let size = Int(sizePart.trimmingCharacters(in: .whitespaces), radix: 16) else { return nil }
            if size == 0 {
                while true {
                    guard let trailer = readLine() else { return out }
                    if trailer.isEmpty { return out }
                }
            }
            guard out.count < 32 * 1024 * 1024 else { return out }
            guard let chunk = readExact(size) else { return nil }
            out.append(chunk)
            _ = readExact(2)
        }
    }

    func readUntilEOF(maxBytes: Int = 32 * 1024 * 1024) -> Data {
        while buffer.count < maxBytes && fill() {}
        let d = buffer
        buffer.removeAll()
        return d
    }

    var bufferedCount: Int { buffer.count }
}
