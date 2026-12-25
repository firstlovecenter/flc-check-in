#if canImport(SwiftUI)
import AppLanguage
import SwiftUI

@main
struct HineniApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var locationService = LocationService()
    @StateObject private var networkMonitor = NetworkMonitor()
    @ObservedObject private var languages = LanguageSettings.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(languages.language)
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
