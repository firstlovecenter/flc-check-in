#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

// MARK: - Audit Log

struct AuditLogView: View {
    let eventId: String
    let eventName: String

    @State private var entries: [AuditLogEntry] = []
    @State private var isLoading = true

    var body: some View {
        List {
            if isLoading {
                ProgressView().tint(HineniTheme.brandPink)
            } else if entries.isEmpty {
                EmptyStateView(icon: "list.bullet.rectangle", title: "No Audit Entries", message: "Admin actions for \(eventName) will appear here.")
            } else {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(tr(entry.action.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ").capitalized))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(tr(HineniFormatting.formatShortTime(entry.created_at)))
                                .font(.caption2)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                        if let actor = entry.actor_name {
                            Text(tr("By \(actor)"))
                                .font(.caption)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                        if let target = entry.target_name {
                            Text(tr("Target: \(target)"))
                                .font(.caption)
                                .foregroundStyle(HineniTheme.brandPink)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle(tr("Audit Log"))
        .task {
            isLoading = true
            entries = (try? await SupabaseClient.shared.listAuditLog(eventId: eventId)) ?? []
            isLoading = false
        }
    }
}

// MARK: - CSV Reports

private struct ExportedCSVFile: Identifiable {
    let id = UUID()
    let url: URL
}

private enum ReportPreset: String, CaseIterable, Identifiable {
    case executiveFull = "Executive Full"
    case absenteeFollowup = "Absentee Follow-up"
    case custom = "Custom"
    var id: String { rawValue }
}

private enum ReportStatusFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case present = "Present"
    case absent = "Absent"
    var id: String { rawValue }
}

private enum ReportMethodFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case qr = "QR"
    case pin = "PIN"
    case biometric = "BIOMETRIC"
    case manual = "MANUAL"
    var id: String { rawValue }
}

private enum ReportGeoFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case verifiedOnly = "Verified"
    case unverifiedOnly = "Unverified"
    var id: String { rawValue }
}

struct ReportsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var events: [CheckinEventRow] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var exportedFile: ExportedCSVFile?
    @State private var configuringEvent: CheckinEventRow?
    @State private var expandedEventId: String?
    @State private var previewStats: [String: DashboardStats] = [:]
    @State private var isExporting = false

    @State private var preset: ReportPreset = .executiveFull
    @State private var statusFilter: ReportStatusFilter = .all
    @State private var methodFilter: ReportMethodFilter = .all
    @State private var geoFilter: ReportGeoFilter = .all
    @State private var unitContains = ""

    private var filteredEvents: [CheckinEventRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return events }
        return events.filter {
            $0.name.lowercased().contains(q)
                || ($0.scope_church_name?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        List {
            if isLoading {
                ProgressView().tint(HineniTheme.brandPink)
            } else if filteredEvents.isEmpty {
                EmptyStateView(icon: "doc.text", title: "No Events", message: "No events found for export.")
            } else {
                ForEach(filteredEvents) { evt in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            if expandedEventId == evt.id {
                                expandedEventId = nil
                            } else {
                                expandedEventId = evt.id
                                Task { await loadStats(for: evt) }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(tr(evt.name))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(HineniTheme.foreground)
                                    Text(tr(HineniFormatting.formatTimeRange(startsAt: evt.starts_at, endsAt: evt.ends_at)))
                                        .font(.caption)
                                        .foregroundStyle(HineniTheme.mutedForeground)
                                }
                                Spacer()
                                Button(tr("Export CSV")) {
                                    applyPreset(.executiveFull)
                                    configuringEvent = evt
                                }
                                .buttonStyle(.bordered)
                                .font(.caption.weight(.semibold))
                            }
                        }
                        .buttonStyle(.plain)

                        if expandedEventId == evt.id {
                            if let st = previewStats[evt.id] {
                                HStack(spacing: 16) {
                                    Text(tr("Present: \(st.attended)"))
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(HineniTheme.present)
                                    Text(tr("Absent: \(st.absent)"))
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(HineniTheme.absent)
                                    Text(tr("Expected: \(st.attended + st.absent)"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(HineniTheme.mutedForeground)
                                }
                                .padding(.top, 2)
                            } else {
                                ProgressView().tint(HineniTheme.brandPink)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .searchable(text: $searchText, prompt: tr("Search events"))
        .navigationTitle(tr("CSV Reports"))
        .sheet(item: $configuringEvent) { evt in
            NavigationStack {
                Form {
                    Section(tr("Preset")) {
                        Picker(tr("Preset"), selection: $preset) {
                            ForEach(ReportPreset.allCases) { p in
                                Text(tr(p.rawValue)).tag(p)
                            }
                        }
                        .onChange(of: preset) { p in
                            applyPreset(p)
                        }
                    }
                    Section(tr("Filters")) {
                        Picker(tr("Status"), selection: $statusFilter) {
                            ForEach(ReportStatusFilter.allCases) { s in Text(tr(s.rawValue)).tag(s) }
                        }
                        Picker(tr("Check-In Method"), selection: $methodFilter) {
                            ForEach(ReportMethodFilter.allCases) { m in Text(tr(m.rawValue)).tag(m) }
                        }
                        Picker(tr("GPS Verification"), selection: $geoFilter) {
                            ForEach(ReportGeoFilter.allCases) { g in Text(tr(g.rawValue)).tag(g) }
                        }
                        TextField(tr("Unit contains (optional)"), text: $unitContains).nameKeyboard()
                    }
                    Section {
                        HineniPrimaryButton(title: "Generate & Share CSV", systemImage: "square.and.arrow.up", isLoading: isExporting) {
                            Task { await exportEvent(evt) }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }
                .navigationTitle(tr(evt.name))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("Cancel")) { configuringEvent = nil }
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
                    Text(tr(file.url.lastPathComponent))
                        .font(.headline)
                    ShareLink(item: file.url) {
                        Label(tr("Share or Save CSV"), systemImage: "square.and.arrow.up")
                            .fontWeight(.semibold)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(HineniTheme.brandPink)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(.horizontal, 24)
                }
                .navigationTitle(tr("Export Ready"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("Done")) { exportedFile = nil }
                    }
                }
            }
        }
        .task {
            isLoading = true
            events = (try? await SupabaseClient.shared.listAllEvents(
                user: appState.currentUser,
                focusedScope: appState.activeHat,
                limit: 100
            )) ?? []
            isLoading = false
        }
    }

    private func applyPreset(_ p: ReportPreset) {
        preset = p
        switch p {
        case .executiveFull:
            statusFilter = .all
            methodFilter = .all
            geoFilter = .all
            unitContains = ""
        case .absenteeFollowup:
            statusFilter = .absent
            methodFilter = .all
            geoFilter = .all
            unitContains = ""
        case .custom:
            break
        }
    }

    private func loadStats(for evt: CheckinEventRow) async {
        guard previewStats[evt.id] == nil else { return }
        let viewerIds = appState.currentUser.map { EventCaps.candidateMemberIds(user: $0) } ?? []
        let allowed = evt.scope_level == "special_group" ? nil : evt.allowed_roles
        if let st = try? await SupabaseClient.shared.getEventDashboardStats(
            eventId: evt.id,
            allowedRoles: allowed,
            notStarted: false,
            viewerMemberIds: viewerIds
        ) {
            previewStats[evt.id] = st
        }
    }

    private func exportEvent(_ evt: CheckinEventRow) async {
        isExporting = true
        defer { isExporting = false }
        let allowed = evt.scope_level == "special_group" ? nil : evt.allowed_roles
        async let recsTask = SupabaseClient.shared.listCheckedIn(eventId: evt.id)
        async let profTask = SupabaseClient.shared.listEventScopeMembersWithProfiles(eventId: evt.id, allowedRoles: allowed)
        async let notesTask = SupabaseClient.shared.listAbsenceNotes(eventId: evt.id)
        async let riskTask = SupabaseClient.shared.getRiskyCheckIns(eventId: evt.id)

        var recs: [CheckinRecordRow]
        var profs: [MemberProfileRow]
        do {
            (recs, profs) = try await (recsTask, profTask)
        } catch {
            // Half a report would list everyone as absent.
            appState.showToast(error.userMessage, kind: .error)
            return
        }
        let notes = (try? await notesTask) ?? [:]
        let risky = (try? await riskTask) ?? []

        let unitQ = unitContains.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !unitQ.isEmpty {
            profs = profs.filter { $0.primaryUnitName.lowercased().contains(unitQ) }
            let keepIds = Set(profs.map(\.id))
            recs = recs.filter { keepIds.contains($0.member_id) || ($0.member_unit_name?.lowercased().contains(unitQ) ?? false) }
        }
        if methodFilter != .all {
            recs = recs.filter { $0.method.rawValue == methodFilter.rawValue }
        }
        if geoFilter == .verifiedOnly {
            recs = recs.filter { $0.geo_verified == true }
        } else if geoFilter == .unverifiedOnly {
            recs = recs.filter { $0.geo_verified == false }
        }

        let presentIds = Set(recs.map(\.member_id))
        switch statusFilter {
        case .all:
            break
        case .present:
            profs = profs.filter { presentIds.contains($0.id) }
        case .absent:
            recs = []
            profs = profs.filter { !presentIds.contains($0.id) }
        }

        let csv = CSVExporter.buildEventCSV(
            records: recs,
            scopeProfiles: profs,
            absenceNotes: notes,
            riskyMemberIds: risky
        )
        let safeName = evt.name.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("hineni-\(safeName).csv")
        try? Data(csv.utf8).write(to: fileURL)
        configuringEvent = nil
        exportedFile = ExportedCSVFile(url: fileURL)
    }
}

// MARK: - Member Search & Detail

struct MemberSearchView: View {
    @State private var query = ""
    @State private var results: [MemberProfileRow] = []
    @State private var isSearching = false

    var body: some View {
        List {
            if isSearching {
                ProgressView().tint(HineniTheme.brandPink)
            } else if results.isEmpty && !query.isEmpty {
                EmptyStateView(icon: "magnifyingglass", title: "No Matches", message: "Try searching by first name, last name, or email.")
            } else {
                ForEach(results) { member in
                    NavigationLink {
                        MemberDetailView(member: member)
                    } label: {
                        HStack(spacing: 12) {
                            AvatarInitialsView(name: member.fullName, imageURL: member.picture_url, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr(member.fullName)).font(.subheadline.weight(.semibold))
                                Text(tr(member.primaryUnitName)).font(.caption).foregroundStyle(HineniTheme.mutedForeground)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: tr("Search leaders by name or email"))
        .onChange(of: query) { q in
            Task {
                guard q.trimmingCharacters(in: .whitespaces).count >= 2 else {
                    results = []
                    return
                }
                isSearching = true
                results = (try? await SupabaseClient.shared.searchMemberProfiles(query: q)) ?? []
                isSearching = false
            }
        }
        .navigationTitle(tr("Members"))
    }
}

struct MemberDetailView: View {
    let member: MemberProfileRow
    @EnvironmentObject private var appState: AppState
    @State private var stats: AttendanceStats?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AvatarInitialsView(name: member.fullName, imageURL: member.picture_url, size: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr(member.fullName)).font(.headline)
                        if let email = member.email {
                            Text(tr(email)).font(.caption).foregroundStyle(HineniTheme.mutedForeground)
                        }
                        if let phone = member.phone {
                            Text(tr(phone)).font(.caption).foregroundStyle(HineniTheme.mutedForeground)
                        }
                    }
                }
            }
            if let stats {
                Section(tr("Attendance")) {
                    LabeledContent(tr("Present"), value: "\(stats.presentCount)")
                    LabeledContent(tr("Absent"), value: "\(stats.absentCount)")
                }
            }
            if let roles = member.roles, !roles.isEmpty {
                Section(tr("Roles")) {
                    ForEach(roles, id: \.self) { r in
                        Text(tr(r)).font(.subheadline)
                    }
                }
            }
            if appState.currentUser?.isAdmin == true || appState.currentUser?.isSuperAdmin == true {
                MemberResetSection.phone(member.id)
                MemberResetSection.face(member.id)
            }
        }
        .navigationTitle(tr(member.fullName))
        .task {
            stats = try? await SupabaseClient.shared.getAttendanceStats(graphMemberId: member.id)
        }
    }
}

/// An admin's one-off reset of something saved for a member. The server checks whose member it is.
private struct MemberResetSection: View {
    let title: String
    let footer: String
    let action: String
    let question: String
    let doneText: String
    let failedText: String
    let act: () async -> SubmitCheckInResult
    @State private var isConfirming = false
    @State private var isWorking = false
    @State private var isDone = false
    @State private var problem: String?

    static func phone(_ memberId: String) -> Self {
        Self(
            title: "Phone for check-in", footer: "Check-in is locked to the phone a member first uses. Release it when they change phones.",
            action: "Release phone", question: "Release this member's phone?", doneText: "Done. The next phone they check in with becomes theirs.",
            failedText: "The phone could not be released. Check your connection and try again."
        ) { await SupabaseClient.shared.releasePhone(memberId: memberId) }
    }

    static func face(_ memberId: String) -> Self {
        Self(
            title: "Face check-in", footer: "The member can then set up their face again.",
            action: "Clear Saved Face", question: "Clear this member's saved face?", doneText: "Done. This member has no saved face now.",
            failedText: "The saved face could not be cleared. Check your connection and try again."
        ) { await SupabaseClient.shared.clearFace(memberId: memberId) }
    }

    var body: some View {
        Section {
            Button(tr(action), role: .destructive) { isConfirming = true }
                .disabled(isWorking || isDone)
                .confirmationDialog(tr(question), isPresented: $isConfirming, titleVisibility: .visible) {
                    Button(tr(action), role: .destructive) { Task { await run() } }
                }
            if isDone {
                Text(tr(doneText)).font(.caption).foregroundStyle(HineniTheme.present)
            }
            if let problem {
                Text(tr(problem)).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text(tr(title))
        } footer: {
            Text(tr(footer))
        }
    }

    private func run() async {
        isWorking = true
        problem = nil
        let result = await act()
        isWorking = false
        isDone = result.ok
        if !result.ok { problem = FaceScan.message(for: result.reason) ?? PhoneLock.message(for: result.reason) ?? failedText }
    }
}

// MARK: - Special Groups

struct SpecialGroupsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var groups: [SpecialGroup] = []
    @State private var isLoading = true
    @State private var showCreate = false
    @State private var newName = ""
    @State private var newDesc = ""

    var body: some View {
        List {
            if isLoading {
                ProgressView().tint(HineniTheme.brandPink)
            } else if groups.isEmpty {
                EmptyStateView(icon: "rectangle.3.group", title: "No Special Groups", message: "Create a cross-church group for special meetings.")
            } else {
                ForEach(groups) { group in
                    NavigationLink {
                        SpecialGroupDetailView(group: group)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(tr(group.name)).font(.subheadline.weight(.semibold))
                                if let desc = group.description, !desc.isEmpty {
                                    Text(tr(desc)).font(.caption).foregroundStyle(HineniTheme.mutedForeground)
                                }
                            }
                            Spacer()
                            if let count = group.member_count {
                                StatusPill(text: "\(count)", color: HineniTheme.brandPink)
                            }
                        }
                    }
                }
                .onDelete { idxSet in
                    Task {
                        for idx in idxSet {
                            try? await SupabaseClient.shared.deleteSpecialGroup(groupId: groups[idx].id)
                        }
                        await load()
                    }
                }
            }
        }
        .navigationTitle(tr("Special Groups"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showCreate = true } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .alert(tr("New Special Group"), isPresented: $showCreate) {
            TextField(tr("Group name"), text: $newName).nameKeyboard()
            TextField(tr("Description (optional)"), text: $newDesc).submitLabel(.done)
            Button(tr("Create")) {
                Task { await createGroup() }
            }
            Button(tr("Cancel"), role: .cancel) {}
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        groups = (try? await SupabaseClient.shared.listSpecialGroups()) ?? []
        isLoading = false
    }

    private func createGroup() async {
        guard let user = appState.currentUser, !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        _ = try? await SupabaseClient.shared.createSpecialGroup(name: newName, description: newDesc, createdBy: user.fullName)
        newName = ""
        newDesc = ""
        await load()
    }
}

struct SpecialGroupDetailView: View {
    let group: SpecialGroup
    @State private var members: [SpecialGroupMember] = []
    @State private var searchQuery = ""
    @State private var searchResults: [GraphMember] = []

    var body: some View {
        List {
            Section(tr("Add Leader")) {
                TextField(tr("Search FLC directory…"), text: $searchQuery).searchKeyboard()
                    .onChange(of: searchQuery) { q in
                        Task {
                            guard q.count >= 2 else { searchResults = []; return }
                            searchResults = (try? await MemberDirectoryService.shared.searchMembers(query: q, limit: 15)) ?? []
                        }
                    }
                ForEach(searchResults) { m in
                    Button {
                        Task {
                            try? await SupabaseClient.shared.addMembersToSpecialGroup(groupId: group.id, members: [(m.id, m.displayName)])
                            searchQuery = ""
                            searchResults = []
                            members = (try? await SupabaseClient.shared.listSpecialGroupMembers(groupId: group.id)) ?? []
                        }
                    } label: {
                        Label(tr("Add \(m.displayName)"), systemImage: "plus.circle")
                    }
                }
            }

            Section(tr("Members (\(members.count))")) {
                ForEach(members) { m in
                    HStack(spacing: 10) {
                        AvatarInitialsView(name: m.member_name ?? m.member_id, imageURL: m.picture_url, size: 32)
                        Text(tr(m.member_name ?? m.member_id))
                            .font(.subheadline)
                    }
                }
                .onDelete { idxSet in
                    Task {
                        for idx in idxSet {
                            try? await SupabaseClient.shared.removeMemberFromSpecialGroup(groupId: group.id, memberId: members[idx].member_id)
                        }
                        members = (try? await SupabaseClient.shared.listSpecialGroupMembers(groupId: group.id)) ?? []
                    }
                }
            }
        }
        .navigationTitle(tr(group.name))
        .task {
            members = (try? await SupabaseClient.shared.listSpecialGroupMembers(groupId: group.id)) ?? []
        }
    }
}

// MARK: - Sync Members (Superadmin)

struct SyncMembersView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isSyncing = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HineniCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("Canonical Church Tree Sync"))
                            .font(.headline)
                        Text(tr("Runs the server-side flc-tree-sync job to mirror the FL Admin Portal Neo4j hierarchy, members, and servant edges into Supabase canonical tables."))
                            .font(.subheadline)
                            .foregroundStyle(HineniTheme.mutedForeground)

                        HineniPrimaryButton(
                            title: "Run Tree Sync Now",
                            systemImage: "arrow.triangle.2.circlepath",
                            isLoading: isSyncing
                        ) {
                            Task { await runSync() }
                        }
                    }
                }

                if let resultMessage {
                    BannerAlert(kind: .success, title: "Sync Complete", message: resultMessage)
                }
                if let errorMessage {
                    BannerAlert(kind: .error, title: "Sync Failed", message: errorMessage)
                }
            }
            .padding(16)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .navigationTitle(tr("Sync Church Tree"))
    }

    private func runSync() async {
        guard let token = AuthService.shared.currentToken else {
            errorMessage = "Missing active FLC session token."
            return
        }
        isSyncing = true
        resultMessage = nil
        errorMessage = nil
        defer { isSyncing = false }
        do {
            let summary = try await SupabaseClient.shared.triggerTreeSync(flcToken: token)
            Haptics.success()
            resultMessage = "Synced tree snapshot successfully (\(summary))."
        } catch {
            Haptics.error()
            errorMessage = error.userMessage
        }
    }
}
#endif
