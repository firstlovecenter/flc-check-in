#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

struct ScopeBreakdownView: View {
    let event: CheckinEventRow
    let caps: ViewerCaps
    /// The church being looked at, or nil for the whole event.
    var scope: EventScopeRef? = nil

    @State private var rows: [ScopeRollupRow] = []
    /// Everyone expected, each counted once.
    @State private var headcount: Int?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var activeLevel: ScopeLevel? {
        ScopeLevel(rawValue: scope?.level ?? event.scope_level)
    }

    private var childLevel: ScopeLevel? {
        activeLevel?.childLevel
    }

    var body: some View {
        List {
            if isLoading && rows.isEmpty {
                ProgressView().tint(HineniTheme.brandPink)
            } else if let errorMessage {
                BannerAlert(kind: .error, message: errorMessage)
            } else if rows.isEmpty {
                EmptyStateView(
                    icon: "chart.bar.xaxis",
                    title: "No Sub-Scopes",
                    message: "No child scope attendance breakdown is available for this event."
                )
            } else {
                if let headcount, rows.reduce(0, { $0 + $1.expected }) > headcount {
                    Text(tr("Some people belong to more than one of these churches. They're counted in each, so the rows add up to more than the total."))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                }
                ForEach(rows) { row in
                    if let childLevel, !row.church_id.isEmpty {
                        NavigationLink {
                            EventMembersView(
                                event: event,
                                caps: caps,
                                initialScopeFilter: EventScopeRef(
                                    level: childLevel.rawValue,
                                    id: row.church_id,
                                    name: row.church_name
                                )
                            )
                        } label: {
                            rowContent(row)
                        }
                    } else {
                        rowContent(row)
                    }
                }
            }
        }
        .navigationTitle(tr(scope?.name ?? childLevel?.childLabel ?? "Scope Breakdown"))
        .refreshable {
            await load()
        }
        .task {
            await load()
        }
    }

    private var notStarted: Bool { (event.startsAtDate ?? .distantPast) > Date() }

    private func rowContent(_ row: ScopeRollupRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr(row.church_id.isEmpty ? "Not in one of these churches" : row.church_name ?? row.church_id))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 10) {
                    Text(tr("\(row.attended) Present"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HineniTheme.present)
                    Text(tr("\(notStarted ? 0 : row.absent) Absent"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HineniTheme.absent)
                }
            }

            ProgressView(
                value: Double(row.expected > 0 ? min(row.attended, row.expected) : 0),
                total: Double(max(1, row.expected))
            )
            .tint(HineniTheme.present)
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        guard let childLevel else {
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let allowed = event.scope_level == "special_group" ? nil : event.allowed_roles
            rows = try await SupabaseClient.shared.getEventScopeRollup(
                eventId: event.id,
                childLevel: childLevel.rawValue,
                allowedRoles: allowed,
                scope: scope,
                includeUnassigned: true
            )
            if scope == nil, let stats = try? await SupabaseClient.shared.getEventDashboardStats(eventId: event.id, allowedRoles: allowed) {
                headcount = stats.attended + stats.absent
            }
        } catch {
            errorMessage = error.userMessage
        }
    }
}
#endif
