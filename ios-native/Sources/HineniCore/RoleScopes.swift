import Foundation

public enum RoleScopeSource: String, Codable, Sendable, Equatable, Hashable {
    case leader
    case admin

    public var label: String {
        switch self {
        case .leader: return "Leader"
        case .admin: return "Admin"
        }
    }

    fileprivate var rank: Int {
        switch self {
        case .leader: return 0
        case .admin: return 1
        }
    }
}

public struct RoleScope: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { churchId }
    public let key: String
    public let source: RoleScopeSource
    public let level: ScopeLevel
    public let churchId: String
    public let name: String
    public let roleLabel: String
    public let displayName: String

    public init(source: RoleScopeSource, level: ScopeLevel, churchId: String, name: String?) {
        let resolvedName = (name?.isEmpty == false ? name! : level.displayName)
        let rLabel = "\(level.displayName) \(source.label)"
        self.key = RoleScopes.roleScopeKey(source: source, level: level.rawValue, id: churchId)
        self.source = source
        self.level = level
        self.churchId = churchId
        self.name = resolvedName
        self.roleLabel = rLabel
        self.displayName = resolvedName.isEmpty ? rLabel : "\(rLabel) · \(resolvedName)"
    }
}

/// Exact port of `src/utils/roleScopes.ts`.
public enum RoleScopes {
    public static func roleScopeKey(source: RoleScopeSource, level: String, id: String) -> String {
        "\(source.rawValue):\(level):\(id)"
    }

    public static func getUserRoleScopes(_ user: AppUser?) -> [RoleScope] {
        guard let user else { return [] }
        var seen = Set<String>()
        var out: [RoleScope] = []

        func push(source: RoleScopeSource, level: ScopeLevel, id: String?, name: String?) {
            guard let id, !id.isEmpty else { return }
            let key = roleScopeKey(source: source, level: level.rawValue, id: id)
            guard seen.insert(key).inserted else { return }
            out.append(RoleScope(source: source, level: level, churchId: id, name: name))
        }

        let cs = user.churchScopes
        // Bacenta
        if let ref = cs?.leadsBacentaOf { push(source: .leader, level: .bacenta, id: ref.id, name: ref.name) }
        for ref in user.leadsBacenta ?? [] { push(source: .leader, level: .bacenta, id: ref.id, name: ref.name) }

        // Governorship
        if let ref = cs?.leadsGovernorshipOf { push(source: .leader, level: .governorship, id: ref.id, name: ref.name) }
        if let ref = cs?.isAdminForGovernorshipOf { push(source: .admin, level: .governorship, id: ref.id, name: ref.name) }
        for ref in user.leadsGovernorship ?? [] { push(source: .leader, level: .governorship, id: ref.id, name: ref.name) }
        for ref in user.isAdminForGovernorship ?? [] { push(source: .admin, level: .governorship, id: ref.id, name: ref.name) }

        // Council
        if let ref = cs?.leadsCouncilOf { push(source: .leader, level: .council, id: ref.id, name: ref.name) }
        if let ref = cs?.isAdminForCouncilOf { push(source: .admin, level: .council, id: ref.id, name: ref.name) }
        for ref in user.leadsCouncil ?? [] { push(source: .leader, level: .council, id: ref.id, name: ref.name) }
        for ref in user.isAdminForCouncil ?? [] { push(source: .admin, level: .council, id: ref.id, name: ref.name) }

        // Stream
        if let ref = cs?.leadsStreamOf { push(source: .leader, level: .stream, id: ref.id, name: ref.name) }
        if let ref = cs?.isAdminForStreamOf { push(source: .admin, level: .stream, id: ref.id, name: ref.name) }
        for ref in user.leadsStream ?? [] { push(source: .leader, level: .stream, id: ref.id, name: ref.name) }
        for ref in user.isAdminForStream ?? [] { push(source: .admin, level: .stream, id: ref.id, name: ref.name) }

        // Campus
        if let ref = cs?.leadsCampusOf { push(source: .leader, level: .campus, id: ref.id, name: ref.name) }
        if let ref = cs?.isAdminForCampusOf { push(source: .admin, level: .campus, id: ref.id, name: ref.name) }
        for ref in user.leadsCampus ?? [] { push(source: .leader, level: .campus, id: ref.id, name: ref.name) }
        for ref in user.isAdminForCampus ?? [] { push(source: .admin, level: .campus, id: ref.id, name: ref.name) }

        // Oversight
        if let ref = cs?.leadsOversightOf { push(source: .leader, level: .oversight, id: ref.id, name: ref.name) }
        if let ref = cs?.isAdminForOversightOf { push(source: .admin, level: .oversight, id: ref.id, name: ref.name) }
        for ref in user.leadsOversight ?? [] { push(source: .leader, level: .oversight, id: ref.id, name: ref.name) }
        for ref in user.isAdminForOversight ?? [] { push(source: .admin, level: .oversight, id: ref.id, name: ref.name) }

        // Denomination
        if let ref = cs?.leadsDenominationOf { push(source: .leader, level: .denomination, id: ref.id, name: ref.name) }
        if let ref = cs?.isAdminForDenominationOf { push(source: .admin, level: .denomination, id: ref.id, name: ref.name) }
        for ref in user.leadsDenomination ?? [] { push(source: .leader, level: .denomination, id: ref.id, name: ref.name) }
        for ref in user.isAdminForDenomination ?? [] { push(source: .admin, level: .denomination, id: ref.id, name: ref.name) }

        return out.sorted { a, b in
            if a.level.orderIndex != b.level.orderIndex {
                return a.level.orderIndex < b.level.orderIndex
            }
            if a.source.rank != b.source.rank {
                return a.source.rank < b.source.rank
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    public static func defaultRoleScope(_ user: AppUser?) -> RoleScope? {
        getUserRoleScopes(user).first
    }

    public static func findRoleScope(_ scopes: [RoleScope], key: String?) -> RoleScope? {
        guard let key, !key.isEmpty else { return nil }
        return scopes.first { $0.key == key }
    }

    public static func isMultiRole(_ scopes: [RoleScope]) -> Bool {
        scopes.count > 1
    }

    /// Exact port of `canCreateMeetings` in `src/utils/auth.ts`.
    public static func canCreateMeetings(_ user: AppUser?) -> Bool {
        guard let user else { return false }
        if user.isSuperViewer { return false }
        if user.isSuperAdmin { return true }
        let eligible = Set([
            "leaderGovernorship", "adminGovernorship",
            "leaderCouncil", "adminCouncil",
            "leaderStream", "adminStream",
            "leaderCampus", "adminCampus",
            "leaderOversight", "adminOversight",
            "leaderDenomination", "adminDenomination",
        ])
        return user.roles.contains { eligible.contains($0) }
    }
}
