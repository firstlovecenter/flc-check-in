#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

enum RecurrencePattern: String, CaseIterable, Identifiable {
    case none = "None"
    case weekly = "Weekly"
    case biweekly = "Biweekly"
    case monthly = "Monthly"
    var id: String { rawValue }
}

enum DurationPreset: String, CaseIterable, Identifiable {
    case m30 = "30m"
    case m60 = "1h"
    case m120 = "2h"
    case custom = "Custom"
    var id: String { rawValue }

    var minutes: Int? {
        switch self {
        case .m30: return 30
        case .m60: return 60
        case .m120: return 120
        case .custom: return nil
        }
    }
}

struct CreateEventView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locationService: LocationService

    var onCreated: ((String) -> Void)?

    @State private var name = ""
    @State private var eventType = "Sunday Service"
    @State private var venueName = ""
    @State private var startsAt = Date()
    @State private var durationPreset: DurationPreset = .m120
    @State private var customMinutes = 90
    @State private var gracePeriodMin = 15
    @State private var isPublic = true

    @State private var allowQR = true
    @State private var allowPIN = true
    @State private var allowBiometric = false
    @State private var allowManual = true

    @State private var recurrence: RecurrencePattern = .none
    @State private var recurrenceCount = 4

    @State private var creatorScopes: [EventScopeRef] = []
    @State private var selectedAdminScope: EventScopeRef?
    @State private var targetScopeOptions: [EventScopeRef] = []
    @State private var selectedTargetScope: EventScopeRef?
    @State private var loadingTargetScopes = false

    @State private var selectedScopes: [EventScopeRef] = []
    @State private var specialGroups: [SpecialGroup] = []
    @State private var selectedGroupIds: Set<String> = []
    @State private var useSpecialGroup = false

    @State private var churchQuery = ""
    @State private var churchResults: [ChurchSearchResult] = []
    @State private var allowedRoles: Set<String> = []

    @State private var geofence: GeofenceInput = .circle(centerLat: 5.6037, centerLng: -0.1870, radiusM: 100)
    @State private var showMapPicker = false

    @State private var isSubmitting = false
    @State private var submitSuccess = false
    @State private var progressMessage: String?
    @State private var errorMessage: String?

    private var isSuperAdmin: Bool { appState.currentUser?.isSuperAdmin == true }

    private var effectiveDurationMin: Int {
        durationPreset.minutes ?? max(5, customMinutes)
    }

    private var endsAt: Date {
        startsAt.addingTimeInterval(Double(effectiveDurationMin * 60))
    }

    private var primaryScopeLevel: ScopeLevel {
        if isSuperAdmin {
            if useSpecialGroup { return .special_group }
            return ScopeLevel(rawValue: selectedScopes.first?.level ?? "") ?? .denomination
        }
        return ScopeLevel(rawValue: selectedTargetScope?.level ?? selectedAdminScope?.level ?? "") ?? .council
    }

    private var availableRoleOptions: [String] {
        primaryScopeLevel.allowedRolesForScope
    }

    var body: some View {
        ActionErrorHost(errorMessage) {
            Form {
                ScreenError(errorMessage, inSection: true)

                Section(tr("Event Details")) {
                    TextField(tr("Event name"), text: $name).nameKeyboard()
                    TextField(tr("Event type (optional)"), text: $eventType).nameKeyboard()
                    TextField(tr("Venue name"), text: $venueName).nameKeyboard()
                    if isSuperAdmin {
                        Toggle(tr("Show on Public QR Display"), isOn: $isPublic)
                            .toggleStyle(SquashToggleStyle())
                    }
                }

                Section(tr("Schedule")) {
                    DatePicker(tr("Starts"), selection: $startsAt)
                    Picker(tr("Duration"), selection: $durationPreset) {
                        ForEach(DurationPreset.allCases) { p in
                            Text(tr(p.rawValue)).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)

                    if durationPreset == .custom {
                        Stepper(tr("Duration: \(customMinutes) min"), value: $customMinutes, in: 15...1440, step: 15)
                    }

                    LabeledContent(tr("Ends"), value: HineniFormatting.formatShortTime(HineniDateParser.toISOString(endsAt)))
                    Stepper(tr("Grace period: \(gracePeriodMin) min"), value: $gracePeriodMin, in: 0...120, step: 5)
                }

                Section(tr("Recurrence")) {
                    Picker(tr("Repeat"), selection: $recurrence) {
                        ForEach(RecurrencePattern.allCases) { pattern in
                            Text(tr(pattern.rawValue)).tag(pattern)
                        }
                    }
                    if recurrence != .none {
                        Stepper(tr("Occurrences: \(recurrenceCount)"), value: $recurrenceCount, in: 2...12)
                    }
                }

                Section(tr("Target Scope")) {
                    if isSuperAdmin {
                        Toggle(tr("Target Special Group"), isOn: $useSpecialGroup)
                            .toggleStyle(SquashToggleStyle())
                            .onChange(of: useSpecialGroup) { isGroup in
                                isPublic = !isGroup
                                allowedRoles = Set(availableRoleOptions)
                            }

                        if useSpecialGroup {
                            if specialGroups.isEmpty {
                                Text(tr("No special groups created yet."))
                                    .font(.caption)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                            } else {
                                ForEach(specialGroups) { g in
                                    let checked = selectedGroupIds.contains(g.id)
                                    Button {
                                        if checked { selectedGroupIds.remove(g.id) }
                                        else { selectedGroupIds.insert(g.id) }
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(tr(g.name)).foregroundStyle(HineniTheme.foreground)
                                                if let count = g.member_count {
                                                    Text(tr("\(count) member(s)"))
                                                        .font(.caption)
                                                        .foregroundStyle(HineniTheme.mutedForeground)
                                                }
                                            }
                                            Spacer()
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(checked ? HineniTheme.brandPink : HineniTheme.mutedForeground)
                                        }
                                    }
                                }
                            }
                        } else {
                            TextField(tr("Search any church…"), text: $churchQuery).searchKeyboard()
                                .onChange(of: churchQuery) { q in
                                    Task { await searchChurches(q) }
                                }
                            ForEach(churchResults) { ch in
                                Button {
                                    addScope(EventScopeRef(level: ch.level.rawValue, id: ch.id, name: ch.name))
                                } label: {
                                    HStack {
                                        Text(tr(ch.name))
                                        Spacer()
                                        Text(tr(ch.level.displayName))
                                            .font(.caption)
                                            .foregroundStyle(HineniTheme.mutedForeground)
                                    }
                                }
                            }
                            ForEach(selectedScopes, id: \.id) { s in
                                HStack {
                                    StatusPill(text: "\(ScopeLevel(rawValue: s.level)?.displayName ?? s.level): \(s.name ?? s.id)", color: HineniTheme.brandPink)
                                    Spacer()
                                    Button(role: .destructive) {
                                        selectedScopes.removeAll { $0.id == s.id && $0.level == s.level }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                    }
                                }
                            }
                        }
                    } else {
                        if creatorScopes.count > 1 {
                            Picker(tr("Your Admin Scope"), selection: $selectedAdminScope) {
                                ForEach(creatorScopes, id: \.id) { scope in
                                    Text(tr("\(scope.name ?? scope.id) (\(ScopeLevel(rawValue: scope.level)?.displayName ?? scope.level))"))
                                        .tag(EventScopeRef?.some(scope))
                                }
                            }
                            .onChange(of: selectedAdminScope) { newScope in
                                if let newScope {
                                    Task { await loadTargetScopes(from: newScope) }
                                }
                            }
                        } else if let only = selectedAdminScope {
                            LabeledContent(tr("Your Scope"), value: "\(only.name ?? only.id) (\(ScopeLevel(rawValue: only.level)?.displayName ?? only.level))")
                        }

                        if loadingTargetScopes {
                            HStack(spacing: 8) {
                                ProgressView().tint(HineniTheme.brandPink)
                                Text(tr("Loading sub-churches…"))
                                    .font(.caption)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                            }
                        } else if targetScopeOptions.count > 1 {
                            Picker(tr("Target Church"), selection: $selectedTargetScope) {
                                ForEach(targetScopeOptions, id: \.id) { opt in
                                    Text(tr("\(opt.name ?? opt.id) · \(ScopeLevel(rawValue: opt.level)?.displayName ?? opt.level)"))
                                        .tag(EventScopeRef?.some(opt))
                                }
                            }
                            .onChange(of: selectedTargetScope) { _ in
                                allowedRoles = Set(availableRoleOptions)
                            }
                        }
                    }
                }

                if !availableRoleOptions.isEmpty && !(isSuperAdmin && useSpecialGroup) {
                    Section(tr("Allowed Roles")) {
                        ForEach(availableRoleOptions, id: \.self) { role in
                            let checked = allowedRoles.contains(role)
                            Button {
                                if checked { allowedRoles.remove(role) }
                                else { allowedRoles.insert(role) }
                            } label: {
                                HStack {
                                    Text(tr(role))
                                        .foregroundStyle(HineniTheme.foreground)
                                    Spacer()
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(checked ? HineniTheme.brandPink : HineniTheme.mutedForeground)
                                }
                            }
                        }
                    }
                }

                Section(tr("Check-In Methods")) {
                    Toggle(tr("Rotating QR Code"), isOn: $allowQR)
                        .toggleStyle(SquashToggleStyle())
                    Toggle(tr("Rotating 6-Digit PIN"), isOn: $allowPIN)
                        .toggleStyle(SquashToggleStyle())
                    Toggle(tr("Biometric (Face Recognition)"), isOn: $allowBiometric)
                        .toggleStyle(SquashToggleStyle())
                    Toggle(tr("Manual Check-In (Admin)"), isOn: $allowManual)
                        .toggleStyle(SquashToggleStyle())
                    if allowBiometric {
                        Text(tr("Biometric matches each person's face to the one saved on their profile, plus location. They can use their own phone, or your device at the entrance."))
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }
                    if allowPIN {
                        Text(tr("The PIN is created automatically and changes every 15 seconds."))
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }
                }

                Section(tr("Venue Geofence")) {
                    SavedLocationsQuickStrip(geofence: $geofence, venueName: $venueName)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

                    Button {
                        showMapPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "map.fill")
                                .foregroundStyle(HineniTheme.brandPink)
                            VStack(alignment: .leading) {
                                Text(tr(geofenceSummary))
                                    .foregroundStyle(HineniTheme.foreground)
                                Text(tr("Tap to set venue location & boundary on Map"))
                                    .font(.caption)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { createBar }
            .navigationTitle(tr("Create Event"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel")) { dismiss() }
                }
            }
            .sheet(isPresented: $showMapPicker) {
                NavigationStack {
                    GeofenceMapPickerView(geofence: $geofence, venueName: $venueName)
                }
            }
            .task {
                await loadInitialData()
            }
        }
    }

    /// The first thing still to be filled in, or nil when the event can be created.
    private var missing: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add an event name." }
        let useGroups = isSuperAdmin && useSpecialGroup
        if useGroups {
            if !specialGroups.contains(where: { selectedGroupIds.contains($0.id) }) { return "Choose a special group." }
        } else if isSuperAdmin ? selectedScopes.isEmpty : (selectedTargetScope ?? selectedAdminScope) == nil {
            return "Choose who the event is for."
        }
        if !useGroups && !availableRoleOptions.isEmpty && allowedRoles.isDisjoint(with: availableRoleOptions) {
            return loadingTargetScopes ? "Loading your churches…" : "Choose at least one role."
        }
        if !allowQR && !allowPIN && !allowBiometric && !allowManual { return "Choose a check-in method." }
        if case .polygon(let corners) = geofence, corners.count < 3 { return "The venue boundary needs at least 3 points." }
        return nil
    }

    /// Stays in view while the form scrolls. Grey until everything needed is filled in.
    private var createBar: some View {
        VStack(spacing: 6) {
            if let missing {
                Text(tr(missing))
                    .font(.caption)
                    .foregroundStyle(HineniTheme.mutedForeground)
            }
            ProgressMorphButton(
                state: submitSuccess ? .success : (isSubmitting ? .loading : .idle),
                idleTitle: recurrence == .none ? "Create Event" : "Create \(recurrenceCount)-Event Series",
                loadingTitle: progressMessage ?? "Creating Event…",
                successTitle: "Event Created",
                systemImage: "checkmark.circle.fill",
                tint: missing == nil ? HineniTheme.brandPink : HineniTheme.mutedForeground,
                isDisabled: missing != nil
            ) {
                Task { await submit() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var geofenceSummary: String {
        switch geofence {
        case .circle(_, _, let radius):
            return "Circle geofence (\(Int(radius))m radius)"
        case .polygon(let verts):
            return "Polygon geofence (\(verts.count) vertices)"
        }
    }

    private func loadInitialData() async {
        var pos = locationService.currentPosition
        if pos == nil {
            pos = try? await locationService.getCurrentPosition()
        }
        if let pos {
            geofence = .circle(centerLat: pos.lat, centerLng: pos.lng, radiusM: 100)
        }
        guard let user = appState.currentUser else { return }
        if isSuperAdmin {
            specialGroups = (try? await SupabaseClient.shared.listSpecialGroups()) ?? []
        } else {
            let member = try? await MemberDirectoryService.shared.resolveCurrentMember(user: user)
            creatorScopes = MemberDirectoryService.shared.getCreatorScopes(member: member, user: user)
            let preferred = appState.activeHat.flatMap { hat in
                creatorScopes.first { $0.id == hat.churchId && $0.level == hat.level.rawValue }
            } ?? creatorScopes.first
            if let preferred {
                selectedAdminScope = preferred
                await loadTargetScopes(from: preferred)
            }
        }
    }

    private func loadTargetScopes(from root: EventScopeRef) async {
        loadingTargetScopes = true
        defer { loadingTargetScopes = false }
        var out: [EventScopeRef] = []
        var seen = Set<String>()
        var queue: [EventScopeRef] = [root]

        while !queue.isEmpty {
            let current = queue.removeFirst()
            let key = "\(current.level):\(current.id)"
            guard seen.insert(key).inserted else { continue }
            out.append(current)
            guard let lvl = ScopeLevel(rawValue: current.level), lvl.childLevel != nil else { continue }
            if let children = try? await MemberDirectoryService.shared.getChildChurches(level: lvl, id: current.id) {
                for c in children where c.level != .bacenta {
                    queue.append(EventScopeRef(level: c.level.rawValue, id: c.id, name: c.name))
                }
            }
        }
        targetScopeOptions = out
        selectedTargetScope = out.first ?? root
        allowedRoles = Set(availableRoleOptions)
    }

    private func searchChurches(_ q: String) async {
        guard q.trimmingCharacters(in: .whitespaces).count >= 2 else {
            churchResults = []
            return
        }
        churchResults = (try? await MemberDirectoryService.shared.searchChurches(query: q, limit: 12)) ?? []
    }

    private func addScope(_ s: EventScopeRef) {
        if !selectedScopes.contains(where: { $0.id == s.id && $0.level == s.level }) {
            selectedScopes.append(s)
            if selectedScopes.count == 1 {
                allowedRoles = Set(primaryScopeLevel.allowedRolesForScope)
            }
        }
        churchQuery = ""
        churchResults = []
    }

    private func buildOccurrences() -> [(startsAt: Date, endsAt: Date)] {
        let count = recurrence == .none ? 1 : max(2, min(12, recurrenceCount))
        let duration = endsAt.timeIntervalSince(startsAt)
        var list: [(Date, Date)] = []
        let cal = Calendar.current
        for i in 0..<count {
            let start: Date
            switch recurrence {
            case .none: start = startsAt
            case .weekly: start = cal.date(byAdding: .day, value: 7 * i, to: startsAt) ?? startsAt
            case .biweekly: start = cal.date(byAdding: .day, value: 14 * i, to: startsAt) ?? startsAt
            case .monthly: start = cal.date(byAdding: .month, value: i, to: startsAt) ?? startsAt
            }
            list.append((start, start.addingTimeInterval(duration)))
        }
        return list
    }

    private func submit() async {
        guard let user = appState.currentUser, missing == nil, !isSubmitting, !submitSuccess else { return }
        errorMessage = nil
        isSubmitting = true
        progressMessage = nil
        defer {
            isSubmitting = false
            progressMessage = nil
        }

        let useGroups = isSuperAdmin && useSpecialGroup
        let targetScope: EventScopeRef
        let scopesToSnapshot: [EventScopeRef]
        let groupIdsToSnapshot: [String]

        if useGroups {
            let picked = specialGroups.filter { selectedGroupIds.contains($0.id) }
            guard !picked.isEmpty else {
                errorMessage = "Select at least one Special Group."
                return
            }
            targetScope = EventScopeRef(
                level: "special_group",
                id: picked.map(\.id).joined(separator: ","),
                name: picked.map(\.name).joined(separator: ", ")
            )
            scopesToSnapshot = []
            groupIdsToSnapshot = picked.map(\.id)
        } else if isSuperAdmin {
            guard let first = selectedScopes.first else {
                errorMessage = "Select at least one target church scope."
                return
            }
            targetScope = first
            scopesToSnapshot = selectedScopes
            groupIdsToSnapshot = []
        } else {
            guard let chosen = selectedTargetScope ?? selectedAdminScope else {
                errorMessage = "Choose a target church scope."
                return
            }
            targetScope = chosen
            scopesToSnapshot = [chosen]
            groupIdsToSnapshot = []
        }

        var methods: [CheckInMethod] = []
        if allowQR { methods.append(.QR) }
        if allowPIN { methods.append(.PIN) }
        if allowBiometric { methods.append(.BIOMETRIC) }
        if allowManual { methods.append(.MANUAL) }

        let rolesToUse = useGroups ? ScopeLevel.special_group.allowedRolesForScope : (allowedRoles.isEmpty ? availableRoleOptions : Array(allowedRoles))
        let occurrences = buildOccurrences()
        let seriesId = occurrences.count > 1 ? UUID().uuidString.lowercased() : nil
        var firstEventId: String?

        do {
            for (idx, occ) in occurrences.enumerated() {
                if occurrences.count > 1 {
                    progressMessage = "Creating event \(idx + 1) of \(occurrences.count)…"
                }
                let created = try await SupabaseClient.shared.createEvent(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    eventType: eventType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : eventType,
                    scopeLevel: targetScope.level,
                    scopeChurchId: targetScope.id,
                    scopeChurchName: targetScope.name ?? targetScope.level,
                    venueName: venueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : venueName,
                    startsAt: occ.startsAt,
                    endsAt: occ.endsAt,
                    gracePeriodMin: gracePeriodMin,
                    allowedMethods: methods,
                    allowedRoles: rolesToUse,
                    geofence: geofence,
                    pin: methods.contains(.PIN) ? CheckinsCrypto.generatePin() : nil,
                    createdById: user.userId,
                    createdByName: user.fullName,
                    isPublic: isSuperAdmin ? isPublic : true,
                    seriesId: seriesId,
                    seriesIndex: seriesId == nil ? nil : (idx + 1)
                )
                if firstEventId == nil {
                    firstEventId = created.eventId
                }
                if scopesToSnapshot.count > 1 {
                    try? await SupabaseClient.shared.setEventScopes(eventId: created.eventId, scopes: scopesToSnapshot)
                }
                progressMessage = "Preparing eligible members…"
                _ = try? await MemberDirectoryService.shared.snapshotEventScopeFromGraph(
                    eventId: created.eventId,
                    scopes: scopesToSnapshot,
                    groupIds: groupIdsToSnapshot
                )
            }

            if let firstEventId {
                await SupabaseClient.shared.addAuditLog(
                    action: "event.create",
                    actorId: user.userId,
                    actorName: user.fullName,
                    eventId: firstEventId,
                    details: ["name": name]
                )
                Haptics.success()
                submitSuccess = true
                appState.showToast(occurrences.count > 1 ? "\(occurrences.count) events created" : "Event created", kind: .success)
                try? await Task.sleep(nanoseconds: 280_000_000)
                onCreated?(firstEventId)
                dismiss()
            }
        } catch {
            Haptics.error()
            errorMessage = error.userMessage
        }
    }
}

struct EventEditView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    @State private var event: CheckinEventRow
    let onSaved: (CheckinEventRow) -> Void

    @State private var name: String
    @State private var venueName: String
    @State private var startsAt: Date
    @State private var endsAt: Date
    @State private var isPublic: Bool
    @State private var methods: Set<CheckInMethod>
    @State private var roles: Set<String>
    @State private var geofence: GeofenceInput
    @State private var showMapPicker = false
    @State private var isSaving = false
    @State private var saveSuccess = false
    @State private var refreshingScope = false
    @State private var refreshSummary: String?
    @State private var errorMessage: String?

    init(event: CheckinEventRow, onSaved: @escaping (CheckinEventRow) -> Void) {
        self._event = State(initialValue: event)
        self.onSaved = onSaved
        self._name = State(initialValue: event.name)
        self._venueName = State(initialValue: event.venue_name ?? "")
        self._startsAt = State(initialValue: event.startsAtDate ?? Date())
        self._endsAt = State(initialValue: event.endsAtDate ?? Date().addingTimeInterval(3600))
        self._isPublic = State(initialValue: event.is_public ?? true)
        self._methods = State(initialValue: Set(event.allowed_check_in_methods))
        self._roles = State(initialValue: Set(event.allowed_roles))
        if event.geofence_type == .polygon, let poly = event.geofence_polygon {
            self._geofence = State(initialValue: .polygon(vertices: poly))
        } else {
            self._geofence = State(initialValue: .circle(
                centerLat: event.geofence_center_lat ?? 5.6037,
                centerLng: event.geofence_center_lng ?? -0.1870,
                radiusM: event.geofence_radius_m ?? 100
            ))
        }
    }

    private var isActiveLocked: Bool {
        event.status == .ACTIVE
    }

    private var availableRoleOptions: [String] {
        (ScopeLevel(rawValue: event.scope_level) ?? .council).allowedRolesForScope
    }

    var body: some View {
        ActionErrorHost(errorMessage) {
            Form {
                ScreenError(errorMessage, inSection: true)

                Section(tr("Status Controls")) {
                    LabeledContent(tr("Status"), value: event.status.rawValue)
                    HStack(spacing: 10) {
                        if event.status == .ACTIVE {
                            HineniSecondaryButton(title: "Pause", systemImage: "pause.fill", foreground: HineniTheme.warning) {
                                Task { await togglePause(resume: false) }
                            }
                        } else if event.status == .PAUSED {
                            HineniPrimaryButton(title: "Resume", systemImage: "play.fill", tint: HineniTheme.present) {
                                Task { await togglePause(resume: true) }
                            }
                        }
                        if event.status != .ENDED {
                            HineniSecondaryButton(title: "+30 min", systemImage: "clock.badge.checkmark") {
                                Task { await extendMinutes(30) }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                }

                Section(tr("Eligible Attendees")) {
                    Text(tr("Re-probe the FLC member graph to add newly appointed leaders to this event's roster."))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                    HineniSecondaryButton(
                        title: refreshingScope ? "Refreshing Roster…" : "Refresh Eligible List",
                        systemImage: "arrow.triangle.2.circlepath"
                    ) {
                        Task { await refreshEligibleRoster() }
                    }
                    if let refreshSummary {
                        BannerAlert(kind: .success, message: refreshSummary)
                    }
                }

                Section(tr("Event Details")) {
                    TextField(tr("Name"), text: $name).nameKeyboard()
                    TextField(tr("Venue"), text: $venueName).nameKeyboard()
                    Toggle(tr("Show on Public QR Display"), isOn: $isPublic)
                        .toggleStyle(SquashToggleStyle())
                }

                Section(tr("Schedule")) {
                    DatePicker(tr("Starts"), selection: $startsAt)
                    DatePicker(tr("Ends"), selection: $endsAt)
                    HStack(spacing: 8) {
                        ForEach([30, 60, 120], id: \.self) { mins in
                            Button(tr("\(mins)m")) {
                                endsAt = startsAt.addingTimeInterval(Double(mins * 60))
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                    }
                }

                Section {
                    ForEach(CheckInMethod.allCases, id: \.self) { m in
                        let on = methods.contains(m)
                        Button {
                            if on { methods.remove(m) } else { methods.insert(m) }
                        } label: {
                            HStack {
                                Text(tr(m.label)).foregroundStyle(HineniTheme.foreground)
                                Spacer()
                                Image(systemName: on ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(on ? HineniTheme.brandPink : HineniTheme.mutedForeground)
                            }
                        }
                        .disabled(isActiveLocked || event.status == .ENDED)
                    }
                    if methods.contains(.BIOMETRIC) {
                        Text(tr("Biometric matches each person's face to the one saved on their profile, plus location. They can use their own phone, or your device at the entrance."))
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }
                    if methods.contains(.PIN) {
                        Text(tr("The PIN is created automatically and changes every 15 seconds."))
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }
                } header: {
                    Text(tr("Check-In Methods"))
                } footer: {
                    if isActiveLocked {
                        Text(tr("Pause the event to change check-in methods, allowed roles, or geofence."))
                    }
                }

                if !availableRoleOptions.isEmpty {
                    Section(tr("Allowed Roles")) {
                        ForEach(availableRoleOptions, id: \.self) { r in
                            let on = roles.contains(r)
                            Button {
                                if on { roles.remove(r) } else { roles.insert(r) }
                            } label: {
                                HStack {
                                    Text(tr(r)).foregroundStyle(HineniTheme.foreground)
                                    Spacer()
                                    Image(systemName: on ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(on ? HineniTheme.brandPink : HineniTheme.mutedForeground)
                                }
                            }
                            .disabled(isActiveLocked || event.status == .ENDED)
                        }
                    }
                }

                Section(tr("Geofence")) {
                    if !isActiveLocked && event.status != .ENDED {
                        SavedLocationsQuickStrip(geofence: $geofence, venueName: $venueName)
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }
                    Button(tr("Edit Venue Geofence on Map")) {
                        showMapPicker = true
                    }
                    .disabled(isActiveLocked || event.status == .ENDED)
                }

                Section {
                    ProgressMorphButton(
                        state: saveSuccess ? .success : (isSaving ? .loading : .idle),
                        idleTitle: "Save Changes",
                        loadingTitle: "Saving…",
                        successTitle: "Saved",
                        systemImage: "checkmark.circle.fill"
                    ) {
                        Task { await save() }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(tr("Edit Event"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel")) { dismiss() }
                }
            }
            .sheet(isPresented: $showMapPicker) {
                NavigationStack {
                    GeofenceMapPickerView(geofence: $geofence, venueName: $venueName)
                }
            }
        }
    }

    private func togglePause(resume: Bool) async {
        do {
            let updated = resume
                ? try await SupabaseClient.shared.resumeEvent(eventId: event.id)
                : try await SupabaseClient.shared.pauseEvent(eventId: event.id)
            event = updated
            onSaved(updated)
            appState.showToast(resume ? "Event resumed" : "Event paused", kind: .success)
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func extendMinutes(_ mins: Int) async {
        let base = max(Date(), endsAt)
        let nextEnd = base.addingTimeInterval(Double(mins * 60))
        do {
            let updated = try await SupabaseClient.shared.extendEvent(eventId: event.id, newEndsAt: nextEnd)
            event = updated
            endsAt = updated.endsAtDate ?? nextEnd
            onSaved(updated)
            appState.showToast("Extended by \(mins) minutes", kind: .success)
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func refreshEligibleRoster() async {
        refreshingScope = true
        errorMessage = nil
        refreshSummary = nil
        defer { refreshingScope = false }
        let isSpecialGroup = event.scope_level == "special_group"
        do {
            let scopes = isSpecialGroup ? [] : ((try? await SupabaseClient.shared.getEventScopes(eventId: event.id)) ?? [])
            let finalScopes = scopes.isEmpty ? [EventScopeRef(level: event.scope_level, id: event.scope_church_id, name: event.scope_church_name)] : scopes
            let result = try await MemberDirectoryService.shared.snapshotEventScopeFromGraph(
                eventId: event.id,
                scopes: isSpecialGroup ? [] : finalScopes,
                groupIds: isSpecialGroup ? event.scope_church_id.split(separator: ",").map(String.init) : []
            )
            let added = max(0, result.memberCount - result.previousCount)
            let total = max(result.memberCount, result.previousCount)
            refreshSummary = added > 0
                ? "Added \(added) new eligible leader(s) (total \(total))."
                : "Eligible list is up to date (\(total) leaders)."
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        var patch = EventUpdatePatch(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            venue_name: venueName.trimmingCharacters(in: .whitespacesAndNewlines),
            starts_at: HineniDateParser.toISOString(startsAt),
            ends_at: HineniDateParser.toISOString(endsAt),
            is_public: isPublic
        )
        if !isActiveLocked {
            patch.allowed_check_in_methods = methods.map(\.rawValue)
            if !roles.isEmpty {
                patch.allowed_roles = Array(roles)
            }
            switch geofence {
            case .circle(let lat, let lng, let radius):
                patch.geofence_type = "circle"
                patch.geofence_center_lat = lat
                patch.geofence_center_lng = lng
                patch.geofence_radius_m = radius
            case .polygon(let verts):
                patch.geofence_type = "polygon"
                patch.geofence_polygon = verts
            }
        }
        if endsAt > Date() && event.status == .ENDED {
            patch.status = "ACTIVE"
        }

        do {
            let updated = try await SupabaseClient.shared.updateEvent(eventId: event.id, patch: patch)
            event = updated
            if let user = appState.currentUser {
                await SupabaseClient.shared.addAuditLog(
                    action: "event.update",
                    actorId: user.userId,
                    actorName: user.fullName,
                    eventId: event.id
                )
            }
            Haptics.success()
            saveSuccess = true
            onSaved(updated)
            try? await Task.sleep(nanoseconds: 250_000_000)
            dismiss()
        } catch {
            errorMessage = error.userMessage
        }
    }
}

private struct SavedLocationsQuickStrip: View {
    @ObservedObject private var venuesStore = SavedVenuesStore.shared
    @Binding var geofence: GeofenceInput
    @Binding var venueName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("SAVED LOCATIONS"))
                .font(.caption2.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(HineniTheme.mutedForeground)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(venuesStore.allVenues) { venue in
                        let selected = geofence == venue.geofenceInput
                        Button {
                            Haptics.lightTap()
                            venueName = venue.name
                            geofence = venue.geofenceInput
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: venue.isPolygon ? "hexagon.fill" : "circle.inset.filled")
                                    .font(.caption2)
                                Text(tr(venue.name))
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(selected ? HineniTheme.brandPink : HineniTheme.secondarySurface)
                            .foregroundStyle(selected ? .white : HineniTheme.foreground)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
#endif
