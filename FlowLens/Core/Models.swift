import Foundation

// MARK: - Header / key-value pair

struct NameValue: Codable, Hashable, Identifiable {
    var name: String
    var value: String
    var id: String { name + "\u{1}" + value }
    init(_ name: String, _ value: String) { self.name = name; self.value = value }
}

extension Array where Element == NameValue {
    func firstValue(_ name: String) -> String? {
        self.first(where: { $0.name.lowercased() == name.lowercased() })?.value
    }
    func containsHeader(_ name: String) -> Bool {
        self.contains(where: { $0.name.lowercased() == name.lowercased() })
    }
    mutating func setValue(_ value: String, for name: String) {
        if let idx = self.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            self[idx].value = value
        } else {
            self.append(NameValue(name, value))
        }
    }
    mutating func removeHeader(_ name: String) {
        self.removeAll(where: { $0.name.lowercased() == name.lowercased() })
    }
}

// MARK: - Flow

enum FlowSource: String, Codable, Hashable {
    case device, remote, repeater, composer, intruder

    var glyph: String {
        switch self {
        case .device: return "iphone"
        case .remote: return "wifi"
        case .repeater: return "arrow.clockwise"
        case .composer: return "paperplane"
        case .intruder: return "flame"
        }
    }
}

struct WSFrame: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var timestamp: Date = Date()
    var direction: String = "up"      // "up" client→server, "down" server→client
    var isText: Bool = true
    var payload: String = ""
    var size: Int = 0
}

struct Flow: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var startedAt: Date = Date()
    var duration: TimeInterval = 0
    var method: String = "GET"
    var scheme: String = "http"
    var host: String = ""
    var port: Int = 80
    var path: String = "/"
    var status: Int? = nil
    var requestHeaders: [NameValue] = []
    var requestBody: Data = Data()
    var responseHeaders: [NameValue] = []
    var responseBody: Data = Data()
    var isPinned: Bool = false
    var source: FlowSource = .device
    var isWebSocket: Bool = false
    var wsFrames: [WSFrame] = []
    var error: String? = nil
    var notes: String = ""
    var modified: Bool = false
    var blocked: Bool = false
    var mappedLocal: Bool = false
    var breakpointHit: Bool = false

    var isSecure: Bool { scheme == "https" || port == 443 }

    var portSuffix: String {
        if (scheme == "http" && port == 80) || (scheme == "https" && port == 443) { return "" }
        return ":\(port)"
    }

    var urlString: String {
        "\(scheme)://\(host)\(portSuffix)\(path.hasPrefix("/") ? path : "/" + path)"
    }

    var displayPath: String {
        let p = path.isEmpty ? "/" : path
        return p
    }

    var statusCode: Int { status ?? 0 }

    var statusText: String {
        if let err = error, status == nil { return "Error" }
        if status == nil { return "Pending" }
        return HTTPStatus.reason(statusCode)
    }

    var responseMime: String {
        let ct = responseHeaders.firstValue("content-type") ?? ""
        let base = ct.split(separator: ";").first.map(String.init) ?? ""
        return base.trimmingCharacters(in: .whitespaces).lowercased()
    }

    var responseContentType: String {
        responseHeaders.firstValue("content-type") ?? ""
    }

    var responseIsText: Bool {
        let m = responseMime
        if m.hasPrefix("text/") { return true }
        if m.contains("json") || m.contains("xml") || m.contains("javascript") || m.contains("graphql") { return true }
        if m.contains("x-www-form-urlencoded") { return true }
        if m.isEmpty { return isLikelyText(responseBody) }
        return false
    }

    var requestIsText: Bool {
        let ct = (requestHeaders.firstValue("content-type") ?? "").lowercased()
        if ct.contains("json") || ct.contains("xml") || ct.contains("text/") || ct.contains("form") || ct.contains("graphql") { return true }
        if ct.isEmpty { return isLikelyText(requestBody) }
        return false
    }

    var totalBytes: Int { requestBody.count + responseBody.count }

    var responseSizeLabel: String { ByteCountFormatter.string(fromByteCount: Int64(responseBody.count), countStyle: .binary) }

    var shortHost: String {
        host.count > 28 ? String(host.prefix(25)) + "…" : host
    }

    private func isLikelyText(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        let sample = data.prefix(512)
        return !sample.contains(0)
    }
}

enum HTTPStatus {
    static func reason(_ code: Int) -> String {
        switch code {
        case 100: return "Continue"
        case 101: return "Switching Protocols"
        case 200: return "OK"
        case 201: return "Created"
        case 202: return "Accepted"
        case 204: return "No Content"
        case 206: return "Partial Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 303: return "See Other"
        case 304: return "Not Modified"
        case 307: return "Temporary Redirect"
        case 308: return "Permanent Redirect"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 408: return "Request Timeout"
        case 409: return "Conflict"
        case 418: return "I'm a teapot"
        case 422: return "Unprocessable Entity"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 501: return "Not Implemented"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default:
            if code >= 200 && code < 300 { return "Success" }
            if code >= 300 && code < 400 { return "Redirect" }
            if code >= 400 && code < 500 { return "Client Error" }
            if code >= 500 { return "Server Error" }
            return "Unknown"
        }
    }
}

// MARK: - Rules

enum RulePhase: String, Codable, CaseIterable, Identifiable {
    case request, response, both
    var id: String { rawValue }
    var title: String {
        switch self {
        case .request: return "Request"
        case .response: return "Response"
        case .both: return "Both"
        }
    }
}

