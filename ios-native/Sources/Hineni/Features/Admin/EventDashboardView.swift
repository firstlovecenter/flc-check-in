#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore
#if canImport(Combine)
import Combine
#endif

struct EventDashboardView: View {
    @EnvironmentObject private var appState: AppState

    let eventId: String
    let initialEvent: CheckinEventRow?
    let scopeFilter: EventScopeRef?

    @State private var event: CheckinEventRow?
    @State private var entry: EventEntryState?
    /// The role used on this event: the one picked here, else the user's best for it.
    @State private var eventHat: RoleScope?
    @State private var stats: DashboardStats?
    /// The last refresh failed. Figures already on screen stay; they are never replaced by zeros.
    @State private var statsFailed = false
    @State private var isDeleted = false
    @State private var rate: CheckInRate?
    @State private var rollupRows: [ScopeRollupRow] = []
    @State private var riskyCount = 0
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showCheckIn = false
    @State private var showEntrance = false
    @State private var showQRDisplay = false
    @State private var showEditSheet = false
    @State private var showRoleSwitcher = false
    @State private var showResetPinAlert = false
    @State private var showEndConfirm = false
    @State private var showQuickActionsMenu = false
    @State private var showDeleteSheet = false
    @State private var deleteConfirmText = ""
    @State private var actionBusy = false

    private var caps: ViewerCaps {
        guard let user = appState.currentUser, let entry else {
            return .none
        }
        return EventCaps.capsForEntry(user: user, hat: eventHat, entry: entry)
    }

    private var eventNotStarted: Bool {
        guard let s = event?.startsAtDate else { return false }
        return s > Date()
    }

    /// Only the person who made the event may check others in by face; the server enforces it.
    private var isCreator: Bool {
        guard let creator = event?.created_by_id, let user = appState.currentUser else { return false }
        return creator == user.userId || creator == user.graphMemberId
    }

    private var isCheckedIn: Bool {
        caps.canCheckIn && (entry?.alreadyCheckedIn == true || stats?.viewer_checked_in == true)
    }

    private var activeChildLevel: ScopeLevel? {
        let baseLevel: String
        if let scopeFilter {
            baseLevel = scopeFilter.level
        } else if !caps.canManage && !caps.canViewFullEvent, let vs = caps.viewerScope {
            baseLevel = vs.level
        } else {
            baseLevel = event?.scope_level ?? ""
        }
        guard baseLevel != ScopeLevel.governorship.rawValue else { return nil }
        return ScopeLevel(rawValue: baseLevel)?.childLevel
    }

    init(eventId: String, initialEvent: CheckinEventRow? = nil, scopeFilter: EventScopeRef? = nil) {
        self.eventId = eventId
        self.initialEvent = initialEvent
        self.scopeFilter = scopeFilter
        self._event = State(initialValue: initialEvent)
    }

