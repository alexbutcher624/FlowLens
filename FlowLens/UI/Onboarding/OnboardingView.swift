import SwiftUI
import Combine

/// First-run guide: three interactive pages that get capture, CA trust and
/// system routing done without leaving the app.
struct OnboardingView: View {
    @EnvironmentObject var store: AppStore
    var onDone: () -> Void

    @State private var page = 0
    @State private var toast: String? = nil
    @State private var pulse = false

    var body: some View {
        ZStack {
            AuroraBackdrop()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("Skip") { finish() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FL.textSecondary)
                        .padding(.horizontal, 18).padding(.top, 8)
                }

                TabView(selection: $page) {
                    introPage.tag(0)
                    certPage.tag(1)
                    routePage.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(FLMotion.snappy, value: page)

                VStack(spacing: 16) {
                    HStack(spacing: 7) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule()
                                .fill(i == page ? FL.accent : FL.stroke)
                                .frame(width: i == page ? 22 : 7, height: 7)
                                .animation(FLMotion.snappy, value: page)
                        }
                    }
                    Button {
                        FLHaptic.rigid()
                        if page < 2 {
                            withAnimation(FLMotion.snappy) { page += 1 }
                        } else {
                            finish()
                        }
                    } label: {
                        Text(page < 2 ? "Continue" : "Start capturing")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(FL.brandGradient)
                            )
                            .shadow(color: FL.accent.opacity(0.35), radius: 14, y: 6)
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
        }
        .toast($toast)
        .onAppear { store.refreshTrust() }
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in
            if !store.caTrusted { store.refreshTrust() }
        }
    }

    // MARK: Page 1

    private var introPage: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 20)
            ZStack {
                Circle()
                    .fill(FL.accent.opacity(0.15))
                    .frame(width: 132, height: 132)
                    .scaleEffect(pulse ? 0.92 : 1.08)
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0x5B7CFA), Color(hex: 0x8B5CF6), Color(hex: 0x22D3EE)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 96, height: 96)
                    .shadow(color: FL.accent.opacity(0.5), radius: 18, y: 8)
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(.white)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { pulse = true }
            }

            VStack(spacing: 8) {
                Text("FlowLens")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(FL.text)
                Text("The whole HTTP toolkit, in your pocket.")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(FL.accent)
                Text("Capture and decrypt HTTPS, pause and edit requests, mock responses, replay with Repeater, fuzz with Intruder and script flows with JavaScript — all stored locally on this device.")
                    .font(.system(size: 14))
                    .foregroundStyle(FL.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 22)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                feature("pause.circle.fill", "Intercept & edit")
                feature("arrow.clockwise", "Repeater")
                feature("flame.fill", "Intruder fuzzer")
                feature("doc.badge.ellipsis", "Map Local mocks")
                feature("chevron.left.forwardslash.chevron.right", "JS scripting")
                feature("chart.bar.fill", "Insights & charts")
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 10)
        }
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(FL.accent)
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(FL.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FL.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FL.stroke, lineWidth: 1))
    }

    // MARK: Page 2

    private var certPage: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 16)
            ZStack {
                Circle().fill((store.caTrusted ? FL.success : FL.warning).opacity(0.14)).frame(width: 110, height: 110)
                Image(systemName: store.caTrusted ? "checkmark.shield.fill" : "checkmark.shield")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(store.caTrusted ? FL.success : FL.accent)
            }
            Text("Trust the FlowLens root certificate")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(FL.text)
                .multilineTextAlignment(.center)
            Text("HTTPS is encrypted, so FlowLens creates its own root CA on this device. Install the profile once and turn on full trust — that's what lets you read and edit encrypted traffic.")
                .font(.system(size: 14))
                .foregroundStyle(FL.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.horizontal, 22)

            VStack(alignment: .leading, spacing: 12) {
                SetupStepRow(index: 1, title: "Install the profile", detail: "Opens a browser inside FlowLens → tap Allow. The download always finishes because the app stays open.", done: store.caTrusted)
                Divider().background(FL.stroke)
                SetupStepRow(index: 2, title: "Allow & install it", detail: "Tap Allow, then Settings → Profile Downloaded → Install → passcode → Install.", done: store.caTrusted)
                Divider().background(FL.stroke)
                SetupStepRow(index: 3, title: "Turn on full trust", detail: "Settings → General → About → Certificate Trust Settings → FlowLens Root CA.", done: store.caTrusted)
            }
            .card(padding: 16, radius: 20)
            .padding(.horizontal, 22)

            VStack(spacing: 8) {
                Button {
                    FLHaptic.rigid()
                    if store.installRootProfile() {
                        toast = "Tap Allow to download the profile"
                    } else {
                        toast = "Could not open installer"
                    }
                } label: { Label(store.caTrusted ? "Reinstall profile" : "Install certificate profile", systemImage: "arrow.down.circle.fill") }
                    .buttonStyle(PrimaryButtonStyle())

                HStack(spacing: 8) {
                    Button {
                        FLHaptic.tap()
                        toast = "Settings → Profile Downloaded → Install"
                        store.openSettingsApp()
                    } label: { Label("Open Settings", systemImage: "gearshape.fill") }
                        .buttonStyle(SecondaryButtonStyle())

                    Button {
                        FLHaptic.rigid()
                        toast = "Turn on FlowLens Root CA"
                        store.openTrustSettings()
                    } label: { Label("Trust settings", systemImage: "lock.shield.fill") }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(.horizontal, 22)
            Spacer(minLength: 10)
        }
    }

    // MARK: Page 3

    private var routePage: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 16)
            ZStack {
                Circle().fill(FL.violet.opacity(0.14)).frame(width: 110, height: 110)
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(FL.violet)
            }
            Text("Route any app through FlowLens")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(FL.text)
                .multilineTextAlignment(.center)
            Text("A Wi-Fi proxy profile points this device at FlowLens with one tap. Then open the app you want to inspect — its traffic shows up here, ready to intercept, replay or rewrite.")
                .font(.system(size: 14))
                .foregroundStyle(FL.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.horizontal, 22)

            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    IconTile(icon: "bolt.fill", color: FL.accent, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Capture proxy").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                        Text(store.proxyRunning ? "Running on port \(store.settings.port)" : "Stopped — start it now")
                            .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                    }
                    Spacer()
                    Button(store.proxyRunning ? "Stop" : "Start") {
                        FLHaptic.rigid()
                        withAnimation(FLMotion.bouncy) { store.toggleProxy() }
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(store.proxyRunning ? FL.danger : FL.accent))
                }
                Divider().background(FL.stroke)
                HStack(spacing: 12) {
                    IconTile(icon: "wifi", color: FL.violet, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wi-Fi proxy profile").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                        Text("One-tap profile for \(store.currentSSID ?? "your current Wi-Fi")")
                            .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                    }
                    Spacer()
                    Button {
                        FLHaptic.tap()
                        toast = "Reading Wi-Fi network…"
                        store.prepareWiFiProxyProfile { ok in
                            toast = ok ? "Profile opened in Safari" : "Allow location access for the Wi-Fi name, then retry"
                        }
                    } label: {
                        if store.wifiProfilePreparing { ProgressView().tint(FL.violet) }
                        else { Text("Create").font(.system(size: 13, weight: .bold)).foregroundStyle(FL.violet) }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(FL.violet.opacity(0.14)))
                }
                Text("Prefer manual? Settings → Wi-Fi → ⓘ → Configure Proxy → Manual → 127.0.0.1:\(store.settings.port).")
                    .font(.system(size: 11.5)).foregroundStyle(FL.textTertiary)
                    .padding(.top, 2)
            }
            .card(padding: 16, radius: 20)
            .padding(.horizontal, 22)
            Spacer(minLength: 10)
        }
    }

    private func finish() {
        if !store.proxyRunning { store.startProxy() }
        onDone()
    }
}
