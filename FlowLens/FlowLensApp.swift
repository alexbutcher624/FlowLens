import SwiftUI
import UIKit

@main
struct FlowLensApp: App {
    @StateObject private var store = AppStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(nil)
                .onAppear {
                    if store.settings.autoStartProxy && !store.proxyRunning {
                        store.startProxy()
                    }
                }
        }
    }
}
