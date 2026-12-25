#if canImport(SwiftUI)
import AppLanguage
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @ObservedObject private var login = BiometricLogin.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if networkMonitor.isOffline {
                    OfflineBannerView()
                }
                Group {
                    if appState.isRestoringSession || login.isLockedAtLaunch {
                        SplashView()
                    } else if appState.currentUser != nil {
                        MainTabView()
                            .offersFaceSetup()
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
        .biometricLogin(signIn: { try await appState.signIn(email: $0, password: $1) }, signOut: { appState.signOut() })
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
                Text(tr("Hineni"))
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(.white)
                Text(tr("FLC Check-In"))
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
