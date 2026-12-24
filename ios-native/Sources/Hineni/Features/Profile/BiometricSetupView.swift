#if canImport(SwiftUI) && canImport(LocalAuthentication)
import SwiftUI
import HineniCore

/// Optional setup of biometric check-in, offered after sign-in and from the profile.
@MainActor
enum BiometricEnrolment {
    enum Outcome {
        case done
        case cancelled
        case failed(String)
    }

    /// Nil when this phone has no Face ID or Touch ID, or the server can't say.
    static func status() async -> BiometricStatus? {
        guard BiometricKey.isAvailable else { return nil }
        return await SupabaseClient.shared.biometricStatus(fingerprint: DeviceFingerprint.getFingerprint())
    }

    /// Right after sign-in the connection or session may not be ready, so a missing answer is retried.
    static func statusAfterSignIn() async -> BiometricStatus? {
        guard BiometricKey.isAvailable else { return nil }
        for wait in [0, 2, 5, 15] {
            try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
            if Task.isCancelled { return nil }
            if let status = await status() { return status }
        }
        return nil
    }

    static func enrol(_ user: AppUser) async -> Outcome {
        let fingerprint = DeviceFingerprint.getFingerprint()
        let memberId = user.graphMemberId ?? user.userId
        let challenge = await SupabaseClient.shared.biometricChallenge(eventId: nil, fingerprint: fingerprint)
        guard let nonce = challenge.nonce else { return .failed(message(challenge.result.reason)) }
        let text = BiometricProof.enrolmentMessage(nonce: nonce, memberId: memberId, fingerprint: fingerprint)
        switch await BiometricKey.sign(Data(text.utf8), reason: "Set up biometric check-in") {
        case .cancelled:
            return .cancelled
        case .failed(let message):
            return .failed(message)
        case .signed(let publicKey, let signature):
            let result = await SupabaseClient.shared.enrolBiometric(
                memberId: memberId, fingerprint: fingerprint, nonce: nonce, publicKey: publicKey, signature: signature)
            return result.ok ? .done : .failed(message(result.reason))
        }
    }

    private static func message(_ reason: String?) -> String {
        switch reason {
        case "biometric_other_member": return "This phone is already set up for another member."
        case "biometric_expired": return "That took too long to confirm. Please try again."
        case "biometric_failed": return "Your face or fingerprint could not be verified. Please try again."
        case "identity_required", "identity_mismatch": return "We couldn't confirm your sign-in. Log out, sign in again and retry."
        default: return "Biometric check-in could not be set up. Check your connection and try again."
        }
    }
}

extension View {
    /// Offers biometric check-in as soon as someone signs in on a phone that isn't set up yet.
    func offersBiometricSetup() -> some View { modifier(BiometricSetupPrompt()) }
}

private struct BiometricSetupPrompt: ViewModifier {
    @EnvironmentObject private var appState: AppState
    @State private var offer: BiometricStatus?

    func body(content: Content) -> some View {
        content
            .task(id: appState.currentUser?.userId) {
                offer = nil
                guard let user = appState.currentUser, KeychainStore.get(KeychainKeys.biometricSetupSkipped) != user.userId,
                      let status = await BiometricEnrolment.statusAfterSignIn(), !Task.isCancelled else { return }
                if !status.registered && !status.otherMember { offer = status }
            }
            .sheet(item: $offer) { status in
                BiometricSetupSheet(status: status, dismissTitle: "Not Now") { finished in
                    // "Not now" lasts until the person signs out.
                    if !finished { KeychainStore.set(appState.currentUser?.userId, for: KeychainKeys.biometricSetupSkipped) }
                    offer = nil
                }
            }
    }
}

/// Row in the profile's Profile Setup card. Always there, and says why when it can't be used.
struct BiometricSetupRow: View {
    @State private var status: BiometricStatus?
    @State private var isChecking = true
    @State private var showSetup = false

    private var canSetUp: Bool { status.map { !$0.registered && !$0.otherMember } ?? false }
    private var canRetry: Bool { BiometricKey.isAvailable && status == nil && !isChecking }

    private var subtitle: String {
        guard BiometricKey.isAvailable else { return "Turn on \(BiometricKey.name) for this app in Settings first" }
        guard let status else { return isChecking ? "Checking…" : "Couldn't check this phone. Tap to try again" }
        if status.registered { return "Set up on this phone" }
        return status.otherMember ? "This phone is set up for another member" : "Not set up. Tap to use \(BiometricKey.name)"
    }

    var body: some View {
        Button {
            if canSetUp { showSetup = true } else { Task { await load() } }
        } label: {
            PoimenActionRowLabel(
                title: "Biometric Check-In", subtitle: subtitle, systemImage: BiometricKey.symbol, showChevron: canSetUp)
        }
        .buttonStyle(.plain)
        .disabled(!canSetUp && !canRetry)
        .sheet(isPresented: $showSetup) {
            if let status {
                BiometricSetupSheet(status: status, dismissTitle: "Cancel") { finished in
                    showSetup = false
                    if finished { self.status = BiometricStatus(registered: true, otherPhone: false, otherMember: false) }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isChecking = true
        status = await BiometricEnrolment.status()
        isChecking = false
    }
}

private struct BiometricSetupSheet: View {
    @EnvironmentObject private var appState: AppState
    let status: BiometricStatus
    let dismissTitle: String
    /// True once the phone is set up, false when the person chose not to.
    let onClose: (Bool) -> Void

    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: BiometricKey.symbol)
                    .font(.system(size: 48))
                    .foregroundStyle(HineniTheme.brandPink)
                    .padding(.top, 28)
                Text("Set up biometric check-in")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HineniTheme.foreground)
                Text("Check in with \(BiometricKey.name) at events that allow it. Your face or fingerprint never leaves your phone.")
                    .font(.subheadline)
                    .foregroundStyle(HineniTheme.mutedForeground)
                    .multilineTextAlignment(.center)
                if status.otherPhone {
                    BannerAlert(kind: .info, title: "New Phone", message: "This will replace the phone you set up before.")
                }
                if let errorMessage {
                    BannerAlert(kind: .error, title: "Not Set Up", message: errorMessage)
                }
                HineniPrimaryButton(title: "Set Up \(BiometricKey.name)", systemImage: BiometricKey.symbol, isLoading: isWorking) {
                    Task { await setUp() }
                }
                HineniSecondaryButton(title: dismissTitle) { onClose(false) }
            }
            .padding(24)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private func setUp() async {
        guard !isWorking, let user = appState.currentUser else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        switch await BiometricEnrolment.enrol(user) {
        case .done:
            Haptics.success()
            appState.showToast("Biometric check-in is set up", kind: .success)
            onClose(true)
        case .cancelled:
            break
        case .failed(let message):
            errorMessage = message
        }
    }
}

/// Shown at check-in when this phone isn't set up yet, since the same scan sets it up.
struct BiometricFirstUseNote: View {
    @State private var isNew = false

    var body: some View {
        Group {
            if isNew {
                BannerAlert(kind: .info, title: "First Time on This Phone", message: "Checking in now also sets up biometric check-in on this phone.")
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task {
            if let status = await BiometricEnrolment.status() { isNew = !status.registered && !status.otherMember }
        }
    }
}
#endif
