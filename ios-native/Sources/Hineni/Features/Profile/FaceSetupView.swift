#if canImport(UIKit) && canImport(WebKit)
import HineniCore
import AppLanguage
import SwiftUI

extension View {
    /// Offers face check-in as soon as someone signs in without a saved face.
    func offersFaceSetup() -> some View { modifier(FaceSetupPrompt()) }
}

/// Keeps the set-up question from opening on top of a check-in, or after the face was saved elsewhere.
@MainActor
final class FaceSetupState: ObservableObject {
    static let shared = FaceSetupState()
    @Published var isCheckingIn = false
    @Published var hasJustSaved = false
}

private struct FaceSetupPrompt: ViewModifier {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var setup = FaceSetupState.shared
    @ObservedObject private var login = BiometricLogin.shared
    @State private var isNeeded = false
    @State private var isShown = false

    /// One question at a time after sign-in.
    private var isTurn: Bool { isNeeded && login.offer == nil && !login.isLocked && !setup.isCheckingIn && !setup.hasJustSaved }

    func body(content: Content) -> some View {
        content
            .task(id: appState.currentUser?.userId) {
                isNeeded = false
                setup.hasJustSaved = false
                guard let user = appState.currentUser, KeychainStore.get(KeychainKeys.faceSetupSkipped) != user.userId else { return }
                // Right after sign-in the connection or session may not be ready, so a missing answer is retried.
                for wait in [0, 2, 5, 15] {
                    try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                    if Task.isCancelled { return }
                    guard let saved = await SupabaseClient.shared.isFaceSetUp() else { continue }
                    if !Task.isCancelled { isNeeded = !saved }
                    return
                }
            }
            .task(id: isTurn) {
                guard isTurn else { return }
                try? await Task.sleep(nanoseconds: 800_000_000) // Lets another sheet finish closing.
                if !Task.isCancelled { isShown = true }
            }
            .sheet(isPresented: $isShown) {
                FaceSetupSheet(dismissTitle: "Not Now") { finished in
                    // "Not now" lasts until the person signs out.
                    if !finished { KeychainStore.set(appState.currentUser?.userId, for: KeychainKeys.faceSetupSkipped) }
                    isNeeded = false
                    isShown = false
                }
            }
    }
}

/// Row in the profile's Profile Setup card.
struct FaceSetupRow: View {
    @State private var isSaved: Bool?
    @State private var isChecking = true
    @State private var showSheet = false

    private var subtitle: String {
        if isChecking { return "Checking…" }
        guard let isSaved else { return "Couldn't check your setup. Tap to try again" }
        return isSaved ? "Your face is set up. Only an admin can clear it" : "Check in to events with your face"
    }

    var body: some View {
        Button {
            if isSaved == nil { Task { await load() } } else { showSheet = true }
        } label: {
            PoimenActionRowLabel(title: "Face check-in", subtitle: subtitle, systemImage: "person.crop.square", showChevron: isSaved == false)
        }
        .buttonStyle(.plain)
        .disabled(isChecking || isSaved == true)
        .sheet(isPresented: $showSheet) {
            FaceSetupSheet(dismissTitle: "Cancel") { finished in
                showSheet = false
                if finished { isSaved = true }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isChecking = true
        isSaved = await SupabaseClient.shared.isFaceSetUp()
        isChecking = false
    }
}

private struct FaceSetupSheet: View {
    let dismissTitle: String
    /// True once the face is saved, false when the person chose not to.
    let onClose: (Bool) -> Void
    @State private var isScanning = false

    var body: some View {
        FaceSheet(title: "Set up face check-in") {
            if isScanning {
                FaceEnrolment { onClose(true) }
            } else {
                FaceConsent { isScanning = true }
            }
            HineniSecondaryButton(title: dismissTitle) { onClose(false) }
        }
    }
}

/// What is stored and why, before the camera opens.
struct FaceConsent: View {
    let onAgree: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(tr("The camera scans your face and saves measurements of it, not a photo, to your church profile. They're used only to check you in to events."))
            Text(tr("This is optional. Once saved, only a church admin can clear it, so ask them if you want it removed. If you're under 18, ask a parent or guardian first."))
            HineniPrimaryButton(title: "I Agree, Scan My Face", systemImage: "person.crop.square", action: onAgree)
        }
        .font(.subheadline)
        .foregroundStyle(HineniTheme.mutedForeground)
        .multilineTextAlignment(.center)
    }
}

/// Only shown after `FaceConsent`.
struct FaceEnrolment: View {
    let onDone: () -> Void

    var body: some View {
        FaceScanView(mode: .enrol) { scan in
            let result = await SupabaseClient.shared.enrolFace(scan)
            guard result.ok else {
                Haptics.error()
                return ScanReply(ok: false, message: FaceScan.message(for: result.reason)
                    ?? "Your face could not be saved. Check your connection and try again.")
            }
            Haptics.success()
            FaceSetupState.shared.hasJustSaved = true
            onDone()
            return nil
        }
        .frame(height: FaceScanView.height)
    }
}

private struct FaceSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(tr(title))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HineniTheme.foreground)
                    .padding(.top, 12)
                content()
            }
            .padding(24)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .interactiveDismissDisabled()
    }
}
#endif
