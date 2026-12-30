import Foundation
import UIKit
import Combine

// MARK: - Traffic filter

struct TrafficFilter: Equatable {
    var query: String = ""
    var isRegex: Bool = false
    var method: String? = nil
    var statusClass: Int? = nil   // nil = any, 0 = errors, else class like 200, 300...
    var pinnedOnly: Bool = false
    var host: String? = nil
    var source: FlowSource? = nil
    var searchBody: Bool = true

    var isActive: Bool {
        !query.isEmpty || method != nil || statusClass != nil || pinnedOnly || host != nil || source != nil
    }

    func matches(_ f: Flow) -> Bool {
        if pinnedOnly && !f.isPinned { return false }
        if let m = method, f.method != m { return false }
        if let sc = statusClass {
            if sc == 0 {
                if f.error == nil && (f.status ?? 0) < 400 { return false }
            } else if (f.status ?? 0) / 100 != sc / 100 { return false }
        }
        if let h = host, f.host.lowercased() != h.lowercased() { return false }
        if let s = source, f.source != s { return false }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        if isRegex {
            guard let rx = try? NSRegularExpression(pattern: q, options: [.caseInsensitive]) else { return true }
            return rx.firstMatch(in: f.method + " " + f.urlString, options: [], range: NSRange(f.urlString.startIndex..., in: f.urlString)) != nil
        }
        if f.urlString.localizedCaseInsensitiveContains(q) { return true }
        if f.host.localizedCaseInsensitiveContains(q) { return true }
        if let status = f.status, String(status).contains(q) { return true }
        if searchBody {
            let headersText = (f.requestHeaders + f.responseHeaders).map { $0.name + ": " + $0.value }.joined(separator: "\n")
            if headersText.localizedCaseInsensitiveContains(q) { return true }
            if f.responseIsText, let body = String(data: f.responseBody, encoding: .utf8), body.localizedCaseInsensitiveContains(q) { return true }
            if f.requestIsText, let body = String(data: f.requestBody, encoding: .utf8), body.localizedCaseInsensitiveContains(q) { return true }
        }
        return false
    }
}

// MARK: - App store (single source of truth for UI + engine)

