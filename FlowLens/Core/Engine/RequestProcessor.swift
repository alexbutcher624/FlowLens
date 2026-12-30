import Foundation

// MARK: - Pattern matching

enum PatternMatcher {
    static func matches(_ pattern: String, text: String, isRegex: Bool, emptyMatchesAll: Bool = true) -> Bool {
        let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return emptyMatchesAll }
        if isRegex {
            guard let regex = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { return false }
            let range = NSRange(text.startIndex, in: text)
            return regex.firstMatch(in: text, options: [], range: range) != nil
        }
        // Plain pattern: wildcard * supported, otherwise substring match.
        if p.contains("*") {
            let escaped = NSRegularExpression.escapedPattern(for: p).replacingOccurrences(of: "\\*", with: ".*")
            guard let regex = try? NSRegularExpression(pattern: "^(?:" + escaped + ")$", options: [.caseInsensitive]) else { return false }
            let range = NSRange(text.startIndex, in: text)
            if regex.firstMatch(in: text, options: [], range: range) != nil { return true }
        }
        return text.range(of: p, options: [.caseInsensitive]) != nil
    }
}

// MARK: - Snapshot of rules used by the engine

struct RuleSnapshot {
    var settings = AppSettings()
    var rewrite: [RewriteRule] = []
    var mapLocal: [MapLocalRule] = []
    var block: [BlockRule] = []
    var breakpoints: [BreakpointRule] = []
    var scripts: [ScriptRule] = []
    var ssl = SSLProxyingConfig()
}

struct EditedMessage {
    var method: String? = nil
    var url: String? = nil
    var headers: [NameValue] = []
    var body: Data = Data()
    var status: Int? = nil
}

// MARK: - Request processor

final class RequestProcessor {
    var snapshot = RuleSnapshot()
    var onFlowUpdate: ((Flow) -> Void)?
    var onWSFrame: ((String, WSFrame) -> Void)?
    /// Called (blocking) when a breakpoint matches. Return nil to drop the connection.
    var onBreakpoint: ((PendingBreakpoint) -> EditedMessage?)?

    private let stateLock = NSLock()
    private var wsFlowIDs: Set<String> = []
    private var wsFramesCache: [String: [WSFrame]] = [:]

    /// Wires a flow id so WebSocket frames arriving asynchronously can be attached.
    func registerWS(_ id: String) {
        stateLock.lock(); wsFlowIDs.insert(id); stateLock.unlock()
    }

    func wsFrames(for id: String) -> [WSFrame] {
        stateLock.lock(); defer { stateLock.unlock() }
        return wsFramesCache[id] ?? []
    }

    func handleWSFrame(_ id: String, _ frame: WSFrame) {
        stateLock.lock()
        wsFramesCache[id, default: []].append(frame)
        stateLock.unlock()
        onWSFrame?(id, frame)
    }

    // MARK: Helpers

    private func urlString(_ req: ProxyRequest) -> String {
        let suffix: String
        if (req.scheme == "http" && req.port == 80) || (req.scheme == "https" && req.port == 443) { suffix = "" } else { suffix = ":\(req.port)" }
        return "\(req.scheme)://\(req.host)\(suffix)\(req.path.hasPrefix("/") ? req.path : "/" + req.path)"
    }

