import Foundation

public enum ScopeRelation: String, Codable, Sendable, Equatable {
    case exact
    case ancestor
    case descendant
    case unrelated
}

public struct ViewerScope: Sendable, Equatable {
    public let level: String
    public let id: String
    public let name: String

    public init(level: String, id: String, name: String) {
        self.level = level
        self.id = id
        self.name = name
    }
}

public struct ViewerCaps: Sendable, Equatable {
    public let canManage: Bool
    public let canCheckIn: Bool
    public let canView: Bool
    public let canViewFullEvent: Bool
    public let canManuallyCheckIn: Bool
    public let viewerScope: ViewerScope?

    public static let none = ViewerCaps(
        canManage: false,
        canCheckIn: false,
        canView: false,
        canViewFullEvent: false,
        canManuallyCheckIn: false,
        viewerScope: nil
    )

    public init(
        canManage: Bool,
        canCheckIn: Bool,
        canView: Bool,
        canViewFullEvent: Bool,
        canManuallyCheckIn: Bool,
        viewerScope: ViewerScope?
    ) {
        self.canManage = canManage
        self.canCheckIn = canCheckIn
        self.canView = canView
        self.canViewFullEvent = canViewFullEvent
        self.canManuallyCheckIn = canManuallyCheckIn
        self.viewerScope = viewerScope
    }
}

public enum EventEntryRoute: String, Sendable, Equatable {
    case checkin
    case dashboard
    case home
}

public struct EventEntryStateDTO: Codable, Sendable, Equatable {
    public let found: Bool?
    public let event_status: String?
    public let scope_level: String?
    public let scope_church_id: String?
    public let scope_church_name: String?
    public let allowed_roles: [String]?
    public let checkin_open: Bool?
    public let snapshot_member_id: String?
    public let in_snapshot: Bool?
    public let role_eligible: Bool?
    public let eligible_for_checkin: Bool?
    public let already_checked_in: Bool?
    public let scope_relation: String?
    public let scope_relation_verified: Bool?

    public init(
        found: Bool? = nil,
        event_status: String? = nil,
        scope_level: String? = nil,
        scope_church_id: String? = nil,
        scope_church_name: String? = nil,
        allowed_roles: [String]? = nil,
        checkin_open: Bool? = nil,
        snapshot_member_id: String? = nil,
        in_snapshot: Bool? = nil,
        role_eligible: Bool? = nil,
        eligible_for_checkin: Bool? = nil,
        already_checked_in: Bool? = nil,
        scope_relation: String? = nil,
        scope_relation_verified: Bool? = nil
    ) {
        self.found = found
        self.event_status = event_status
        self.scope_level = scope_level
        self.scope_church_id = scope_church_id
        self.scope_church_name = scope_church_name
        self.allowed_roles = allowed_roles
        self.checkin_open = checkin_open
        self.snapshot_member_id = snapshot_member_id
        self.in_snapshot = in_snapshot
        self.role_eligible = role_eligible
        self.eligible_for_checkin = eligible_for_checkin
        self.already_checked_in = already_checked_in
        self.scope_relation = scope_relation
        self.scope_relation_verified = scope_relation_verified
    }
}

public struct EventEntryState: Sendable, Equatable {
    public let found: Bool
    public let eventStatus: String?
    public let scopeLevel: String?
    public let scopeChurchId: String?
    public let scopeChurchName: String?
    public let allowedRoles: [String]
    public let checkinOpen: Bool
    public let snapshotMemberId: String?
    public let inSnapshot: Bool
    public let roleEligible: Bool
    public let eligibleForCheckin: Bool
    public let alreadyCheckedIn: Bool
    public let scopeRelation: ScopeRelation
    public let scopeRelationVerified: Bool

    public init(dto: EventEntryStateDTO) {
        self.found = dto.found ?? false
        self.eventStatus = dto.event_status
        self.scopeLevel = dto.scope_level
        self.scopeChurchId = dto.scope_church_id
        self.scopeChurchName = dto.scope_church_name
        self.allowedRoles = dto.allowed_roles ?? []
        self.checkinOpen = dto.checkin_open ?? false
        self.snapshotMemberId = dto.snapshot_member_id
        self.inSnapshot = dto.in_snapshot ?? false
        self.roleEligible = dto.role_eligible ?? false
        self.eligibleForCheckin = dto.eligible_for_checkin ?? false
        self.alreadyCheckedIn = dto.already_checked_in ?? false
        self.scopeRelation = ScopeRelation(rawValue: dto.scope_relation ?? "") ?? .unrelated
        self.scopeRelationVerified = dto.scope_relation_verified != false
    }

