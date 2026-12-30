import SwiftUI
import UIKit

struct CertificateView: View {
    @EnvironmentObject var store: AppStore
    @State private var shareURL: URL? = nil
    @State private var toast: String? = nil
    @State private var caExists = false
    @State private var checking = false
    @State private var showRegenerate = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            AuroraBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusHero
                    stepsCard
                    actionsCard
                    wifiCard
                    advancedCard
                }
                .padding(14)
                .padding(.bottom, 34)
            }
        }
        .navigationTitle("Root Certificate")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = CertificateAuthority.shared.ensureCA()
            CertificateAuthority.shared.ensureFiles()
            caExists = !CertificateAuthority.shared.rootDER.isEmpty
            _ = store.startSetupServer()
            store.refreshTrust()
        }
        .sheet(item: Binding(get: { shareURL.map { ExportItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
            ShareSheet(items: [item.url])
        }
        .confirmationDialog("Regenerate root CA?", isPresented: $showRegenerate, titleVisibility: .visible) {
            Button("Regenerate & invalidate old certificate", role: .destructive) {
                CertificateAuthority.shared.regenerate()
                CertificateAuthority.shared.ensureFiles()
                store.caTrusted = false
                store.trustChecked = false
                toast = "New CA generated — install the profile again"
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every device that trusted the old certificate must install the new profile.")
        }
        .toast($toast)
    }

    // MARK: Hero

    private var statusHero: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((store.caTrusted ? FL.success : FL.warning).opacity(pulse ? 0.05 : 0.22))
                    .frame(width: 150, height: 150)
                    .animation(pulse ? Animation.easeInOut(duration: 1.8).repeatForever(autoreverses: true) : .default, value: pulse)
                Circle()
                    .fill((store.caTrusted ? FL.success : FL.warning).opacity(0.16))
                    .frame(width: 96, height: 96)
                Circle()
                    .strokeBorder((store.caTrusted ? FL.success : FL.warning).opacity(0.45), lineWidth: 2)
                    .frame(width: 96, height: 96)
                Image(systemName: store.caTrusted ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(store.caTrusted ? FL.success : FL.warning)
            }
            .onAppear {
                withAnimation { pulse = true }
            }
            Text(store.caTrusted ? "HTTPS decryption ready" : "Certificate not trusted yet")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(FL.text)
                .multilineTextAlignment(.center)
            Text(store.caTrusted
                 ? "FlowLens Root CA is installed and trusted for SSL on this device. HTTPS traffic is decrypted for hosts covered by SSL Proxying."
                 : "Install the FlowLens root profile and enable full trust. It takes two taps and about 20 seconds.")
                .font(.system(size: 13))
                .foregroundStyle(FL.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
            HStack(spacing: 8) {
                Pill(text: caExists ? "CA generated on-device" : "CA missing", color: caExists ? FL.success : FL.danger, icon: "checkmark.seal.fill")
                Pill(text: store.caTrusted ? "Trusted for SSL" : (store.trustChecked ? "Not trusted" : "Unverified"),
                     color: store.caTrusted ? FL.success : FL.warning,
                     icon: store.caTrusted ? "checkmark" : "clock")
            }
        }
        .frame(maxWidth: .infinity)
        .card(padding: 18, radius: 24)
    }

    // MARK: Steps

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Setup checklist", trailing: store.caTrusted ? "2 / 2 done" : "Almost there")

            SetupStepRow(index: 1, title: "Root CA generated on this device",
                         detail: "RSA-2048 authority created locally. Its private key never leaves the keychain.",
                         done: caExists)

            Divider().background(FL.stroke)

            SetupStepRow(index: 2, title: "Install the profile & trust it",
                         detail: "Opens Safari with the .mobileconfig, then approve it in Settings → Profile Downloaded and switch on full trust.",
                         done: store.caTrusted,
                         actionTitle: "Install profile in Safari",
                         action: {
                             FLHaptic.tap()
                             if store.installRootProfile() {
                                 toast = "Safari opened — tap Allow, then install in Settings"
                             } else {
                                 toast = "Could not open profile installer"
                             }
                         })

            HStack(spacing: 10) {
                Button {
                    FLHaptic.tap()
                    checking = true
                    store.refreshTrust()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        checking = false
                        toast = store.caTrusted ? "Trusted — HTTPS decryption is ready" : "Not trusted yet — finish installing in Settings"
                        if store.caTrusted { FLHaptic.success() } else { FLHaptic.warning() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if checking { ProgressView().tint(FL.accent) }
                        else { Image(systemName: "checkmark.seal.fill") }
                        Text(checking ? "Verifying…" : "Verify trust")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(checking)

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("Open Settings", systemImage: "gearshape.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .card(padding: 16, radius: 20)
    }

    // MARK: Actions

    private var actionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                FLHaptic.rigid()
                if store.installRootProfile() {
                    toast = "Safari opened — tap Allow, then install in Settings"
                } else {
                    toast = "Could not open profile installer"
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(store.caTrusted ? "Reinstall root profile" : "Install Root CA profile")
                }
            }
            .buttonStyle(PrimaryButtonStyle())

            HStack(spacing: 10) {
                Button {
                    CertificateAuthority.shared.ensureFiles()
                    shareURL = CertificateAuthority.shared.caPEMURL
                } label: { Label("Share CA", systemImage: "square.and.arrow.up") }
                .buttonStyle(SecondaryButtonStyle())

                Button {
                    if store.startSetupServer() != 0 {
                        store.openSetupPage()
                    } else {
                        toast = "Setup server unavailable"
                    }
                } label: { Label("Setup page", systemImage: "safari.fill") }
                .buttonStyle(SecondaryButtonStyle())
            }

            Text("Do the install steps in order: Safari → Allow → Settings → Profile Downloaded → Install → passcode → Install → General → About → Certificate Trust Settings → switch on FlowLens Root CA. Coming back here shows the green check automatically.")
                .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 16, radius: 20)
    }

    // MARK: Wi-Fi routing

    private var wifiCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SectionHeader(title: "System-wide capture")
                Spacer()
                if let ssid = store.currentSSID {
                    Pill(text: ssid, color: FL.violet, icon: "wifi")
                }
            }
            Text("Route other apps and system traffic through FlowLens without touching settings by hand.")
                .font(.system(size: 12.5)).foregroundStyle(FL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                FLHaptic.tap()
                store.prepareWiFiProxyProfile { ok in
                    if ok {
                        toast = "Wi-Fi proxy profile opened in Safari"
                    } else {
                        toast = "Allow location access to read the Wi-Fi name, then retry"
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if store.wifiProfilePreparing { ProgressView().tint(.white) }
                    else { Image(systemName: "wifi") }
                    Text("Create Wi-Fi proxy profile")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(store.wifiProfilePreparing)

            VStack(alignment: .leading, spacing: 7) {
                infoLine("Server", store.primaryIP, copy: store.primaryIP)
                infoLine("Port", "\(store.settings.port)", copy: "\(store.settings.port)")
                infoLine("Loopback", "127.0.0.1", copy: "127.0.0.1")
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(FL.surfaceHigh))

            Text("Or manually: Settings → Wi-Fi → ⓘ → Configure Proxy → Manual → Server 127.0.0.1, port \(store.settings.port).")
                .font(.system(size: 11.5)).foregroundStyle(FL.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 16, radius: 20)
    }

    private func infoLine(_ label: String, _ value: String, copy: String) -> some View {
        HStack {
            Text(label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(FL.textSecondary)
            Spacer()
            Text(value).font(FL.mono(13, weight: .semibold)).foregroundStyle(FL.text).lineLimit(1)
            Button {
                UIPasteboard.general.string = copy
                FLHaptic.tap()
                toast = "Copied \(copy)"
            } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 12)).foregroundStyle(FL.accent)
                    .padding(.leading, 6)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Advanced

    private var advancedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Advanced")
            HStack(spacing: 10) {
                Button { showRegenerate = true } label: { Label("Regenerate CA", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(SecondaryButtonStyle())
                Button {
                    UIPasteboard.general.string = CertificateAuthority.shared.rootPEM
                    toast = "PEM copied to clipboard"
                } label: { Label("Copy PEM", systemImage: "doc.on.clipboard") }
                .buttonStyle(SecondaryButtonStyle())
            }
            Text("Regenerating creates a brand-new authority. Any device that trusted the old certificate has to install the new profile before HTTPS decryption works again.")
                .font(.system(size: 11.5)).foregroundStyle(FL.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 16, radius: 20)
    }
}
