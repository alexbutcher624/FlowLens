import Foundation

// MARK: - Transform codec used by the Decoder tool

enum Transform: String, CaseIterable, Identifiable, Codable {
    case base64Encode = "Base64 Encode"
    case base64Decode = "Base64 Decode"
    case urlEncode = "URL Encode"
    case urlDecode = "URL Decode"
    case hexEncode = "Hex Encode"
    case hexDecode = "Hex Decode"
    case htmlEncode = "HTML Encode"
    case htmlDecode = "HTML Decode"
    case jwtDecode = "JWT Decode"
    case jsonPretty = "JSON Pretty"
    case jsonMinify = "JSON Minify"
    case uppercase = "UPPERCASE"
    case lowercase = "lowercase"
    case reverse = "Reverse"
    case hashMD5 = "MD5"
    case gzipBase64 = "Gzip + Base64"

    var id: String { rawValue }

    var isDecode: Bool {
        switch self {
        case .base64Decode, .urlDecode, .hexDecode, .htmlDecode, .jwtDecode: return true
        default: return false
        }
    }

    func apply(_ input: String) -> String {
        switch self {
        case .base64Encode:
            return Data(input.utf8).base64EncodedString()
        case .base64Decode:
            let cleaned = input.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespaces)
            let padded = cleaned + String(repeating: "=", count: (4 - cleaned.count % 4) % 4)
            guard let d = Data(base64Encoded: padded, options: [.ignoreUnknownCharacters]) else { return "⚠️ Invalid Base64" }
            return String(decoding: d, as: UTF8.self)
        case .urlEncode:
            return input.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? input
        case .urlDecode:
            return input.removingPercentEncoding ?? input
        case .hexEncode:
            return Data(input.utf8).map { String(format: "%02x", $0) }.joined()
        case .hexDecode:
            let cleaned = input.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "0x", with: "")
            var bytes = [UInt8]()
            var i = cleaned.startIndex
            while i < cleaned.endIndex {
                let next = cleaned.index(i, offsetBy: 2, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
                let byteStr = String(cleaned[i..<next])
                guard byteStr.count == 2, let b = UInt8(byteStr, radix: 16) else { return "⚠️ Invalid Hex" }
                bytes.append(b)
                i = next
            }
            return String(decoding: bytes, as: UTF8.self)
        case .htmlEncode:
            return input.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        case .htmlDecode:
            return input.replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&amp;", with: "&")
        case .jwtDecode:
            let parts = input.split(separator: ".").map(String.init)
            guard parts.count >= 2 else { return "⚠️ Not a JWT" }
            var out = ""
            if let header = JWT.pad(parts[0]).flatMap({ Data(base64Encoded: $0) }), let hs = String(data: header, encoding: .utf8) {
                out += "// Header\n" + Pretty.json(hs) + "\n\n"
            }
            if let payload = JWT.pad(parts[1]).flatMap({ Data(base64Encoded: $0) }), let ps = String(data: payload, encoding: .utf8) {
                out += "// Payload\n" + Pretty.json(ps)
            }
            if parts.count > 2 { out += "\n\n// Signature\n" + parts[2] }
            return out
        case .jsonPretty:
            return Pretty.json(input)
        case .jsonMinify:
            guard let d = input.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) else { return input }
            guard let out = try? JSONSerialization.data(withJSONObject: obj, options: []) else { return input }
            return String(decoding: out, as: UTF8.self)
        case .uppercase: return input.uppercased()
        case .lowercase: return input.lowercased()
        case .reverse: return String(input.reversed())
        case .hashMD5:
            return MD5.hash(Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        case .gzipBase64:
            let gz = Gzip.gzip(Data(input.utf8))
            return gz?.base64EncodedString() ?? "⚠️ Gzip failed"
        }
    }
}

enum JWT {
    static func pad(_ s: String) -> String? {
        let p = s + String(repeating: "=", count: (4 - s.count % 4) % 4)
        return p
    }