final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var flows: [Flow] = []
    @Published var proxyRunning: Bool = false
    @Published var proxyError: String? = nil
    @Published var settings: AppSettings {
        didSet {
            Storage.shared.encode(settings, forKey: Keys.settings)
            pushSnapshot()
            if settings.port != oldValue.port || settings.allowLAN != oldValue.allowLAN, proxyRunning {
                restartProxy()
            }
        }
    }
    @Published var rewriteRules: [RewriteRule] {
        didSet { Storage.shared.encode(rewriteRules, forKey: Keys.rewrite); pushSnapshot() }
    }
    @Published var mapLocalRules: [MapLocalRule] {
        didSet { Storage.shared.encode(mapLocalRules, forKey: Keys.mapLocal); pushSnapshot() }
    }
    @Published var blockRules: [BlockRule] {
        didSet { Storage.shared.encode(blockRules, forKey: Keys.block); pushSnapshot() }
    }
    @Published var breakpointRules: [BreakpointRule] {
        didSet { Storage.shared.encode(breakpointRules, forKey: Keys.breakpoints); pushSnapshot() }
    }
    @Published var scriptRules: [ScriptRule] {
        didSet { Storage.shared.encode(scriptRules, forKey: Keys.scripts); pushSnapshot() }
    }
    @Published var sslConfig: SSLProxyingConfig {
        didSet { Storage.shared.encode(sslConfig, forKey: Keys.ssl); pushSnapshot() }
    }

    @Published var environments: [APIEnvironment] {
        didSet { Storage.shared.encode(environments, forKey: Keys.environments) }
    }
    @Published var collections: [APICollection] {
        didSet { Storage.shared.encode(collections, forKey: Keys.collections) }
    }
    @Published var savedRequests: [ComposedRequest] {
        didSet { Storage.shared.encode(savedRequests, forKey: Keys.savedRequests) }
    }

    @Published var pendingBreakpoint: PendingBreakpoint? = nil
    @Published var statsVersion: Int = 0
    @Published var activeEnvID: String? = nil

    // Certificate / onboarding state (drives the setup checklist UI)
    @Published var caTrusted: Bool = false
    @Published var trustChecked: Bool = false
    @Published var setupPort: Int = 0
    @Published var currentSSID: String? = nil
    @Published var wifiProfilePreparing: Bool = false

    // Transient, UI-only state kept here for cross-view access
    @Published var repeatedCount: Int = 0

    let processor = RequestProcessor()
    let server = ProxyServer()

    private var breakpointResult: EditedMessage?? = nil
    private let breakpointSemaphore = DispatchSemaphore(value: 0)
    private let persistQueue = DispatchQueue(label: "com.flowlens.persist", qos: .utility)
    private var pendingSaves = 0

    enum Keys {
        static let settings = "settings"
        static let rewrite = "rules.rewrite"
        static let mapLocal = "rules.maplocal"
        static let block = "rules.block"
        static let breakpoints = "rules.breakpoints"
        static let scripts = "rules.scripts"
        static let ssl = "rules.ssl"
        static let environments = "api.environments"
        static let collections = "api.collections"
        static let savedRequests = "api.savedRequests"
    }

    private init() {
        let s = Storage.shared
        settings = s.decode(AppSettings.self, forKey: Keys.settings) ?? AppSettings()
        rewriteRules = s.decode([RewriteRule].self, forKey: Keys.rewrite) ?? []
        mapLocalRules = s.decode([MapLocalRule].self, forKey: Keys.mapLocal) ?? []
        blockRules = s.decode([BlockRule].self, forKey: Keys.block) ?? []
        breakpointRules = s.decode([BreakpointRule].self, forKey: Keys.breakpoints) ?? []
        scriptRules = s.decode([ScriptRule].self, forKey: Keys.scripts) ?? []
        sslConfig = s.decode(SSLProxyingConfig.self, forKey: Keys.ssl) ?? SSLProxyingConfig()
        environments = s.decode([APIEnvironment].self, forKey: Keys.environments) ?? [
            APIEnvironment(name: "Production", variables: [NameValue("baseURL", "https://api.example.com")]),
            APIEnvironment(name: "Local", variables: [NameValue("baseURL", "http://localhost:3000")])
        ]
        collections = s.decode([APICollection].self, forKey: Keys.collections) ?? [APICollection(name: "Default")]
        savedRequests = s.decode([ComposedRequest].self, forKey: Keys.savedRequests) ?? []

        // Flows: keep only recent ones in memory for performance
        let loaded = s.fetchFlows(limit: settings.maxFlowsInMemory)
        flows = loaded

        wireEngine()
        pushSnapshot()
    }

    // MARK: Engine wiring

    private func pushSnapshot() {
        var snap = RuleSnapshot()
        snap.settings = settings
        snap.rewrite = rewriteRules
        snap.mapLocal = mapLocalRules
        snap.block = blockRules
        snap.breakpoints = breakpointRules
        snap.scripts = scriptRules
        snap.ssl = sslConfig
        processor.snapshot = snap
    }

    private func wireEngine() {
        server.shouldDecrypt = { [weak self] host in
            guard let self = self else { return false }
            return self.settings.decryptHTTPS && self.sslConfig.shouldDecrypt(host: host)
        }
        server.onProcess = { [weak self] req in
            guard let self = self else { return ProxyResponse(status: 502, headers: [], body: Data()) }
            return self.processor.handle(req) ?? ProxyResponse(status: 204, headers: [], body: Data())
        }
        server.onWSFrame = { [weak self] id, frame in
            self?.processor.handleWSFrame(id, frame)
        }
        processor.onFlowUpdate = { [weak self] flow in
            self?.upsert(flow)
        }
        processor.onWSFrame = { [weak self] id, frame in
            self?.appendWSFrame(flowID: id, frame: frame)
        }
        processor.onBreakpoint = { [weak self] pending in
            self?.blockForBreakpoint(pending) ?? nil
        }
    }

    // MARK: Flow updates (thread-safe)

    private func upsert(_ flow: Flow) {
        DispatchQueue.main.async {
            if let idx = self.flows.firstIndex(where: { $0.id == flow.id }) {
                self.flows[idx] = flow
            } else {
                self.flows.insert(flow, at: 0)
                if self.flows.count > self.settings.maxFlowsInMemory {
                    self.flows.removeLast(self.flows.count - self.settings.maxFlowsInMemory)
                }
            }
            self.pendingSaves += 1
            if self.pendingSaves >= 10 {
                self.pendingSaves = 0
                self.statsVersion += 1
            }
            let snapshotFlow = flow
            self.persistQueue.async {
                Storage.shared.saveFlow(snapshotFlow)
            }
        }
    }

    private func appendWSFrame(flowID: String, frame: WSFrame) {
        DispatchQueue.main.async {
            guard let idx = self.flows.firstIndex(where: { $0.id == flowID }) else { return }
            self.flows[idx].wsFrames.append(frame)
            let snapshotFlow = self.flows[idx]
            self.persistQueue.async {
                // Only persist frame updates periodically to avoid write amplification
                Storage.shared.saveFlow(snapshotFlow)
            }
        }
    }

    /// Records a flow produced outside the proxy (Repeater, Intruder, Compose).
    func record(_ flow: Flow) {
        upsert(flow)
    }

    /// Reload flows from the database (used by pull-to-refresh / after prune).
    func reloadFlows() {
        let loaded = Storage.shared.fetchFlows(limit: settings.maxFlowsInMemory)
        flows = loaded
        statsVersion += 1
    }

    // MARK: Breakpoints

    private func blockForBreakpoint(_ pending: PendingBreakpoint) -> EditedMessage? {
        DispatchQueue.main.async {
            self.breakpointResult = nil
            self.pendingBreakpoint = pending
        }
        breakpointSemaphore.wait(timeout: .now() + 120)
        var result: EditedMessage? = nil
        DispatchQueue.main.sync {
            if let boxed = self.breakpointResult {
                result = boxed
            }
            self.pendingBreakpoint = nil
            self.breakpointResult = nil
        }
        return result
    }

    func resolveBreakpoint(_ edit: EditedMessage?) {
        breakpointResult = .some(edit)
        pendingBreakpoint = nil
        breakpointSemaphore.signal()
    }

    // MARK: Flow actions

    func togglePin(_ flow: Flow) {
        if let idx = flows.firstIndex(where: { $0.id == flow.id }) {
            flows[idx].isPinned.toggle()
            let updated = flows[idx]
            persistQueue.async { Storage.shared.saveFlow(updated) }
        }
    }

    func updateNotes(_ flowID: String, notes: String) {
        if let idx = flows.firstIndex(where: { $0.id == flowID }) {
            flows[idx].notes = notes
            let updated = flows[idx]
            persistQueue.async { Storage.shared.saveFlow(updated) }
        }
    }

    func deleteFlows(ids: [String]) {
        flows.removeAll(where: { ids.contains($0.id) })
        persistQueue.async { Storage.shared.deleteFlows(ids: ids) }
        statsVersion += 1
    }

    func deleteFlow(id: String) {
        deleteFlows(ids: [id])
    }

    func clearFlows() {
        let ids = flows.map { $0.id }
        flows.removeAll(where: { !$0.isPinned })
        persistQueue.async {
            Storage.shared.deleteFlows(ids: ids.filter { _ in true })
            Storage.shared.clearFlows()
            for kept in self.flows where kept.isPinned { Storage.shared.saveFlow(kept) }
        }
        statsVersion += 1
    }

    func clearEverything() {
        flows.removeAll()
        persistQueue.async { Storage.shared.clearFlows() }
        statsVersion += 1
    }

    func flow(by id: String) -> Flow? {
        if let f = flows.first(where: { $0.id == id }) { return f }
        return Storage.shared.fetchFlow(id: id)
    }

    // MARK: Proxy lifecycle

    func startProxy() {
        guard !proxyRunning else { return }
        let ok = server.start(port: settings.port, allowLAN: settings.allowLAN)
        if ok {
            proxyRunning = true
            proxyError = nil
            UIApplication.shared.isIdleTimerDisabled = true
            // Keep the listening socket alive while the user is in other apps.
            BackgroundKeeper.shared.acquire(.proxy)
        } else {
            proxyRunning = false
            proxyError = "Could not listen on port \(settings.port). Try a different port (e.g. 8080 or 9090)."
        }
    }

    func stopProxy() {
        server.stop()
        proxyRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
        BackgroundKeeper.shared.release(.proxy)
    }

    func toggleProxy() {
        if proxyRunning { stopProxy() } else { startProxy() }
    }

    func restartProxy() {
        stopProxy()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.startProxy()
        }
    }

    var deviceIPs: [String] { server.localIPs }
    var primaryIP: String { server.localIPs.first ?? "127.0.0.1" }

    // MARK: Certificates & system routing

    /// Re-evaluates whether the root CA is installed and trusted for SSL.
    func refreshTrust() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = TrustVerifier.isRootTrusted()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.caTrusted = ok
                self.trustChecked = true
                if ok {
                    BackgroundKeeper.shared.release(.setup)
                    BackgroundKeeper.shared.release(.wifi)
                }
            }
        }
    }

    /// Starts the loopback setup server (serves CA + Wi-Fi profiles) and returns its port.
    @discardableResult
    func startSetupServer() -> Int {
        let p = SetupServer.shared.start()
        if p != 0 && setupPort != p { setupPort = p }
        return p
    }

    /// True when the helper server is currently answering on `setupPort`.
    var setupServerReachable: Bool { SetupServer.shared.isRunning }

    /// One-tap root CA install: presents the profile URL in an in-app Safari
    /// sheet. Keeping the browser inside FlowLens means the app never gets
    /// suspended, so the loopback helper server is guaranteed to answer while
    /// iOS downloads the configuration profile.
    @discardableResult
    func installRootProfile() -> Bool {
        guard let url = rootProfileURL() else { return false }
        BackgroundKeeper.shared.acquire(.setup)
        InAppBrowser.present(url) { [weak self] in
            self?.refreshTrust()
        }
        return true
    }

    /// Fallback path: hands the profile URL to the system Safari app.
    @discardableResult
    func installRootProfileInSystemSafari() -> Bool {
        guard let url = rootProfileURL() else { return false }
        BackgroundKeeper.shared.acquire(.setup)
        DispatchQueue.main.async { UIApplication.shared.open(url) }
        return true
    }

    private func rootProfileURL() -> URL? {
        _ = CertificateAuthority.shared.ensureCA()
        CertificateAuthority.shared.ensureFiles()
        let p = startSetupServer()
        guard p != 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(p)/flowlens.mobileconfig")
    }

    /// The generated .mobileconfig as a file URL, for sharing via Files / AirDrop.
    var mobileConfigFileURL: URL? {
        _ = CertificateAuthority.shared.ensureCA()
        CertificateAuthority.shared.ensureFiles()
        let url = CertificateAuthority.shared.mobileConfigURL
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The LAN URL for the setup page (for a Mac or another phone on the Wi-Fi).
    var setupLANURL: String? {
        let p = SetupServer.shared.port
        let ip = server.localIPs.first ?? ""
        guard p != 0, !ip.isEmpty, ip != "127.0.0.1" else { return nil }
        return "http://\(ip):\(p)/"
    }

    /// Tries to jump to Settings → General → About → Certificate Trust Settings.
    /// iOS has no public deep link for that pane, so we attempt the settings URL
    /// scheme and fall back to opening the Settings app.
    func openTrustSettings() {
        BackgroundKeeper.shared.acquire(.setup)
        let candidates = [
            "App-prefs:root=General&path=About/CertificateTrustSettings",
            "app-prefs:root=General&path=About/CertificateTrustSettings"
        ]
        func fallback() {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
        func attempt(_ index: Int) {
            guard index < candidates.count else { fallback(); return }
            guard let url = URL(string: candidates[index]) else { attempt(index + 1); return }
            DispatchQueue.main.async {
                UIApplication.shared.open(url, options: [:]) { ok in
                    if !ok { attempt(index + 1) }
                }
            }
        }
        attempt(0)
    }

    /// Opens the Settings app (used for "Profile Downloaded").
    func openSettingsApp() {
        BackgroundKeeper.shared.acquire(.setup)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            DispatchQueue.main.async { UIApplication.shared.open(url) }
        }
    }

    /// Tries to open Settings → Wi-Fi directly, falling back to the Settings app.
    func openWiFiSettings() {
        BackgroundKeeper.shared.acquire(.setup)
        func fallback() {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                DispatchQueue.main.async { UIApplication.shared.open(url) }
            }
        }
        guard let url = URL(string: "App-prefs:root=WIFI") ?? URL(string: "App-prefs:root=Wifi") else { fallback(); return }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:]) { ok in if !ok { fallback() } }
        }
    }

    /// Opens the CA download page (HTML with both install buttons) in the
    /// in-app browser.
    func openSetupPage() {
        let p = startSetupServer()
        guard p != 0, let url = URL(string: "http://127.0.0.1:\(p)/") else { return }
        BackgroundKeeper.shared.acquire(.setup)
        InAppBrowser.present(url) { [weak self] in
            self?.refreshTrust()
        }
    }

    /// Opens the generated Wi-Fi proxy profile in Safari using the given SSID.
    @discardableResult
    func installWiFiProxyProfile(ssid: String) -> Bool {
        let p = startSetupServer()
        guard p != 0 else { return false }
        let safe = ssid.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
        guard let url = URL(string: "http://127.0.0.1:\(p)/flowlens-wifi.mobileconfig?ssid=\(safe)&port=\(settings.port)") else { return false }
        BackgroundKeeper.shared.acquire(.wifi)
        InAppBrowser.present(url) { [weak self] in
            self?.refreshTrust()
        }
        return true
    }

    /// Reads the current Wi-Fi SSID (asking for location access if needed) and builds the profile.
    func prepareWiFiProxyProfile(completion: @escaping (Bool) -> Void) {
        wifiProfilePreparing = true
        CurrentNetworkSSID.shared.fetch { [weak self] ssid in
            guard let self = self else { return }
            self.wifiProfilePreparing = false
            self.currentSSID = ssid
            guard let ssid = ssid, !ssid.isEmpty else {
                completion(false)
                return
            }
            // Routing is pointless unless the listener is up — make sure it is.
            if !self.proxyRunning { self.startProxy() }
            let ok = self.installWiFiProxyProfile(ssid: ssid)
            completion(ok)
        }
    }

    // MARK: Import / Export

    func importHAR(url: URL) -> Int {
        guard let data = try? Data(contentsOf: url) else { return 0 }
        let imported = Storage.importHAR(data)
        guard !imported.isEmpty else { return 0 }
        DispatchQueue.main.async {
            self.flows.insert(contentsOf: imported, at: 0)
        }
        persistQueue.async {
            for f in imported { Storage.shared.saveFlow(f) }
        }
        return imported.count
    }

    func exportHAR() -> URL? {
        guard let data = Storage.shared.exportHAR(flows: flows) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FlowLens-\(Int(Date().timeIntervalSince1970)).har")
        try? data.write(to: url)
        return url
    }

    func pruneOldFlows() {
        Storage.shared.pruneOlderThan(days: max(settings.retentionDays, 1))
        reloadFlows()
    }

    // MARK: API client helpers

    var activeEnvironment: APIEnvironment? {
        if let id = activeEnvID { return environments.first(where: { $0.id == id }) }
        return environments.first
    }

    func interpolateVariables(_ input: String) -> String {
        var out = input
        if let env = activeEnvironment {
            for v in env.variables where !v.name.isEmpty {
                out = out.replacingOccurrences(of: "{{\(v.name)}}", with: v.value)
            }
        }
        return out
    }

    func saveRequest(_ request: ComposedRequest) {
        if let idx = savedRequests.firstIndex(where: { $0.id == request.id }) {
            savedRequests[idx] = request
        } else {
            savedRequests.append(request)
        }
    }
}

extension Flow {
    static func from(_ request: ComposedRequest, status: Int, headers: [NameValue], body: Data, error: String?) -> Flow {
        var f = Flow()
        f.method = request.method
        if let parsed = HTTPCodec.parseURLTarget(request.url, defaultScheme: "https") {
            f.scheme = parsed.scheme
            f.host = parsed.host
            f.port = parsed.port == 0 ? (parsed.scheme == "https" ? 443 : 80) : parsed.port
            f.path = parsed.path
        }
        f.requestHeaders = request.headers
        f.requestBody = Data(request.body.utf8)
        f.source = .composer
        f.status = status
        f.responseHeaders = headers
        f.responseBody = body
        f.error = error
        return f
    }
}
