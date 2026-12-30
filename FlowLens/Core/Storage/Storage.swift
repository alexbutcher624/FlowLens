import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// MARK: - Thin SQLite wrapper

final class SQLiteDB {
    private(set) var handle: OpaquePointer?
    private let lock = NSLock()

    init(path: String) {
        if sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            handle = nil
        }
        exec("PRAGMA journal_mode=WAL;")
        exec("PRAGMA synchronous=NORMAL;")
    }

    deinit {
        if let h = handle { sqlite3_close(h) }
    }

    func exec(_ sql: String) {
        lock.lock(); defer { lock.unlock() }
        sqlite3_exec(handle, sql, nil, nil, nil)
    }

    func prepare(_ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) != SQLITE_OK { return nil }
        return stmt
    }

    func run(_ sql: String, _ binds: [Any?] = []) {
        lock.lock(); defer { lock.unlock() }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, binds)
        sqlite3_step(stmt)
    }

    func query(_ sql: String, _ binds: [Any?] = [], row: (OpaquePointer) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, binds)
        while sqlite3_step(stmt) == SQLITE_ROW {
            row(stmt!)
        }
    }

    func changes() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(sqlite3_changes(handle))
    }

    private func bind(_ stmt: OpaquePointer?, _ binds: [Any?]) {
        for (i, value) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch value {
            case nil: sqlite3_bind_null(stmt, idx)
            case let v as String: sqlite3_bind_text(stmt, idx, v, -1, SQLITE_TRANSIENT)
            case let v as Data:
                v.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, idx, raw.baseAddress, Int32(v.count), SQLITE_TRANSIENT)
                }
            case let v as Int: sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Int32: sqlite3_bind_int(stmt, idx, v)
            case let v as Double: sqlite3_bind_double(stmt, idx, v)
            case let v as Bool: sqlite3_bind_int(stmt, idx, v ? 1 : 0)
            default: sqlite3_bind_null(stmt, idx)
            }
        }
    }
}

func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
    guard let c = sqlite3_column_text(stmt, idx) else { return "" }
    return String(cString: c)
}
func columnData(_ stmt: OpaquePointer?, _ idx: Int32) -> Data {
    guard let ptr = sqlite3_column_blob(stmt, idx) else { return Data() }
    let count = Int(sqlite3_column_bytes(stmt, idx))
    return Data(bytes: ptr, count: count)
}
func columnDouble(_ stmt: OpaquePointer?, _ idx: Int32) -> Double { sqlite3_column_double(stmt, idx) }
func columnInt(_ stmt: OpaquePointer?, _ idx: Int32) -> Int { Int(sqlite3_column_int64(stmt, idx)) }

// MARK: - Storage

final class Storage {
    static let shared = Storage()
    let db: SQLiteDB
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let queue = DispatchQueue(label: "com.flowlens.storage", qos: .utility)

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("FlowLens", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        db = SQLiteDB(path: dir.appendingPathComponent("flowlens.sqlite").path)
        migrate()
    }

    private func migrate() {
        db.exec("""
        CREATE TABLE IF NOT EXISTS flows (
            id TEXT PRIMARY KEY,
            started_at REAL, duration REAL, method TEXT, scheme TEXT, host TEXT,
            port INTEGER, path TEXT, status INTEGER,
            req_headers BLOB, req_body BLOB, resp_headers BLOB, resp_body BLOB,
            is_pinned INTEGER DEFAULT 0, source TEXT, is_websocket INTEGER DEFAULT 0,
            ws_frames BLOB, error TEXT, notes TEXT DEFAULT '',
            modified INTEGER DEFAULT 0, blocked INTEGER DEFAULT 0,
            mapped_local INTEGER DEFAULT 0, breakpoint_hit INTEGER DEFAULT 0,
            iso_date TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_flows_started ON flows(started_at DESC);
        CREATE INDEX IF NOT EXISTS idx_flows_host ON flows(host);
        CREATE INDEX IF NOT EXISTS idx_flows_status ON flows(status);
        CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value BLOB);
        """)
    }

    // MARK: Flows

