#if canImport(SwiftUI)
import SwiftUI
import HineniCore

struct ScopeBreakdownView: View {
    let event: CheckinEventRow
    let caps: ViewerCaps
    var parentLevel: ScopeLevel? = nil
    var parentName: String? = nil

    @State private var rows: [ScopeRollupRow] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var activeLevel: ScopeLevel? {
        parentLevel ?? ScopeLevel(rawValue: event.scope_level)
    }

    private var childLevel: ScopeLevel? {
        activeLevel?.childLevel
    }

    var body: some View {
        List {
            if isLoading {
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
                ForEach(rows) { row in
                    if let childLevel {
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
        .navigationTitle(parentName ?? childLevel?.childLabel ?? "Scope Breakdown")
        .refreshable {
            await load()
        }
        .task {
            await load()
        }
    }

    private func rowContent(_ row: ScopeRollupRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(row.church_name ?? row.church_id)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 10) {
                    Text("\(row.attended) Present")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(HineniTheme.present)
                    Text("\(row.absent) Absent")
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
                allowedRoles: allowed
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
#endif
