import Foundation
import Network

/// Loopback-only HTTP server that hands out the root CA and Wi-Fi proxy
/// configuration profiles. It is independent from the capture proxy, so
/// certificate installation always works even when capture is stopped.
final class SetupServer {
    static let shared = SetupServer()

    private let queue = DispatchQueue(label: "com.flowlens.setup")
    private var listener: NWListener?
    private(set) var port: Int = 0

    private init() {}

    /// Starts the setup server (idempotent) and returns the port it listens on, or 0 on failure.
    @discardableResult
    func start() -> Int {
        var result = 0
        queue.sync {
            if let l = listener, let p = l.port?.rawValue, p != 0 {
                port = Int(p)
                result = port
                return
            }
            for candidate in [8899, 8900, 8901, 8902, 8903, 8904, 8905, 8906] {
                if let l = makeListener(port: UInt16(candidate)) {
                    listener = l
                    port = candidate
                    l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
                    l.start(queue: queue)
                    result = candidate
                    return
                }
            }
            result = 0
        }
        return result
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            port = 0
        }
    }

    private func makeListener(port: UInt16) -> NWListener? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: nwPort)
        return try? NWListener(using: params)
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self = self else { conn.cancel(); return }
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let response = self.response(forRequest: text)
            conn.send(content: response, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    // MARK: Routing

    private func response(forRequest text: String) -> Data {
        let firstLine = text.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.components(separatedBy: " ")
        let target = parts.count > 1 ? parts[1] : "/"
        let comps = target.components(separatedBy: "?")
        let path = comps.first ?? "/"
        let query = comps.count > 1 ? comps[1] : ""

        let ca = CertificateAuthority.shared
        _ = ca.ensureCA()

        switch path {
        case "/flowlens.mobileconfig":
            return reply(status: 200, type: "application/x-apple-aspen-config", body: ca.mobileConfig())
        case "/flowlens-wifi.mobileconfig":
            let params = Self.parseQuery(query)
            guard let ssid = params["ssid"], !ssid.isEmpty else {
                return reply(status: 400, type: "text/plain; charset=utf-8", body: "Missing ssid")
            }
            var p = 8888
            if let raw = params["port"], let n = Int(raw) { p = n }
            return reply(status: 200, type: "application/x-apple-aspen-config", body: WiFiProxyProfile.make(ssid: ssid, port: p))
        case "/flowlens-ca.cer":
            var head = "HTTP/1.1 200 OK\r\n"
            head += "Content-Type: application/x-x509-ca-cert\r\n"
            head += "Content-Disposition: attachment; filename=\"FlowLensCA.cer\"\r\n"
            head += "Content-Length: \(ca.rootDER.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
            return Data(head.utf8) + ca.rootDER
        case "/flowlens-ca.pem":
            return reply(status: 200, type: "application/x-pem-file", body: ca.rootPEM)
        default:
            return reply(status: 200, type: "text/html; charset=utf-8", body: Self.page(port: port))
        }
    }

    private func reply(status: Int, type: String, body: String) -> Data {
        let data = Data(body.utf8)
        var head = "HTTP/1.1 \(status) \(HTTPStatus.reason(status))\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(data.count)\r\n"
        head += "Connection: close\r\nCache-Control: no-store\r\n\r\n"
        return Data(head.utf8) + data
    }

    private static func parseQuery(_ query: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in query.components(separatedBy: "&") where !pair.isEmpty {
            let kv = pair.components(separatedBy: "=")
            let key = kv.first?.removingPercentEncoding ?? ""
            let value = kv.count > 1 ? (kv[1...].joined(separator: "=").removingPercentEncoding ?? "") : ""
            if !key.isEmpty { out[key] = value }
        }
        return out
    }

    private static func page(port: Int) -> String {
        """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>FlowLens</title><style>
        :root{color-scheme:dark}
        body{font-family:-apple-system,system-ui,sans-serif;background:#070b16;color:#e8ecff;margin:0;padding:28px}
        .card{max-width:620px;margin:auto;background:linear-gradient(160deg,#141c3a,#0d1326);border-radius:22px;padding:26px;border:1px solid #26315a}
        h1{margin:0 0 6px;font-size:26px;letter-spacing:-.4px}
        p{color:#9aa6c9;line-height:1.5}
        a.btn{display:block;text-align:center;text-decoration:none;background:linear-gradient(135deg,#5b7cfa,#8b5cf6);color:#fff;padding:15px;border-radius:15px;margin:14px 0;font-weight:700}
        a.alt{background:#1a2445;border:1px solid #2e3b68}
        ol{line-height:1.7;color:#c3ccea} code{background:#0a1022;padding:2px 6px;border-radius:6px}
        </style></head><body><div class="card">
        <h1>FlowLens Root CA</h1>
        <p>Install the root certificate profile, then enable full trust in Settings.</p>
        <a class="btn" href="http://127.0.0.1:\(port)/flowlens.mobileconfig">Install Root CA Profile</a>
        <a class="btn alt" href="http://127.0.0.1:\(port)/flowlens-ca.cer">Download Certificate (.cer)</a>
        <ol><li>Tap <b>Install Root CA Profile</b> and allow the download.</li>
        <li>Open <b>Settings → Profile Downloaded → Install</b>.</li>
        <li>Open <b>Settings → General → About → Certificate Trust Settings</b> and turn on <b>FlowLens Root CA</b>.</li></ol>
        </div></body></html>
        """
    }
}