    func saveFlow(_ f: Flow) {
        guard let headers = try? encoder.encode(f.requestHeaders),
              let respHeaders = try? encoder.encode(f.responseHeaders),
              let ws = try? encoder.encode(f.wsFrames) else { return }
        db.run("""
        INSERT INTO flows (id, started_at, duration, method, scheme, host, port, path, status, req_headers, req_body, resp_headers, resp_body, is_pinned, source, is_websocket, ws_frames, error, notes, modified, blocked, mapped_local, breakpoint_hit)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET
            duration=excluded.duration, status=excluded.status, req_headers=excluded.req_headers, req_body=excluded.req_body,
            resp_headers=excluded.resp_headers, resp_body=excluded.resp_body, is_pinned=excluded.is_pinned,
            is_websocket=excluded.is_websocket, ws_frames=excluded.ws_frames, error=excluded.error, notes=excluded.notes,
            modified=excluded.modified, blocked=excluded.blocked, mapped_local=excluded.mapped_local, breakpoint_hit=excluded.breakpoint_hit
        """, [f.id, f.startedAt.timeIntervalSince1970, f.duration, f.method, f.scheme, f.host, f.port, f.path,
               f.status, headers, f.requestBody, respHeaders, f.responseBody, f.isPinned, f.source.rawValue,
               f.isWebSocket, ws, f.error, f.notes, f.modified, f.blocked, f.mappedLocal, f.breakpointHit])
    }

    func fetchFlows(limit: Int = 500) -> [Flow] {
        var out: [Flow] = []
        db.query("SELECT id, started_at, duration, method, scheme, host, port, path, status, req_headers, req_body, resp_headers, resp_body, is_pinned, source, is_websocket, ws_frames, error, notes, modified, blocked, mapped_local, breakpoint_hit FROM flows ORDER BY started_at DESC LIMIT ?", [limit]) { stmt in
            out.append(self.decodeFlow(stmt))
        }
        return out
    }

    func fetchFlow(id: String) -> Flow? {
        var flow: Flow?
        db.query("SELECT id, started_at, duration, method, scheme, host, port, path, status, req_headers, req_body, resp_headers, resp_body, is_pinned, source, is_websocket, ws_frames, error, notes, modified, blocked, mapped_local, breakpoint_hit FROM flows WHERE id = ?", [id]) { stmt in
            flow = self.decodeFlow(stmt)
        }
        return flow
    }

    private func decodeFlow(_ stmt: OpaquePointer) -> Flow {
        var f = Flow(id: columnText(stmt, 0))
        f.startedAt = Date(timeIntervalSince1970: columnDouble(stmt, 1))
        f.duration = columnDouble(stmt, 2)
        f.method = columnText(stmt, 3)
        f.scheme = columnText(stmt, 4)
        f.host = columnText(stmt, 5)
        f.port = columnInt(stmt, 6)
        f.path = columnText(stmt, 7)
        let statusVal = sqlite3_column_type(stmt, 8)
        f.status = statusVal == SQLITE_NULL ? nil : columnInt(stmt, 8)
        if let d = try? decoder.decode([NameValue].self, from: columnData(stmt, 9)) { f.requestHeaders = d }
        f.requestBody = columnData(stmt, 10)
        if let d = try? decoder.decode([NameValue].self, from: columnData(stmt, 11)) { f.responseHeaders = d }
        f.responseBody = columnData(stmt, 12)
        f.isPinned = columnInt(stmt, 13) != 0
        f.source = FlowSource(rawValue: columnText(stmt, 14)) ?? .device
        f.isWebSocket = columnInt(stmt, 15) != 0
        if let d = try? decoder.decode([WSFrame].self, from: columnData(stmt, 16)) { f.wsFrames = d }
        let errText = columnText(stmt, 17)
        f.error = errText.isEmpty ? nil : errText
        f.notes = columnText(stmt, 18)
        f.modified = columnInt(stmt, 19) != 0
        f.blocked = columnInt(stmt, 20) != 0
        f.mappedLocal = columnInt(stmt, 21) != 0
        f.breakpointHit = columnInt(stmt, 22) != 0
        return f
    }