    private func textBody(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    private func plainResponse(_ status: Int, message: String) -> ProxyResponse {
        ProxyResponse(status: status, headers: [NameValue("Content-Type", "text/plain; charset=utf-8")], body: Data(message.utf8))
    }

    // MARK: Main entry

    func handle(_ req: ProxyRequest) -> ProxyResponse? {
        var flow = Flow(id: req.id)
        flow.startedAt = req.startedAt
        flow.method = req.method
        flow.scheme = req.scheme
        flow.host = req.host
        flow.port = req.port
        flow.path = req.path
        flow.requestHeaders = req.headers
        flow.requestBody = req.body
        flow.source = req.source
        flow.isWebSocket = (req.headers.firstValue("upgrade") ?? "").lowercased() == "websocket"

        let rules = snapshot
        var headers = req.headers
        var method = req.method
        var path = req.path
        var body = req.body
        var targetURL = urlString(req)

        func publish() {
            flow.requestHeaders = headers
            flow.requestBody = body
            flow.method = method
            flow.path = path
            onFlowUpdate?(flow)
        }
        publish()

        // 1. Block list
        if let block = rules.block.first(where: { $0.enabled && PatternMatcher.matches($0.pattern, text: targetURL, isRegex: $0.patternIsRegex) }) {
            flow.blocked = true
            flow.status = block.statusCode
            flow.responseHeaders = [NameValue("Content-Type", "text/plain; charset=utf-8"), NameValue("X-FlowLens-Blocked", "1")]
            flow.responseBody = Data("Blocked by FlowLens (\(block.name.isEmpty ? block.pattern : block.name))".utf8)
            flow.duration = Date().timeIntervalSince(req.startedAt)
            onFlowUpdate?(flow)
            return ProxyResponse(status: block.statusCode, headers: flow.responseHeaders, body: flow.responseBody)
        }

        // 2. Map Local
        if let mock = rules.mapLocal.first(where: { $0.enabled && PatternMatcher.matches($0.urlPattern, text: targetURL, isRegex: $0.patternIsRegex) }) {
            flow.mappedLocal = true
            flow.status = mock.statusCode
            var responseHeaders = mock.headers
            if !responseHeaders.containsHeader("content-type"), !mock.contentType.isEmpty {
                responseHeaders.insert(NameValue("Content-Type", mock.contentType), at: 0)
            }
            flow.responseHeaders = responseHeaders
            flow.responseBody = mock.body
            flow.duration = Date().timeIntervalSince(req.startedAt)
            onFlowUpdate?(flow)
            return ProxyResponse(status: mock.statusCode, headers: responseHeaders, body: mock.body)
        }

        // 3. Request-phase rewrites
        for rule in rules.rewrite where rule.enabled && matchesPhase(rule.phase, .request) && PatternMatcher.matches(rule.urlPattern, text: targetURL, isRegex: rule.patternIsRegex) {
            flow.modified = true
            switch rule.action {
            case .setHeader:
                if !rule.headerName.isEmpty {
                    headers.setValue(interpolate(rule.headerValue, url: targetURL, method: method), for: rule.headerName)
                }
            case .removeHeader:
                if !rule.headerName.isEmpty { headers.removeHeader(rule.headerName) }
            case .replaceBody:
                let text = textBody(body)
                if rule.searchIsRegex {
                    if let regex = try? NSRegularExpression(pattern: rule.search, options: []) {
                        let range = NSRange(text.startIndex, in: text)
                        let replaced = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: rule.replacement)
                        body = Data(replaced.utf8)
                    }
                } else if !rule.search.isEmpty {
                    body = Data(text.replacingOccurrences(of: rule.search, with: rule.replacement).utf8)
                }
            case .redirect:
                let location = interpolate(rule.replacement, url: targetURL, method: method)
                flow.status = rule.statusCode == 302 ? 302 : rule.statusCode
                flow.responseHeaders = [NameValue("Location", location)]
                flow.responseBody = Data()
                flow.duration = Date().timeIntervalSince(req.startedAt)
                onFlowUpdate?(flow)
                return ProxyResponse(status: rule.statusCode == 0 ? 302 : rule.statusCode, headers: flow.responseHeaders, body: Data())
            case .setStatus:
                break
            }
        }

        // 4. Request-phase scripts
        if rules.settings.scriptEnabled {
            for script in rules.scripts where script.enabled && matchesPhase(script.phase, .request) && PatternMatcher.matches(script.urlPattern, text: targetURL, isRegex: script.patternIsRegex) {
                let requestDict: [String: Any] = [
                    "method": method,
                    "url": targetURL,
                    "headers": headersDictionary(headers),
                    "body": textBody(body)
                ]
                do {
                    let result = try JSEngine.run(script: script.script, function: "onRequest", arguments: [requestDict])
                    if let dict = result as? [String: Any] {
                        flow.modified = true
                        if let m = dict["method"] as? String { method = m.uppercased() }
                        if let h = dict["headers"] as? [String: Any] { headers = headersFromDictionary(h) }
                        if let b = dict["body"] as? String { body = Data(b.utf8) }
                        if let u = dict["url"] as? String, u != targetURL {
                            applyURLChange(u, req: &flow, path: &path)
                            targetURL = u
                        }
                    } else if result is NSNull {
                        flow.error = "Dropped by script: \(script.name)"
                        flow.requestHeaders = headers; flow.requestBody = body; flow.method = method
                        flow.duration = Date().timeIntervalSince(req.startedAt)
                        onFlowUpdate?(flow)
                        return nil
                    }
                } catch {
                    flow.error = "Script \(script.name): \(error.localizedDescription)"
                }
            }
        }

        // 5. Request-phase breakpoints
        if let bp = rules.breakpoints.first(where: { $0.enabled && matchesPhase($0.phase, .request) && PatternMatcher.matches($0.urlPattern, text: targetURL, isRegex: $0.patternIsRegex) }) {
            let pending = PendingBreakpoint(id: flow.id + "-req", phase: .request, flowID: flow.id, method: method, url: targetURL, headers: headers, body: body, status: 0)
            guard let edited = onBreakpoint?(pending) else {
                flow.error = "Dropped at breakpoint"
                flow.breakpointHit = true
                flow.duration = Date().timeIntervalSince(req.startedAt)
                onFlowUpdate?(flow)
                return nil
            }
            flow.breakpointHit = true
            flow.modified = true
            method = edited.method ?? method
            headers = edited.headers
            body = edited.body
            if let newURL = edited.url, newURL != targetURL {
                applyURLChange(newURL, req: &flow, path: &path)
                targetURL = newURL
            }
            _ = bp
        }

        // 6. No caching (request)
        if rules.settings.noCaching {
            headers.removeHeader("if-none-match")
            headers.removeHeader("if-modified-since")
            headers.setValue("no-cache", for: "Cache-Control")
            headers.setValue("no-cache", for: "Pragma")
        }

        // 7. Network condition simulation: latency
        if rules.settings.latencyMs > 0 {
            let wait = Double(min(rules.settings.latencyMs, 10000)) / 1000.0
            Thread.sleep(forTimeInterval: wait)
        }

        // 8. Upstream fetch
        var upstreamHost = flow.host
        var upstreamPort = flow.port
        var scheme = flow.scheme
        var extraHosts: [String] = []
        if let hostOverride = headers.firstValue("x-flowlens-host") {
            let hp = HTTPCodec.parseHostPort(hostOverride, defaultPort: upstreamPort)
            upstreamHost = hp.host
            if hp.port != upstreamPort { upstreamPort = hp.port }
            headers.removeHeader("x-flowlens-host")
        }
        let extraHostsHeader = headers.firstValue("x-flowlens-fallback-hosts")
        if let extra = extraHostsHeader {
            extraHosts = extra.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            headers.removeHeader("x-flowlens-fallback-hosts")
        }

        let startFetch = Date()
        var fetched = HTTPFetcher.fetch(
            method: method,
            scheme: scheme,
            host: upstreamHost,
            port: upstreamPort,
            path: path,
            headers: headers,
            body: body,
            extraHosts: extraHosts
        )

        // Retry once with alternate SNI/"Host" host if the first attempt failed to connect
        if fetched.error != nil && !extraHosts.isEmpty {
            for alt in extraHosts {
                let retry = HTTPFetcher.fetch(method: method, scheme: scheme, host: alt, port: upstreamPort, path: path, headers: headers, body: body)
                if retry.error == nil { fetched = retry; break }
            }
        }

        flow.duration = Date().timeIntervalSince(startFetch)

        if let fetchError = fetched.error {
            // Connection failures surface as 502 with error text
            flow.error = fetchError
            flow.status = 502
            flow.responseHeaders = fetched.headers
            flow.responseBody = fetched.body
            flow.requestHeaders = headers
            flow.requestBody = body
            flow.method = method
            publish()
            flow.duration = Date().timeIntervalSince(req.startedAt)
            onFlowUpdate?(flow)
            return ProxyResponse(status: 502, headers: fetched.headers, body: fetched.body, error: fetchError)
        }

        // WebSocket upgrade passthrough
        if fetched.websocket, let upstream = fetched.upstream {
            flow.isWebSocket = true
            flow.status = fetched.status
            flow.responseHeaders = fetched.headers
            flow.modified = flow.modified
            registerWS(flow.id)
            flow.requestHeaders = headers
            flow.requestBody = body
            flow.method = method
            onFlowUpdate?(flow)
            // Async updates flow as frames accumulate; handled by AppStore via onWSFrame.
            return ProxyResponse(status: fetched.status, headers: fetched.headers, body: Data(), websocket: true, upstream: upstream)
        }

        var status = fetched.status
        var responseHeaders = fetched.headers
        var responseBody = fetched.body

        // 9. Response-phase rewrites
        for rule in rules.rewrite where rule.enabled && matchesPhase(rule.phase, .response) && PatternMatcher.matches(rule.urlPattern, text: targetURL, isRegex: rule.patternIsRegex) {
            flow.modified = true
            switch rule.action {
            case .setHeader:
                if !rule.headerName.isEmpty {
                    responseHeaders.setValue(interpolate(rule.headerValue, url: targetURL, method: method), for: rule.headerName)
                }
            case .removeHeader:
                if !rule.headerName.isEmpty { responseHeaders.removeHeader(rule.headerName) }
            case .replaceBody:
                let text = textBody(responseBody)
                if rule.searchIsRegex {
                    if let regex = try? NSRegularExpression(pattern: rule.search, options: []) {
                        let range = NSRange(text.startIndex, in: text)
                        let replaced = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: rule.replacement)
                        responseBody = Data(replaced.utf8)
                    }
                } else if !rule.search.isEmpty {
                    responseBody = Data(text.replacingOccurrences(of: rule.search, with: rule.replacement).utf8)
                }
            case .setStatus:
                if rule.statusCode > 0 { status = rule.statusCode }
            case .redirect:
                break
            }
        }

