import Foundation

/// JWT decoding and AppUser enrichment matching `src/utils/auth.ts` and `src/utils/loginEligibility.ts`.
public enum JWTDecoder {
    private static let tokenSkewSeconds: TimeInterval = 30
    private static let proactiveRefreshSeconds: TimeInterval = 5 * 60

    public static func decodePayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder > 0 {
            b64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func isTokenExpired(_ token: String, now: Date = Date()) -> Bool {
        guard let payload = decodePayload(token),
              let exp = numberValue(payload["exp"])
        else { return true }
        return (exp - tokenSkewSeconds) < now.timeIntervalSince1970
    }

    public static func isTokenNearExpiry(_ token: String, now: Date = Date()) -> Bool {
        guard let payload = decodePayload(token),
              let exp = numberValue(payload["exp"])
        else { return true }
        return (exp - proactiveRefreshSeconds) < now.timeIntervalSince1970
    }

    public static func mergeRoleLists(_ lists: [[String]?]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for list in lists {
            for role in list ?? [] where !role.isEmpty {
                if seen.insert(role).inserted {
                    out.append(role)
                }
            }
        }
        return out
    }

    public static func hasLeaderOrAdminRole(_ roles: [String]) -> Bool {
        let prefixes = ["leader", "admin"]
        let levels = ["Bacenta", "Governorship", "Council", "Stream", "Campus", "Oversight", "Denomination"]
        return roles.contains { role in
            for p in prefixes {
                for l in levels where role == "\(p)\(l)" {
                    return true
                }
            }
            return false
        }
    }

    public static func getLevelFromRoles(_ roles: [String]) -> ScopeLevel {
        let lower = roles.map { $0.lowercased() }
        let candidates: [(String, ScopeLevel)] = [
            ("denomination", .denomination),
            ("oversight", .oversight),
            ("campus", .campus),
            ("stream", .stream),
            ("council", .council),
            ("governorship", .governorship),
            ("bacenta", .bacenta),
        ]
        var highest: ScopeLevel?
        for (needle, lvl) in candidates where lower.contains(where: { $0.contains(needle) }) {
            if let current = highest {
                if lvl.orderIndex > current.orderIndex { highest = lvl }
            } else {
                highest = lvl
            }
        }
        return highest ?? .bacenta
    }

    public static func enrichUser(
        fromToken token: String,
        extraUserFields: [String: Any]? = nil,
        persistedChurchContext: [String: ChurchNodeRef]? = nil,
        superAdminOverride: Bool = false,
        superViewerOverride: Bool = false
    ) -> AppUser? {
        guard var payload = decodePayload(token) else { return nil }
        if let extraUserFields {
            for (k, v) in extraUserFields {
                payload[k] = v
            }
        }
        if let persistedChurchContext {
            for lvl in ScopeLevel.churchLevels {
                let key = lvl.rawValue
                if nodeRef(payload[key]) == nil, let saved = persistedChurchContext[key] {
                    payload[key] = ["id": saved.id, "name": saved.name ?? key]
                }
            }
        }

        let payloadRoles = stringArray(payload["roles"])
        let extraRoles = stringArray(extraUserFields?["roles"])
        let roles = mergeRoleLists([payloadRoles, extraRoles])
        let level = getLevelFromRoles(roles)
        let isSuperAdmin = roles.contains("superAdmin") || roles.contains("adminDenomination") || superAdminOverride
        let isSuperViewer = !isSuperAdmin && superViewerOverride
        let isAdmin = roles.contains(where: { $0.hasPrefix("admin") }) || isSuperAdmin

        let userId = (payload["userId"] as? String)
            ?? (payload["id"] as? String)
            ?? (payload["sub"] as? String)
            ?? ""
        guard !userId.isEmpty else { return nil }

        let unitName = nodeRef(payload[level.rawValue])?.name
            ?? nodeRef(payload["bacenta"])?.name
            ?? nodeRef(payload["governorship"])?.name
            ?? nodeRef(payload["council"])?.name
            ?? nodeRef(payload["stream"])?.name
            ?? nodeRef(payload["campus"])?.name
            ?? nodeRef(payload["oversight"])?.name
            ?? nodeRef(payload["denomination"])?.name

        let csDict = payload["churchScopes"] as? [String: Any]
        let churchScopes = csDict.map { cs in
            ChurchScopes(
                isAdminForDenominationOf: nodeRef(cs["isAdminForDenominationOf"]),
                isAdminForOversightOf: nodeRef(cs["isAdminForOversightOf"]),
                isAdminForCampusOf: nodeRef(cs["isAdminForCampusOf"]),
                isAdminForStreamOf: nodeRef(cs["isAdminForStreamOf"]),
                isAdminForCouncilOf: nodeRef(cs["isAdminForCouncilOf"]),
                isAdminForGovernorshipOf: nodeRef(cs["isAdminForGovernorshipOf"]),
                leadsDenominationOf: nodeRef(cs["leadsDenominationOf"]),
                leadsOversightOf: nodeRef(cs["leadsOversightOf"]),
                leadsCampusOf: nodeRef(cs["leadsCampusOf"]),
                leadsStreamOf: nodeRef(cs["leadsStreamOf"]),
                leadsCouncilOf: nodeRef(cs["leadsCouncilOf"]),
                leadsGovernorshipOf: nodeRef(cs["leadsGovernorshipOf"]),
                leadsBacentaOf: nodeRef(cs["leadsBacentaOf"])
            )
        }

        return AppUser(
            userId: userId,
            email: payload["email"] as? String,
            firstName: payload["firstName"] as? String,
            lastName: payload["lastName"] as? String,
            title: payload["title"] as? String,
            pictureUrl: payload["pictureUrl"] as? String,
            roles: roles,
            level: level,
            unitName: unitName,
            isAdmin: isAdmin,
            isSuperAdmin: isSuperAdmin,
            isSuperViewer: isSuperViewer,
            graphMemberId: payload["graphMemberId"] as? String,
            bacenta: nodeRef(payload["bacenta"]),
            governorship: nodeRef(payload["governorship"]),
            council: nodeRef(payload["council"]),
            stream: nodeRef(payload["stream"]),
            campus: nodeRef(payload["campus"]),
            oversight: nodeRef(payload["oversight"]),
            denomination: nodeRef(payload["denomination"]),
            churchScopes: churchScopes,
            isAdminForDenomination: nodeRefArray(payload["isAdminForDenomination"]),
            isAdminForOversight: nodeRefArray(payload["isAdminForOversight"]),
            isAdminForCampus: nodeRefArray(payload["isAdminForCampus"]),
            isAdminForStream: nodeRefArray(payload["isAdminForStream"]),
            isAdminForCouncil: nodeRefArray(payload["isAdminForCouncil"]),
            isAdminForGovernorship: nodeRefArray(payload["isAdminForGovernorship"]),
            leadsDenomination: nodeRefArray(payload["leadsDenomination"]),
            leadsOversight: nodeRefArray(payload["leadsOversight"]),
            leadsCampus: nodeRefArray(payload["leadsCampus"]),
            leadsStream: nodeRefArray(payload["leadsStream"]),
            leadsCouncil: nodeRefArray(payload["leadsCouncil"]),
            leadsGovernorship: nodeRefArray(payload["leadsGovernorship"]),
            leadsBacenta: nodeRefArray(payload["leadsBacenta"])
        )
    }

    private static func numberValue(_ raw: Any?) -> TimeInterval? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return TimeInterval(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func stringArray(_ raw: Any?) -> [String] {
        (raw as? [Any])?.compactMap { $0 as? String } ?? []
    }

    private static func nodeRef(_ raw: Any?) -> ChurchNodeRef? {
        guard let dict = raw as? [String: Any],
              let id = dict["id"] as? String,
              !id.isEmpty
        else { return nil }
        return ChurchNodeRef(id: id, name: dict["name"] as? String)
    }

    private static func nodeRefArray(_ raw: Any?) -> [ChurchNodeRef]? {
        guard let arr = raw as? [Any] else { return nil }
        let refs = arr.compactMap { nodeRef($0) }
        return refs.isEmpty ? nil : refs
    }
}
