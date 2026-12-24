#if canImport(SwiftUI)
import SwiftUI
import HineniCore

struct EventMembersView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case all = "All"
        case present = "Present"
        case absent = "Absent"
        var id: String { rawValue }
    }

    private struct ExportedCSVFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locationService: LocationService

    let event: CheckinEventRow
    let caps: ViewerCaps
    let initialScopeFilter: EventScopeRef?

    @State private var selectedTab: Tab
    @State private var flaggedOnly: Bool
    @State private var searchText = ""
    @State private var records: [CheckinRecordRow] = []
    @State private var scopeProfiles: [MemberProfileRow] = []
    @State private var absenceNotes: [String: String] = [:]
    @State private var riskyIds: Set<String> = []
    @State private var selectedChildScopeId: String = "__all__"
    @State private var isLoading = true
    @State private var selectedAbsentMember: MemberProfileRow?
    @State private var selectedPresentRecord: CheckinRecordRow?
    @State private var exportedFile: ExportedCSVFile?

    init(
        event: CheckinEventRow,
        caps: ViewerCaps,
        initialTab: Tab = .all,
        flaggedOnly: Bool = false,
        initialScopeFilter: EventScopeRef? = nil
    ) {
        self.event = event
        self.caps = caps
        self.initialScopeFilter = initialScopeFilter
        self._selectedTab = State(initialValue: initialTab)
        self._flaggedOnly = State(initialValue: flaggedOnly)
    }

    private var eventNotStarted: Bool {
        guard let start = event.startsAtDate else { return false }
        return start > Date()
    }

    private var childLevel: ScopeLevel? {
        let activeLevelStr = initialScopeFilter?.level ?? event.scope_level
        return ScopeLevel(rawValue: activeLevelStr)?.childLevel
    }

    private var childScopeOptions: [(id: String, name: String)] {
        guard let childLevel else { return [] }
        var seen: [String: String] = [:]
        for p in scopeProfiles {
            let cid: String?
            let cname: String?
            switch childLevel {
            case .oversight: cid = p.oversight_id; cname = p.oversight_name
            case .campus: cid = p.campus_id; cname = p.campus_name
            case .stream: cid = p.stream_id; cname = p.stream_name
            case .council: cid = p.council_id; cname = p.council_name
            case .governorship: cid = p.governorship_id; cname = p.governorship_name
            case .bacenta: cid = p.bacenta_id; cname = p.bacenta_name
            case .denomination, .special_group: cid = nil; cname = nil
            }
            if let cid, !cid.isEmpty, seen[cid] == nil {
                seen[cid] = cname ?? cid
            }
        }
        return seen.map { ($0.key, $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var activeProfiles: [MemberProfileRow] {
        guard let childLevel, selectedChildScopeId != "__all__" else { return scopeProfiles }
        return scopeProfiles.filter { p in
            switch childLevel {
            case .oversight: return p.oversight_id == selectedChildScopeId
            case .campus: return p.campus_id == selectedChildScopeId
            case .stream: return p.stream_id == selectedChildScopeId
            case .council: return p.council_id == selectedChildScopeId
            case .governorship: return p.governorship_id == selectedChildScopeId
            case .bacenta: return p.bacenta_id == selectedChildScopeId
            case .denomination, .special_group: return true
            }
        }
    }

    private var visiblePresentRecords: [CheckinRecordRow] {
        var list = records
        if !caps.canViewFullEvent || initialScopeFilter != nil || selectedChildScopeId != "__all__" {
            let allowedIds = Set(activeProfiles.map(\.id))
            list = list.filter { allowedIds.contains($0.member_id) }
        }
        if flaggedOnly {
            list = list.filter { riskyIds.contains($0.member_id) }
        }
        return list
    }

    private var absentMembers: [MemberProfileRow] {
        if eventNotStarted || flaggedOnly { return [] }
        let presentIds = Set(records.map(\.member_id))
        return activeProfiles.filter { !presentIds.contains($0.id) }
    }

    private var filteredRecords: [CheckinRecordRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return visiblePresentRecords }
        return visiblePresentRecords.filter {
            ($0.member_name?.lowercased().contains(q) ?? false)
                || ($0.member_unit_name?.lowercased().contains(q) ?? false)
        }
    }

    private var filteredAbsent: [MemberProfileRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return absentMembers }
        return absentMembers.filter {
            $0.fullName.lowercased().contains(q)
                || $0.primaryUnitName.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TabPillGlide(items: Tab.allCases, selection: $selectedTab) { tab in
                switch tab {
                case .all:
                    return "All (\(visiblePresentRecords.count + absentMembers.count))"
                case .present:
                    return "Present (\(visiblePresentRecords.count))"
                case .absent:
                    return "Absent (\(absentMembers.count))"
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)

            SearchExpandBar(
                text: $searchText,
                placeholder: "Filter leaders by name or unit",
                collapsedLabel: "Filter leaders"
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            if !childScopeOptions.isEmpty || !riskyIds.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if !childScopeOptions.isEmpty, let childLevel {
                            Menu {
                                Button("All \(childLevel.childLabel ?? childLevel.displayName)") {
                                    selectedChildScopeId = "__all__"
                                }
                                ForEach(childScopeOptions, id: \.id) { opt in
                                    Button(opt.name) {
                                        selectedChildScopeId = opt.id
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "line.3.horizontal.decrease.circle")
                                    Text(selectedChildScopeId == "__all__"
                                         ? "All \(childLevel.childLabel ?? childLevel.displayName)"
                                         : (childScopeOptions.first { $0.id == selectedChildScopeId }?.name ?? "Filtered"))
                                    Image(systemName: "chevron.down")
                                        .font(.caption2)
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(selectedChildScopeId == "__all__" ? HineniTheme.secondarySurface : HineniTheme.brandPink.opacity(0.14))
                                .foregroundStyle(selectedChildScopeId == "__all__" ? HineniTheme.foreground : HineniTheme.brandPink)
                                .clipShape(Capsule())
                            }
                        }

                        if !riskyIds.isEmpty {
                            Button {
                                flaggedOnly.toggle()
                                if flaggedOnly { selectedTab = .present }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                    Text("Shared Device (\(riskyIds.count))")
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(flaggedOnly ? HineniTheme.warning : HineniTheme.warning.opacity(0.16))
                                .foregroundStyle(flaggedOnly ? .black : HineniTheme.warning)
                                .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
            }

            List {
                if isLoading && records.isEmpty && scopeProfiles.isEmpty {
                    ProgressView().tint(HineniTheme.brandPink)
                } else {
                    if selectedTab == .all || selectedTab == .present {
                        Section("Present (\(filteredRecords.count))") {
                            if filteredRecords.isEmpty {
                                Text("No check-ins recorded yet.")
                                    .font(.caption)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                            } else {
                                ForEach(filteredRecords) { rec in
                                    Button {
                                        selectedPresentRecord = rec
                                    } label: {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                HStack(spacing: 6) {
                                                    Text(rec.member_name ?? rec.member_id)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundStyle(HineniTheme.foreground)
                                                    if riskyIds.contains(rec.member_id) {
                                                        Image(systemName: "exclamationmark.triangle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(HineniTheme.warning)
                                                    }
                                                }
                                                Text([rec.member_role, rec.member_unit_name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                                    .font(.caption)
                                                    .foregroundStyle(HineniTheme.mutedForeground)
                                            }
                                            Spacer()
                                            VStack(alignment: .trailing, spacing: 3) {
                                                StatusPill(text: rec.method.rawValue, color: HineniTheme.present)
                                                Text(HineniFormatting.formatShortTime(rec.checked_in_at))
                                                    .font(.caption2)
                                                    .foregroundStyle(HineniTheme.mutedForeground)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if selectedTab == .all || selectedTab == .absent {
                        Section("Absent (\(filteredAbsent.count))") {
                            if eventNotStarted {
                                Text("Absentee list will populate once the event starts.")
                                    .font(.caption)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                            } else if filteredAbsent.isEmpty {
                                Text("No absent leaders matching this filter.")
                                    .font(.caption)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                            } else {
                                ForEach(filteredAbsent) { member in
                                    Button {
                                        if caps.canManuallyCheckIn || caps.canManage {
                                            selectedAbsentMember = member
                                        }
                                    } label: {
                                        HStack(spacing: 12) {
                                            AvatarInitialsView(name: member.fullName, imageURL: member.picture_url, size: 36)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(member.fullName)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(HineniTheme.foreground)
                                                Text(member.primaryUnitName)
                                                    .font(.caption)
                                                    .foregroundStyle(HineniTheme.mutedForeground)
                                                if let note = absenceNotes[member.id], !note.isEmpty {
                                                    Text("Note: \(note)")
                                                        .font(.caption2)
                                                        .foregroundStyle(HineniTheme.warning)
                                                }
                                            }
                                            Spacer()
                                            StatusPill(text: "ABSENT", color: HineniTheme.absent)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
        .navigationTitle(initialScopeFilter?.name ?? "Members")
        .toolbar {
            if caps.canManage {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        exportFilteredCSV()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Export CSV")
                }
            }
        }
        .refreshable {
            await load()
        }
        .task {
            await load()
        }
        .sheet(item: $selectedAbsentMember) { member in
            NavigationStack {
                AbsentActionSheet(
                    event: event,
                    member: member,
                    existingNote: absenceNotes[member.id] ?? "",
                    canManuallyCheckIn: caps.canManuallyCheckIn
                ) {
                    await load()
                }
            }
        }
        .sheet(item: $selectedPresentRecord) { rec in
            NavigationStack {
                List {
                    Section("Member") {
                        LabeledContent("Name", value: rec.member_name ?? rec.member_id)
                        if let unit = rec.member_unit_name, !unit.isEmpty {
                            LabeledContent("Unit", value: unit)
                        }
                        if let role = rec.member_role, !role.isEmpty {
                            LabeledContent("Role", value: role)
                        }
                    }
                    Section("Check-In Details") {
                        LabeledContent("Method", value: rec.method.rawValue)
                        LabeledContent("Time", value: HineniFormatting.formatShortTime(rec.checked_in_at))
                        LabeledContent("GPS Verified", value: (rec.geo_verified ?? true) ? "Yes" : "No")
                        if let reason = rec.manual_reason, !reason.isEmpty {
                            LabeledContent("Manual Reason", value: reason)
                        }
                        if let by = rec.verified_by, !by.isEmpty {
                            LabeledContent("Verified By", value: by)
                        }
                        if riskyIds.contains(rec.member_id) {
                            Label("Shared device detected across multiple check-ins", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(HineniTheme.warning)
                        }
                    }
                }
                .navigationTitle("Check-In Record")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { selectedPresentRecord = nil }
                    }
                }
            }
        }
        .sheet(item: $exportedFile) { file in
            NavigationStack {
                VStack(spacing: 20) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(HineniTheme.brandPink)
                    Text(file.url.lastPathComponent)
                        .font(.headline)
                    ShareLink(item: file.url) {
                        Label("Share or Save CSV", systemImage: "square.and.arrow.up")
                            .fontWeight(.semibold)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(HineniTheme.brandPink)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.horizontal, 24)
                }
                .navigationTitle("Export Ready")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { exportedFile = nil }
                    }
                }
            }
        }
    }

    private func exportFilteredCSV() {
        let presentFilteredIds = Set(filteredRecords.map(\.member_id))
        let recsToExport = selectedTab == .absent ? [] : filteredRecords
        let profsToExport = selectedTab == .present
            ? activeProfiles.filter { presentFilteredIds.contains($0.id) }
            : (selectedTab == .absent ? filteredAbsent : activeProfiles)

        let csv = CSVExporter.buildEventCSV(
            records: recsToExport,
            scopeProfiles: profsToExport,
            absenceNotes: absenceNotes,
            riskyMemberIds: riskyIds
        )
        let safeName = event.name.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("hineni-\(safeName)-\(selectedTab.rawValue.lowercased()).csv")
        try? Data(csv.utf8).write(to: fileURL)
        exportedFile = ExportedCSVFile(url: fileURL)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let scopeFilter = initialScopeFilter ?? (caps.canViewFullEvent ? nil : caps.viewerScope.map {
            EventScopeRef(level: $0.level, id: $0.id, name: $0.name)
        })
        let allowed = event.scope_level == "special_group" ? nil : event.allowed_roles
        async let recsTask = SupabaseClient.shared.listCheckedIn(eventId: event.id)
        async let profTask = SupabaseClient.shared.listEventScopeMembersWithProfiles(
            eventId: event.id,
            allowedRoles: allowed,
            scopeLevel: scopeFilter?.level,
            scopeChurchId: scopeFilter?.id
        )
        async let notesTask = SupabaseClient.shared.listAbsenceNotes(eventId: event.id)
        async let riskTask = SupabaseClient.shared.getRiskyCheckIns(eventId: event.id)

        records = (try? await recsTask) ?? []
        scopeProfiles = (try? await profTask) ?? []
        absenceNotes = (try? await notesTask) ?? [:]
        riskyIds = (try? await riskTask) ?? []
    }
}

struct AbsentActionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locationService: LocationService

    let event: CheckinEventRow
    let member: MemberProfileRow
    let existingNote: String
    let canManuallyCheckIn: Bool
    let onSaved: () async -> Void

    @State private var manualReason = ""
    @State private var absenceNote: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(
        event: CheckinEventRow,
        member: MemberProfileRow,
        existingNote: String,
        canManuallyCheckIn: Bool,
        onSaved: @escaping () async -> Void
    ) {
        self.event = event
        self.member = member
        self.existingNote = existingNote
        self.canManuallyCheckIn = canManuallyCheckIn
        self.onSaved = onSaved
        self._absenceNote = State(initialValue: existingNote)
    }

    var body: some View {
        ActionErrorHost(errorMessage) {
            Form {
                Section {
                    Text(member.fullName)
                        .font(.headline)
                    if !member.primaryUnitName.isEmpty {
                        Text(member.primaryUnitName)
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }
                }

                ScreenError(errorMessage, inSection: true)

                if canManuallyCheckIn && event.effectiveStatus() != .ENDED {
                    Section("Manual Check-In (On-Site Admin)") {
                        TextField("Reason for manual check-in", text: $manualReason).submitLabel(.done)
                        HineniPrimaryButton(
                            title: "Check In Manually",
                            systemImage: "person.badge.plus",
                            isLoading: isSaving,
                            isDisabled: manualReason.trimmingCharacters(in: .whitespaces).isEmpty
                        ) {
                            Task { await submitManual() }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }

                Section("Absence Note") {
                    TextField("e.g., Travelling, unwell, excused", text: $absenceNote, axis: .vertical)
                        .lineLimit(2...4)
                    HineniSecondaryButton(title: "Save Absence Note", systemImage: "note.text") {
                        Task { await saveNote() }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Manage Member")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func manualCheckInMessage(_ res: SubmitCheckInResult) -> String {
        switch res.reason {
        case "admin_outside_fence":
            return "You must be physically inside the event geofence to perform a manual check-in."
        case "already_checked_in":
            return "This person is already checked in."
        case "forbidden":
            return "You don't have permission to check people in to this event."
        case "identity_required":
            return "We couldn't confirm your sign-in. Try again, or log out and sign in again."
        case "not_eligible":
            return "This person is not on the list for this event."
        case "event_not_found":
            return "Event could not be found."
        default:
            return res.error ?? "Manual check-in failed"
        }
    }

    private func submitManual() async {
        guard let admin = appState.currentUser else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let pos = try await locationService.getCurrentPosition()
            let res = await SupabaseClient.shared.submitManualCheckIn(
                eventId: event.id,
                adminId: admin.userId,
                memberId: member.id,
                memberName: member.fullName,
                memberRole: member.roles?.first,
                memberUnit: member.primaryUnitName,
                lat: pos.lat,
                lng: pos.lng,
                fingerprint: DeviceFingerprint.getFingerprint(),
                reason: manualReason.trimmingCharacters(in: .whitespacesAndNewlines),
                event: event
            )
            if res.ok {
                await SupabaseClient.shared.addAuditLog(
                    action: "manual_checkin",
                    actorId: admin.userId,
                    actorName: admin.fullName,
                    eventId: event.id,
                    targetId: member.id,
                    targetName: member.fullName,
                    details: ["reason": manualReason]
                )
                Haptics.success()
                appState.showToast("Checked in \(member.fullName)", kind: .success)
                await onSaved()
                dismiss()
            } else {
                Haptics.error()
                errorMessage = manualCheckInMessage(res)
            }
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func saveNote() async {
        guard let admin = appState.currentUser else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await SupabaseClient.shared.upsertAbsenceNote(
                eventId: event.id,
                memberId: member.id,
                reason: absenceNote.trimmingCharacters(in: .whitespacesAndNewlines),
                recordedBy: admin.fullName
            )
            await SupabaseClient.shared.addAuditLog(
                action: "absence_note_updated",
                actorId: admin.userId,
                actorName: admin.fullName,
                eventId: event.id,
                targetId: member.id,
                targetName: member.fullName
            )
            Haptics.success()
            appState.showToast("Absence note saved", kind: .success)
            await onSaved()
            dismiss()
        } catch {
            errorMessage = error.userMessage
        }
    }
}
#endif