        // 10. Response-phase scripts
        if rules.settings.scriptEnabled {
            for script in rules.scripts where script.enabled && matchesPhase(script.phase, .response) && PatternMatcher.matches(script.urlPattern, text: targetURL, isRegex: script.patternIsRegex) {
                let requestDict: [String: Any] = [
                    "method": method,
                    "url": targetURL,
                    "headers": headersDictionary(headers),
                    "body": textBody(body)
                ]
                let responseDict: [String: Any] = [
                    "status": status,
                    "headers": headersDictionary(responseHeaders),
                    "body": textBody(responseBody)
                ]
                do {
                    let result = try JSEngine.run(script: script.script, function: "onResponse", arguments: [requestDict, responseDict])
                    if let dict = result as? [String: Any] {
                        flow.modified = true
                        if let s = dict["status"] as? Int { status = s }
                        else if let s = dict["status"] as? Double { status = Int(s) }
                        else if let s = dict["status"] as? String, let si = Int(s) { status = si }
                        if let h = dict["headers"] as? [String: Any] { responseHeaders = headersFromDictionary(h) }
                        if let b = dict["body"] as? String { responseBody = Data(b.utf8) }
                    }
                } catch {
                    flow.error = "Script \(script.name): \(error.localizedDescription)"
                }
            }
        }

