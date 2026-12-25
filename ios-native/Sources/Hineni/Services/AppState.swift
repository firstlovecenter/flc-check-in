import Foundation
import HineniCore
#if canImport(Combine)
import Combine
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

enum ThemePreference: String, CaseIterable, Identifiable {
    case light
    case dark
    case system

    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        }
    }

    #if canImport(SwiftUI)
    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
    #endif
}

struct ToastMessage: Equatable, Identifiable {
    enum Kind {
        case info
        case success
        case error
    }

    let id = UUID()
    let message: String
    let kind: Kind
}

#if canImport(Combine)
@MainActor
final class AppState: ObservableObject {
    /// Language, appearance, sign-in and sign-out are on the profile. In FLC One they are in its account sheet.
    static let hasOwnSettings = true

    @Published var currentUser: AppUser?
    @Published var availableHats: [RoleScope] = []
    @Published var activeHat: RoleScope?
    /// Roles picked while on a particular event, by event id. They win over the automatic
    /// choice there and never change `activeHat`.
    @Published var eventHatKeys: [String: String] = [:]
    @Published var isRestoringSession = true
    @Published var themePreference: ThemePreference
    @Published var toast: ToastMessage?

    private var toastDismissTask: Task<Void, Never>?

    init() {
        let savedTheme = KeychainStore.get(KeychainKeys.themePreference)
        self.themePreference = ThemePreference(rawValue: savedTheme ?? "") ?? .light
    }

    func setTheme(_ pref: ThemePreference) {
        themePreference = pref
        KeychainStore.set(pref.rawValue, for: KeychainKeys.themePreference)
    }

    func showToast(_ message: String, kind: ToastMessage.Kind = .info) {
        toastDismissTask?.cancel()
        toast = ToastMessage(message: message, kind: kind)
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func restoreSession() async {
        isRestoringSession = true
        defer {
            if currentUser != nil { BiometricLogin.shared.sessionRestored() }
            isRestoringSession = false
        }

        if let user = AuthService.shared.currentUser() {
            applyUser(user)
            if let token = AuthService.shared.currentToken, JWTDecoder.isTokenNearExpiry(token) {
                if case .ok(let refreshed) = await AuthService.shared.refreshSessionDetailed() {
                    applyUser(refreshed)
                }
            }
            Task { await self.refreshRolesFromNeo4j(force: true) }
            return
        }

        switch await AuthService.shared.refreshSessionDetailed() {
        case .ok(let user):
            applyUser(user)
            Task { await self.refreshRolesFromNeo4j(force: true) }
        case .unauthorized:
            AuthService.shared.logout()
            clearSessionState()
        case .unavailable:
            clearSessionState()
        }
    }

    func signIn(email: String, password: String) async throws {
        let user = try await AuthService.shared.login(email: email, password: password)
        let eligible = try await AuthService.shared.verifyLoginEligibility(user: user)
        guard eligible else {
            AuthService.shared.logout()
            throw AuthServiceError.notEligible
        }
        applyUser(user)
        Task { await self.refreshRolesFromNeo4j(force: true) }
    }

    func signOut() {
        AuthService.shared.logout()
        clearSessionState()
    }

    func selectHat(_ hat: RoleScope?) {
        activeHat = hat
        KeychainStore.set(hat?.key, for: KeychainKeys.activeRoleScopeKey)
    }

    func reloadUserFromKeychain() {
        if let user = AuthService.shared.currentUser() {
            applyUser(user)
        }
    }

    func applyGraphMember(_ member: GraphMember) {
        KeychainStore.setJSON(member, for: KeychainKeys.cachedGraphMember)
        guard let base = currentUser else { return }
        let merged = base.mergingGraphMember(member)
        applyUser(merged)
    }

    func refreshRolesFromNeo4j(force: Bool = false) async {
        guard let user = currentUser else { return }
        if let member = try? await MemberDirectoryService.shared.resolveCurrentMember(user: user, forceRefresh: force) {
            applyGraphMember(member)
            Task.detached { [user, member] in
                await MemberDirectoryService.shared.persistResolvedGraphProfile(user: user, member: member)
            }
        }
    }

    private func applyUser(_ user: AppUser) {
        if currentUser != user {
            currentUser = user
        }
        let hats = RoleScopes.getUserRoleScopes(user)
        if availableHats != hats {
            availableHats = hats
        }
        let savedKey = KeychainStore.get(KeychainKeys.activeRoleScopeKey)
        let nextHat = RoleScopes.findRoleScope(hats, key: savedKey) ?? hats.first
        if activeHat != nextHat {
            activeHat = nextHat
        }
    }

    private func clearSessionState() {
        if currentUser != nil { BiometricLogin.shared.signedOut() }
        currentUser = nil
        availableHats = []
        activeHat = nil
        eventHatKeys = [:]
        KeychainStore.set(nil, for: KeychainKeys.faceSetupSkipped)
    }
}
#endif
