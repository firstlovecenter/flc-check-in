import Foundation
import HineniCore

extension SupabaseClient {
    /// The role for an event: the one picked on that event, else the user's best.
    func resolveEventRole(
        eventId: String,
        user: AppUser,
        hats: [RoleScope],
        focusedHat: RoleScope?,
        chosenKey: String?
    ) async throws -> EventRole {
        let only = RoleScopes.findRoleScope(hats, key: chosenKey) ?? (hats.count == 1 ? hats.first : nil)
        if only != nil || hats.isEmpty || user.isSuperAdmin || user.isSuperViewer {
            let hat = only ?? focusedHat ?? hats.last
            return EventRole(hat: hat, entry: try await entryState(eventId: eventId, user: user, hat: hat))
        }

        // Leading and administering the same church is one question to the server.
        var churches: [String: RoleScope] = [:]
        for hat in hats { churches["\(hat.level.rawValue):\(hat.churchId)"] = hat }
        let entries = try await withThrowingTaskGroup(of: (String, EventEntryState).self) { group in
            for (church, hat) in churches {
                group.addTask { (church, try await self.entryState(eventId: eventId, user: user, hat: hat)) }
            }
            var found: [String: EventEntryState] = [:]
            for try await (church, entry) in group { found[church] = entry }
            return found
        }
        var options = hats.compactMap { hat in
            entries["\(hat.level.rawValue):\(hat.churchId)"].map { EventRole(hat: hat, entry: $0) }
        }

        let seesAll = options.contains {
            EventCaps.capsForEntry(user: user, hat: $0.hat, entry: $0.entry).canViewFullEvent
        }
        let partial = options.indices.filter { options[$0].entry.scopeRelation == .descendant }
        // Best effort: without an answer the highest role still wins.
        if !seesAll, partial.count > 1, let scopes = try? await getEventScopes(eventId: eventId) {
            let eventChurches = Set(scopes.map(\.id) + [options[partial[0]].entry.scopeChurchId].compactMap { $0 })
            for index in partial {
                guard let hat = options[index].hat,
                      let above = try? await getChurchAncestorIds(level: hat.level.rawValue, id: hat.churchId)
                else { continue }
                options[index].inside = !eventChurches.isDisjoint(with: above)
            }
        }

        guard let role = EventCaps.pickEventRole(user: user, options: options, focusedKey: focusedHat?.key) else {
            return EventRole(hat: focusedHat, entry: try await entryState(eventId: eventId, user: user, hat: focusedHat))
        }
        return role
    }

    private func entryState(eventId: String, user: AppUser, hat: RoleScope?) async throws -> EventEntryState {
        try await getEventEntryState(
            eventId: eventId,
            memberIds: EventCaps.candidateMemberIds(user: user),
            email: user.email,
            hatLevel: hat?.level.rawValue,
            hatId: hat?.churchId
        )
    }
}
