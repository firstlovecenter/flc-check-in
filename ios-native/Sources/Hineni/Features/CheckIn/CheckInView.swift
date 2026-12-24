#if canImport(SwiftUI)
import SwiftUI
import HineniCore
#if canImport(UIKit)
import UIKit
#endif

struct CheckInView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locationService: LocationService

    let initialEvent: CheckinEventRow
    var onCheckedIn: (() -> Void)? = nil

    @State private var event: CheckinEventRow
    @State private var entry: EventEntryState?
    @State private var existingRecord: CheckinRecordRow?
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var selectedMethod: CheckInMethod = .QR
    @State private var pinCode = ""
    @State private var isSubmitting = false
    @State private var isConfirming = false
    @State private var errorMessage: String?
    @State private var hardErrorMessage: String?
    @State private var didCheckInRecord: CheckinRecordRow?
    @State private var showDashboard = false
    @State private var hasVerifiedFence = false

    init(event: CheckinEventRow, onCheckedIn: (() -> Void)? = nil) {
        self.initialEvent = event
        self.onCheckedIn = onCheckedIn
        self._event = State(initialValue: event)
    }

    private var availableMethods: [CheckInMethod] {
        let filtered = event.allowed_check_in_methods.filter { $0 != .MANUAL }
        return filtered.isEmpty ? [.QR, .PIN] : filtered
    }

    private var isInsideFence: Bool {
        guard let pos = locationService.currentPosition else { return false }
        return GeoMath.pointInGeofence(pos, event: event)
    }

    var body: some View {
        ActionErrorHost(errorMessage) {
            ScrollView {
                VStack(spacing: 16) {
                    if let hardErrorMessage {
                        HineniCard(padding: 22) {
                            VStack(spacing: 14) {
                                Image(systemName: "exclamationmark.octagon.fill")
                                    .font(.system(size: 40))
                                    .foregroundStyle(HineniTheme.absent)
                                Text("Cannot Check In on This Device")
                                    .font(.headline)
                                    .foregroundStyle(HineniTheme.foreground)
                                Text(hardErrorMessage)
                                    .font(.subheadline)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                                    .multilineTextAlignment(.center)
                                HineniSecondaryButton(title: "Sign Out", systemImage: "rectangle.portrait.and.arrow.right", foreground: HineniTheme.absent) {
                                    appState.signOut()
                                }
                            }
                        }
                    } else if isLoading {
                        HineniCard {
                            HStack(spacing: 12) {
                                ProgressView().tint(HineniTheme.brandPink)
                                Text("Preparing check-in…")
                                    .font(.subheadline)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if isConfirming && didCheckInRecord == nil {
                        HineniCard(padding: 28) {
                            VStack(spacing: 14) {
                                ProgressView()
                                    .scaleEffect(1.2)
                                    .tint(HineniTheme.brandPink)
                                Text("Confirming Check-In…")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(HineniTheme.foreground)
                                Text("Recording your attendance for \(event.name)")
                                    .font(.caption)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else if let record = didCheckInRecord ?? existingRecord {
                        CheckInSuccessView(
                            event: event,
                            record: record,
                            canViewDashboard: canViewDashboard
                        ) {
                            showDashboard = true
                        }
                    } else if let loadError {
                        HineniCard(padding: 22) {
                            VStack(spacing: 14) {
                                BannerAlert(kind: .error, title: "Unable to Verify Status", message: loadError)
                                HineniPrimaryButton(title: "Retry", systemImage: "arrow.clockwise") {
                                    Task { await loadOpenCheckIn() }
                                }
                            }
                        }
                    } else {
                        GeofenceGuardCard(event: event)

                        ScreenError(errorMessage, title: "Check-In Blocked")

                        if event.effectiveStatus() == .PAUSED {
                            BannerAlert(kind: .warning, title: "Event Paused", message: "An administrator has temporarily paused check-in for this event.")
                        } else if event.effectiveStatus() == .ENDED {
                            BannerAlert(kind: .error, title: "Event Ended", message: "Check-in is closed for this event.")
                        } else if let start = event.startsAtDate, Date() < start.addingTimeInterval(-3600) {
                            BannerAlert(
                                kind: .info,
                                title: "Check-In Not Open Yet",
                                message: "Opens 1 hour before start (\(HineniFormatting.formatShortTime(HineniDateParser.toISOString(start.addingTimeInterval(-3600)))))."
                            )
                        } else if isInsideFence || hasVerifiedFence {
                            methodTabsCard
                        }
                    }
                }
                .padding(16)
            }
            .background(HineniTheme.background.ignoresSafeArea())
            .keyboardDoneButton()
            .navigationTitle(event.name)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                locationService.startUpdating()
                await loadOpenCheckIn()
                if isInsideFence {
                    hasVerifiedFence = true
                }
            }
            .onChange(of: locationService.currentPosition) { pos in
                if let pos, GeoMath.pointInGeofence(pos, event: event) {
                    hasVerifiedFence = true
                }
            }
            .navigationDestination(isPresented: $showDashboard) {
                EventDashboardView(eventId: event.id, initialEvent: event)
            }
        }
    }

    private var canViewDashboard: Bool {
        guard let user = appState.currentUser, let entry else { return false }
        return EventCaps.capsForEntry(user: user, hat: appState.activeHat, entry: entry).canView
    }

    private var methodTabsCard: some View {
        HineniCard {
            VStack(spacing: 16) {
                if availableMethods.count > 1 {
                    TabPillGlide(items: availableMethods, selection: $selectedMethod) { method in
                        method.label
                    }
                }

                if selectedMethod == .QR {
                    VStack(spacing: 12) {
                        Text("Point your camera at the rotating QR code displayed at the venue.")
                            .font(.subheadline)
                            .foregroundStyle(HineniTheme.mutedForeground)
                            .multilineTextAlignment(.center)

                        QRScannerContainerView(isPaused: isSubmitting) { scanned in
                            Task { await submitQR(token: scanned) }
                        }
                        .frame(height: 290)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                } else if selectedMethod == .BIOMETRIC {
                    biometricPanel
                } else {
                    VStack(spacing: 16) {
                        RotatingPinDisplayCard(eventId: event.id)
                        PinEntryView(
                            pinCode: $pinCode,
                            isSubmitting: isSubmitting
                        ) {
                            Task { await submitPIN() }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var biometricPanel: some View {
        if BiometricKey.isAvailable {
            Text("Confirm it's you with \(BiometricKey.name). Your face or fingerprint never leaves your phone.")
                .font(.subheadline)
                .foregroundStyle(HineniTheme.mutedForeground)
                .multilineTextAlignment(.center)
            BiometricFirstUseNote()
            HineniPrimaryButton(
                title: "Check In with \(BiometricKey.name)",
                systemImage: BiometricKey.symbol,
                isLoading: isSubmitting
            ) {
                Task { await submitBiometric() }
            }
        } else {
            BannerAlert(
                kind: .warning,
                title: "Biometric Check-In Unavailable",
                message: "\(BiometricKey.name) isn't set up or allowed for this app. Turn it on in Settings, or use another check-in method."
            )
        }
    }

    private func loadOpenCheckIn() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        guard let user = appState.currentUser else { return }

        do {
            let res = try await SupabaseClient.shared.openCheckIn(
                eventId: initialEvent.id,
                memberIds: EventCaps.candidateMemberIds(user: user),
                email: user.email,
                hatLevel: appState.activeHat?.level.rawValue,
                hatId: appState.activeHat?.churchId
            )
            if let loaded = res.event {
                event = loaded
            }
            if let dto = res.entry {
                let hydratedDto = EventEntryStateDTO(
                    found: dto.found ?? res.found,
                    event_status: dto.event_status,
                    scope_level: dto.scope_level,
                    scope_church_id: dto.scope_church_id,
                    scope_church_name: dto.scope_church_name,
                    allowed_roles: dto.allowed_roles,
                    checkin_open: dto.checkin_open,
                    snapshot_member_id: dto.snapshot_member_id,
                    in_snapshot: dto.in_snapshot,
                    role_eligible: dto.role_eligible,
                    eligible_for_checkin: dto.eligible_for_checkin,
                    already_checked_in: dto.already_checked_in,
                    scope_relation: dto.scope_relation,
                    scope_relation_verified: dto.scope_relation_verified
                )
                entry = EventEntryState(dto: hydratedDto)
            }
            if let rec = res.record {
                existingRecord = rec
                onCheckedIn?()
            } else if res.entry?.already_checked_in == true {
                existingRecord = CheckinRecordRow(
                    id: "existing",
                    event_id: event.id,
                    member_id: res.entry?.snapshot_member_id ?? user.graphMemberId ?? user.userId,
                    checked_in_at: "",
                    method: .QR
                )
                onCheckedIn?()
            }
            if let firstMethod = availableMethods.first {
                selectedMethod = firstMethod
            }
        } catch {
            loadError = error.userMessage
        }
    }

    private func submitQR(token: String) async {
        guard !isSubmitting else { return }
        Haptics.lightTap()
        await performSubmit(method: .QR, qrToken: token.trimmingCharacters(in: .whitespacesAndNewlines), pin: nil)
    }

    private func submitPIN() async {
        guard !isSubmitting, pinCode.count == 6 else { return }
        await performSubmit(method: .PIN, qrToken: nil, pin: pinCode)
    }

    private func submitBiometric() async {
        guard !isSubmitting else { return }
        await performSubmit(method: .BIOMETRIC, qrToken: nil, pin: nil)
    }

    /// Nil when the person cancelled or it could not be confirmed; `errorMessage` then says why.
    private func confirmBiometric(memberId: String, position: LatLng, fingerprint: String) async -> BiometricProof? {
        let challenge = await SupabaseClient.shared.biometricChallenge(eventId: event.id, fingerprint: fingerprint)
        guard let nonce = challenge.nonce else {
            errorMessage = humanizeCheckInReason(challenge.result)
            return nil
        }
        var proof = BiometricProof(nonce: nonce, lat: position.lat, lng: position.lng)
        let message = proof.message(eventId: event.id, memberId: memberId, fingerprint: fingerprint)
        switch await BiometricKey.sign(Data(message.utf8), reason: "Check in to \(event.name)") {
        case .signed(let publicKey, let signature):
            proof.publicKey = publicKey
            proof.signature = signature
            return proof
        case .cancelled:
            return nil
        case .failed(let message):
            errorMessage = message
            return nil
        }
    }

    private func performSubmit(method: CheckInMethod, qrToken: String?, pin: String?) async {
        guard let user = appState.currentUser else { return }
        isSubmitting = true
        isConfirming = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            let pos: LatLng
            if let cached = locationService.currentPosition, GeoMath.pointInGeofence(cached, event: event) {
                pos = cached
            } else {
                pos = try await locationService.getCurrentPosition()
            }
            let fp = DeviceFingerprint.getFingerprint()
            let memberId = entry?.snapshotMemberId ?? user.graphMemberId ?? user.userId
            var proof: BiometricProof?
            if method == .BIOMETRIC {
                proof = await confirmBiometric(memberId: memberId, position: pos, fingerprint: fp)
                guard proof != nil else {
                    isConfirming = false
                    return
                }
            }
            let res = await SupabaseClient.shared.submitCheckIn(
                eventId: event.id,
                memberId: memberId,
                memberName: user.fullName,
                memberRole: user.level.rawValue,
                memberUnit: appState.activeHat?.name ?? user.unitName,
                method: method,
                lat: pos.lat,
                lng: pos.lng,
                fingerprint: fp,
                qrToken: qrToken,
                pinPlain: pin,
                biometric: proof
            )

            if res.ok {
                Haptics.success()
                didCheckInRecord = CheckinRecordRow(
                    id: res.recordId ?? UUID().uuidString,
                    event_id: event.id,
                    member_id: memberId,
                    member_name: user.fullName,
                    member_role: user.level.rawValue,
                    member_unit_name: appState.activeHat?.name ?? user.unitName,
                    checked_in_at: HineniDateParser.toISOString(Date()),
                    method: method,
                    geo_verified: true,
                    check_in_lat: pos.lat,
                    check_in_lng: pos.lng
                )
                onCheckedIn?()
            } else {
                Haptics.error()
                isConfirming = false
                let msg = humanizeCheckInReason(res)
                if res.reason == "device_already_used" {
                    hardErrorMessage = msg
                } else {
                    errorMessage = msg
                }
            }
        } catch {
            Haptics.error()
            isConfirming = false
            errorMessage = error.userMessage
        }
    }

    private func humanizeCheckInReason(_ res: SubmitCheckInResult) -> String {
        switch res.reason {
        case "outside_fence", "outside_geofence":
            return "Your GPS location is outside the event geofence. Move closer to the venue and refresh GPS."
        case "invalid_qr_token", "invalid_qr", "missing_qr_token":
            return "That QR code is invalid or expired. Scan the current rotating QR on screen."
        case "qr_expired":
            return "This QR code has expired. Scan the newly generated QR code."
        case "missing_pin":
            return "Enter the 6-digit PIN."
        case "wrong_pin", "invalid_pin":
            if let rem = res.attemptsRemaining {
                return "Incorrect PIN. \(rem) attempt(s) remaining before temporary lockout."
            }
            return "Incorrect PIN. Check the 6-digit code displayed at the venue."
        case "locked_out", "pin_locked":
            if let until = res.lockedUntil {
                return "Too many incorrect PIN attempts. Try again after \(HineniFormatting.formatShortTime(until)) or scan QR."
            }
            return "Too many incorrect PIN attempts. Please wait 15 minutes or scan the QR code instead."
        case "pin_not_set":
            return "No PIN is configured for this event. Use QR check-in instead."
        case "event_paused":
            return "Check-in is currently paused by an administrator."
        case "event_ended":
            return "This event has already ended."
        case "not_started", "outside_window":
            if let opensAt = res.opensAt {
                return "Check-in opens at \(HineniFormatting.formatShortTime(opensAt))."
            }
            return "Check-in is only open from 1 hour before the event starts until it ends."
        case "role_not_allowed", "not_eligible", "not_in_scope":
            return "Your current role/church is not listed in this event's eligible scope."
        case "method_not_allowed", "unsupported_method":
            return "This check-in method is not enabled for this event."
        case "event_not_active":
            let st = res.status?.lowercased() ?? "not active"
            return "This event is \(st) and not accepting check-ins."
        case "event_not_found":
            return "Event could not be found."
        case "device_already_used":
            if let by = res.claimedByName, !by.isEmpty {
                return "This device was already used to check in \(by) for this event."
            }
            return "This device has already been used to check in another leader for this event."
        case "biometric_expired", "biometric_required":
            return "That took too long to confirm. Please try again."
        case "biometric_failed":
            return "Your face or fingerprint could not be verified. Please try again."
        case "biometric_other_member":
            return "This phone is registered to another member for biometric check-in. Use your own phone or another check-in method."
        case "identity_required":
            return "We couldn't confirm your sign-in. Try again, or log out and sign in again."
        case "identity_mismatch":
            return "This check-in doesn't match your account. Log out, sign in again and retry."
        case "already_checked_in":
            return "You are already checked in to this event."
        case "server_error":
            return res.detail ?? res.error ?? "Server error while recording check-in."
        case "rpc_error", "db_error":
            return res.error ?? "Database error while recording check-in."
        default:
            return res.error ?? res.reason ?? "Unable to complete check-in. Please try again."
        }
    }
}

struct RotatingPinDisplayCard: View {
    @EnvironmentObject private var locationService: LocationService
    let eventId: String
    @State private var codes: EventDisplayCodes?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 6) {
                Text("VENUE ROTATING PIN")
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HineniTheme.mutedForeground)
                if let pin = codes?.rotatingPin(at: context.date) {
                    Text(pin)
                        .font(.system(size: 36, weight: .bold, design: .monospaced))
                        .kerning(5)
                        .foregroundStyle(HineniTheme.foreground)
                } else if codes?.ok == false {
                    Text("Read the PIN from the venue screen.")
                        .font(.subheadline)
                        .foregroundStyle(HineniTheme.mutedForeground)
                } else {
                    ProgressView().tint(HineniTheme.brandPink)
                        .padding(.vertical, 8)
                }
                Text("Refreshes in \(codes?.pinSecondsLeft(at: context.date) ?? 15)s")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(HineniTheme.mutedForeground)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 12)
            .background(HineniTheme.secondarySurface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .task {
            while !Task.isCancelled {
                let next = try? await SupabaseClient.shared.getEventDisplayCodes(
                    eventId: eventId,
                    position: locationService.currentPosition
                )
                // Codes already on screen stay until they run out.
                if let next { codes = next }
                try? await Task.sleep(nanoseconds: EventDisplayCodes.refetchDelay(afterFailure: next == nil))
            }
        }
    }
}

struct GeofenceGuardCard: View {
    @EnvironmentObject private var locationService: LocationService
    let event: CheckinEventRow

    private var inside: Bool {
        guard let pos = locationService.currentPosition else { return false }
        return GeoMath.pointInGeofence(pos, event: event)
    }

    private var distance: Double? {
        guard let pos = locationService.currentPosition else { return nil }
        return GeoMath.distanceToEventMeters(pos, event: event)
    }

    var body: some View {
        HineniCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: inside ? "location.fill" : "location.slash.fill")
                        .font(.title3)
                        .foregroundStyle(inside ? HineniTheme.present : HineniTheme.warning)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(inside ? "Inside Venue Geofence" : "Confirming Venue Location")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HineniTheme.foreground)
                        if let distance {
                            Text(inside ? "GPS verified (\(Int(distance))m from venue center)" : "\(HineniFormatting.formatDistance(distance)) — move inside the venue boundary")
                                .font(.caption)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        } else if locationService.isAcquiring {
                            Text("Acquiring GPS signal…")
                                .font(.caption)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        } else {
                            Text("Waiting for GPS coordinates")
                                .font(.caption)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                    }
                    Spacer()
                    Button {
                        Task { _ = try? await locationService.getCurrentPosition(forceRefresh: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }

                if locationService.authState == .denied {
                    #if canImport(UIKit)
                    Button("Open iOS Location Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HineniTheme.brandPink)
                    #endif
                }
            }
        }
    }
}

struct PinEntryView: View {
    @Binding var pinCode: String
    let isSubmitting: Bool
    let onSubmit: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("Enter the 6-digit rotating PIN shown above or on the venue display.")
                .font(.subheadline)
                .foregroundStyle(HineniTheme.mutedForeground)
                .multilineTextAlignment(.center)

            TextField("000000", text: $pinCode)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .padding(.vertical, 14)
                .background(HineniTheme.secondarySurface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onChange(of: pinCode) { newValue in
                    let digits = newValue.filter(\.isNumber)
                    pinCode = String(digits.prefix(6))
                }

            HineniPrimaryButton(
                title: "Verify PIN & Check In",
                systemImage: "checkmark.shield.fill",
                isLoading: isSubmitting,
                isDisabled: pinCode.count != 6,
                action: onSubmit
            )
        }
    }
}

struct CheckInSuccessView: View {
    let event: CheckinEventRow
    let record: CheckinRecordRow
    let canViewDashboard: Bool
    let onOpenDashboard: () -> Void

    var body: some View {
        HineniCard(padding: 24) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(HineniTheme.present.opacity(0.14))
                        .frame(width: 78, height: 78)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(HineniTheme.present)
                }

                Text("Checked In")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(HineniTheme.foreground)

                Text("Your attendance for \(event.name) has been recorded as Present.")
                    .font(.subheadline)
                    .foregroundStyle(HineniTheme.mutedForeground)
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    StatusPill(text: record.method.rawValue, color: HineniTheme.present)
                    StatusPill(text: HineniFormatting.formatShortTime(record.checked_in_at), color: HineniTheme.accentMembers)
                }

                if canViewDashboard {
                    HineniSecondaryButton(
                        title: "View Event Dashboard",
                        systemImage: "chart.bar.fill",
                        action: onOpenDashboard
                    )
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}
#endif
