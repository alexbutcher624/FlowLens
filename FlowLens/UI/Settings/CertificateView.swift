import SwiftUI
import UIKit

struct CertificateView: View {
    @EnvironmentObject var store: AppStore
    @State private var copied = false
    @State private var shareURL: URL? = nil
    @State private var toast: String? = nil
    @State private var caExists = false

    var body: some View {
        ZStack {
            FL.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            IconTile(icon: "checkmark.shield.fill", color: FL.success, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("FlowLens Root CA").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                                Text(caExists ? "Certificate authority generated on this device" : "CA will be generated automatically")
                                    .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                            }
                            Spacer()
                        }
                        Text("Install the profile below and then turn on full trust. This is required for HTTPS decryption.")
                            .font(.system(size: 13)).foregroundStyle(FL.textSecondary)
                        Button {
                            installProfile()
                        } label: {
                            Label("Install profile", systemImage: "arrow.down.circle.fill")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        HStack(spacing: 10) {
                            Button {
                                sharePEM()
                            } label: { Label("Share CA file", systemImage: "square.and.arrow.up") }
                            .buttonStyle(SecondaryButtonStyle())
                            Button {
                                installProfileInSettings()
                            } label: { Label("Open Settings", systemImage: "gearshape") }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Step by step")
                        ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                            HStack(alignment: .top, spacing: 10) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(FL.accent))
                                Text(step).font(.system(size: 13.5)).foregroundStyle(FL.text).lineSpacing(2)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Proxy address")
                        InfoRow(label: "Server", value: store.primaryIP, monospaced: true)
                        InfoRow(label: "Port", value: "\(store.settings.port)", monospaced: true)
                        InfoRow(label: "Cellular", value: "Wi-Fi proxy only", monospaced: false)
                        Button {
                            UIPasteboard.general.string = "\(store.primaryIP):\(store.settings.port)"
                            toast = "Address copied"
                        } label: { Label("Copy address", systemImage: "doc.on.doc") }
                        .buttonStyle(SecondaryButtonStyle())
                        .padding(.top, 4)
                    }
                    .card()

                    if !store.proxyRunning {
                        Label("Start the proxy first — the certificate download pages are served by the local proxy.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12.5)).foregroundStyle(FL.warning)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(14)
            }
        }
        .navigationTitle("Certificates")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = CertificateAuthority.shared.ensureCA()
            CertificateAuthority.shared.ensureFiles()
            caExists = !CertificateAuthority.shared.rootDER.isEmpty
        }
        .sheet(item: Binding(get: { shareURL.map { ExportItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
            ShareSheet(items: [item.url])
        }
        .toast($toast)
    }

    private var steps: [String] {
        [
            "Tap Install profile. Safari opens the local certificate page served by FlowLens.",
            "Tap Install Profile (recommended) and Allow the download.",
            "Go to Settings → Profile Downloaded → Install → enter passcode → Install again.",
            "Go to Settings → General → About → Certificate Trust Settings and switch ON FlowLens Root CA.",
            "Set Wi-Fi → Proxy → Manual to \(store.primaryIP) port \(store.settings.port).",
        ]
    }

    private func installProfile() {
        let urlString = "http://\(store.primaryIP):\(store.settings.port)/"
        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url)
    }

    private func installProfileInSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func sharePEM() {
        _ = CertificateAuthority.shared.ensureCA()
        CertificateAuthority.shared.ensureFiles()
        shareURL = CertificateAuthority.shared.caPEMURL
    }
}
