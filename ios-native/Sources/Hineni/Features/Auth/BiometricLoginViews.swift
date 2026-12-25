#if canImport(LocalAuthentication) && canImport(UIKit)
import HineniCore
import AppLanguage
import SwiftUI

extension View {
    /// Locks the app after time away and offers Face ID or Touch ID after a password sign-in.
    public func biometricLogin(
        signIn: @escaping (String, String) async throws -> Void, signOut: @escaping () -> Void
    ) -> some View {
        modifier(BiometricLoginModifier(signIn: signIn, signOut: signOut))
    }
}

private struct BiometricLoginModifier: ViewModifier {
    let signIn: (String, String) async throws -> Void
    let signOut: () -> Void
    @ObservedObject private var login = BiometricLogin.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear {
                login.signIn = signIn
                login.signOut = signOut
            }
            .onChange(of: scenePhase) { login.scenePhaseChanged($0) }
            .sheet(isPresented: Binding(get: { login.offer != nil }, set: { if !$0 { login.declineOffer() } })) {
                BiometricLoginOffer(login: login)
            }
    }
}

struct BiometricLockView: View {
    @ObservedObject var login: BiometricLogin
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image("FirstLoveLogo", bundle: .module)
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            Text(tr("Locked"))
                .font(.title2.weight(.bold))
                .foregroundStyle(HineniTheme.foreground)
            if let errorMessage { BannerAlert(kind: .error, message: errorMessage) }
            Spacer()
            HineniPrimaryButton(title: "Unlock with \(BiometricLogin.name)", systemImage: BiometricLogin.symbol) {
                Task { await unlock() }
            }
            Button(tr("Use password instead")) { login.signOut() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HineniTheme.brandPink)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HineniTheme.background.ignoresSafeArea())
        .task { await unlock() }
    }

    private func unlock() async {
        errorMessage = nil
        if case .failed(let message) = await login.unlock() { errorMessage = message }
    }
}

/// On the sign-in screen, once turned on. Asks by itself when the screen opens.
public struct BiometricLoginButton: View {
    @ObservedObject private var login = BiometricLogin.shared
    private let onError: (String?) -> Void
    @State private var isWorking = false

    public init(onError: @escaping (String?) -> Void) {
        self.onError = onError
    }

    public var body: some View {
        Group {
            if login.isOn {
                HineniSecondaryButton(title: "Sign in with \(BiometricLogin.name)", systemImage: BiometricLogin.symbol) {
                    Task { await unlock() }
                }
                .disabled(isWorking)
                .task { if login.promptsOnLogin { await unlock() } }
            }
        }
    }

    private func unlock() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        onError(nil)
        if case .failed(let message) = await login.unlock() { onError(message) }
    }
}

private struct BiometricLoginOffer: View {
    @ObservedObject var login: BiometricLogin
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: BiometricLogin.symbol)
                    .font(.system(size: 48))
                    .foregroundStyle(HineniTheme.brandPink)
                    .padding(.top, 28)
                Text(tr("Sign in with \(BiometricLogin.name)?"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HineniTheme.foreground)
                Text(tr("Open the app with \(BiometricLogin.name) instead of typing your password. Anyone whose face or finger is saved on this phone could open it."))
                    .font(.subheadline)
                    .foregroundStyle(HineniTheme.mutedForeground)
                    .multilineTextAlignment(.center)
                if let errorMessage { BannerAlert(kind: .error, message: errorMessage) }
                HineniPrimaryButton(title: "Turn On", systemImage: BiometricLogin.symbol, isLoading: isWorking) {
                    Task { await turnOn() }
                }
                HineniSecondaryButton(title: "Not Now") { login.declineOffer() }
            }
            .padding(24)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    private func turnOn() async {
        guard !isWorking, let offer = login.offer else { return }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        if case .failed(let message) = await login.turnOn(offer) { errorMessage = message }
    }
}

/// The switch in Profile Setup. Turning it on asks for the password once.
struct BiometricLoginRow: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var login = BiometricLogin.shared
    @State private var isAsking = false
    @State private var password = ""
    @State private var errorMessage: String?

    var body: some View {
        if login.isOn || BiometricLogin.isAvailable {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(get: { login.isOn }, set: { $0 ? ask() : login.turnOff() })) {
                    Label(tr("Sign in with \(BiometricLogin.name)"), systemImage: BiometricLogin.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HineniTheme.foreground)
                }
                .tint(HineniTheme.brandPink)
                if let errorMessage { BannerAlert(kind: .error, message: errorMessage) }
            }
            .alert(tr("Enter your password"), isPresented: $isAsking) {
                SecureField(tr("Password"), text: $password)
                Button(tr("Turn On")) { Task { await turnOn() } }
                Button(tr("Cancel"), role: .cancel) { password = "" }
            }
        }
    }

    private func ask() {
        errorMessage = nil
        isAsking = true
    }

    private func turnOn() async {
        guard let email = appState.currentUser?.email, !password.isEmpty else { return }
        let typed = password
        password = ""
        do {
            _ = try await AuthService.shared.login(email: email, password: typed)
        } catch {
            errorMessage = error.userMessage
            return
        }
        if case .failed(let message) = await login.turnOn(.init(email: email, password: typed)) { errorMessage = message }
    }
}
#endif
