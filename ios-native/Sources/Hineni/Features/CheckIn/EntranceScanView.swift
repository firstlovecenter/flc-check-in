#if canImport(UIKit) && canImport(WebKit)
import HineniCore
import AppLanguage
import SwiftUI
import UIKit

/// Runs on the event creator's device: people are checked in by face. The server refuses anyone else.
struct EntranceScanView: View {
    @EnvironmentObject private var locationService: LocationService
    let event: CheckinEventRow

    var body: some View {
        VStack(spacing: 16) {
            Text(tr("Leave this screen open at the entrance, or hold it up to each person. They only need to look at the camera."))
                .font(.subheadline)
                .foregroundStyle(HineniTheme.mutedForeground)
                .multilineTextAlignment(.center)
            FaceScanView(mode: .check, repeats: true) { await checkIn($0) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HineniTheme.background.ignoresSafeArea())
        .navigationTitle(tr(event.name))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            locationService.startUpdating()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func checkIn(_ scan: FaceScan) async -> ScanReply {
        let position: LatLng
        do {
            position = try await locationService.getCurrentPosition()
        } catch {
            return ScanReply(ok: false, message: error.userMessage)
        }
        let (result, name) = await SupabaseClient.shared.entranceFaceCheckIn(
            eventId: event.id, scan: scan, position: position, fingerprint: DeviceFingerprint.getFingerprint())
        guard result.ok else {
            Haptics.error()
            return ScanReply(ok: false, message: result.reason == "face_no_match"
                ? "Not recognised. Try again, or use another way to check in" : CheckInView.message(for: result))
        }
        Haptics.success()
        let person = name ?? "friend"
        return ScanReply(ok: true, message: result.reason == "already_checked_in" ? "\(person) is already checked in" : "Welcome, \(person)")
    }
}
#endif
