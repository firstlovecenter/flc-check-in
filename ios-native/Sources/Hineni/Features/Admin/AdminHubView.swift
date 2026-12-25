#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

struct AdminHubView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showCreateEvent = false
    @State private var showQRDisplay = false

    private var user: AppUser? { appState.currentUser }
    private var canCreate: Bool { RoleScopes.canCreateMeetings(user) }
    private var isAdmin: Bool { user?.isAdmin == true || user?.isSuperAdmin == true }
    private var isSuperAdmin: Bool { user?.isSuperAdmin == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PoimenSectionCard(title: "Events & Check-In", systemImage: "calendar.badge.plus", tone: HineniTheme.brandPink) {
                    if canCreate {
                        Button {
                            showCreateEvent = true
                        } label: {
                            PoimenActionRowLabel(
                                title: "Create Check-In Event",
                                subtitle: "Open a new service or leadership check-in",
                                systemImage: "plus.circle.fill",
                                tone: HineniTheme.brandPink
                            ) {
                                TrailingCountPill(text: "New", color: HineniTheme.brandPink)
                            }
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.horizontal, 8)
                    }

                    Button {
                        showQRDisplay = true
                    } label: {
                        PoimenActionRowLabel(
                            title: "Display Event QR",
                            subtitle: "Launch projector QR & rotating PIN screen",
                            systemImage: "qrcode",
                            tone: HineniTheme.present
                        )
                    }
                    .buttonStyle(.plain)

                    if isAdmin {
                        Divider().padding(.horizontal, 8)
                        NavigationLink {
                            ReportsView()
                        } label: {
                            PoimenActionRowLabel(
                                title: "CSV Attendance Reports",
                                subtitle: "Export attendance summaries",
                                systemImage: "doc.text.fill",
                                tone: HineniTheme.accentMaps
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isAdmin {
                    PoimenSectionCard(title: "Church Directory", systemImage: "person.2.fill", tone: HineniTheme.accentMembers) {
                        NavigationLink {
                            MemberSearchView()
                        } label: {
                            PoimenActionRowLabel(
                                title: "Member Search",
                                subtitle: "Search leaders & admins from Neo4j directory",
                                systemImage: "magnifyingglass",
                                tone: HineniTheme.accentMembers
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isSuperAdmin {
                    PoimenSectionCard(title: "Superadmin Tools", systemImage: "shield.lefthalf.filled", tone: HineniTheme.accentChurches) {
                        NavigationLink {
                            SpecialGroupsView()
                        } label: {
                            PoimenActionRowLabel(
                                title: "Special Groups",
                                subtitle: "Manage cross-church attendance groups",
                                systemImage: "rectangle.3.group.fill",
                                tone: HineniTheme.accentChurches
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().padding(.horizontal, 8)

                        PoimenActionRowLabel(
                            title: "Automatic Neo4j Sync",
                            subtitle: "Tree & memberships sync daily at 12:00 AM GMT",
                            systemImage: "arrow.triangle.2.circlepath",
                            tone: HineniTheme.present,
                            showChevron: false
                        ) {
                            TrailingCountPill(text: "12 AM", color: HineniTheme.present)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .navigationTitle(tr("Admin"))
        .sheet(isPresented: $showCreateEvent) {
            NavigationStack {
                CreateEventView()
            }
        }
        .sheet(isPresented: $showQRDisplay) {
            NavigationStack {
                QRDisplayView(initialEventId: nil)
            }
        }
    }
}
#endif
