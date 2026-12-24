import Foundation
import HineniCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum SessionRefreshResult: Sendable {
    case ok(AppUser)
    case unauthorized
    case unavailable
}

enum AuthServiceError: LocalizedError {
    case message(String)
    /// The service answered and refused the sign-in details.
    case rejected(String)
    case notEligible

    var errorDescription: String? {
        switch self {
        case .message(let msg), .rejected(let msg): return msg
        case .notEligible: return "This account does not hold a leader or admin role in First Love Church."
        }
    }
}

@MainActor
final class AuthService {
    static let shared = AuthService()

    private let session: URLSession
    private var refreshTask: Task<SessionRefreshResult, Never>?

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpCookieStorage = .shared
        config.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: config)
    }

    var currentToken: String? {
        KeychainStore.get(KeychainKeys.accessToken)
    }

    func currentUser() -> AppUser? {
        guard let token = currentToken, !JWTDecoder.isTokenExpired(token) else {
            return nil
        }
        let savedCtx: [String: ChurchNodeRef]? = KeychainStore.getJSON([String: ChurchNodeRef].self, for: KeychainKeys.churchContext)
        guard let user = JWTDecoder.enrichUser(fromToken: token, persistedChurchContext: savedCtx) else {
            return nil
        }
        if let cached = KeychainStore.getJSON(GraphMember.self, for: KeychainKeys.cachedGraphMember) {
            let idMatches = cached.id == user.userId || cached.id == user.graphMemberId
            let emailMatches = !(user.email ?? "").isEmpty && (cached.email?.lowercased() == user.email?.lowercased())
            if idMatches || emailMatches {
                return user.mergingGraphMember(cached)
            }
        }
        return user
    }

    func login(email: String, password: String) async throws -> AppUser {
        guard let url = URL(string: "\(AppConfig.authApiBase)/login") else {
            throw AuthServiceError.message("Invalid auth URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
        ])

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AuthServiceError.message("Invalid server response")
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(http.statusCode) else {
            let msg = (json["error"] as? String) ?? (json["message"] as? String) ?? "Login failed (\(http.statusCode))"
            throw [400, 401, 403].contains(http.statusCode) ? AuthServiceError.rejected(msg) : AuthServiceError.message(msg)
        }

        let tokensObj = json["tokens"] as? [String: Any]
        guard let accessToken = (json["accessToken"] as? String) ?? (tokensObj?["accessToken"] as? String),
              !accessToken.isEmpty else {
            throw AuthServiceError.message("Login succeeded but no access token was returned.")
        }

        KeychainStore.set(accessToken, for: KeychainKeys.accessToken)

        let userFields = json["user"] as? [String: Any]
        persistChurchContext(from: userFields)
        let savedCtx: [String: ChurchNodeRef]? = KeychainStore.getJSON([String: ChurchNodeRef].self, for: KeychainKeys.churchContext)

        guard let user = JWTDecoder.enrichUser(
            fromToken: accessToken,
            extraUserFields: userFields,
            persistedChurchContext: savedCtx
        ) else {
            KeychainStore.delete(KeychainKeys.accessToken)
            throw AuthServiceError.message("Could not decode user session token.")
        }

        if let cs = user.churchScopes {
            persistChurchContext(from: cs)
        }

        return user
    }

    func verifyLoginEligibility(user: AppUser) async throws -> Bool {
        if user.isSuperAdmin { return true }
        let authEligible = JWTDecoder.hasLeaderOrAdminRole(user.roles)

        do {
            if let member = try await MemberDirectoryService.shared.resolveCurrentMember(user: user, forceRefresh: true) {
                guard member.isLeaderOrAdmin else { return false }
                Task.detached { [user, member] in
                    await MemberDirectoryService.shared.persistResolvedGraphProfile(user: user, member: member)
                }
                return true
            }
            return false
        } catch {
            if authEligible { return true }
            throw error
        }
    }

    func refreshSessionDetailed() async -> SessionRefreshResult {
        if let existing = refreshTask {
            return await existing.value
        }
        let task = Task<SessionRefreshResult, Never> { [weak self] in
            guard let self else { return .unavailable }
            return await self.doRefreshSession()
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private func doRefreshSession() async -> SessionRefreshResult {
        guard let url = URL(string: "\(AppConfig.authApiBase)/refresh-token") else {
            return .unavailable
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("{}".utf8)

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            guard (200..<300).contains(http.statusCode) else {
                if [400, 401, 403, 404].contains(http.statusCode) {
                    return .unauthorized
                }
                return .unavailable
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let tokensObj = json["tokens"] as? [String: Any]
            guard let accessToken = (json["accessToken"] as? String) ?? (tokensObj?["accessToken"] as? String),
                  !accessToken.isEmpty else {
                return .unauthorized
            }
            KeychainStore.set(accessToken, for: KeychainKeys.accessToken)
            let userFields = json["user"] as? [String: Any]
            persistChurchContext(from: userFields)
            let savedCtx: [String: ChurchNodeRef]? = KeychainStore.getJSON([String: ChurchNodeRef].self, for: KeychainKeys.churchContext)

            guard let user = JWTDecoder.enrichUser(
                fromToken: accessToken,
                extraUserFields: userFields,
                persistedChurchContext: savedCtx
            ) else {
                return .unauthorized
            }
            Task.detached { [user] in
                await MemberDirectoryService.shared.syncProfileInBackground(user: user)
            }
            return .ok(user)
        } catch {
            return .unavailable
        }
    }

    func logout() {
        if let url = URL(string: "\(AppConfig.authApiBase)/logout") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 5
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("{}".utf8)
            Task.detached { [session] in
                _ = try? await session.data(for: req)
            }
        }
        KeychainStore.delete(KeychainKeys.accessToken)
        KeychainStore.delete(KeychainKeys.churchContext)
        KeychainStore.delete(KeychainKeys.activeRoleScopeKey)
        KeychainStore.delete(KeychainKeys.supabaseMintedToken)
        KeychainStore.delete(KeychainKeys.cachedGraphMember)
        Task {
            await MemberDirectoryService.shared.clearCache()
            await SupabaseClient.shared.clearMintedToken()
        }
    }

    func forgotPassword(email: String) async throws {
        guard let url = URL(string: "\(AppConfig.authApiBase)/forgot-password") else {
            throw AuthServiceError.message("Invalid auth URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines)])
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            throw AuthServiceError.message((json["error"] as? String) ?? (json["message"] as? String) ?? "Failed to request password reset")
        }
    }

    func resetPassword(token: String, newPassword: String) async throws {
        guard let url = URL(string: "\(AppConfig.authApiBase)/reset-password") else {
            throw AuthServiceError.message("Invalid auth URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "token": token.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": newPassword,
        ])
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            throw AuthServiceError.message((json["error"] as? String) ?? (json["message"] as? String) ?? "Failed to reset password")
        }
    }

    func persistChurchContext(from userFields: [String: Any]?) {
        guard let userFields else { return }
        var ctx: [String: ChurchNodeRef] = KeychainStore.getJSON([String: ChurchNodeRef].self, for: KeychainKeys.churchContext) ?? [:]
        var updated = false
        for lvl in ScopeLevel.churchLevels {
            let key = lvl.rawValue
            if let dict = userFields[key] as? [String: Any],
               let id = dict["id"] as? String, !id.isEmpty {
                ctx[key] = ChurchNodeRef(id: id, name: (dict["name"] as? String) ?? key)
                updated = true
            }
        }
        if updated {
            KeychainStore.setJSON(ctx, for: KeychainKeys.churchContext)
        }
    }

    func persistChurchContext(from churchScopes: ChurchScopes) {
        var ctx: [String: ChurchNodeRef] = KeychainStore.getJSON([String: ChurchNodeRef].self, for: KeychainKeys.churchContext) ?? [:]
        let pairs: [(ScopeLevel, ChurchNodeRef?)] = [
            (.denomination, churchScopes.isAdminForDenominationOf ?? churchScopes.leadsDenominationOf),
            (.oversight, churchScopes.isAdminForOversightOf ?? churchScopes.leadsOversightOf),
            (.campus, churchScopes.isAdminForCampusOf ?? churchScopes.leadsCampusOf),
            (.stream, churchScopes.isAdminForStreamOf ?? churchScopes.leadsStreamOf),
            (.council, churchScopes.isAdminForCouncilOf ?? churchScopes.leadsCouncilOf),
            (.governorship, churchScopes.isAdminForGovernorshipOf ?? churchScopes.leadsGovernorshipOf),
            (.bacenta, churchScopes.leadsBacentaOf),
        ]
        var updated = false
        for (lvl, ref) in pairs {
            if ctx[lvl.rawValue] == nil, let ref, !ref.id.isEmpty {
                ctx[lvl.rawValue] = ref
                updated = true
            }
        }
        if updated {
            KeychainStore.setJSON(ctx, for: KeychainKeys.churchContext)
        }
    }

    func persistChurchContext(from row: MemberProfileRow) {
        var ctx: [String: ChurchNodeRef] = [:]
        if let id = row.bacenta_id { ctx["bacenta"] = ChurchNodeRef(id: id, name: row.bacenta_name) }
        if let id = row.governorship_id { ctx["governorship"] = ChurchNodeRef(id: id, name: row.governorship_name) }
        if let id = row.council_id { ctx["council"] = ChurchNodeRef(id: id, name: row.council_name) }
        if let id = row.stream_id { ctx["stream"] = ChurchNodeRef(id: id, name: row.stream_name) }
        if let id = row.campus_id { ctx["campus"] = ChurchNodeRef(id: id, name: row.campus_name) }
        if let id = row.oversight_id { ctx["oversight"] = ChurchNodeRef(id: id, name: row.oversight_name) }
        if let id = row.denomination_id { ctx["denomination"] = ChurchNodeRef(id: id, name: row.denomination_name) }
        if !ctx.isEmpty {
            KeychainStore.setJSON(ctx, for: KeychainKeys.churchContext)
        }
    }
}