    func deleteFlow(id: String) { db.run("DELETE FROM flows WHERE id = ?", [id]) }
    func deleteFlows(ids: [String]) {
        for id in ids { deleteFlow(id: id) }
    }
    func clearFlows() { db.run("DELETE FROM flows") }
    func setPinned(id: String, pinned: Bool) { db.run("UPDATE flows SET is_pinned = ? WHERE id = ?", [pinned, id]) }
    func setNotes(id: String, notes: String) { db.run("UPDATE flows SET notes = ? WHERE id = ?", [notes, id]) }

    func pruneOlderThan(days: Int) {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400).timeIntervalSince1970
        db.run("DELETE FROM flows WHERE started_at < ?", [cutoff])
    }

    // MARK: Stats

    struct HostStat: Identifiable {
        let id = UUID()
        let host: String
        let count: Int
        let bytes: Int
        let errors: Int
    }

    func hostStats() -> [HostStat] {
        var out: [HostStat] = []
        db.query("""
        SELECT host, COUNT(*) AS c, COALESCE(SUM(LENGTH(req_body) + LENGTH(resp_body)), 0) AS b,
               COALESCE(SUM(CASE WHEN error IS NOT NULL AND error != '' THEN 1 ELSE 0 END), 0) AS e
        FROM flows GROUP BY host ORDER BY c DESC LIMIT 200
        """) { stmt in
            out.append(HostStat(host: columnText(stmt, 0), count: columnInt(stmt, 1), bytes: columnInt(stmt, 2), errors: columnInt(stmt, 3)))
        }
        return out
    }

    struct AggregateStat {
        let total: Int
        let bytes: Int
        let errors: Int
        let avgMs: Double
    }

    func aggregateStats() -> AggregateStat {
        var s = AggregateStat(total: 0, bytes: 0, errors: 0, avgMs: 0)
        db.query("SELECT COUNT(*), COALESCE(SUM(LENGTH(req_body)+LENGTH(resp_body)), 0), COALESCE(SUM(CASE WHEN error IS NOT NULL AND error != '' THEN 1 ELSE 0 END), 0), COALESCE(AVG(duration), 0) FROM flows") { stmt in
            s = AggregateStat(total: columnInt(stmt, 0), bytes: columnInt(stmt, 1), errors: columnInt(stmt, 2), avgMs: columnDouble(stmt, 3) * 1000)
        }
        return s
    }

    func hourlyCounts(hours: Int = 24) -> [(hour: Int, count: Int)] {
        var map: [Int: Int] = [:]
        let since = Date().addingTimeInterval(-Double(hours) * 3600).timeIntervalSince1970
        db.query("SELECT CAST(started_at / 3600 AS INTEGER) AS hr, COUNT(*) FROM flows WHERE started_at >= ? GROUP BY hr ORDER BY hr", [since]) { stmt in
            map[columnInt(stmt, 0)] = columnInt(stmt, 1)
        }
        let nowHour = Int(Date().timeIntervalSince1970 / 3600)
        return (0..<hours).reversed().map { delta in
            let h = nowHour - delta
            return (hour: (delta / 24 == 0 ? h : h), count: map[h] ?? 0)
        }
    }

    // MARK: KV store

    func setValue(_ data: Data, forKey key: String) {
        db.run("INSERT INTO kv (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [key, data])
    }

    func value(forKey key: String) -> Data? {
        var data: Data?
        db.query("SELECT value FROM kv WHERE key = ?", [key]) { stmt in
            data = columnData(stmt, 0)
        }
        return data
    }

    func encode<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? encoder.encode(value) { setValue(data, forKey: key) }
    }

    func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = value(forKey: key) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    // MARK: HAR export

    func exportHAR(flows: [Flow]) -> Data? {
        let entries: [[String: Any]] = flows.map { f in
            var reqHeaders: [[String: String]] = f.requestHeaders.map { ["name": $0.name, "value": $0.value] }
            if !f.requestHeaders.containsHeader("Host") { reqHeaders.append(["name": "Host", "value": f.host]) }
            var entry: [String: Any] = [
                "startedDateTime": ISO8601DateFormatter().string(from: f.startedAt),
                "time": f.duration * 1000,
                "request": [
                    "method": f.method,
                    "url": f.urlString,
                    "httpVersion": "HTTP/1.1",
                    "cookies": [],
                    "headers": reqHeaders,
                    "queryString": parseQuery(f.path),
                    "headersSize": -1,
                    "bodySize": f.requestBody.count,
                    "postData": ["mimeType": f.requestHeaders.firstValue("content-type") ?? "application/octet-stream",
                                 "text": String(decoding: f.requestBody, as: UTF8.self)]
                ],
                "response": [
                    "status": f.statusCode,
                    "statusText": f.statusText,
                    "httpVersion": "HTTP/1.1",
                    "cookies": [],
                    "headers": f.responseHeaders.map { ["name": $0.name, "value": $0.value] },
                    "content": ["size": f.responseBody.count,
                                "mimeType": f.responseContentType.isEmpty ? "application/octet-stream" : f.responseContentType,
                                "text": String(decoding: f.responseBody, as: UTF8.self)],
                    "redirectURL": f.responseHeaders.firstValue("location") ?? "",
                    "headersSize": -1,
                    "bodySize": f.responseBody.count
                ],
                "cache": [:],
                "timings": ["send": 0, "wait": f.duration * 1000, "receive": 0]
            ]
            if let err = f.error { entry["_error"] = err }
            return entry
        }
        let har: [String: Any] = [
            "log": [
                "version": "1.2",
                "creator": ["name": "FlowLens", "version": "1.0.0"],
                "entries": entries
            ]
        ]
        return try? JSONSerialization.data(withJSONObject: har, options: [.prettyPrinted, .sortedKeys])
    }

    private func parseQuery(_ path: String) -> [[String: String]] {
        guard let q = path.split(separator: "?", maxSplits: 1).dropFirst().first else { return [] }
        return q.split(separator: "&").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let name = parts.first?.removingPercentEncoding ?? parts.first ?? ""
            let value = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : ""
            return ["name": name, "value": value]
        }
    }

    static func importHAR(_ data: Data) -> [Flow] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let log = obj["log"] as? [String: Any],
              let entries = log["entries"] as? [[String: Any]] else { return [] }
        var flows: [Flow] = []
        let formatter = ISO8601DateFormatter()
        for e in entries {
            guard let request = e["request"] as? [String: Any],
                  let response = e["response"] as? [String: Any],
                  let urlString = request["url"] as? String,
                  let parsed = HTTPCodec.parseURLTarget(urlString, defaultScheme: "https") else { continue }
            var f = Flow()
            if let ds = e["startedDateTime"] as? String, let d = formatter.date(from: ds) { f.startedAt = d }
            f.duration = ((e["time"] as? NSNumber)?.doubleValue ?? 0) / 1000
            f.method = request["method"] as? String ?? "GET"
            f.scheme = parsed.scheme
            f.host = parsed.host
            f.port = parsed.port == 0 ? (parsed.scheme == "https" ? 443 : 80) : parsed.port
            f.path = parsed.path
            if let status = response["status"] as? NSNumber { f.status = status.intValue }
            if let headers = request["headers"] as? [[String: Any]] {
                f.requestHeaders = headers.compactMap { h in
                    guard let n = h["name"] as? String, let v = h["value"] as? String else { return nil }
                    return NameValue(n, v)
                }
            }
            if let postData = request["postData"] as? [String: Any], let text = postData["text"] as? String {
                f.requestBody = Data(text.utf8)
            }
            if let headers = response["headers"] as? [[String: Any]] {
                f.responseHeaders = headers.compactMap { h in
                    guard let n = h["name"] as? String, let v = h["value"] as? String else { return nil }
                    return NameValue(n, v)
                }
            }
            if let content = response["content"] as? [String: Any] {
                if let text = content["text"] as? String { f.responseBody = Data(text.utf8) }
                else if let b64 = content["encoding"] as? String, b64 == "base64", let text = content["text"] as? String, let d = Data(base64Encoded: text) { f.responseBody = d }
            }
            f.source = .composer
            flows.append(f)
        }
        return flows
    }
}
