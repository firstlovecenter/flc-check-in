#if canImport(UIKit) && canImport(WebKit)
import HineniCore
import SwiftUI

/// Checks in by face. Setting the face up here only saves it: checking in is a separate tap and scan.
struct FacePanel: View {
    let onScan: @MainActor (FaceScan) async -> ScanReply?
    @State private var isSaved: Bool?
    @State private var isChecking = true
    @State private var hasAgreed = false
    @State private var hasJustSetUp = false

    var body: some View {
        Group {
            if isChecking {
                ProgressView().tint(HineniTheme.brandPink)
            } else if hasJustSetUp {
                VStack(spacing: 14) {
                    BannerAlert(kind: .success, message: "Your face is saved. You're not checked in yet.")
                    HineniPrimaryButton(title: "Check In With My Face", systemImage: "person.crop.square") { hasJustSetUp = false }
                }
            } else if isSaved == true {
                FaceScanView(mode: .check, onScan: onScan).frame(height: FaceScanView.height)
            } else if isSaved == nil {
                VStack(spacing: 14) {
                    BannerAlert(kind: .error, message: "Couldn't check whether your face is set up. Check your connection and try again.")
                    HineniSecondaryButton(title: "Try Again", systemImage: "arrow.clockwise") { Task { await load() } }
                }
            } else if hasAgreed {
                FaceEnrolment {
                    hasJustSetUp = true
                    isSaved = true
                }
            } else {
                FaceConsent { hasAgreed = true }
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
#endif