        // 11. Response-phase breakpoints
        if let bp = rules.breakpoints.first(where: { $0.enabled && matchesPhase($0.phase, .response) && PatternMatcher.matches($0.urlPattern, text: targetURL, isRegex: $0.patternIsRegex) }) {
            let pending = PendingBreakpoint(id: flow.id + "-resp", phase: .response, flowID: flow.id, method: method, url: targetURL, headers: responseHeaders, body: responseBody, status: status)
            guard let edited = onBreakpoint?(pending) else {
                flow.error = "Dropped at breakpoint"
                flow.breakpointHit = true
                flow.duration = Date().timeIntervalSince(req.startedAt)
                onFlowUpdate?(flow)
                return nil
            }
            flow.breakpointHit = true
            flow.modified = true
            responseHeaders = edited.headers
            responseBody = edited.body
            if let newStatus = edited.status { status = newStatus }
            _ = bp
        }

        // 12. No caching (response)
        if rules.settings.noCaching {
            responseHeaders.removeHeader("etag")
            responseHeaders.removeHeader("expires")
            responseHeaders.removeHeader("last-modified")
            responseHeaders.setValue("no-store, no-cache, must-revalidate", for: "Cache-Control")
            responseHeaders.setValue("no-cache", for: "Pragma")
        }

        // 13. Throttling simulation
        if rules.settings.throttleKBps > 0 && !responseBody.isEmpty {
            let seconds = Double(responseBody.count) / Double(rules.settings.throttleKBps * 1024)
            Thread.sleep(forTimeInterval: min(seconds, 8.0))
        }

        flow.status = status
        flow.responseHeaders = responseHeaders
        flow.responseBody = responseBody
        flow.requestHeaders = headers
        flow.requestBody = body
        flow.method = method
        flow.duration = Date().timeIntervalSince(req.startedAt)
        onFlowUpdate?(flow)

        return ProxyResponse(status: status, headers: responseHeaders, body: responseBody)
    }

    // MARK: Helpers

    private func matchesPhase(_ rulePhase: RulePhase, _ wanted: RulePhase) -> Bool {
        rulePhase == .both || rulePhase == wanted
    }

    private func interpolate(_ value: String, url: String, method: String) -> String {
        value.replacingOccurrences(of: "{{url}}", with: url).replacingOccurrences(of: "{{method}}", with: method)
    }

    private func headersDictionary(_ headers: [NameValue]) -> [String: String] {
        var out: [String: String] = [:]
        for h in headers { out[h.name] = h.value }
        return out
    }

    private func headersFromDictionary(_ dict: [String: Any]) -> [NameValue] {
        dict.compactMap { key, value -> NameValue? in
            if let s = value as? String { return NameValue(key, s) }
            if let n = value as? NSNumber { return NameValue(key, n.stringValue) }
            return nil
        }
    }

    private func applyURLChange(_ newURL: String, req: inout Flow, path: inout String) {
        guard let parsed = HTTPCodec.parseURLTarget(newURL, defaultScheme: req.scheme) else { return }
        if !parsed.host.isEmpty { req.host = parsed.host }
        req.port = parsed.port == 0 ? (parsed.scheme == "https" ? 443 : 80) : parsed.port
        req.scheme = parsed.scheme
        path = parsed.path
    }
}
