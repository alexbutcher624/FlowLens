import SwiftUI
import UIKit

/// Sheet that walks the user through routing this device's traffic
/// (and therefore every other app on it) through the capture proxy.
struct RouteTrafficSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var toast: String? = nil
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerCard

                        if !store.proxyRunning {
                            HStack(spacing: 10) {
                                Image(systemName: "bolt.slash.fill").foregroundStyle(FL.warning)
                                Text("Capture proxy is stopped — routing will fail until you start it.")
                                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(FL.text)
                                Spacer()
                                Button("Start") {
                                    FLHaptic.rigid()
                                    withAnimation(FLMotion.bouncy) { store.startProxy() }
                                }
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Capsule().fill(FL.accent))
                            }
                            .card(padding: 12, radius: 16)
                        }

                        autoCard
                        manualCard
                        notesCard
                    }
                    .padding(14)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("Route traffic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
        .toast($toast)
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            IconTile(icon: "arrow.triangle.branch", color: FL.violet, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Send other apps through FlowLens")
                    .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                Text("Once Wi-Fi points at 127.0.0.1:\(store.settings.port), every app that uses the system proxy shows up here — inspect, intercept and replay it.")
                    .font(.system(size: 12.5)).foregroundStyle(FL.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 14, radius: 18)
    }

    private var autoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Pill(text: "ONE TAP", color: FL.accent, icon: "sparkles")
                Spacer()
                if let ssid = store.currentSSID {
                    Text(ssid).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(FL.textTertiary).lineLimit(1)
                }
            }
            Text("Install a Wi-Fi proxy profile")
                .font(.system(size: 15.5, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
            Text("FlowLens builds a configuration profile for your current Wi-Fi network that sets its HTTP proxy to this device. iOS asks you to allow the download once.")
                .font(.system(size: 12.5)).foregroundStyle(FL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                FLHaptic.tap()
                busy = true
                toast = "Reading Wi-Fi network…"
                store.prepareWiFiProxyProfile { ok in
                    busy = false
                    if ok {
                        toast = "Profile opened in Safari — allow the download"
                    } else {
                        toast = "Allow location access to read the Wi-Fi name, then try again"
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if busy || store.wifiProfilePreparing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "wifi").font(.system(size: 14, weight: .bold))
                    }
                    Text("Create Wi-Fi proxy profile")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy || store.wifiProfilePreparing)

            VStack(alignment: .leading, spacing: 6) {
                miniStep(1, "Tap the button — Safari opens the profile download.")
                miniStep(2, "Tap Allow, then Settings → Profile Downloaded → Install.")
                miniStep(3, "Stay on the same Wi-Fi and start capturing. Other apps now route through FlowLens.")
            }
        }
        .card(padding: 16, radius: 20)
    }

    private var manualCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Pill(text: "MANUAL", color: FL.info, icon: "hand.tap.fill")
                Spacer()
            }
            Text("Set the Wi-Fi proxy by hand")
                .font(.system(size: 15.5, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
            VStack(alignment: .leading, spacing: 6) {
                miniStep(1, "Open Settings → Wi-Fi → ⓘ next to your network.")
                miniStep(2, "Tap Configure Proxy → Manual.")
                miniStep(3, "Server 127.0.0.1 · Port \(store.settings.port) · Authentication off · Save.")
            }
            HStack(spacing: 10) {
                copyButton(title: "127.0.0.1", value: "127.0.0.1")
                copyButton(title: "\(store.settings.port)", value: "\(store.settings.port)")
            }
            Button {
                FLHaptic.tap()
                store.openWiFiSettings()
            } label: { Label("Open Wi-Fi settings", systemImage: "wifi") }
            .buttonStyle(SecondaryButtonStyle())
            Text("Using the manual route? You can also let a second device (laptop or another phone) use this device's LAN address \(store.primaryIP):\(store.settings.port) as its proxy.")
                .font(.system(size: 11.5)).foregroundStyle(FL.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let lan = store.setupLANURL {
                Divider().background(FL.stroke).padding(.vertical, 4)
                HStack(alignment: .center, spacing: 14) {
                    QRCodeView(text: lan, size: 112)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Install the CA on another device").font(.system(size: 13, weight: .semibold)).foregroundStyle(FL.text)
                        Text("Scan with the laptop or phone on this Wi-Fi, then tap Install Root CA Profile.")
                            .font(.system(size: 11.5)).foregroundStyle(FL.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(lan).font(FL.mono(10.5)).foregroundStyle(FL.accent).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
        .card(padding: 16, radius: 20)
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Good to know", systemImage: "lightbulb.fill")
                .font(.system(size: 13.5, weight: .bold)).foregroundStyle(FL.text)
            note("Apps that use URLSession and Safari honour the system proxy. Apps with certificate pinning fail TLS when decrypted — add their hosts to SSL Proxying exclusions, or disable Decryption for them.")
            note("To remove the profile: Settings → General → VPN & Device Management → FlowLens Wi-Fi Proxy → Remove Profile. Removing it restores your normal Wi-Fi proxy settings.")
            note("Keep FlowLens running while you test other apps. While the proxy is on, FlowLens holds a silent background audio session so iOS keeps the listening socket alive in the background — that is what lets other apps' requests reach the proxy.")
            note("Only capture traffic on devices and networks you own or are authorized to test.")
        }
        .card(padding: 16, radius: 20)
    }

    private func note(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle().fill(FL.textTertiary).frame(width: 4, height: 4).padding(.top, 6)
            Text(text).font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func miniStep(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(n)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(FL.accent))
            Text(text).font(.system(size: 12.5)).foregroundStyle(FL.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func copyButton(title: String, value: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            FLHaptic.tap()
            toast = "Copied \(value)"
        } label: {
            HStack(spacing: 6) {
                Text(title).font(FL.mono(13, weight: .semibold)).foregroundStyle(FL.text)
                Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(FL.accent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(FL.surfaceHigh))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(FL.stroke, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
    }
}
