#if canImport(SwiftUI)
import SwiftUI

@main
struct HineniApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var locationService = LocationService()
    @StateObject private var networkMonitor = NetworkMonitor()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(locationService)
                .environmentObject(networkMonitor)
                .preferredColorScheme(appState.themePreference.colorScheme)
                .tint(HineniTheme.brandPink)
                .task {
                    await SelfTestRunner.runIfRequested()
                }
        }
    }
}
#endif