    var body: some View {
        ActionErrorHost(errorMessage) {
            ZStack(alignment: .topTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        SkeletonHandoff(isLoading: isLoading && event == nil) {
                            EventCardSkeletonView(count: 3)
                        } content: {
                            if let event {
                                loadedDashboardContent(for: event)
                            }
                        }
                    }
                    .padding(16)
                }
                .background(HineniTheme.background.ignoresSafeArea())

                if showQuickActionsMenu, let event {
                    quickActionsOverlay(for: event)
                }
            }
            .background(DismissWhen(isDeleted))
            .navigationTitle(tr(event?.name ?? "Event Dashboard"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if caps.canManage && scopeFilter == nil {
                            Button {
                                showEditSheet = true
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .accessibilityLabel(tr("Edit Event"))
                        }
                        if event != nil {
                            Button {
                                showQuickActionsMenu.toggle()
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel(tr("Event Quick Actions"))
                        }
                    }
                }
            }
            .refreshable {
                await loadAll()
            }
            .task {
                let realtimeTask = SupabaseRealtimeClient.subscribe(
                    topicSuffix: "dashboard:\(eventId)",
                    postgresChanges: [
                        ["event": "*", "schema": "public", "table": "checkin_records", "filter": "event_id=eq.\(eventId)"],
                        ["event": "UPDATE", "schema": "public", "table": "checkin_events", "filter": "id=eq.\(eventId)"],
                    ],
                    debounceMs: 800
                ) {
                    Task { await refreshStatsOnly() }
                }
                defer { realtimeTask.cancel() }

                await loadAll()
                while !Task.isCancelled {
                    // Counting a large roster is the most expensive read in the app, so
                    // only the people running the event get the fast refresh.
                    let seconds: Double = isCreator ? 8
                        : caps.canManage ? 15 : 60
                    let intervalNs = UInt64(seconds * Double.random(in: 0.85...1.15) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: intervalNs)
                    guard !Task.isCancelled else { break }
                    if event?.effectiveStatus() == .ACTIVE || stats == nil || statsFailed {
                        await refreshStatsOnly()
                    }
                }
            }
            .onChange(of: appState.eventHatKeys[eventId]) { _ in
                Task { await loadAll() }
            }
            // The full set of roles can arrive a moment after sign-in.
            .onChange(of: appState.availableHats.map(\.key)) { _ in
                Task { await loadAll() }
            }
            .sheet(isPresented: $showRoleSwitcher) {
                RoleSwitcherSheet(event: (eventId, eventHat?.key))
            }
            .sheet(isPresented: $showQRDisplay) {
                NavigationStack {
                    QRDisplayView(initialEventId: eventId)
                }
            }
            .navigationDestination(isPresented: $showEntrance) {
                if let event { EntranceScanView(event: event) }
            }
            .navigationDestination(isPresented: $showCheckIn) {
                if let event {
                    CheckInView(event: event, onOpenDashboard: { showCheckIn = false }) {
                        Task { await loadAll() }
                    }
                }
            }
            .sheet(isPresented: $showEditSheet) {
                if let event {
                    NavigationStack {
                        EventEditView(event: event) { updated in
                            self.event = updated
                            Task { await loadAll() }
                        }
                    }
                }
            }
            .sheet(isPresented: $showDeleteSheet) {
                NavigationStack {
                    Form {
                        Section {
                            Text(tr("This permanently deletes the event and all attendance records. Type DELETE to confirm."))
                                .font(.subheadline)
                                .foregroundStyle(HineniTheme.mutedForeground)
                            TextField(tr("Type DELETE"), text: $deleteConfirmText).autocorrectionDisabled().submitLabel(.done)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                        }
                        Section {
                            HoldToConfirmButton(
                                title: "Hold to Delete Permanently",
                                holdingTitle: "Deleting event…",
                                systemImage: "trash.fill",
                                tint: HineniTheme.absent,
                                isDisabled: deleteConfirmText.trimmingCharacters(in: .whitespaces) != "DELETE"
                            ) {
                                showDeleteSheet = false
                                Task { await deleteEventNow() }
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }
                    }
                    .environment(\.actionErrors, ActionErrors()) // errors belong to the button that opened this sheet
                .navigationTitle(tr("Delete Event"))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("Cancel")) { showDeleteSheet = false }
                        }
                    }
                }
            }
            .alert(tr("Unlock PIN entry?"), isPresented: $showResetPinAlert) {
                Button(tr("Unlock")) {
                    Task { await unlockPinEntry() }
                }
                Button(tr("Cancel"), role: .cancel) {}
            } message: {
                Text(tr("People locked out after 5 wrong PINs can try again straight away. The PIN itself keeps changing every 15 seconds."))
            }
            .sheet(isPresented: $showEndConfirm) {
                NavigationStack {
                    VStack(spacing: 16) {
                        BannerAlert(
                            kind: .warning,
                            title: "End Event Now?",
                            message: "Members will no longer be able to scan QR codes or enter PINs to check in."
                        )
                        HoldToConfirmButton(
                            title: "Hold to End Event",
                            holdingTitle: "Ending event…",
                            systemImage: "stop.circle.fill",
                            tint: HineniTheme.absent
                        ) {
                            showEndConfirm = false
                            Task { await endEventNow() }
                        }
                        Spacer()
                    }
                    .padding(20)
                    .background(HineniTheme.background.ignoresSafeArea())
                    .environment(\.actionErrors, ActionErrors()) // errors belong to the button that opened this sheet
                .navigationTitle(tr("End Event"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("Cancel")) { showEndConfirm = false }
                        }
                    }
                }
                .presentationDetents([.height(250)])
            }
        }
    }

    private func loadedDashboardContent(for event: CheckinEventRow) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            EventLiveHeaderView(event: event)

            titleAndScopeSwitcher(event)

            ScreenError(errorMessage)

            if caps.canCheckIn && !isCheckedIn && event.effectiveStatus() == .ACTIVE {
                HineniPrimaryButton(title: "Check In Now", systemImage: "qrcode.viewfinder") {
                    showCheckIn = true
                }
            } else if caps.canCheckIn && isCheckedIn {
                BannerAlert(
                    kind: .success,
                    title: "You are checked in",
                    message: "Your attendance has been recorded for this event."
                )
            }

            if isCreator && scopeFilter == nil && event.effectiveStatus() == .ACTIVE
                && event.allowed_check_in_methods.contains(.BIOMETRIC) {
                HineniSecondaryButton(title: "Check People In by Face", systemImage: "person.crop.square") { showEntrance = true }
            }

            liveStatsSection(event)

            if caps.canManage && riskyCount > 0 {
                NavigationLink {
                    EventMembersView(event: event, caps: caps, initialTab: .present, flaggedOnly: true)
                } label: {
                    BannerAlert(
                        kind: .warning,
                        title: "Shared Device Alert",
                        message: "\(riskyCount) check-in(s) share a device fingerprint across multiple leaders. Tap to review."
                    )
                }
                .buttonStyle(.plain)
            }

            if caps.canViewFullEvent, let childLevel = activeChildLevel, !rollupRows.isEmpty {
                inlineRollupSection(event: event, childLevel: childLevel)
            }

            navigationCards(event)

            if caps.canManage && scopeFilter == nil {
                adminControlsCard(event)
            }
        }
    }

    private func quickActionsOverlay(for event: CheckinEventRow) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture { showQuickActionsMenu = false }

            OriginAwarePopover(anchor: .topTrailing) {
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        showQuickActionsMenu = false
                        showQRDisplay = true
                    } label: {
                        Label(tr("Venue QR & PIN"), systemImage: "qrcode")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)

                    if caps.canManage && scopeFilter == nil {
                        Divider()
                        Button {
                            showQuickActionsMenu = false
                            showEditSheet = true
                        } label: {
                            Label(tr("Edit Event"), systemImage: "pencil")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)

                        if event.effectiveStatus() != .ENDED {
                            Divider()
                            Button {
                                showQuickActionsMenu = false
                                Task { await extendBy(minutes: 30) }
                            } label: {
                                Label(tr("Extend +30 min"), systemImage: "clock.badge.checkmark")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)

                            Divider()
                            Button(role: .destructive) {
                                showQuickActionsMenu = false
                                showEndConfirm = true
                            } label: {
                                Label(tr("End Event Now"), systemImage: "stop.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HineniTheme.absent)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(width: 215)
            }
            .padding(.top, 8)
            .padding(.trailing, 14)
        }
    }

    private func titleAndScopeSwitcher(_ event: CheckinEventRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr(event.name))
                .font(.title2.weight(.bold))
                .foregroundStyle(HineniTheme.foreground)

            let scopeTitle: String = {
                if let scopeFilter {
                    return "\(scopeFilter.name ?? scopeFilter.id) · \(ScopeLevel(rawValue: scopeFilter.level)?.displayName ?? scopeFilter.level)"
                }
                return "\(event.scope_church_name ?? "") \(ScopeLevel(rawValue: event.scope_level)?.displayName ?? event.scope_level)"
            }()
            if !scopeTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(tr(scopeTitle))
                    .font(.subheadline)
                    .foregroundStyle(HineniTheme.mutedForeground)
            }

            if let venue = event.venue_name, !venue.isEmpty {
                Label(tr(venue), systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(HineniTheme.mutedForeground)
            }

            if RoleScopes.isMultiRole(appState.availableHats) {
                Button {
                    showRoleSwitcher = true
                } label: {
                    HStack(spacing: 6) {
                        Text(tr(eventHat?.displayName ?? "Switch Role"))
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(HineniTheme.brandPink.opacity(0.12))
                    .foregroundStyle(HineniTheme.brandPink)
                    .clipShape(Capsule())
                }
                .padding(.top, 2)
            }
        }
    }

    private func liveStatsSection(_ event: CheckinEventRow) -> some View {
        let attended = stats?.attended ?? 0
        let displayedAbsent = eventNotStarted ? 0 : (stats?.absent ?? 0)
        let expected = attended + (stats?.absent ?? 0)
        let pct = expected > 0 ? Int((Double(attended) / Double(expected) * 100.0).rounded()) : 0

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("LIVE CHECK-INS"))
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HineniTheme.mutedForeground)
                Spacer()
                if let updated = stats?.updated_at, !updated.isEmpty {
                    Text(tr("Updated \(HineniFormatting.formatShortTime(updated))"))
                        .font(.caption2)
                        .foregroundStyle(HineniTheme.mutedForeground)
                }
            }

            HineniCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(tr(stats == nil ? (statsFailed ? "Figures not loaded" : "Loading figures…") : "\(attended) of \(expected) present"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HineniTheme.foreground)
                        Spacer()
                        Text(tr(stats == nil ? "—" : "\(pct)%"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(HineniTheme.foreground)
                    }

                    ProgressView(
                        value: Double(expected > 0 ? min(attended, expected) : 0),
                        total: Double(max(1, expected))
                    )
                    .tint(HineniTheme.present)

                    if statsFailed {
                        Text(tr(stats == nil ? "Check your connection, then pull down to try again." : "Couldn't refresh. These are the last figures we received."))
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }

                    if let rate, rate.recent > 0 {
                        Label(tr("\(rate.recent) check-in(s) in the last \(rate.windowMin) min"), systemImage: "bolt.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HineniTheme.present)
                    }
                }
            }

            VStack(spacing: 0) {
                if caps.canView {
                    NavigationLink {
                        EventMembersView(event: event, caps: caps, initialTab: .present, initialScopeFilter: scopeFilter)
                    } label: {
                        liveStatRow(icon: "checkmark", tint: HineniTheme.present, label: "Present", count: attended)
                    }
                    .buttonStyle(.plain)

                    Divider()

                    NavigationLink {
                        EventMembersView(event: event, caps: caps, initialTab: .absent, initialScopeFilter: scopeFilter)
                    } label: {
                        liveStatRow(icon: "exclamationmark.triangle", tint: HineniTheme.absent, label: "Absent", count: displayedAbsent)
                    }
                    .buttonStyle(.plain)

                    Divider()

                    NavigationLink {
                        EventMembersView(event: event, caps: caps, initialTab: .all, initialScopeFilter: scopeFilter)
                    } label: {
                        liveStatRow(icon: "person.3", tint: HineniTheme.foreground, label: "Total Expected", count: expected)
                    }
                    .buttonStyle(.plain)
                } else {
                    liveStatRow(icon: "checkmark", tint: HineniTheme.present, label: "Present", count: attended, showChevron: false)
                    Divider()
                    liveStatRow(icon: "exclamationmark.triangle", tint: HineniTheme.absent, label: "Absent", count: displayedAbsent, showChevron: false)
                    Divider()
                    liveStatRow(icon: "person.3", tint: HineniTheme.foreground, label: "Total Expected", count: expected, showChevron: false)
                }
            }
            .background(HineniTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous)
                    .stroke(HineniTheme.border.opacity(0.6), lineWidth: 1)
            )
        }
    }

    private func liveStatRow(icon: String, tint: Color, label: String, count: Int, showChevron: Bool = true) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
            }
            Text(tr(label))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HineniTheme.foreground)
            Spacer()
            Text(tr(stats == nil ? "—" : "\(count)"))
                .font(.title3.weight(.bold))
                .foregroundStyle(tint)
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HineniTheme.mutedForeground)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func inlineRollupSection(event: CheckinEventRow, childLevel: ScopeLevel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr((childLevel.childLabel ?? childLevel.displayName).uppercased()))
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HineniTheme.mutedForeground)
                Spacer()
                NavigationLink {
                    ScopeBreakdownView(event: event, caps: caps, scope: scopeFilter)
                } label: {
                    Text(tr("See all"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HineniTheme.brandPink)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(rollupRows.prefix(5).enumerated()), id: \.element.id) { idx, row in
                    if idx > 0 { Divider() }
                    NavigationLink {
                        EventMembersView(
                            event: event,
                            caps: caps,
                            initialScopeFilter: EventScopeRef(level: childLevel.rawValue, id: row.church_id, name: row.church_name)
                        )
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(tr(row.church_name ?? row.church_id))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HineniTheme.foreground)
                                ProgressView(
                                    value: Double(row.expected > 0 ? min(row.attended, row.expected) : 0),
                                    total: Double(max(1, row.expected))
                                )
                                .tint(HineniTheme.present)
                            }
                            Text(tr("\(row.attended)/\(row.expected)"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(HineniTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous)
                    .stroke(HineniTheme.border.opacity(0.6), lineWidth: 1)
            )
        }
    }

    private func navigationCards(_ event: CheckinEventRow) -> some View {
        VStack(spacing: 10) {
            if caps.canManage || event.is_public == true {
                Button {
                    showQRDisplay = true
                } label: {
                    navRow(icon: "qrcode", title: "Venue QR & PIN Display", color: HineniTheme.brandPink)
                }
                .buttonStyle(.plain)
            }

            if caps.canManage {
                NavigationLink {
                    AuditLogView(eventId: event.id, eventName: event.name)
                } label: {
                    navRow(icon: "clock.arrow.circlepath", title: "Manual & Audit History", color: HineniTheme.accentMaps)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func navRow(icon: String, title: String, color: Color) -> some View {
        HineniCard(padding: 14) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 28)
                Text(tr(title))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HineniTheme.foreground)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(HineniTheme.mutedForeground)
            }
        }
    }

    private func adminControlsCard(_ event: CheckinEventRow) -> some View {
        HineniCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Admin Controls"))
                    .font(.headline)
                    .foregroundStyle(HineniTheme.foreground)

                HStack(spacing: 10) {
                    if event.effectiveStatus() == .PAUSED {
                        HineniPrimaryButton(title: "Resume", systemImage: "play.fill", isLoading: actionBusy, tint: HineniTheme.present) {
                            Task { await togglePause(resume: true) }
                        }
                    } else if event.effectiveStatus() == .ACTIVE {
                        HineniSecondaryButton(title: "Pause", systemImage: "pause.fill", foreground: HineniTheme.warning) {
                            Task { await togglePause(resume: false) }
                        }
                    }

                    HineniSecondaryButton(title: "Edit", systemImage: "pencil") {
                        showEditSheet = true
                    }
                }

                if event.effectiveStatus() != .ENDED {
                    HStack(spacing: 10) {
                        HineniSecondaryButton(title: "+30 min", systemImage: "clock.badge.checkmark") {
                            Task { await extendBy(minutes: 30) }
                        }
                        HineniSecondaryButton(title: "+60 min", systemImage: "clock.badge.plus") {
                            Task { await extendBy(minutes: 60) }
                        }
                    }

                    if event.allowed_check_in_methods.contains(.PIN) {
                        HineniSecondaryButton(title: "Unlock PIN Entry", systemImage: "key.fill") {
                            showResetPinAlert = true
                        }
                    }

                    HineniSecondaryButton(title: "End Event Now", systemImage: "stop.circle.fill", foreground: HineniTheme.absent) {
                        showEndConfirm = true
                    }
                }

                if appState.currentUser?.isSuperAdmin == true || isCreator {
                    ErrorButton(role: .destructive) {
                        deleteConfirmText = ""
                        showDeleteSheet = true
                    } label: {
                        Text(tr("Delete Event"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func loadAll() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let loadedEvent = try await SupabaseClient.shared.getEvent(eventId: eventId)
            event = loadedEvent
            if let user = appState.currentUser {
                let chosenKey = appState.eventHatKeys[eventId]
                let role = try await SupabaseClient.shared.resolveEventRole(
                    eventId: eventId,
                    user: user,
                    hats: appState.availableHats,
                    focusedHat: appState.activeHat,
                    chosenKey: chosenKey
                )
                // A different role was picked meanwhile; that load has the right answer.
                guard chosenKey == appState.eventHatKeys[eventId] else { return }
                eventHat = role.hat
                entry = role.entry
            }
            await refreshStatsOnly()
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func refreshStatsOnly() async {
        guard let evt = event else { return }
        let allowed = evt.scope_level == "special_group" ? nil : evt.allowed_roles
        do {
            let next = try await fetchStats(allowed: allowed)
            if next != stats { stats = next }
            statsFailed = false
        } catch {
            if !Task.isCancelled { statsFailed = true }
        }

        async let rateTask = SupabaseClient.shared.getEventCheckInRate(eventId: eventId)
        async let riskTask = SupabaseClient.shared.getRiskyCheckInCount(eventId: eventId)
        if caps.canViewFullEvent, let childLevel = activeChildLevel {
            if let nextRollup = try? await SupabaseClient.shared.getEventScopeRollup(
                eventId: eventId,
                childLevel: childLevel.rawValue,
                allowedRoles: allowed,
                scope: scopeFilter
            ), nextRollup != rollupRows {
                rollupRows = nextRollup
            }
        }
        if let nextRate = try? await rateTask, nextRate != rate {
            rate = nextRate
        }
        if let nextRisk = try? await riskTask, nextRisk != riskyCount {
            riskyCount = nextRisk
        }
    }

    private func fetchStats(allowed: [String]?) async throws -> DashboardStats {
        let viewerIds = appState.currentUser.map { EventCaps.candidateMemberIds(user: $0) } ?? []
        let viewerScope = !caps.canManage && !caps.canViewFullEvent ? caps.viewerScope : nil
        var memberIds: [String]?
        if let level = scopeFilter?.level ?? viewerScope?.level, let id = scopeFilter?.id ?? viewerScope?.id {
            let ids = try await SupabaseClient.shared.listEventScopeMembersWithProfiles(
                eventId: eventId, allowedRoles: allowed, scopeLevel: level, scopeChurchId: id
            ).map(\.id)
            if ids.isEmpty {
                return DashboardStats(attended: 0, absent: 0, viewer_checked_in: false, updated_at: HineniDateParser.toISOString(Date()))
            }
            memberIds = ids
        }
        return try await SupabaseClient.shared.getEventDashboardStats(
            eventId: eventId,
            memberIds: memberIds,
            allowedRoles: memberIds == nil ? allowed : nil,
            notStarted: false,
            viewerMemberIds: viewerIds
        )
    }

    private func togglePause(resume: Bool) async {
        actionBusy = true
        defer { actionBusy = false }
        do {
            let updated = resume
                ? try await SupabaseClient.shared.resumeEvent(eventId: eventId)
                : try await SupabaseClient.shared.pauseEvent(eventId: eventId)
            event = updated
            if let user = appState.currentUser {
                await SupabaseClient.shared.addAuditLog(
                    action: resume ? "event.resume" : "event.pause",
                    actorId: user.userId,
                    actorName: user.fullName,
                    eventId: eventId,
                    details: ["status": updated.status.rawValue]
                )
            }
            appState.showToast(resume ? "Event resumed" : "Event paused", kind: .success)
        } catch {
            appState.showToast(error.userMessage, kind: .error)
        }
    }

    private func extendBy(minutes: Int) async {
        guard let evt = event, let currentEnd = evt.endsAtDate else { return }
        actionBusy = true
        defer { actionBusy = false }
        let newEnd = max(Date(), currentEnd).addingTimeInterval(Double(minutes * 60))
        do {
            event = try await SupabaseClient.shared.extendEvent(eventId: eventId, newEndsAt: newEnd)
            if let user = appState.currentUser {
                await SupabaseClient.shared.addAuditLog(
                    action: "event.extend",
                    actorId: user.userId,
                    actorName: user.fullName,
                    eventId: eventId,
                    details: ["minutes": String(minutes)]
                )
            }
            appState.showToast("Extended by \(minutes) minutes", kind: .success)
        } catch {
            appState.showToast(error.userMessage, kind: .error)
        }
    }

    private func unlockPinEntry() async {
        do {
            try await SupabaseClient.shared.unlockPinEntry(eventId: eventId)
            if let user = appState.currentUser {
                await SupabaseClient.shared.addAuditLog(
                    action: "pin.reset",
                    actorId: user.userId,
                    actorName: user.fullName,
                    eventId: eventId
                )
            }
            appState.showToast("PIN entry unlocked", kind: .success)
        } catch {
            appState.showToast(error.userMessage, kind: .error)
        }
    }

    private func endEventNow() async {
        do {
            let updated = try await SupabaseClient.shared.endEvent(eventId: eventId)
            event = updated
            if let user = appState.currentUser {
                await SupabaseClient.shared.addAuditLog(
                    action: "event.end",
                    actorId: user.userId,
                    actorName: user.fullName,
                    eventId: eventId,
                    details: ["status": updated.status.rawValue]
                )
            }
            appState.showToast("Event ended", kind: .info)
        } catch {
            appState.showToast(error.userMessage, kind: .error)
        }
    }

    private func deleteEventNow() async {
        guard let user = appState.currentUser else { return }
        do {
            try await SupabaseClient.shared.deleteEvent(eventId: eventId, adminEmail: user.email, memberId: user.graphMemberId ?? user.userId)
            // Logged by the database (draft 051): an entry written from here would
            // refer to an event that no longer exists and be rejected.
            appState.showToast("Event deleted", kind: .info)
            isDeleted = true
        } catch {
            appState.showToast(error.userMessage, kind: .error)
        }
    }
}

/// Closes the screen it sits in. Kept apart because a screen that reads `dismiss` itself is redrawn
/// each time another opens on top of it, and with check-in open that never settled.
private struct DismissWhen: View {
    @Environment(\.dismiss) private var dismiss
    let isDone: Bool

    init(_ isDone: Bool) { self.isDone = isDone }

    var body: some View {
        Color.clear.onChange(of: isDone) { done in
            if done { dismiss() }
        }
    }
}

private struct EventLiveHeaderView: View {
    let event: CheckinEventRow

    private enum Phase {
        case ended, paused, live, opensSoon, scheduled
    }

    private func phase(at now: Date) -> Phase {
        if event.status == .ENDED { return .ended }
        if let end = event.endsAtDate, now > end { return .ended }
        if event.status == .PAUSED { return .paused }
        if let start = event.startsAtDate {
            if now >= start { return .live }
            if now >= start.addingTimeInterval(-3600) { return .opensSoon }
            return .scheduled
        }
        return .live
    }

    private func tint(for phase: Phase) -> Color {
        switch phase {
        case .live: return HineniTheme.present
        case .opensSoon: return HineniTheme.brandPink
        case .paused: return HineniTheme.warning
        case .ended, .scheduled: return HineniTheme.mutedForeground
        }
    }

    private func label(for phase: Phase) -> String {
        switch phase {
        case .live: return "Live Now"
        case .opensSoon: return "Opens Soon"
        case .paused: return "Paused"
        case .ended: return "Ended"
        case .scheduled: return "Scheduled"
        }
    }

    private func timingText(for phase: Phase, now: Date) -> String? {
        switch phase {
        case .live:
            guard let end = event.endsAtDate else { return nil }
            return "\(formatDuration(end.timeIntervalSince(now))) remaining"
        case .opensSoon:
            guard let start = event.startsAtDate else { return nil }
            return "Starts in \(formatDuration(start.timeIntervalSince(now)))"
        case .scheduled:
            guard let start = event.startsAtDate else { return nil }
            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            return df.string(from: start)
        case .paused, .ended:
            return nil
        }
    }

    private func formatDuration(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        if m > 0 { return String(format: "%dm %02ds", m, s) }
        return "\(s)s"
    }

    var body: some View {
        let initialPhase = phase(at: Date())
        if initialPhase == .live || initialPhase == .opensSoon {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(at: context.date)
            }
        } else {
            content(at: Date())
        }
    }

    private func content(at now: Date) -> some View {
        let currentPhase = phase(at: now)
        let currentTint = tint(for: currentPhase)
        return HStack(spacing: 12) {
            if currentPhase == .live {
                PulsingLiveDot()
            } else {
                Circle()
                    .fill(currentTint)
                    .frame(width: 10, height: 10)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(tr(label(for: currentPhase)))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(currentTint)
                if let text = timingText(for: currentPhase, now: now) {
                    Text(tr(text))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(currentTint.opacity(0.85))
                }
            }
            Spacer()
            if currentPhase == .ended {
                Text(tr("Check-in closed"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HineniTheme.mutedForeground)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(currentTint.opacity(0.11))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(currentTint.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif
