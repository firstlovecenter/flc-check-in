#if canImport(SwiftUI)
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var networkMonitor: NetworkMonitor

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if networkMonitor.isOffline {
                    OfflineBannerView()
                }
                Group {
                    if appState.isRestoringSession {
                        SplashView()
                    } else if appState.currentUser != nil {
                        MainTabView()
                            .offersBiometricSetup()
                    } else {
                        LoginView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = appState.toast {
                ToastOverlay(toast: toast)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.toast)
        .task {
            await appState.restoreSession()
        }
    }
}

struct SplashView: View {
    var body: some View {
        ZStack {
            HineniTheme.brandPink.ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.white.opacity(0.18))
                        .frame(width: 84, height: 84)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.white)
                }
                Text("Hineni")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(.white)
                Text("FLC Check-In")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                ProgressView()
                    .tint(.white)
                    .padding(.top, 12)
            }
        }
    }
}
#endif
