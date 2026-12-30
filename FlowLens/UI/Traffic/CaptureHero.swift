import SwiftUI

/// Hero card at the top of the Traffic tab: animated capture orb, live counters
/// and the setup checklist that drives CA trust + system routing.
struct CaptureHeroCard: View {
    @EnvironmentObject var store: AppStore
    @Binding var toast: String?
    var onOpenCerts: () -> Void
    var onOpenRouting: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        LiveDot(color: FL.teal, active: store.proxyRunning)
                        Text(store.proxyRunning ? "CAPTURING" : "STANDBY")
                            .font(.system(size: 11, weight: .heavy))
                            .tracking(1.2)
                            .foregroundStyle(store.proxyRunning ? FL.teal : Color.white.opacity(0.55))
                    }
                    Text(store.proxyRunning ? "\(store.primaryIP):\(store.settings.port)" : "Tap the orb to start")
                        .font(.system(size: store.proxyRunning ? 19 : 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    if store.proxyRunning {
                        Text(store.settings.decryptHTTPS ? "HTTPS decryption on" : "Opaque tunnel mode")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.6))
                    } else if let err = store.proxyError {
                        Text(err).font(.system(size: 11.5)).foregroundStyle(FL.danger).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                orb
            }

            if store.proxyRunning {
                Divider().background(Color.white.opacity(0.12))
                HStack(spacing: 0) {
                    HeroStat(value: "\(store.flows.count)", label: "Requests")
                    HeroStat(value: "\(hostCount)", label: "Hosts")
                    HeroStat(value: latencyLabel, label: "Avg time")
                    HeroStat(value: byteLabel, label: "Data")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if !store.caTrusted || !store.proxyRunning {
                VStack(spacing: 8) {
                    heroStep(done: store.proxyRunning,
                             icon: "bolt.fill",
                             title: "Start the capture proxy",
                             detail: store.proxyRunning ? "Listening on 127.0.0.1:\(store.settings.port)" : "Tap the orb to listen on port \(store.settings.port)")
                    heroStep(done: store.caTrusted,
                             icon: "checkmark.shield.fill",
                             title: "Install & trust the root CA",
                             detail: store.caTrusted ? "Certificate is trusted for HTTPS" : "Tap Install, allow the profile, then flip the switch in Settings",
                             actionTitle: store.caTrusted ? nil : "Install",
                             action: {
                                 if store.installRootProfile() {
                                     FLHaptic.tap()
                                     toast = "Tap Allow to download the profile"
                                 } else {
                                     toast = "Could not open the profile installer"
                                 }
                             })
                    heroStep(done: store.caTrusted && store.proxyRunning,
                             icon: "arrow.triangle.branch",
                             title: "Route other apps through FlowLens",
                             detail: "One-tap Wi-Fi proxy profile or manual Wi-Fi settings",
                             actionTitle: "Set up",
                             action: onOpenRouting)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.055)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            }

            HStack(spacing: 8) {
                heroChip(icon: store.caTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                         text: store.caTrusted ? "CA trusted" : (store.trustChecked ? "CA not trusted" : "CA status"),
                         color: store.caTrusted ? FL.teal : FL.warning,
                         action: onOpenCerts)
                heroChip(icon: store.settings.decryptHTTPS ? "lock.open.fill" : "lock.fill",
                         text: store.settings.decryptHTTPS ? "Decrypt ON" : "Decrypt OFF",
                         color: store.settings.decryptHTTPS ? FL.cyan : Color.white.opacity(0.6),
                         action: {
                             FLHaptic.tap()
                             withAnimation(FLMotion.snappy) { store.settings.decryptHTTPS.toggle() }
                             toast = store.settings.decryptHTTPS ? "HTTPS decryption enabled" : "Decryption off — tunnels only"
                         })
                heroChip(icon: "wifi",
                         text: "Wi-Fi proxy",
                         color: FL.violet,
                         action: onOpenRouting)
                Spacer(minLength: 0)
            }
        }
        .padding(17)
        .background(heroBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: Color(hex: 0x1B2A6B).opacity(store.proxyRunning ? 0.45 : 0.22), radius: 22, x: 0, y: 12)
        .animation(FLMotion.snappy, value: store.proxyRunning)
        .animation(FLMotion.snappy, value: store.caTrusted)
    }

    // MARK: Orb

    private var orb: some View {
        ZStack {
            PulseRings(color: Color(hex: 0x22D3EE), active: store.proxyRunning)
            Circle()
                .fill(store.proxyRunning
                      ? LinearGradient(colors: [Color(hex: 0x22D3EE), Color(hex: 0x6366F1)], startPoint: .topLeading, endPoint: .bottomTrailing)
                      : LinearGradient(colors: [Color(hex: 0x3B4B7A), Color(hex: 0x1C2545)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 86, height: 86)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                .shadow(color: store.proxyRunning ? Color(hex: 0x22D3EE).opacity(0.55) : .clear, radius: 16, x: 0, y: 4)
            Image(systemName: "power")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 124, height: 124)
        .contentShape(Circle())
        .onTapGesture {
            FLHaptic.rigid()
            withAnimation(FLMotion.bouncy) { store.toggleProxy() }
            if store.proxyRunning {
                FLHaptic.success()
                toast = "Capture started on port \(store.settings.port)"
            } else {
                toast = "Capture stopped"
            }
        }
        .accessibilityElement()
        .accessibilityLabel(store.proxyRunning ? "Stop capture" : "Start capture")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Background

    private var heroBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x182155), Color(hex: 0x0A0F24)], startPoint: .topLeading, endPoint: .bottomTrailing))
            RadialGradient(colors: [Color(hex: 0x5B7CFA).opacity(store.proxyRunning ? 0.45 : 0.2), .clear],
                           center: .topTrailing, startRadius: 4, endRadius: 240)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            RadialGradient(colors: [Color(hex: 0x22D3EE).opacity(store.proxyRunning ? 0.28 : 0.08), .clear],
                           center: .bottomLeading, startRadius: 2, endRadius: 220)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }

    // MARK: Rows / chips

    private func heroStep(done: Bool, icon: String, title: String, detail: String,
                          actionTitle: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle().fill(done ? FL.teal.opacity(0.2) : Color.white.opacity(0.08)).frame(width: 28, height: 28)
                Image(systemName: done ? "checkmark" : icon)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(done ? FL.teal : Color.white.opacity(0.75))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if let actionTitle, let action, !done {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(FL.accent))
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
    }

    private func heroChip(icon: String, text: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(text).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(color.opacity(0.14)))
            .overlay(Capsule().strokeBorder(color.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
    }

    // MARK: Stats

    private var hostCount: Int {
        Set(store.flows.map { $0.host }).count
    }

    private var byteLabel: String {
        let total = store.flows.reduce(0) { $0 + $1.totalBytes }
        return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .binary)
    }

    private var latencyLabel: String {
        let durations = store.flows.filter { $0.duration > 0 }.prefix(120).map { $0.duration }
        guard !durations.isEmpty else { return "—" }
        let avg = durations.reduce(0, +) / Double(durations.count)
        return avg >= 1 ? String(format: "%.1fs", avg) : "\(Int(avg * 1000))ms"
    }
}
