import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var showPortPicker = false
    @State private var showResetConfirm = false
    @State private var toast: String? = nil

    private let commonPorts = [8888, 8080, 9090, 8000, 8008, 8889, 9999]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(FL.brandGradient).frame(width: 62, height: 62)
                            Image(systemName: "waveform.path.ecg.rectangle.fill").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("FlowLens").font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                            Text("Local HTTPS interception toolkit").font(.system(size: 12.5)).foregroundStyle(FL.textSecondary)
                            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.9.0") (build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "29"))").font(.system(size: 11.5, weight: .medium)).foregroundStyle(FL.textTertiary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    HStack {
                        Label("Proxy status", systemImage: store.proxyRunning ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle")
                        Spacer()
                        Text(store.proxyRunning ? "Running on \(store.settings.port)" : "Stopped")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(store.proxyRunning ? FL.success : FL.textSecondary)
                    }
                    Toggle("Auto-start proxy on launch", isOn: $store.settings.autoStartProxy)
                    Toggle("Allow connections from other devices on LAN", isOn: $store.settings.allowLAN)
                    HStack {
                        Label("Listen port", systemImage: "number")
                        Spacer()
                        Menu {
                            ForEach(commonPorts, id: \.self) { p in
                                Button("\(p)") { setPort(p) }
                            }
                            Button("Custom…") { showPortPicker = true }
                        } label: {
                            Text("\(store.settings.port)").font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(FL.accent)
                        }
                    }
                    if store.settings.allowLAN {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Proxy address").font(.system(size: 12.5)).foregroundStyle(FL.textSecondary)
                            ForEach(store.deviceIPs, id: \.self) { ip in
                                Button {
                                    UIPasteboard.general.string = "\(ip):\(store.settings.port)"
                                    toast = "Copied \(ip):\(store.settings.port)"
                                } label: {
                                    HStack {
                                        Text("\(ip):\(store.settings.port)").font(FL.mono(13, weight: .semibold)).foregroundStyle(FL.text)
                                        Spacer()
                                        Image(systemName: "doc.on.doc").font(.system(size: 12)).foregroundStyle(FL.accent)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            if store.deviceIPs.isEmpty {
                                Text("Connect this device to Wi-Fi to see its LAN address.").font(.system(size: 12)).foregroundStyle(FL.textTertiary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: { Text("Proxy") }

                Section {
                    NavigationLink { CertificateView() } label: {
                        HStack(spacing: 10) {
                            Label("Root certificate", systemImage: "checkmark.shield.fill")
                            Spacer()
                            if store.caTrusted {
                                Label("Trusted", systemImage: "checkmark.circle.fill")
                                    .labelStyle(.titleAndIcon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(FL.success)
                            } else {
                                Text("Set up").font(.system(size: 12, weight: .semibold)).foregroundStyle(FL.warning)
                            }
                        }
                    }
                    Toggle("Decrypt HTTPS traffic", isOn: $store.settings.decryptHTTPS)
                    NavigationLink { RulesView() } label: { Label("SSL proxying scope", systemImage: "lock.shield") }
                } header: { Text("HTTPS interception") } footer: {
                    Text("Decryption only works for apps that trust your installed root CA. Certificate-pinned apps will fail to connect while decryption is on — add their hosts to the exclude list.")
                }

                Section {
                    Toggle("Face ID lock", isOn: $store.settings.lockEnabled)
                    Stepper("Keep \(store.settings.maxFlowsInMemory) flows in memory", value: $store.settings.maxFlowsInMemory, in: 100...2000, step: 100)
                    Stepper("Delete flows older than \(store.settings.retentionDays) day\(store.settings.retentionDays == 1 ? "" : "s")", value: $store.settings.retentionDays, in: 1...90)
                    Button { store.pruneOldFlows(); toast = "Old flows pruned" } label: { Label("Prune old flows now", systemImage: "broom") }
                } header: { Text("Storage & privacy") }

                Section {
                    Toggle("Enable Script rules", isOn: $store.settings.scriptEnabled)
                    NavigationLink { NetworkConditionsView() } label: { Label("Network conditions", systemImage: "speedometer") }
                    Toggle("No Caching (strip validators)", isOn: $store.settings.noCaching)
                } header: { Text("Traffic handling") }

                Section {
                    NavigationLink { AboutView() } label: { Label("About & how it works", systemImage: "info.circle") }
                    Button(role: .destructive) { showResetConfirm = true } label: { Label("Reset all rules and settings", systemImage: "arrow.counterclockwise") }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Custom port", isPresented: $showPortPicker) {
                TextField("Port (1024–65535)", text: $portDraft).keyboardType(.numberPad)
                Button("Cancel", role: .cancel) {}
                Button("Apply") { if let p = Int(portDraft) { setPort(p) } }
            } message: { Text("Pick a port between 1024 and 65535 that is not used by another app.") }
            .confirmationDialog("Reset FlowLens?", isPresented: $showResetConfirm, titleVisibility: .visible) {
                Button("Reset rules and settings", role: .destructive) { resetAll() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Captured flows are kept. This clears every rule, environment and setting back to defaults.") }
        }
        .toast($toast)
    }

    @State private var portDraft = ""

    private func setPort(_ p: Int) {
        guard p >= 1024 && p <= 65535 else { toast = "Port must be between 1024 and 65535"; return }
        store.settings.port = p
        toast = "Port set to \(p)"
    }

    private func resetAll() {
        store.rewriteRules = []
        store.mapLocalRules = []
        store.blockRules = []
        store.breakpointRules = []
        store.scriptRules = []
        store.sslConfig = SSLProxyingConfig()
        store.settings = AppSettings()
        toast = "Settings reset"
    }
}

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("How FlowLens works").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                    Text("FlowLens starts a local HTTP proxy on your iPhone or iPad. Traffic from apps or other devices that use it as their Wi-Fi proxy is intercepted, decrypted (for hosts covered by SSL Proxying), and shown as flows you can inspect, rewrite, mock, block, replay or fuzz — all on-device with SQLite storage and no cloud service.")
                        .font(.system(size: 13.5)).foregroundStyle(FL.textSecondary).lineSpacing(2)
                }
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Capabilities").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                    ForEach([
                        ("waveform.path.ecg", "Traffic capture with search, filters, HTTP/WS inspection, HAR import/export"),
                        ("slider.horizontal.3", "Rule Center: rewrite headers/bodies, redirects, status override, Map Local mocks, block list, breakpoints, scripts"),
                        ("arrow.clockwise", "Repeater — edit and resend requests with response history"),
                        ("flame", "Intruder — §payload§ template fuzzing with throttling and response length/status table"),
                        ("chevron.left.forwardslash.chevron.right", "Decoder — Base64, URL, Hex, HTML, JWT, gzip, JSON tools"),
                        ("arrow.left.arrow.right", "Comparer — line-accurate diff between two flows"),
                        ("map", "Site Map — host/path tree of everything captured"),
                        ("chart.bar.xaxis", "Insights — latency, error rate, throughput, top hosts and paths"),
                    ], id: \.1) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.0).foregroundStyle(FL.accent).frame(width: 22)
                            Text(item.1).font(.system(size: 13)).foregroundStyle(FL.textSecondary)
                        }
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Privacy").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                    Text("Captured traffic never leaves the device — there is no analytics, telemetry or cloud sync. Flows live in a local SQLite database and are pruned according to your retention setting. Use FlowLens only on networks and devices you are authorized to test.")
                        .font(.system(size: 13)).foregroundStyle(FL.textSecondary).lineSpacing(2)
                }
                .card()
            }
            .padding(14)
        }
        .background(FL.bg)
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
