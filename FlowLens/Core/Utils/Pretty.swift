import Foundation
import UIKit

enum BodyKind {
    case json, xml, html, graphql, form, text, image, binary
}

enum Pretty {
    static func kind(mime: String) -> BodyKind {
        let m = mime.lowercased()
        if m.contains("json") { return .json }
        if m.contains("graphql") { return .graphql }
        if m.contains("html") { return .html }
        if m.contains("xml") { return .xml }
        if m.contains("x-www-form-urlencoded") { return .form }
        if m.hasPrefix("image/") { return .image }
        if m.hasPrefix("text/") || m.contains("javascript") || m.contains("css") { return .text }
        return .binary
    }

    static func kind(mime: String, body: Data) -> BodyKind {
        if mime.isEmpty {
            let text = String(decoding: body.prefix(64), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("{") || text.hasPrefix("[") { return .json }
            if text.hasPrefix("<?xml") { return .xml }
            if text.hasPrefix("<") && text.contains(">") { return .html }
            if body.contains(0) { return .binary }
            return .text
        }
        let k = kind(mime: mime)
        if k == .binary && !body.contains(0), let s = String(data: body.prefix(64), encoding: .utf8) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("{") || t.hasPrefix("[") { return .json }
        }
        return k
    }

    static func json(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) else { return text }
        return prettyObject(obj)
    }

    static func prettyObject(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else { return "\(obj)" }
        return str
    }

    static func xml(_ text: String) -> String {
        let tokens = text.replacingOccurrences(of: "><", with: ">\n<").components(separatedBy: "\n")
        var out: [String] = []
        var depth = 0
        for raw in tokens {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("</") {
                depth = max(depth - 1, 0)
            }
            out.append(String(repeating: "  ", count: depth) + line)
            if line.hasPrefix("<") && !line.hasPrefix("</") && !line.hasPrefix("<?") && !line.hasPrefix("<!") && !line.hasSuffix("/>") {
                // Don't indent when the tag is self-contained on the same line
                if !(line.contains("</") && line.hasSuffix(">")) {
                    if let gt = line.firstIndex(of: ">"), gt < line.index(before: line.endIndex) {
                        // has trailing text — not just an opening tag
                    } else {
                        depth += 1
                    }
                }
            }
        }
        return out.joined(separator: "\n")
    }

    static func formData(_ text: String) -> String {
        let pairs = text.split(separator: "&").map(String.init)
        if pairs.isEmpty { return text }
        return pairs.map { pair in
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let k = kv.first?.removingPercentEncoding ?? kv.first ?? ""
            let v = kv.count > 1 ? (kv[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? kv[1]) : ""
            return "\(k) = \(v)"
        }.joined(separator: "\n")
    }

    static func pretty(text: String, kind: BodyKind) -> String {
        switch kind {
        case .json: return json(text)
        case .xml, .html: return xml(text)
        case .graphql: return text
        case .form: return formData(text)
        case .text: return text
        default: return text
        }
    }

    static func hexDump(_ data: Data, limit: Int = 4096) -> String {
        let bytes = [UInt8](data.prefix(limit))
        var lines: [String] = []
        var offset = 0
        while offset < bytes.count {
            let chunk = Array(bytes[offset..<min(offset + 16, bytes.count)])
            let hex = chunk.enumerated().map { $0.offset % 8 == 0 && $0.offset != 0 ? " " : "" }.joined() + chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
            let ascii = chunk.map { ($0 >= 32 && $0 < 127) ? Character(UnicodeScalar($0)) : "." }.map(String.init).joined()
            lines.append(String(format: "%04x", offset) + "  " + hex.padding(toLength: 49, withPad: " ", startingAt: 0) + "  " + ascii)
            offset += 16
        }
        if data.count > limit { lines.append("… \(data.count - limit) more bytes") }
        return lines.joined(separator: "\n")
    }

    static func curlCommand(method: String, url: String, headers: [NameValue], body: Data, isText: Bool) -> String {
        var parts = ["curl -X \(method)"]
        for h in headers where h.name.lowercased() != "content-length" {
            parts.append("-H \(shellQuote("\(h.name): \(h.value)"))")
        }
        if !body.isEmpty {
            if isText {
                let text = String(decoding: body, as: UTF8.self)
                parts.append("--data-raw \(shellQuote(text))")
            } else {
                parts.append("--data-binary @body.bin")
            }
        }
        parts.append(shellQuote(url))
        return parts.joined(separator: " \\\n  ")
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Parse a cURL command into a ComposedRequest. Supports -X, -H, -d/--data*, -F fields, --user, basics.
    static func parseCurl(_ command: String) -> ComposedRequest? {
        var tokens: [String] = []
        var current = ""
        var inSingle = false, inDouble = false
        var escaped = false
        for ch in command {
            if escaped { current.append(ch); escaped = false; continue }
            if ch == "\\" && !inSingle { escaped = true; continue }
            if ch == "'" && !inDouble { inSingle.toggle(); continue }
            if ch == "\"" && !inSingle { inDouble.toggle(); continue }
            if ch == " " || ch == "\n" || ch == "\t" {
                if !inSingle && !inDouble {
                    if !current.isEmpty { tokens.append(current); current = "" }
                    continue
                }
            }
            current.append(ch)
        }
        if !current.isEmpty { tokens.append(current) }
        guard !tokens.isEmpty else { return nil }

        var req = ComposedRequest()
        req.name = "cURL Import"
        var i = 0
        var dataParts: [String] = []
        var formParts: [NameValue] = []
        var isJsonBody = false
        while i < tokens.count {
            let t = tokens[i]
            switch t {
            case "curl": break
            case "-X", "--request":
                if i + 1 < tokens.count { req.method = tokens[i + 1].uppercased(); i += 1 }
            case "-H", "--header":
                if i + 1 < tokens.count {
                    let h = tokens[i + 1]
                    if let idx = h.firstIndex(of: ":") {
                        let name = h[..<idx].trimmingCharacters(in: .whitespaces)
                        let value = h[h.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                        if name.lowercased() == "content-type" && value.lowercased().contains("json") { isJsonBody = true }
                        req.headers.append(NameValue(name, value))
                    }
                    i += 1
                }
            case "-d", "--data", "--data-raw", "--data-binary", "--data-ascii":
                if i + 1 < tokens.count { dataParts.append(tokens[i + 1]); i += 1 }
            case "-F", "--form":
                if i + 1 < tokens.count {
                    let fv = tokens[i + 1]
                    if let eq = fv.firstIndex(of: "=") {
                        formParts.append(NameValue(String(fv[..<eq]), String(fv[fv.index(after: eq)...])))
                    }
                    i += 1
                }
            case "-u", "--user":
                if i + 1 < tokens.count {
                    let creds = tokens[i + 1].split(separator: ":", maxSplits: 1).map(String.init)
                    req.authMode = .basic
                    req.authUsername = creds.first ?? ""
                    req.authSecret = creds.count > 1 ? creds[1] : ""
                    i += 1
                }
            case "-G", "--get":
                req.method = "GET"
            case "--compressed", "-k", "--insecure", "-L", "--location", "-i", "--include", "-s", "--silent", "-v":
                break
            case "-A", "--user-agent":
                if i + 1 < tokens.count { req.headers.setValue(tokens[i + 1], for: "User-Agent"); i += 1 }
            default:
                if t.hasPrefix("http://") || t.hasPrefix("https://") { req.url = t }
                else if !t.hasPrefix("-") && req.url == "https://httpbin.org/get" { req.url = t }
            }
            i += 1
        }
        if !formParts.isEmpty {
            req.bodyMode = .form
            req.formFields = formParts
        } else if !dataParts.isEmpty {
            let joined = dataParts.joined(separator: "&")
            if isJsonBody || joined.trimmingCharacters(in: .whitespaces).hasPrefix("{") || joined.hasPrefix("[") {
                req.bodyMode = .json
                req.body = Pretty.json(joined)
            } else if joined.contains("=") && !joined.contains("{") {
                req.bodyMode = .form
                req.formFields = joined.split(separator: "&").compactMap { pair in
                    let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                    return NameValue(kv.first?.removingPercentEncoding ?? kv.first ?? "", kv.count > 1 ? (kv[1].removingPercentEncoding ?? kv[1]) : "")
                }
            } else {
                req.bodyMode = .raw
                req.body = joined
            }
            if req.method == "GET" { req.method = "POST" }
        }
        return req
    }
}