    /// Very light decode of a JWT into header / payload dictionaries and expiry status.
    static func inspect(_ token: String) -> (header: String, payload: String, expired: Bool?, exp: Date?)? {
        let parts = token.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return nil }
        guard let hData = pad(parts[0]).flatMap({ Data(base64Encoded: $0) }),
              let pData = pad(parts[1]).flatMap({ Data(base64Encoded: $0) }) else { return nil }
        let header = Pretty.json(String(decoding: hData, as: UTF8.self))
        let payload = Pretty.json(String(decoding: pData, as: UTF8.self))
        var exp: Date? = nil
        if let obj = try? JSONSerialization.jsonObject(with: pData) as? [String: Any] {
            if let e = obj["exp"] as? Double { exp = Date(timeIntervalSince1970: e) }
            else if let e = obj["exp"] as? Int { exp = Date(timeIntervalSince1970: Double(e)) }
        }
        if let exp { return (header, payload, exp < Date(), exp) }
        return (header, payload, nil, nil)
    }
}

// MARK: - MD5 (self-contained)

enum MD5 {
    static func hash(_ data: Data) -> [UInt8] {
        let s: [UInt32] = [
            7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
            5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
            4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
            6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
        ]
        let K: [UInt32] = (0..<64).map { UInt32(abs(sin(Double($0 + 1)) * 4294967296.0)) }
        var message = [UInt8](data)
        let origLen = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for i in 0..<8 { message.append(UInt8((origLen >> (8 * UInt64(i))) & 0xff)) }
        var a0: UInt32 = 0x67452301, b0: UInt32 = 0xefcdab89, c0: UInt32 = 0x98badcfe, d0: UInt32 = 0x10325476
        let M = stride(from: 0, to: message.count, by: 64).map { chunk -> [UInt32] in
            (0..<16).map { i in
                let base = chunk + i * 4
                return UInt32(message[base]) | (UInt32(message[base + 1]) << 8) | (UInt32(message[base + 2]) << 16) | (UInt32(message[base + 3]) << 24)
            }
        }
        for block in M {
            var A = a0, B = b0, C = c0, D = d0
            for i in 0..<64 {
                var F: UInt32 = 0
                var g = 0
                if i < 16 { F = (B & C) | (~B & D); g = i }
                else if i < 32 { F = (D & B) | (~D & C); g = (5 * i + 1) % 16 }
                else if i < 48 { F = B ^ C ^ D; g = (3 * i + 5) % 16 }
                else { F = C ^ (B | ~D); g = (7 * i) % 16 }
                F = F &+ block[g] &+ A &+ K[i]
                A = D; D = C; C = B
                B = B &+ ((F << s[i]) | (F >> (32 - s[i])))
            }
            a0 = a0 &+ A; b0 = b0 &+ B; c0 = c0 &+ C; d0 = d0 &+ D
        }
        var out = [UInt8]()
        for v in [a0, b0, c0, d0] {
            out.append(UInt8(v & 0xff)); out.append(UInt8((v >> 8) & 0xff))
            out.append(UInt8((v >> 16) & 0xff)); out.append(UInt8((v >> 24) & 0xff))
        }
        return out
    }
}

// MARK: - Gzip (using zlib via Compression not available for gzip container; use zlib C API available on iOS)

enum Gzip {
    static func gzip(_ data: Data) -> Data? {
        // Use zlib's deflate with gzip wrapper through the system zlib.
        guard !data.isEmpty else { return nil }
        return GzipEncoder.encode(data)
    }
}

// Minimal wrapper around zlib's `deflateInit2` for gzip output (zlib.h is exposed via the bridging header).
private enum GzipEncoder {
    static func encode(_ data: Data) -> Data? {
        var stream = z_stream()
        let windowBits: Int32 = 15 + 16 // gzip
        var status = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, windowBits, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        var out = Data()
        let chunk = 65536
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(data.count)
            repeat {
                stream.next_out = buffer
                stream.avail_out = uInt(chunk)
                status = deflate(&stream, Z_FINISH)
                let produced = chunk - Int(stream.avail_out)
                if produced > 0 { out.append(buffer, count: produced) }
            } while status == Z_OK
        }
        return status == Z_STREAM_END ? out : nil
    }
}
