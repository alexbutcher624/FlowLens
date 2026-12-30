import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case traffic, tools, compose, insights, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .traffic: return "Traffic"
        case .tools: return "Tools"
        case .compose: return "Compose"
        case .insights: return "Insights"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .traffic: return "waveform.path.ecg"
        case .tools: return "wrench.and.screwdriver.fill"
        case .compose: return "paperplane.fill"
        case .insights: return "chart.bar.xaxis"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .traffic
    @State private var locked = false
    @State private var authChecked = false
    @AppStorage("fl.onboarded.v29") private var onboarded = false
    @State private var showOnboarding = false

    var body: some View {
        ZStack {
            if hSize == .regular {
                NavigationSplitView {
                    sidebar
                } detail: {
                    detail(for: tab)
                }
                .tint(FL.accent)
            } else {
                TabView(selection: $tab) {
                    TrafficView().tabItem { Label(AppTab.traffic.title, systemImage: AppTab.traffic.icon) }.tag(AppTab.traffic)
                    ToolsView().tabItem { Label(AppTab.tools.title, systemImage: AppTab.tools.icon) }.tag(AppTab.tools)
                    ComposeView().tabItem { Label(AppTab.compose.title, systemImage: AppTab.compose.icon) }.tag(AppTab.compose)
                    InsightsView().tabItem { Label(AppTab.insights.title, systemImage: AppTab.insights.icon) }.tag(AppTab.insights)
                    SettingsView().tabItem { Label(AppTab.settings.title, systemImage: AppTab.settings.icon) }.tag(AppTab.settings)
                }
                .tint(FL.accent)
            }
        }
        .overlay {
            if store.pendingBreakpoint != nil {
                InterceptView()
            }
        }
        .overlay {
            if locked {
                LockScreenView { locked = false }
            }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                showOnboarding = false
                onboarded = true
            }
            .environmentObject(store)
        }
        .onAppear {
            if !authChecked {
                authChecked = true
                if store.settings.lockEnabled {
                    locked = true
                }
                if !onboarded && !store.settings.lockEnabled {
                    showOnboarding = true
                }
                store.refreshTrust()
                _ = store.startSetupServer()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background && store.settings.lockEnabled && store.pendingBreakpoint == nil {
                locked = true
            }
            if phase == .active {
                store.refreshTrust()
            }
        }
    }

    private var sidebar: some View {
        List {
            Section("FlowLens") {
                ForEach(AppTab.allCases) { item in
                    Button {
                        tab = item
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon).foregroundStyle(tab == item ? FL.accent : FL.textSecondary).frame(width: 24)
                            Text(item.title).font(.system(size: 15, weight: tab == item ? .semibold : .regular)).foregroundStyle(FL.text)
                            Spacer()
                            if item == .traffic && store.proxyRunning {
                                Circle().fill(FL.success).frame(width: 8, height: 8)
                            }
                        }
                    }
                    .listRowBackground(tab == item ? FL.accentSoft : Color.clear)
                }
            }
        }
        .listStyle(.sidebar)
        .background(FL.bg)
    }

    @ViewBuilder
    private func detail(for tab: AppTab) -> some View {
        switch tab {
        case .traffic: TrafficView()
        case .tools: ToolsView()
        case .compose: ComposeView()
        case .insights: InsightsView()
        case .settings: SettingsView()
        }
    }
}

struct LockScreenView: View {
    var onUnlock: () -> Void
    @State private var message: String = "Unlock FlowLens to view captured traffic"

    var body: some View {
        ZStack {
            FL.heroGradient.ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(FL.accent.opacity(0.18)).frame(width: 108, height: 108)
                    Image(systemName: "lock.shield.fill").font(.system(size: 44, weight: .semibold)).foregroundStyle(FL.accent)
                }
                Text("FlowLens is locked").font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text(message).font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.65)).multilineTextAlignment(.center)
                Button {
                    Task { await unlock() }
                } label: {
                    Label("Unlock with Face ID", systemImage: "faceid").font(.system(size: 15, weight: .semibold))
                }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 240)
                .padding(.top, 6)
            }
            .padding(32)
        }
        .task { await unlock() }
    }

    private func unlock() async {
        let ok = await BiometricAuth.authenticate(reason: "Unlock FlowLens")
        if ok { onUnlock() } else { message = "Authentication failed — tap Unlock to try again" }
    }
}
