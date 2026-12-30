import SwiftUI
import UIKit
import CryptoKit
import Combine

/// Guided root-CA setup. The whole point of this screen is that installing and
/// trusting the certificate should take two taps plus one Settings switch —
/// with the app keeping a background helper server alive the entire time so
/// Safari always gets the profile.
struct CertificateView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("fl.certProfileOpened.v2") private var openedProfile = false

    @State private var toast: String? = nil
    @State private var shareURL: URL? = nil
    @State private var checking = false
    @State private var showTrouble = false
    @State private var showAdvanced = false
    @State private var showRegenerate = false
    @State private var spin = false
    @State private var appeared = false
    @State private var celebrate = false
    @State private var lanURL: String? = nil

    private let poll = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            AuroraBackdrop()
            ScrollView {
                VStack(spacing: 14) {
                    hero
                    if store.caTrusted {
                        successCard
                    } else {
                        stepsCard
                    }
                    liveCheckCard
                    troubleCard
                    advancedCard
                    footer
                }
                .padding(14)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("Root Certificate")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            _ = CertificateAuthority.shared.ensureCA()
            CertificateAuthority.shared.ensureFiles()
            _ = store.startSetupServer()
            lanURL = store.setupLANURL
            store.refreshTrust()
            if store.caTrusted { openedProfile = true }
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: false)) { spin = true }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.75).delay(0.05)) { appeared = true }
        }
        .onReceive(poll) { _ in
            if !store.caTrusted { store.refreshTrust() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { store.refreshTrust() }
        }
        .onChange(of: store.caTrusted) { trusted in
            if trusted {
                openedProfile = true
                FLHaptic.success()
                withAnimation(FLMotion.bouncy) { celebrate = true }
                toast = "Certificate trusted — HTTPS decryption is live"
            }
        }
        .sheet(item: Binding(get: { shareURL.map { ExportItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
            ShareSheet(items: [item.url])
        }
        .confirmationDialog("Regenerate root CA?", isPresented: $showRegenerate, titleVisibility: .visible) {
            Button("Regenerate & invalidate old certificate", role: .destructive) { regenerate() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every device that trusted the old certificate must install the new profile again.")
        }
        .toast($toast)
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: 14) {
            CertTrustRing(trusted: store.caTrusted, spin: spin)
                .frame(width: 164, height: 164)
                .overlay {
                    if store.caTrusted && celebrate { ConfettiBurst() }
                }
                .scaleEffect(appeared ? 1 : 0.84)
                .opacity(appeared ? 1 : 0)

            Text(store.caTrusted
                 ? "HTTPS decryption ready"
                 : (openedProfile ? "Last step: turn on full trust" : "Trust the FlowLens certificate"))
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(FL.text)
                .multilineTextAlignment(.center)

            Text(store.caTrusted
                 ? "FlowLens Root CA is installed and trusted for SSL. HTTPS traffic is decrypted for every host on the SSL Proxying list."
                 : "iOS needs your permission to trust any HTTPS certificate. Two quick steps below — about 20 seconds.")
                .font(.system(size: 13))
                .foregroundStyle(FL.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)

            HStack(spacing: 8) {
                Pill(text: "CA on device", color: FL.success, icon: "checkmark.seal.fill")
                Pill(text: store.caTrusted ? "Trusted for SSL" : (store.trustChecked ? "Not trusted yet" : "Checking…"),
                     color: store.caTrusted ? FL.teal : FL.warning,
                     icon: store.caTrusted ? "lock.open.fill" : "clock.fill")
            }
        }
        .frame(maxWidth: .infinity)
        .card(padding: 18, radius: 26)
    }

    // MARK: - Guided steps (not trusted yet)

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionHeader(title: "Install in 3 steps")
                Spacer()
                Text(openedProfile ? "2 left" : "3 quick steps")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(FL.accent)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(FL.accentSoft))
            }
            .padding(.bottom, 10)

            // Step 1 — download the profile
            certStep(1,
                     title: store.caTrusted ? "Certificate profile" : "Install the certificate profile",
                     detail: "Opens a built-in browser and downloads FlowLens.mobileconfig. Tap Allow when iOS asks — the app stays open so the download never fails.",
                     state: openedProfile ? .done : .active) {
                Button {
                    downloadProfile()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: openedProfile ? "arrow.down.circle.fill" : "arrow.down.app.fill")
                        Text(openedProfile ? "Install profile again" : "Install certificate profile")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(color: openedProfile ? FL.accent.opacity(0.85) : FL.accent))

                HStack(spacing: 8) {
                    miniAction(title: "Save to Files", icon: "folder.fill") {
                        guard let url = store.mobileConfigFileURL else {
                            toast = "Profile file unavailable"
                            return
                        }
                        shareURL = url
                    }
                    miniAction(title: "Setup page", icon: "safari.fill") {
                        FLHaptic.tap()
                        store.openSetupPage()
                    }
                    miniAction(title: "Safari app", icon: "arrow.up.right.square.fill") {
                        FLHaptic.tap()
                        if store.installRootProfileInSystemSafari() {
                            openedProfile = true
                            toast = "Safari opened — tap Allow to download"
                        } else {
                            toast = "Helper server unavailable — try Setup page"
                        }
                    }
                }
            }

            // Step 2 — install the profile in Settings
            certStep(2,
                     title: "Install the profile in Settings",
                     detail: "Open Settings → Profile Downloaded → Install → enter your passcode → Install again. (Or General → VPN & Device Management.)",
                     state: store.caTrusted ? .done : (openedProfile ? .active : .upcoming)) {
                Button {
                    FLHaptic.tap()
                    toast = "Settings opened — tap Profile Downloaded"
                    store.openSettingsApp()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape.fill")
                        Text("Open Settings")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            // Step 3 — enable SSL trust
            certStep(3,
                     title: "Turn on full trust",
                     detail: "Settings → General → About → Certificate Trust Settings → switch on FlowLens Root CA.",
                     state: store.caTrusted ? .done : (openedProfile ? .active : .upcoming)) {
                Button {
                    FLHaptic.rigid()
                    toast = "Switch on FlowLens Root CA to finish"
                    store.openTrustSettings()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                        Text("Open Certificate Trust Settings")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(color: openedProfile ? FL.violet : FL.surfaceHigh))
                .foregroundStyle(openedProfile ? Color.white : FL.textTertiary)
                .disabled(!openedProfile)
            }

            Text("Your certificate never leaves this device. The helper server runs at 127.0.0.1:\(store.setupPort == 0 ? 8899 : store.setupPort) and keeps answering while you are in Safari or Settings.")
                .font(.system(size: 11.5))
                .foregroundStyle(FL.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .card(padding: 16, radius: 22)
    }

    private func certStep<Content: View>(_ number: Int, title: String, detail: String, state: CertStepState,
                                         @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            stepBadge(number, state: state)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(state == .upcoming ? FL.textSecondary : FL.text)
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(FL.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                content()
            }
            .padding(.bottom, number < 3 ? 18 : 0)
            .opacity(state == .upcoming ? 0.72 : 1)
        }
        .background(alignment: .topLeading) {
            if number < 3 {
                Rectangle()
                    .fill(state == .done ? FL.success.opacity(0.45) : FL.stroke)
                    .frame(width: 2)
                    .padding(.leading, 14)
                    .padding(.top, 34)
                    .padding(.bottom, 2)
            }
        }
        .animation(FLMotion.snappy, value: state)
    }

    @ViewBuilder
    private func stepBadge(_ number: Int, state: CertStepState) -> some View {
        ZStack {
            Circle()
                .fill(state == .done ? FL.success.opacity(0.2) : (state == .active ? FL.accent.opacity(0.18) : FL.surfaceHigh))
                .frame(width: 30, height: 30)
            if state == .done {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(FL.success)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Text("\(number)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(state == .active ? FL.accent : FL.textTertiary)
            }
            if state == .active {
                Circle().strokeBorder(FL.accent.opacity(0.55), lineWidth: 1.5).frame(width: 30, height: 30)
            }
        }
    }

    private func miniAction(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(FL.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(FL.surfaceHigh))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(FL.stroke, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
    }

    // MARK: - Live trust check

    private var liveCheckCard: some View {
        HStack(spacing: 12) {
            ZStack {
                if store.caTrusted {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(FL.success)
                } else {
                    LiveDot(color: FL.accent, active: true)
                        .padding(.leading, 4)
                }
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(store.caTrusted ? "Trusted — verified on this device" : "Watching for trust automatically")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(FL.text)
                Text(store.caTrusted
                     ? "FlowLens tests the certificate against iOS's real SSL trust evaluation."
                     : "Flip the switch in Settings and come back — this turns green on its own.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(FL.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button {
                manualCheck()
            } label: {
                if checking { ProgressView().tint(FL.accent).frame(width: 22) }
                else { Text("Verify").font(.system(size: 12.5, weight: .bold)).foregroundStyle(FL.accent) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(FL.accentSoft))
            .disabled(checking)
        }
        .card(padding: 13, radius: 18)
    }

    // MARK: - Success

    private var successCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconTile(icon: "checkmark.shield.fill", color: FL.success, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You're set up").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                    Text("Profile installed · SSL trust enabled · HTTPS decryption ready")
                        .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider().background(FL.stroke)
            Text(store.proxyRunning
                 ? "Proxy is listening on \(store.primaryIP):\(store.settings.port). Open the app you want to inspect — its traffic shows up in the Traffic tab."
                 : "Start the capture orb in Traffic, point Wi-Fi at the proxy, then open the app you want to inspect.")
                .font(.system(size: 12.5))
                .foregroundStyle(FL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if !store.proxyRunning {
                    Button {
                        FLHaptic.rigid()
                        withAnimation(FLMotion.bouncy) { store.startProxy() }
                        toast = store.proxyRunning ? "Proxy started on port \(store.settings.port)" : (store.proxyError ?? "Could not start proxy")
                    } label: { Label("Start proxy", systemImage: "bolt.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                Button {
                    shareURL = CertificateAuthority.shared.caCertificateURL
                } label: { Label("Export .cer", systemImage: "square.and.arrow.up") }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .card(padding: 16, radius: 22)
    }

    // MARK: - Troubleshooting

    private var troubleCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                FLHaptic.tap()
                withAnimation(FLMotion.snappy) { showTrouble.toggle() }
            } label: {
                HStack(spacing: 10) {
                    IconTile(icon: "lifepreserver.fill", color: FL.warning, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Profile not appearing?").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                        Text("Fixes for every iOS quirk").font(.system(size: 11.5)).foregroundStyle(FL.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(FL.textTertiary)
                        .rotationEffect(.degrees(showTrouble ? 180 : 0))
                }
            }
            .buttonStyle(.plain)

            if showTrouble {
                VStack(alignment: .leading, spacing: 12) {
                    Divider().background(FL.stroke).padding(.vertical, 10)
                    tip("Tap Install certificate profile and allow the download: a browser opens inside FlowLens and iOS asks “This website is trying to download a configuration profile” — tap Allow.")
                    tip("If the profile prompt never appears, tap “Safari app” (or “Setup page”) to retry in the system Safari. Chrome is not supported — only Safari can hand a .mobileconfig to the installer.")
                    tip("Nothing downloaded? Open the Setup page (127.0.0.1:\(store.setupPort == 0 ? 8899 : store.setupPort)) and tap the big Install button there.")
                    tip("Alternative path: tap Save to Files above, open the Files app, tap FlowLens.mobileconfig and choose Install.")
                    tip("The SSL toggle only shows up in Certificate Trust Settings after the profile is installed. Install first, then flip FlowLens Root CA on.")
                    tip("Already flipped the switch but Verify says not trusted? Go back one screen and re-enter Certificate Trust Settings, then tap Verify here.")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .card(padding: 14, radius: 20)
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(FL.accent)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(FL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Advanced

    private var advancedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                FLHaptic.tap()
                withAnimation(FLMotion.snappy) { showAdvanced.toggle() }
            } label: {
                HStack(spacing: 10) {
                    IconTile(icon: "terminal.fill", color: FL.violet, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Advanced").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                        Text("Fingerprint, PEM, regenerate").font(.system(size: 11.5)).foregroundStyle(FL.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(FL.textTertiary)
                        .rotationEffect(.degrees(showAdvanced ? 180 : 0))
                }
            }
            .buttonStyle(.plain)

            if showAdvanced {
                VStack(alignment: .leading, spacing: 12) {
                    Divider().background(FL.stroke).padding(.vertical, 10)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SHA-256 fingerprint").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(FL.textTertiary)
                        Text(fingerprint)
                            .font(FL.mono(11.5, weight: .medium))
                            .foregroundStyle(FL.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FL.surfaceHigh))

                    HStack(spacing: 8) {
                        Button { shareURL = CertificateAuthority.shared.caCertificateURL }
                        label: { Label("Share .cer", systemImage: "square.and.arrow.up") }
                            .buttonStyle(SecondaryButtonStyle())
                        Button {
                            UIPasteboard.general.string = CertificateAuthority.shared.rootPEM
                            toast = "Root CA PEM copied"
                        } label: { Label("Copy PEM", systemImage: "doc.on.clipboard") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    Button { showRegenerate = true } label: {
                        Label("Regenerate root CA", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Text("Regenerating creates a brand-new authority. Any device that trusted the old certificate has to install the new profile before HTTPS decryption works again.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(FL.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .card(padding: 14, radius: 20)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("Helper server · 127.0.0.1:\(store.setupPort == 0 ? 8899 : store.setupPort)\(lanURL.map { " · " + $0 } ?? "")")
                .font(FL.mono(11))
                .foregroundStyle(FL.textTertiary)
            Text("The CA private key is generated on this device and stored in the iOS Keychain. Nothing is uploaded anywhere.")
                .font(.system(size: 11))
                .foregroundStyle(FL.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
    }

    // MARK: - Actions

    private func downloadProfile() {
        FLHaptic.rigid()
        if store.installRootProfile() {
            openedProfile = true
            toast = "Tap Allow to download the profile"
        } else {
            toast = "Helper server unavailable — try Setup page"
        }
    }

    private func manualCheck() {
        checking = true
        FLHaptic.tap()
        store.refreshTrust()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            checking = false
            if store.caTrusted {
                toast = "Trusted — HTTPS decryption is ready"
            } else {
                toast = "Not trusted yet — finish the install steps in Settings"
                FLHaptic.warning()
            }
        }
    }

    private func regenerate() {
        CertificateAuthority.shared.regenerate()
        CertificateAuthority.shared.ensureFiles()
        store.caTrusted = false
        store.trustChecked = false
        openedProfile = false
        celebrate = false
        toast = "New CA generated — install the profile again"
    }

    private var fingerprint: String {
        let der = CertificateAuthority.shared.rootDER
        guard !der.isEmpty else { return "—" }
        let digest = SHA256.hash(data: der)
        return digest.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}

// MARK: - Pieces

private enum CertStepState {
    case done, active, upcoming
}

/// Animated trust ring shown at the top of the certificate screen.
private struct CertTrustRing: View {
    let trusted: Bool
    let spin: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [(trusted ? FL.teal : FL.accent).opacity(0.30), .clear],
                                     center: .center, startRadius: 24, endRadius: 120))
            Circle()
                .stroke(FL.stroke.opacity(0.75), lineWidth: 11)
                .padding(16)

            if trusted {
                Circle()
                    .trim(from: 0, to: 1)
                    .stroke(AngularGradient(colors: [FL.teal, FL.cyan, FL.accent, FL.teal], center: .center),
                            style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(16)
                    .shadow(color: FL.teal.opacity(0.55), radius: 10)
            } else {
                Circle()
                    .trim(from: 0, to: 0.24)
                    .stroke(AngularGradient(colors: [FL.accent, FL.cyan, FL.accent], center: .center),
                            style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .padding(16)
                    .shadow(color: FL.accent.opacity(0.5), radius: 8)
            }

            Circle()
                .fill(FL.surfaceHigh)
                .frame(width: 102, height: 102)
                .overlay(Circle().strokeBorder(trusted ? FL.teal.opacity(0.45) : FL.accent.opacity(0.28), lineWidth: 1.5))
                .shadow(color: (trusted ? FL.teal : FL.accent).opacity(0.25), radius: 14, y: 4)

            Image(systemName: trusted ? "checkmark.shield.fill" : "lock.shield.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(trusted
                                 ? AnyShapeStyle(LinearGradient(colors: [FL.teal, FL.cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                                 : AnyShapeStyle(FL.accent))
                .scaleEffect(trusted ? 1.06 : 1)
                .animation(.spring(response: 0.45, dampingFraction: 0.55), value: trusted)
        }
    }
}

/// Small one-shot particle burst shown when the certificate becomes trusted.
private struct ConfettiBurst: View {
    @State private var burst = false
    private let colors: [Color] = [FL.teal, FL.cyan, FL.accent, FL.violet, FL.warning]
    private let count = 16

    var body: some View {
        ZStack {
            ForEach(0..<count, id: \.self) { i in
                let angle = Double(i) / Double(count) * .pi * 2
                let distance = i % 2 == 0 ? 92.0 : 66.0
                Circle()
                    .fill(colors[i % colors.count])
                    .frame(width: i % 3 == 0 ? 6 : 8, height: i % 3 == 0 ? 6 : 8)
                    .offset(x: burst ? CGFloat(cos(angle)) * distance : 0,
                            y: burst ? CGFloat(sin(angle)) * distance : 0)
                    .opacity(burst ? 0 : 1)
                    .scaleEffect(burst ? 0.4 : 1)
                    .animation(.easeOut(duration: 0.85).delay(Double(i) * 0.012), value: burst)
            }
        }
        .onAppear { burst = true }
        .allowsHitTesting(false)
    }
}