enum RewriteAction: String, Codable, CaseIterable, Identifiable {
    case setHeader, removeHeader, replaceBody, redirect, setStatus
    var id: String { rawValue }
    var title: String {
        switch self {
        case .setHeader: return "Set / Add Header"
        case .removeHeader: return "Remove Header"
        case .replaceBody: return "Replace in Body"
        case .redirect: return "Redirect"
        case .setStatus: return "Override Status Code"
        }
    }
    var symbol: String {
        switch self {
        case .setHeader: return "tag"
        case .removeHeader: return "tag.slash"
        case .replaceBody: return "text.badge.xmark"
        case .redirect: return "arrow.triangle.branch"
        case .setStatus: return "number"
        }
    }
}

struct RewriteRule: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = "New Rule"
    var enabled: Bool = true
    var urlPattern: String = ".*"
    var patternIsRegex: Bool = true
    var phase: RulePhase = .request
    var action: RewriteAction = .setHeader
    var headerName: String = ""
    var headerValue: String = ""
    var search: String = ""
    var replacement: String = ""
    var searchIsRegex: Bool = false
    var statusCode: Int = 302
}

struct MapLocalRule: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = "Mock Response"
    var enabled: Bool = true
    var urlPattern: String = "example.com/api"
    var patternIsRegex: Bool = false
    var statusCode: Int = 200
    var contentType: String = "application/json"
    var headers: [NameValue] = []
    var body: Data = Data()
}

struct BlockRule: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = ""
    var enabled: Bool = true
    var pattern: String = "ads.example.com"
    var patternIsRegex: Bool = false
    var statusCode: Int = 403
}

struct BreakpointRule: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = "New Breakpoint"
    var enabled: Bool = true
    var urlPattern: String = ""
    var patternIsRegex: Bool = false
    var phase: RulePhase = .request
}

struct ScriptRule: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = "New Script"
    var enabled: Bool = true
    var urlPattern: String = ""
    var patternIsRegex: Bool = false
    var script: String = ScriptRule.defaultScript
    var phase: RulePhase = .both

    static let defaultScript = """
    // FlowLens JavaScript hook
    // Modify `request` / `response` and return it, return {} to keep original,
    // or return null in onRequest to drop the request.
    function onRequest(request) {
      // request.url, request.method, request.headers, request.body
      return request;
    }

    function onResponse(request, response) {
      // response.status, response.headers, response.body
      return response;
    }
    """
}

struct SSLProxyingConfig: Codable, Hashable {
    var decryptAll: Bool = true
    var include: [String] = []
    var exclude: [String] = []

    func shouldDecrypt(host: String) -> Bool {
        let h = host.lowercased()
        func match(_ pattern: String) -> Bool {
            let p = pattern.lowercased().trimmingCharacters(in: .whitespaces)
            if p.isEmpty { return false }
            if p.hasPrefix("*.") {
                let suffix = String(p.dropFirst(1)) // ".example.com"
                return h.hasSuffix(suffix) || h == String(p.dropFirst(2))
            }
            if p.contains("*") {
                let parts = p.components(separatedBy: "*")
                if parts.count == 2 {
                    return h.hasPrefix(parts[0]) && h.hasSuffix(parts[1])
                }
            }
            return h == p || h.hasSuffix("." + p)
        }
        if exclude.contains(where: match) { return false }
        if !include.isEmpty { return include.contains(where: match) }
        return decryptAll
    }
}

// MARK: - App settings

struct AppSettings: Codable, Hashable {
    var port: Int = 8888
    var allowLAN: Bool = true
    var noCaching: Bool = false
    var latencyMs: Int = 0
    var throttleKBps: Int = 0
    var decryptHTTPS: Bool = true
    var maxFlowsInMemory: Int = 600
    var lockEnabled: Bool = false
    var retentionDays: Int = 7
    var rememberFilters: Bool = true
    var scriptEnabled: Bool = true
    var showBlockedFlows: Bool = true
    var autoStartProxy: Bool = false
}

// MARK: - API client models

struct APIEnvironment: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = "New Environment"
    var variables: [NameValue] = []
}

struct APICollection: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = "New Collection"
    var symbol: String = "folder"
}

enum RequestBodyMode: String, Codable, CaseIterable, Identifiable {
    case none, json, raw, form, graphql
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "None"
        case .json: return "JSON"
        case .raw: return "Raw"
        case .form: return "Form"
        case .graphql: return "GraphQL"
        }
    }
}

enum AuthMode: String, Codable, CaseIterable, Identifiable {
    case none, basic, bearer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "None"
        case .basic: return "Basic"
        case .bearer: return "Bearer"
        }
    }
}

struct ComposedRequest: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = "Untitled Request"
    var method: String = "GET"
    var url: String = "https://httpbin.org/get"
    var headers: [NameValue] = []
    var bodyMode: RequestBodyMode = .none
    var body: String = ""
    var formFields: [NameValue] = []
    var graphqlQuery: String = "query {\n  \n}"
    var graphqlVariables: String = "{}"
    var authMode: AuthMode = .none
    var authUsername: String = ""
    var authSecret: String = ""
    var collectionId: String? = nil
    var updatedAt: Date = Date()
    var notes: String = ""
}

// MARK: - Pending breakpoint

struct PendingBreakpoint: Identifiable {
    let id: String
    let phase: RulePhase
    let flowID: String
    var method: String
    var url: String
    var headers: [NameValue]
    var body: Data
    var status: Int
    let createdAt: Date = Date()
}
