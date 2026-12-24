import Foundation

/// One of the viewer's roles, and what the server says about it on one event.
public struct EventRole: Sendable, Equatable {
    public let hat: RoleScope?
    public let entry: EventEntryState
    /// The role's church is proven to sit inside one of the event's churches.
    /// Only looked up when it could change the choice.
    public var inside: Bool

    public init(hat: RoleScope?, entry: EventEntryState, inside: Bool = false) {
        self.hat = hat
        self.entry = entry
        self.inside = inside
    }
}

extension EventCaps {
    /// The role a viewer acts under on one event unless they pick another there
    /// (`pickEventRole` in src/utils/eventEntryGate.ts). Seeing the whole event comes
    /// first, then managing it, then the highest church, then admin before leader.
    ///
    /// `inside` matters because the server calls every role a descendant for a person
    /// who is on the roster themselves, whichever branch the role is in.
    public static func pickEventRole(user: AppUser, options: [EventRole], focusedKey: String?) -> EventRole? {
        guard let current = options.first(where: { $0.hat != nil && $0.hat?.key == focusedKey }) ?? options.first
        else { return nil }
        // Special groups sit outside the church tree: every role sees the same thing.
        if current.entry.scopeLevel == ScopeLevel.special_group.rawValue { return current }

        func rank(_ option: EventRole) -> [Int]? {
            let caps = capsForEntry(user: user, hat: option.hat, entry: option.entry)
            guard caps.canView, let hat = option.hat else { return nil }
            return [
                caps.canViewFullEvent ? 1 : 0,
                caps.canManage ? 1 : 0,
                option.entry.scopeRelationVerified ? 1 : 0,
                option.inside ? 1 : 0,
                hat.level.orderIndex,
                hat.source == .admin ? 1 : 0,
            ]
        }

        var best = current
        var bestRank = rank(current)
        for option in options {
            guard let next = rank(option) else { continue }
            if let held = bestRank, !held.lexicographicallyPrecedes(next) { continue }
            best = option
            bestRank = next
        }
        return best
    }
}
