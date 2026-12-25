#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

enum HomeDestination: Hashable {
    case checkIn(CheckinEventRow)
    case dashboard(CheckinEventRow)
}

struct HomeView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locationService: LocationService
    @ObservedObject private var favoritesStore = FavoriteEventsStore.shared

    @State private var allEvents: [CheckinEventRow] = []
    @State private var checkedInEventIds: Set<String> = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showRoleSwitcher = false
    @State private var showHatPopover = false
    @State private var showCreateEvent = false
    @State private var showQRDisplay = false
    @State private var navigationPath: [HomeDestination] = []
    @State private var routingEventId: String?
    @State private var scrollTiltAngle: Double = 0

    private var user: AppUser? { appState.currentUser }
    private var canCreate: Bool { RoleScopes.canCreateMeetings(user) }

    private var eventGroups: (live: [CheckinEventRow], upcoming: [CheckinEventRow], past: [CheckinEventRow]) {
        let now = Date()
        let isPast: (CheckinEventRow) -> Bool = { evt in
            evt.effectiveStatus(now: now) == .ENDED || (evt.endsAtDate ?? now) < now
        }
        let opensAt: (CheckinEventRow) -> Date = { evt in
            (evt.startsAtDate ?? now).addingTimeInterval(-3600)
        }
        let sortWithFav: ([CheckinEventRow], (CheckinEventRow, CheckinEventRow) -> Bool) -> [CheckinEventRow] = { list, cmp in
            list.sorted { a, b in
                let af = favoritesStore.isFavorite(a.id)
                let bf = favoritesStore.isFavorite(b.id)
                if af != bf { return af && !bf }
                return cmp(a, b)
            }
        }
        let live = sortWithFav(
            allEvents.filter { !isPast($0) && opensAt($0) <= now }
        ) { ($0.endsAtDate ?? .distantFuture) < ($1.endsAtDate ?? .distantFuture) }
        let upcoming = sortWithFav(
            allEvents.filter { !isPast($0) && opensAt($0) > now }
        ) { ($0.startsAtDate ?? .distantFuture) < ($1.startsAtDate ?? .distantFuture) }
        let past = sortWithFav(
            allEvents.filter(isPast)
        ) { ($0.endsAtDate ?? .distantPast) > ($1.endsAtDate ?? .distantPast) }
        return (live, upcoming, past)
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack(alignment: .topLeading) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerCard

                        if locationService.authState == .denied || locationService.authState == .restricted {
                            locationDeniedBanner
                        } else if locationService.authState == .notDetermined {
                            locationPromptBanner
                        }

                        if let errorMessage {
                            BannerAlert(kind: .error, message: errorMessage)
                        }

                        SkeletonHandoff(isLoading: isLoading && allEvents.isEmpty) {
                            EventCardSkeletonView(count: 2)
                        } content: {
                            let groups = eventGroups
                            VStack(alignment: .leading, spacing: 18) {
                                if !groups.live.isEmpty {
                                    liveSection(groups.live)
                                }

                                quickActionsSection(liveCount: groups.live.count + groups.upcoming.count)

                                if groups.live.isEmpty && groups.upcoming.isEmpty && groups.past.isEmpty {
                                    HineniCard {
                                        EmptyStateView(
                                            icon: "calendar.badge.clock",
                                            title: appState.activeHat.map { "No events for \($0.name)" } ?? "No Events Yet",
                                            message: RoleScopes.isMultiRole(appState.availableHats)
                                                ? "Try switching your Church in Focus above or pulling to refresh."
                                                : "Active and upcoming events in your church scope will appear here."
                                        )
                                    }
                                } else {
                                    if !groups.upcoming.isEmpty {
                                        upcomingSection(groups.upcoming)
                                    }
                                    if !groups.past.isEmpty {
                                        recentPastSection(groups.past)
                                    }
                                }
                            }
                        }
                    }
                    .trackScrollVelocity($scrollTiltAngle)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .coordinateSpace(name: "hineniScrollSpace")
                .background(HineniTheme.background.ignoresSafeArea())

                if showHatPopover {
                    hatPopoverOverlay
                }
            }
            .navigationTitle(tr("Hineni"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showQRDisplay = true
                    } label: {
                        Image(systemName: "qrcode")
                    }
                    .accessibilityLabel(tr("Venue QR Display"))
                }
                if canCreate {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showCreateEvent = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(HineniTheme.brandPink)
                        }
                        .accessibilityLabel(tr("Create Event"))
                    }
                }
            }
            .refreshable {
                await appState.refreshRolesFromNeo4j(force: true)
                await loadEvents()
            }
            .task {
                locationService.startUpdating()
                await loadEvents()
                // A slow poll, not a Realtime socket: every member at a service has
                // this screen open, and thousands of sockets would reach the
                // connection limit for news that arrives a few times a day.
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 120...180) * 1_000_000_000)
                    guard !Task.isCancelled else { break }
                    await refreshEventsSilently()
                }
            }
            .onChange(of: appState.activeHat?.key) { _ in
                Task { await loadEvents() }
            }
            .sheet(isPresented: $showRoleSwitcher) {
                RoleSwitcherSheet()
            }
            .sheet(isPresented: $showCreateEvent) {
                NavigationStack {
                    CreateEventView { createdId in
                        Task {
                            await loadEvents()
                            if let evt = try? await SupabaseClient.shared.getEvent(eventId: createdId) {
                                navigationPath.append(.dashboard(evt))
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showQRDisplay) {
                NavigationStack {
                    QRDisplayView(initialEventId: eventGroups.live.first?.id)
                }
            }
            .navigationDestination(for: HomeDestination.self) { dest in
                switch dest {
                case .checkIn(let evt):
                    CheckInView(event: evt, onOpenDashboard: { navigationPath.append(.dashboard(evt)) }) {
                        checkedInEventIds.insert(evt.id)
                    }
                case .dashboard(let evt):
                    EventDashboardView(eventId: evt.id, initialEvent: evt)
                }
            }
        }
    }

    private var hatPopoverOverlay: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture { showHatPopover = false }

            OriginAwarePopover(anchor: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("CHURCH IN FOCUS"))
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(HineniTheme.mutedForeground)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 4)

                    ForEach(appState.availableHats.prefix(4), id: \.key) { hat in
                        hatPopoverRow(hat)
                    }

                    Divider().padding(.vertical, 2)

                    Button {
                        showHatPopover = false
                        showRoleSwitcher = true
                    } label: {
                        HStack {
                            Image(systemName: "square.grid.2x2.fill")
                                .foregroundStyle(HineniTheme.brandPink)
                            Text(tr("All Roles & Cards…"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(HineniTheme.brandPink)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: 260)
            }
            .padding(.top, 140)
            .padding(.leading, 16)
        }
    }

    private func hatPopoverRow(_ hat: RoleScope) -> some View {
        let selected = appState.activeHat?.key == hat.key
        return Button {
            appState.selectHat(hat)
            Haptics.lightTap()
            showHatPopover = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(tr(hat.name))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HineniTheme.foreground)
                    Text(tr("\(hat.level.displayName) · \(hat.source == .admin ? "Admin" : "Leader")"))
                        .font(.caption2)
                        .foregroundStyle(HineniTheme.mutedForeground)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(HineniTheme.brandPink)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(selected ? HineniTheme.brandPink.opacity(0.10) : Color.clear)
        }
        .buttonStyle(.plain)
    }

    private var dateBanner: String {
        let df = DateFormatter()
        df.dateFormat = "EEEE, d MMMM"
        return df.string(from: Date()).uppercased()
    }

    private var greeting: (title: String, detail: String) {
        Greetings.hineni(
            name: user?.firstName ?? user?.displayName ?? tr("Leader"),
            isAdmin: user?.isAdmin == true || user?.isSuperAdmin == true,
            language: LanguageSettings.shared.language
        )
    }

    private var headerCard: some View {
        HineniCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .stroke(HineniTheme.brandPink.opacity(0.35), lineWidth: 2)
                            .frame(width: 54, height: 54)
                        AvatarInitialsView(
                            name: user?.displayName ?? "Leader",
                            imageURL: user?.pictureUrl,
                            size: 48
                        )
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr(dateBanner))
                            .font(.caption2.weight(.bold))
                            .tracking(1)
                            .foregroundStyle(HineniTheme.mutedForeground)

                        Text(verbatim: greeting.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(HineniTheme.foreground)
                        if !greeting.detail.isEmpty {
                            Text(verbatim: greeting.detail)
                                .font(.caption)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                    }
                    Spacer()
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        if RoleScopes.isMultiRole(appState.availableHats) {
                            showHatPopover.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(HineniTheme.brandPink)
                                .frame(width: 6, height: 6)
                            Text(tr(hatBadgeText))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            if RoleScopes.isMultiRole(appState.availableHats) {
                                Image(systemName: "chevron.down")
                                    .font(.caption2.weight(.bold))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(HineniTheme.brandPink.opacity(0.12))
                        .foregroundStyle(HineniTheme.brandPink)
                        .clipShape(Capsule())
                    }
                    .disabled(!RoleScopes.isMultiRole(appState.availableHats))

                    Spacer()

                    Button {
                        showQRDisplay = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "qrcode")
                            Text(tr("QR"))
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(HineniTheme.secondarySurface)
                        .foregroundStyle(HineniTheme.foreground)
                        .clipShape(Capsule())
                    }
                }
            }
        }
    }

    private func quickActionsSection(liveCount: Int) -> some View {
        PoimenSectionCard(title: "Quick Actions", systemImage: "bolt.fill", tone: HineniTheme.brandPink) {
            if canCreate {
                Button {
                    showCreateEvent = true
                } label: {
                    PoimenActionRowLabel(
                        title: "Create Event",
                        subtitle: "Open a new check-in session",
                        systemImage: "plus.circle.fill",
                        tone: HineniTheme.brandPink
                    )
                }
                .buttonStyle(.plain)
            }

            if user?.isAdmin == true || user?.isSuperAdmin == true {
                if canCreate { Divider().padding(.horizontal, 8) }
                NavigationLink {
                    EventsBrowserView()
                } label: {
                    PoimenActionRowLabel(
                        title: "Browse Events",
                        subtitle: "View live, upcoming & past events",
                        systemImage: "calendar",
                        tone: HineniTheme.accentMembers
                    ) {
                        TrailingCountPill(
                            text: "\(liveCount)",
                            color: liveCount > 0 ? HineniTheme.present : HineniTheme.mutedForeground
                        )
                    }
                }
                .buttonStyle(.plain)

                Divider().padding(.horizontal, 8)
                NavigationLink {
                    MemberSearchView()
                } label: {
                    PoimenActionRowLabel(
                        title: "Member Search",
                        subtitle: "Search leaders & admins from directory",
                        systemImage: "magnifyingglass",
                        tone: HineniTheme.accentChurches
                    )
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    EventsBrowserView()
                } label: {
                    PoimenActionRowLabel(
                        title: "Browse Events",
                        subtitle: "View live, upcoming & past events",
                        systemImage: "calendar",
                        tone: HineniTheme.accentMembers
                    ) {
                        TrailingCountPill(
                            text: "\(liveCount)",
                            color: liveCount > 0 ? HineniTheme.present : HineniTheme.mutedForeground
                        )
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var hatBadgeText: String {
        if let hat = appState.activeHat {
            return hat.displayName
        }
        if user?.isSuperAdmin == true {
            return "Superadmin"
        }
        return user?.level.displayName ?? "Leader"
    }

    private var locationPromptBanner: some View {
        HineniCard {
            HStack(spacing: 12) {
                Image(systemName: "location.circle.fill")
                    .font(.title2)
                    .foregroundStyle(HineniTheme.brandPink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Enable Location"))
                        .font(.subheadline.weight(.semibold))
                    Text(tr("Hineni checks your GPS against the venue geofence when you check in."))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                }
                Spacer()
                Button(tr("Allow")) {
                    locationService.requestPermissionIfNeeded()
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.borderedProminent)
                .tint(HineniTheme.brandPink)
            }
        }
    }

    private var locationDeniedBanner: some View {
        BannerAlert(
            kind: .warning,
            title: "Location Disabled",
            message: "Allow Location Access in iOS Settings -> Hineni so you can verify venue presence."
        )
    }

    private func liveSection(_ live: [CheckinEventRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("LIVE NOW"))
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HineniTheme.present)
                Spacer()
                Text(tr("\(live.count)"))
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(HineniTheme.secondarySurface)
                    .clipShape(Capsule())
            }

            if let first = live.first {
                liveEventHero(first)
            }

            ForEach(live.dropFirst()) { evt in
                Button {
                    Task { await openEvent(evt) }
                } label: {
                    EventCardView(
                        event: evt,
                        userPosition: locationService.currentPosition,
                        isRouting: routingEventId == evt.id
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func liveEventHero(_ evt: CheckinEventRow) -> some View {
        let alreadyCheckedIn = checkedInEventIds.contains(evt.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PulsingLiveDot()
                Text(tr(alreadyCheckedIn ? "Checked in" : (evt.status == .PAUSED ? "Check-in paused" : "Check-in open")))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(evt.status == .PAUSED && !alreadyCheckedIn ? HineniTheme.warning : HineniTheme.present)
                Spacer()
                if alreadyCheckedIn {
                    StatusPill(text: "PRESENT", color: HineniTheme.present)
                } else if let pos = locationService.currentPosition,
                   let dist = GeoMath.distanceToEventMeters(pos, event: evt) {
                    let inside = GeoMath.pointInGeofence(pos, event: evt)
                    Text(tr(inside ? "Inside venue fence" : HineniFormatting.formatDistance(dist)))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(inside ? HineniTheme.present : HineniTheme.brandPink)
                }
                LiquidHeartButton(isActive: favoritesStore.isFavorite(evt.id), size: 16) {
                    favoritesStore.toggle(evt.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background((evt.status == .PAUSED && !alreadyCheckedIn ? HineniTheme.warning : HineniTheme.present).opacity(0.08))

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(tr(evt.name))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HineniTheme.foreground)

                Text(tr([
                    evt.scope_church_name ?? ScopeLevel(rawValue: evt.scope_level)?.displayName,
                    evt.venue_name,
                ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")))
                .font(.subheadline)
                .foregroundStyle(HineniTheme.mutedForeground)

                Label(tr(HineniFormatting.formatTimeRange(startsAt: evt.starts_at, endsAt: evt.ends_at)), systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(HineniTheme.mutedForeground)

                HStack(spacing: 10) {
                    if alreadyCheckedIn {
                        HineniPrimaryButton(title: "View Dashboard", systemImage: "chart.bar.fill", tint: HineniTheme.present) {
                            navigationPath.append(.dashboard(evt))
                        }
                    } else {
                        if evt.status != .PAUSED {
                            HineniPrimaryButton(title: "Check In Now", systemImage: "qrcode.viewfinder") {
                                navigationPath.append(.checkIn(evt))
                            }
                        }
                        HineniSecondaryButton(title: "Details", systemImage: "chart.bar.fill") {
                            navigationPath.append(.dashboard(evt))
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .background(HineniTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous)
                .stroke(HineniTheme.present.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 2)
        .velocityTilt(angle: scrollTiltAngle)
    }

    private func upcomingSection(_ upcoming: [CheckinEventRow]) -> some View {
        PoimenSectionCard(
            title: "Upcoming",
            systemImage: "clock.fill",
            tone: HineniTheme.accentMaps
        ) {
            TrailingCountPill(text: "\(upcoming.count)", color: HineniTheme.accentMaps)
        } content: {
            ForEach(Array(upcoming.prefix(3).enumerated()), id: \.element.id) { idx, evt in
                if idx > 0 { Divider().padding(.horizontal, 8) }
                Button {
                    navigationPath.append(.dashboard(evt))
                } label: {
                    poimenEventRowLabel(evt, statusText: "Upcoming", tone: HineniTheme.color(for: ScopeLevel(rawValue: evt.scope_level) ?? .bacenta))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recentPastSection(_ past: [CheckinEventRow]) -> some View {
        PoimenSectionCard(
            title: "Recent",
            systemImage: "clock.arrow.circlepath",
            tone: HineniTheme.mutedForeground
        ) {
            TrailingCountPill(text: "\(past.count)", color: HineniTheme.mutedForeground)
        } content: {
            ForEach(Array(past.prefix(5).enumerated()), id: \.element.id) { idx, evt in
                if idx > 0 { Divider().padding(.horizontal, 8) }
                Button {
                    navigationPath.append(.dashboard(evt))
                } label: {
                    poimenEventRowLabel(evt, statusText: "Ended", tone: HineniTheme.mutedForeground)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func poimenEventRowLabel(_ evt: CheckinEventRow, statusText: String, tone: Color) -> some View {
        let subtitle = [
            evt.scope_church_name,
            evt.venue_name,
            HineniFormatting.formatTimeRange(startsAt: evt.starts_at, endsAt: evt.ends_at),
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .joined(separator: " · ")

        return PoimenActionRowLabel(
            title: evt.name,
            subtitle: subtitle,
            systemImage: "calendar",
            tone: tone
        ) {
            HStack(spacing: 4) {
                LiquidHeartButton(isActive: favoritesStore.isFavorite(evt.id), size: 14) {
                    favoritesStore.toggle(evt.id)
                }
                TrailingCountPill(text: statusText, color: tone)
            }
        }
    }

    private func loadEvents() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        guard let currentUser = user else { return }

        async let hydrationTask: Bool = MemberDirectoryService.shared.hydrateUserChurchContext(user: currentUser)
        do {
            allEvents = try await SupabaseClient.shared.listAllEvents(
                user: currentUser,
                focusedScope: appState.activeHat,
                limit: 100
            )
            await refreshHeroCheckInStatus(user: currentUser)
        } catch {
            errorMessage = error.userMessage
        }

        if await hydrationTask {
            let prevUser = appState.currentUser
            appState.reloadUserFromKeychain()
            if let refreshedUser = appState.currentUser, refreshedUser != prevUser {
                if let refreshedEvents = try? await SupabaseClient.shared.listAllEvents(
                    user: refreshedUser,
                    focusedScope: appState.activeHat,
                    limit: 100
                ) {
                    allEvents = refreshedEvents
                    await refreshHeroCheckInStatus(user: refreshedUser)
                }
            }
        }
    }

    private func refreshEventsSilently() async {
        guard let currentUser = user else { return }
        if let updated = try? await SupabaseClient.shared.listAllEvents(
            user: currentUser,
            focusedScope: appState.activeHat,
            limit: 100
        ) {
            allEvents = updated
            await refreshHeroCheckInStatus(user: currentUser)
        }
    }

    private func refreshHeroCheckInStatus(user: AppUser) async {
        guard let firstLive = eventGroups.live.first else { return }
        if let entry = try? await SupabaseClient.shared.getEventEntryState(
            eventId: firstLive.id,
            memberIds: EventCaps.candidateMemberIds(user: user),
            email: user.email,
            hatLevel: appState.activeHat?.level.rawValue,
            hatId: appState.activeHat?.churchId
        ), entry.alreadyCheckedIn {
            checkedInEventIds.insert(firstLive.id)
        }
    }

    private func openEvent(_ event: CheckinEventRow) async {
        guard let user else { return }
        routingEventId = event.id
        defer { routingEventId = nil }

        do {
            let role = try await SupabaseClient.shared.resolveEventRole(
                eventId: event.id,
                user: user,
                hats: appState.availableHats,
                focusedHat: appState.activeHat,
                chosenKey: appState.eventHatKeys[event.id]
            )
            let route = EventCaps.resolveEventEntryRoute(user: user, hat: role.hat, entry: role.entry)
            switch route {
            case .checkin:
                navigationPath.append(.checkIn(event))
            case .dashboard:
                navigationPath.append(.dashboard(event))
            case .home:
                appState.showToast("This event has ended.", kind: .info)
            }
        } catch {
            navigationPath.append(.dashboard(event))
        }
    }
}

struct EventCardView: View {
    let event: CheckinEventRow
    let userPosition: LatLng?
    var isRouting: Bool = false

    private var effectiveStatus: EventStatus {
        event.effectiveStatus()
    }

    private var distanceText: String? {
        guard let userPosition,
              let dist = GeoMath.distanceToEventMeters(userPosition, event: event)
        else { return nil }
        let inside = GeoMath.pointInGeofence(userPosition, event: event)
        return inside ? "Inside venue fence" : HineniFormatting.formatDistance(dist)
    }

    var body: some View {
        HineniCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    if effectiveStatus == .ACTIVE {
                        PulsingLiveDot()
                            .padding(.top, 4)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr(event.name))
                            .font(.headline)
                            .foregroundStyle(HineniTheme.foreground)
                            .multilineTextAlignment(.leading)
                        if let scopeName = event.scope_church_name, !scopeName.isEmpty {
                            Text(tr("\(ScopeLevel(rawValue: event.scope_level)?.displayName ?? event.scope_level) · \(scopeName)"))
                                .font(.caption)
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                    }
                    Spacer()
                    if isRouting {
                        ProgressView().tint(HineniTheme.brandPink)
                    } else {
                        statusBadge
                    }
                }

                HStack(spacing: 12) {
                    Label(tr(HineniFormatting.formatTimeRange(startsAt: event.starts_at, endsAt: event.ends_at)), systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                }

                HStack(spacing: 10) {
                    if let venue = event.venue_name, !venue.isEmpty {
                        Label(tr(venue), systemImage: "mappin.and.ellipse")
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let distanceText, effectiveStatus == .ACTIVE {
                        Text(tr(distanceText))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(distanceText == "Inside venue fence" ? HineniTheme.present : HineniTheme.brandPink)
                    }
                }
            }
        }
    }

    private var statusBadge: some View {
        switch effectiveStatus {
        case .ACTIVE:
            return StatusPill(text: "LIVE", color: HineniTheme.present)
        case .PAUSED:
            return StatusPill(text: "PAUSED", color: HineniTheme.warning)
        case .ENDED:
            return StatusPill(text: "ENDED", color: HineniTheme.mutedForeground)
        }
    }
}

struct RoleSwitcherSheet: View {
    /// Set on an event page: shows and changes the role for that event only.
    var event: (id: String, hatKey: String?)?

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(tr(event == nil
                        ? "Choose which leadership or admin role you are acting under. Check-in eligibility and dashboards adapt to the selected church & role."
                        : "Choose the role to use for this event. Your Church in Focus stays the same."))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)

                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(appState.availableHats, id: \.key) { hat in
                            ProfileRoleCardView(
                                hat: hat,
                                isActive: (event == nil ? appState.activeHat?.key : event?.hatKey) == hat.key
                            ) {
                                if let event {
                                    appState.eventHatKeys[event.id] = hat.key
                                } else {
                                    appState.selectHat(hat)
                                }
                                Haptics.lightTap()
                                dismiss()
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(HineniTheme.background.ignoresSafeArea())
            .navigationTitle(tr(event == nil ? "Church in Focus" : "Role for This Event"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Done")) { dismiss() }
                }
            }
        }
    }
}
#endif
