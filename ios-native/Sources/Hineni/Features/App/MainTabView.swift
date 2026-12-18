#if canImport(SwiftUI)
import SwiftUI
import HineniCore

struct MainTabView: View {
    @EnvironmentObject private var appState: AppState

    private var showAdminTab: Bool {
        guard let user = appState.currentUser else { return false }
        return RoleScopes.canCreateMeetings(user) || user.isAdmin || user.isSuperAdmin
    }

    var body: some View {
        TabView {
            HomeView()
                .tabItem {
                    Label("Home", systemImage: "house.fill")
                }

            NavigationStack {
                EventsBrowserView()
            }
            .tabItem {
                Label("Events", systemImage: "calendar")
            }

            if showAdminTab {
                NavigationStack {
                    AdminHubView()
                }
                .tabItem {
                    Label("Admin", systemImage: "shield.lefthalf.filled")
                }
            }

            NavigationStack {
                ProfileView()
            }
            .tabItem {
                Label("Profile", systemImage: "person.crop.circle")
            }
        }
        .tint(HineniTheme.brandPink)
    }
}
#endif
