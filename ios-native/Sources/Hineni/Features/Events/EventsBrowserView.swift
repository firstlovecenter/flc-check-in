#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

struct EventsBrowserView: View {
    private let pastPreviewLimit = 5

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locationService: LocationService
    @ObservedObject private var favoritesStore = FavoriteEventsStore.shared

    @State private var events: [CheckinEventRow] = []
    @State private var searchText = ""
    @State private var showAllPast = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var scrollTiltAngle: Double = 0

    private var groupedEvents: (live: [CheckinEventRow], upcoming: [CheckinEventRow], past: [CheckinEventRow]) {
        let now = Date()
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched: [CheckinEventRow] = q.isEmpty ? events : events.filter {
            $0.name.lowercased().contains(q)
                || ($0.scope_church_name?.lowercased().contains(q) ?? false)
                || ($0.venue_name?.lowercased().contains(q) ?? false)
        }

        let isPast: (CheckinEventRow) -> Bool = { evt in
            evt.effectiveStatus(now: now) == .ENDED || (evt.endsAtDate ?? now) <= now
        }
        let opensAt: (CheckinEventRow) -> Date = { evt in
            (evt.startsAtDate ?? now).addingTimeInterval(-3600)
        }

        let sortWithFavorites: ([CheckinEventRow], (CheckinEventRow, CheckinEventRow) -> Bool) -> [CheckinEventRow] = { list, cmp in
            list.sorted { a, b in
                let af = favoritesStore.isFavorite(a.id)
                let bf = favoritesStore.isFavorite(b.id)
                if af != bf { return af && !bf }
                return cmp(a, b)
            }
        }

        let live = sortWithFavorites(
            matched.filter { !isPast($0) && opensAt($0) <= now }
        ) { ($0.endsAtDate ?? .distantFuture) < ($1.endsAtDate ?? .distantFuture) }

        let upcoming = sortWithFavorites(
            matched.filter { !isPast($0) && opensAt($0) > now }
        ) { ($0.startsAtDate ?? .distantFuture) < ($1.startsAtDate ?? .distantFuture) }

        let past = sortWithFavorites(
            matched.filter(isPast)
        ) { ($0.endsAtDate ?? .distantPast) > ($1.endsAtDate ?? .distantPast) }

        return (live, upcoming, past)
    }

    var body: some View {
        VStack(spacing: 0) {
            SearchExpandBar(
                text: $searchText,
                placeholder: "Search events or churches",
                collapsedLabel: "Search events or churches"
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(HineniTheme.background)

            ScrollView {
                LazyVStack(spacing: 16) {
                    if let errorMessage {
                        BannerAlert(kind: .error, message: errorMessage)
                    }

                    SkeletonHandoff(isLoading: isLoading && events.isEmpty) {
                        EventCardSkeletonView(count: 4)
                    } content: {
                        let groups = groupedEvents
                        if groups.live.isEmpty && groups.upcoming.isEmpty && groups.past.isEmpty {
                            HineniCard {
                                EmptyStateView(
                                    icon: "calendar",
                                    title: searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? "No Events Yet"
                                        : "No Matching Events",
                                    message: "Live, upcoming, and past events in your scope will appear here."
                                )
                            }
                        } else {
                            VStack(spacing: 18) {
                                if !groups.live.isEmpty {
                                    eventSection(
                                        title: "Live Events",
                                        systemImage: "bolt.circle.fill",
                                        tone: HineniTheme.present,
                                        events: groups.live,
                                        isLive: true
                                    )
                                }

                                if !groups.upcoming.isEmpty {
                                    eventSection(
                                        title: "Upcoming Events",
                                        systemImage: "clock.fill",
                                        tone: HineniTheme.accentMaps,
                                        events: groups.upcoming,
                                        isLive: false
                                    )
                                }

                                if !groups.past.isEmpty {
                                    let visiblePast = showAllPast ? groups.past : Array(groups.past.prefix(pastPreviewLimit))
                                    let hiddenCount = max(0, groups.past.count - pastPreviewLimit)

                                    VStack(spacing: 10) {
                                        eventSection(
                                            title: "Past Events",
                                            systemImage: "clock.arrow.circlepath",
                                            tone: HineniTheme.mutedForeground,
                                            events: visiblePast,
                                            totalBadgeCount: groups.past.count,
                                            isLive: false
                                        )

                                        if groups.past.count > pastPreviewLimit {
                                            if !showAllPast {
                                                Button {
                                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                                                        showAllPast = true
                                                    }
                                                } label: {
                                                    HStack(spacing: 6) {
                                                        Text(tr("View more (\(hiddenCount) more)"))
                                                        Image(systemName: "chevron.down")
                                                            .font(.caption.weight(.bold))
                                                    }
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(HineniTheme.brandPink)
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 12)
                                                    .background(HineniTheme.card)
                                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                            .stroke(HineniTheme.border.opacity(0.75), lineWidth: 1)
                                                    )
                                                }
                                                .buttonStyle(MagneticButtonStyle())
                                            } else {
                                                Button {
                                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                                                        showAllPast = false
                                                    }
                                                } label: {
                                                    HStack(spacing: 6) {
                                                        Text(tr("Show top 5"))
                                                        Image(systemName: "chevron.up")
                                                            .font(.caption.weight(.bold))
                                                    }
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(HineniTheme.mutedForeground)
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 10)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .trackScrollVelocity($scrollTiltAngle)
                .padding(16)
            }
            .coordinateSpace(name: "hineniScrollSpace")
            .background(HineniTheme.background.ignoresSafeArea())
        }
        .navigationTitle(tr("Events"))
        .refreshable {
            await load()
        }
        .task {
            await load()
        }
        .onChange(of: appState.activeHat?.key) { _ in
            Task { await load() }
        }
    }

    private func eventSection(
        title: String,
        systemImage: String,
        tone: Color,
        events sectionEvents: [CheckinEventRow],
        totalBadgeCount: Int? = nil,
        isLive: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tone.opacity(0.14))
                        .frame(width: 24, height: 24)
                    Image(systemName: systemImage)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tone)
                }
                Text(tr(title.uppercased()))
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HineniTheme.mutedForeground)
                Spacer()
                TrailingCountPill(text: "\(totalBadgeCount ?? sectionEvents.count)", color: tone)
            }

            ForEach(sectionEvents) { evt in
                VStack(spacing: 8) {
                    ZStack(alignment: .bottomTrailing) {
                        NavigationLink {
                            EventDashboardView(eventId: evt.id, initialEvent: evt)
                        } label: {
                            EventCardView(event: evt, userPosition: locationService.currentPosition)
                        }
                        .buttonStyle(.plain)

                        LiquidHeartButton(
                            isActive: favoritesStore.isFavorite(evt.id),
                            size: 16
                        ) {
                            favoritesStore.toggle(evt.id)
                        }
                        .padding(10)
                    }

                    if isLive && evt.effectiveStatus() == .ACTIVE {
                        NavigationLink {
                            CheckInView(event: evt)
                        } label: {
                            HineniPrimaryButton(title: "Check In Now", systemImage: "qrcode.viewfinder") {}
                                .allowsHitTesting(false)
                        }
                        .buttonStyle(MagneticButtonStyle())
                    }
                }
                .velocityTilt(angle: scrollTiltAngle)
            }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            events = try await SupabaseClient.shared.listAllEvents(
                user: appState.currentUser,
                focusedScope: appState.activeHat,
                limit: 200
            )
        } catch {
            errorMessage = error.userMessage
        }
    }
}
#endif