    public init(
        found: Bool,
        eventStatus: String?,
        scopeLevel: String?,
        scopeChurchId: String?,
        scopeChurchName: String?,
        allowedRoles: [String] = [],
        checkinOpen: Bool,
        snapshotMemberId: String? = nil,
        inSnapshot: Bool = false,
        roleEligible: Bool = false,
        eligibleForCheckin: Bool,
        alreadyCheckedIn: Bool,
        scopeRelation: ScopeRelation,
        scopeRelationVerified: Bool = true
    ) {
        self.found = found
        self.eventStatus = eventStatus
        self.scopeLevel = scopeLevel
        self.scopeChurchId = scopeChurchId
        self.scopeChurchName = scopeChurchName
        self.allowedRoles = allowedRoles
        self.checkinOpen = checkinOpen
        self.snapshotMemberId = snapshotMemberId
        self.inSnapshot = inSnapshot
        self.roleEligible = roleEligible
        self.eligibleForCheckin = eligibleForCheckin
        self.alreadyCheckedIn = alreadyCheckedIn
        self.scopeRelation = scopeRelation
        self.scopeRelationVerified = scopeRelationVerified
    }
}

/// Exact port of `src/utils/eventCaps.ts` and `src/utils/eventEntryGate.ts`.
public enum EventCaps {
    public static func capsFor(
        hat: RoleScope?,
        eventScopeLevel: String,
        eventScopeChurchId: String,
        eventScopeChurchName: String? = nil,
        relation: ScopeRelation,
        relationVerified: Bool = true,
        eligibleForCheckin: Bool,
        isSuperAdmin: Bool = false,
        isSuperViewer: Bool = false
    ) -> ViewerCaps {
        let eventScope = ViewerScope(
            level: eventScopeLevel,
            id: eventScopeChurchId,
            name: eventScopeChurchName ?? ""
        )

        if isSuperAdmin {
            return ViewerCaps(
                canManage: true,
                canCheckIn: eligibleForCheckin,
                canView: true,
                canViewFullEvent: true,
                canManuallyCheckIn: true,
                viewerScope: eventScope
            )
        }

        if isSuperViewer {
            return ViewerCaps(
                canManage: false,
                canCheckIn: false,
                canView: true,
                canViewFullEvent: true,
                canManuallyCheckIn: false,
                viewerScope: eventScope
            )
        }

        guard let hat else { return .none }
        if relation == .unrelated { return .none }

        if relation == .exact {
            if hat.source == .admin {
                return ViewerCaps(
                    canManage: true,
                    canCheckIn: eligibleForCheckin,
                    canView: true,
                    canViewFullEvent: true,
                    canManuallyCheckIn: true,
                    viewerScope: eventScope
                )
            }
            return ViewerCaps(
                canManage: false,
                canCheckIn: eligibleForCheckin,
                canView: true,
                canViewFullEvent: true,
                canManuallyCheckIn: false,
                viewerScope: eventScope
            )
        }

        if relation == .ancestor {
            let manages = hat.source == .admin && relationVerified
            return ViewerCaps(
                canManage: manages,
                canCheckIn: eligibleForCheckin,
                canView: true,
                canViewFullEvent: true,
                canManuallyCheckIn: manages,
                viewerScope: eventScope
            )
        }

        // descendant
        return ViewerCaps(
            canManage: false,
            canCheckIn: eligibleForCheckin,
            canView: true,
            canViewFullEvent: false,
            canManuallyCheckIn: false,
            viewerScope: ViewerScope(level: hat.level.rawValue, id: hat.churchId, name: hat.name)
        )
    }

    public static func routeForCaps(
        caps: ViewerCaps,
        eventStatus: String?,
        checkinOpen: Bool,
        alreadyCheckedIn: Bool,
        hasScopeDrilldown: Bool = false
    ) -> EventEntryRoute {
        if hasScopeDrilldown { return .dashboard }
        if eventStatus == "ENDED" && !caps.canView { return .home }

        let needsCheckIn = caps.canCheckIn
            && !alreadyCheckedIn
            && eventStatus == "ACTIVE"
            && checkinOpen
            && !caps.canManage

        return needsCheckIn ? .checkin : .dashboard
    }

    public static func capsForEntry(user: AppUser, hat: RoleScope?, entry: EventEntryState) -> ViewerCaps {
        capsFor(
            hat: hat,
            eventScopeLevel: entry.scopeLevel ?? "",
            eventScopeChurchId: entry.scopeChurchId ?? "",
            eventScopeChurchName: entry.scopeChurchName,
            relation: entry.scopeRelation,
            relationVerified: entry.scopeRelationVerified,
            eligibleForCheckin: entry.eligibleForCheckin,
            isSuperAdmin: user.isSuperAdmin,
            isSuperViewer: user.isSuperViewer
        )
    }

    public static func resolveEventEntryRoute(
        user: AppUser,
        hat: RoleScope?,
        entry: EventEntryState,
        hasScopeDrilldown: Bool = false
    ) -> EventEntryRoute {
        guard entry.found else { return .dashboard }
        return routeForCaps(
            caps: capsForEntry(user: user, hat: hat, entry: entry),
            eventStatus: entry.eventStatus,
            checkinOpen: entry.checkinOpen,
            alreadyCheckedIn: entry.alreadyCheckedIn,
            hasScopeDrilldown: hasScopeDrilldown
        )
    }

    public static func candidateMemberIds(user: AppUser) -> [String] {
        var ids: [String] = []
        for candidate in [user.graphMemberId, user.userId] {
            if let candidate, !candidate.isEmpty, !ids.contains(candidate) {
                ids.append(candidate)
            }
        }
        return ids
    }
}
