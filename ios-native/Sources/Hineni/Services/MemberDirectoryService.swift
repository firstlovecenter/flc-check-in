import Foundation
import HineniCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

actor MemberDirectoryService {
    static let shared = MemberDirectoryService()

    private let session: URLSession
    private var neo4jProxyUnavailable = false
    private var memberCache: [String: GraphMember] = [:]
    private var scopeMembersCache: [String: (members: [GraphMember], ts: Date)] = [:]

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: cfg)
    }

    func clearCache() {
        memberCache.removeAll()
        scopeMembersCache.removeAll()
    }

    // MARK: - Current Member Resolution (Neo4j Proxy -> GraphQL)

    func resolveCurrentMember(user: AppUser, forceRefresh: Bool = false) async throws -> GraphMember? {
        let key = user.userId.isEmpty ? (user.email ?? "") : user.userId
        guard !key.isEmpty else { return nil }
        if !forceRefresh, let hit = memberCache[key] {
            return hit
        }

        if !neo4jProxyUnavailable,
           let m = try await tryNeo4jProxyMember(action: "resolveCurrentMember", params: [
               "userId": user.userId,
               "email": user.email ?? "",
           ]) {
            memberCache[key] = m
            return m
        }

        let query = """
        \(Self.memberFieldsFragment)
        query GetMemberByIdOrEmail($id: ID!, $email: String!) {
          members(where: { OR: [{ id: { eq: $id } }, { email: { eq: $email } }] }) {
            ...MemberFields
          }
        }
        """
        let data = try await gqlRequest(query: query, variables: [
            "id": user.userId,
            "email": user.email ?? "",
        ])
        let list = (data["members"] as? [[String: Any]]) ?? []
        let picked = list.first { ($0["id"] as? String) == user.userId }
            ?? list.first { (($0["email"] as? String)?.lowercased()) == (user.email?.lowercased()) }
        guard let picked, let member = parseGraphMember(picked) else { return nil }
        memberCache[key] = member
        return member
    }

    // MARK: - Scope Members & Snapshots

    func getMembersInScope(level: ScopeLevel, churchId: String) async throws -> [GraphMember] {
        let cacheKey = "\(level.rawValue):\(churchId)"
        if let hit = scopeMembersCache[cacheKey], Date().timeIntervalSince(hit.ts) < 60 {
            return hit.members
        }

        if !neo4jProxyUnavailable,
           let list = try await tryNeo4jProxyMembers(action: "getMembersInScope", params: [
               "level": level.rawValue,
               "churchId": churchId,
           ]) {
            let filtered = list.filter(\.isLeaderOrAdmin)
            scopeMembersCache[cacheKey] = (filtered, Date())
            return filtered
        }

        guard let query = Self.scopeQuery(for: level) else {
            return []
        }
        let data = try await gqlRequest(query: query, variables: ["churchId": churchId])
        let rawMembers = (data["members"] as? [[String: Any]]) ?? []
        let parsed = rawMembers.compactMap(parseGraphMember).filter(\.isLeaderOrAdmin)
        scopeMembersCache[cacheKey] = (parsed, Date())
        return parsed
    }

    // MARK: - Church & Member Search

    func searchChurches(query: String, limit: Int = 12) async throws -> [ChurchSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        // 1. Neo4j proxy (fastest & live)
        if !neo4jProxyUnavailable,
           let churches = try await tryNeo4jProxyChurches(action: "searchChurches", params: [
               "query": trimmed,
               "limit": limit,
           ]) {
            return churches
        }

        // 2. Canonical Supabase graph_churches (migration 046)
        if let canonical = try? await SupabaseClient.shared.searchCanonicalChurches(query: trimmed, limit: limit),
           !canonical.isEmpty {
            return canonical
        }

        // 3. FLC GraphQL fallback
        let qTitle = trimmed.prefix(1).uppercased() + trimmed.dropFirst()
        let qLower = trimmed.lowercased()
        let gql = """
        query SearchChurches($q: String!, $qLower: String!, $limit: Int!) {
          denominations(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
          oversights(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
          campuses(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
          streams(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
          councils(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
          governorships(where: { OR: [{ name: { contains: $q } }, { name: { contains: $qLower } }] }, limit: $limit) { id name }
        }
        """
        let data = try await gqlRequest(query: gql, variables: ["q": qTitle, "qLower": qLower, "limit": limit])
        var results: [ChurchSearchResult] = []
        let mapping: [(String, ScopeLevel)] = [
            ("denominations", .denomination),
            ("oversights", .oversight),
            ("campuses", .campus),
            ("streams", .stream),
            ("councils", .council),
            ("governorships", .governorship),
        ]
        for (field, lvl) in mapping {
            for row in (data[field] as? [[String: Any]]) ?? [] {
                if let id = row["id"] as? String, let name = row["name"] as? String {
                    results.append(ChurchSearchResult(id: id, name: name, level: lvl))
                }
            }
        }
        return results
    }

    func searchMembers(query: String, limit: Int = 25) async throws -> [GraphMember] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        if !neo4jProxyUnavailable,
           let members = try await tryNeo4jProxyMembers(action: "searchMembers", params: [
               "query": trimmed,
               "limit": limit,
           ]) {
            return members.filter(\.isLeaderOrAdmin)
        }

        let qTitle = trimmed.prefix(1).uppercased() + trimmed.dropFirst()
        let qLower = trimmed.lowercased()
        let gql = """
        \(Self.memberFieldsFragment)
        query SearchMembersByName($q: String!, $qLower: String!, $limit: Int!) {
          members(
            where: {
              OR: [
                { firstName: { contains: $q } }
                { firstName: { contains: $qLower } }
                { lastName: { contains: $q } }
                { lastName: { contains: $qLower } }
                { firstName: { startsWith: $q } }
                { firstName: { startsWith: $qLower } }
                { lastName: { startsWith: $q } }
                { lastName: { startsWith: $qLower } }
              ]
            }
            limit: $limit
          ) {
            ...MemberFields
          }
        }
        """
        let data = try await gqlRequest(query: gql, variables: ["q": qTitle, "qLower": qLower, "limit": limit])
        let list = (data["members"] as? [[String: Any]]) ?? []
        return list.compactMap(parseGraphMember).filter(\.isLeaderOrAdmin)
    }

    // MARK: - Admin / Creator Scopes

    nonisolated func getCreatorScopes(member: GraphMember?, user: AppUser?) -> [EventScopeRef] {
        if user?.isSuperAdmin == true { return [] }
        var scopes: [EventScopeRef] = []

        func push(_ lvl: ScopeLevel, _ list: [ChurchNodeRef]?) {
            for ref in list ?? [] where !ref.id.isEmpty {
                scopes.append(EventScopeRef(level: lvl.rawValue, id: ref.id, name: ref.name ?? lvl.displayName))
            }
        }

        if let member {
            push(.governorship, member.isAdminForGovernorship)
            push(.council, member.isAdminForCouncil)
            push(.stream, member.isAdminForStream)
            push(.campus, member.isAdminForCampus)
            push(.oversight, member.isAdminForOversight)
            push(.denomination, member.isAdminForDenomination)
            push(.governorship, member.leadsGovernorship)
            push(.council, member.leadsCouncil)
            push(.stream, member.leadsStream)
            push(.campus, member.leadsCampus)
            push(.oversight, member.leadsOversight)
            push(.denomination, member.leadsDenomination)
        }

        if scopes.isEmpty, let user {
            for hat in RoleScopes.getUserRoleScopes(user) where hat.level != .bacenta {
                scopes.append(EventScopeRef(level: hat.level.rawValue, id: hat.churchId, name: hat.name))
            }
        }

        var seen = Set<String>()
        return scopes.filter { s in
            seen.insert("\(s.level):\(s.id)").inserted
        }.sorted { a, b in
            let ia = ScopeLevel(rawValue: a.level)?.orderIndex ?? 0
            let ib = ScopeLevel(rawValue: b.level)?.orderIndex ?? 0
            return ia > ib
        }
    }

    // MARK: - Profile Sync (Graph -> Supabase member_profiles)

    func hydrateUserChurchContext(user: AppUser) async -> Bool {
        if let profile = try? await SupabaseClient.shared.getMemberProfile(memberId: user.userId) {
            await AuthService.shared.persistChurchContext(from: profile)
            return true
        }
        if let member = try? await resolveCurrentMember(user: user, forceRefresh: false) {
            await persistResolvedGraphProfile(user: user, member: member)
            return true
        }
        return false
    }

    func syncProfileInBackground(user: AppUser) async {
        guard let member = try? await resolveCurrentMember(user: user, forceRefresh: false) else { return }
        await persistResolvedGraphProfile(user: user, member: member)
    }

    func persistResolvedGraphProfile(user: AppUser, member: GraphMember) async {
        let row = memberToProfileUpsert(member, overrideId: user.userId)
        await AuthService.shared.persistChurchContext(from: MemberProfileRow(
            id: row.id,
            email: row.email,
            title: row.title,
            first_name: row.first_name,
            last_name: row.last_name,
            phone: row.phone,
            picture_url: row.picture_url,
            roles: row.roles,
            bacenta_id: row.bacenta_id,
            bacenta_name: row.bacenta_name,
            governorship_id: row.governorship_id,
            governorship_name: row.governorship_name,
            council_id: row.council_id,
            council_name: row.council_name,
            stream_id: row.stream_id,
            stream_name: row.stream_name,
            campus_id: row.campus_id,
            campus_name: row.campus_name,
            oversight_id: row.oversight_id,
            oversight_name: row.oversight_name,
            denomination_id: row.denomination_id,
            denomination_name: row.denomination_name,
            scope_ids: row.scope_ids,
            is_active: row.is_active
        ))
        try? await SupabaseClient.shared.upsertMemberProfiles([row])
    }

    nonisolated func memberToProfileUpsert(_ m: GraphMember, overrideId: String? = nil) -> MemberProfileUpsert {
        let chains = m.effectiveScopeChains
        let primary = chains.first?.path ?? [:]
        return MemberProfileUpsert(
            id: overrideId ?? m.id,
            is_active: m.isLeaderOrAdmin,
            email: m.email,
            title: m.titleName,
            first_name: m.firstName,
            last_name: m.lastName,
            phone: m.phoneNumber ?? m.whatsappNumber,
            picture_url: m.pictureUrl,
            roles: m.derivedRoles,
            bacenta_id: primary["bacenta"]?.id ?? m.bacenta?.id,
            bacenta_name: primary["bacenta"]?.name ?? m.bacenta?.name,
            governorship_id: primary["governorship"]?.id,
            governorship_name: primary["governorship"]?.name,
            council_id: primary["council"]?.id,
            council_name: primary["council"]?.name,
            stream_id: primary["stream"]?.id,
            stream_name: primary["stream"]?.name,
            campus_id: primary["campus"]?.id,
            campus_name: primary["campus"]?.name,
            oversight_id: primary["oversight"]?.id,
            oversight_name: primary["oversight"]?.name,
            denomination_id: primary["denomination"]?.id,
            denomination_name: primary["denomination"]?.name,
            scope_ids: m.scopeIdsByLevel,
            scope_paths: chains
        )
    }

    // MARK: - Child Churches & Scope Snapshot

    func getChildChurches(level: ScopeLevel, id: String) async throws -> [ChurchSearchResult] {
        guard let childLevel = level.childLevel else { return [] }
        if !neo4jProxyUnavailable,
           let churches = try await tryNeo4jProxyChurches(action: "getChildChurches", params: [
               "level": level.rawValue,
               "id": id,
           ]),
           !churches.isEmpty {
            return churches
        }
        if let canonical = try? await SupabaseClient.shared.getCanonicalChildChurches(parentId: id, level: childLevel),
           !canonical.isEmpty {
            return canonical
        }
        let fieldPlural: String
        switch childLevel {
        case .oversight: fieldPlural = "oversights"
        case .campus: fieldPlural = "campuses"
        case .stream: fieldPlural = "streams"
        case .council: fieldPlural = "councils"
        case .governorship: fieldPlural = "governorships"
        case .bacenta: fieldPlural = "bacentas"
        case .denomination, .special_group: return []
        }
        let gql = """
        query GetChildChurches($id: ID!) {
          \(fieldPlural)(where: { \(level.rawValue): { id: { eq: $id } } }) {
            id
            name
          }
        }
        """
        let data = try await gqlRequest(query: gql, variables: ["id": id])
        let rows = (data[fieldPlural] as? [[String: Any]]) ?? []
        return rows.compactMap { row in
            guard let cid = row["id"] as? String, let cname = row["name"] as? String else { return nil }
            return ChurchSearchResult(id: cid, name: cname, level: childLevel)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func triggerTreeSyncNow(reason: String = "event_snapshot") async {
        _ = try? await callNeo4jProxy(action: "syncTreeNow", params: ["reason": reason])
    }

    func snapshotEventScopeFromGraph(
        eventId: String,
        scopes: [EventScopeRef] = [],
        groupIds: [String] = []
    ) async throws -> (memberCount: Int, previousCount: Int) {
        async let treeSync: Void = triggerTreeSyncNow(reason: "event_snapshot")
        let previousCount = (try? await SupabaseClient.shared.countEventScopeMembers(eventId: eventId)) ?? 0
        var memberIds: [String] = []
        var profileRows: [MemberProfileUpsert] = []

        if !groupIds.isEmpty {
            var seen = Set<String>()
            for gid in groupIds {
                let members = (try? await SupabaseClient.shared.listSpecialGroupMembers(groupId: gid)) ?? []
                for m in members where seen.insert(m.member_id).inserted {
                    memberIds.append(m.member_id)
                }
            }
        } else {
            var seen = Set<String>()
            for scope in scopes {
                guard let lvl = ScopeLevel(rawValue: scope.level) else { continue }
                let list = try await getMembersInScope(level: lvl, churchId: scope.id)
                for m in list where seen.insert(m.id).inserted {
                    let row = memberToProfileUpsert(m)
                    profileRows.append(row)
                    memberIds.append(row.id)
                }
            }
        }

        if !memberIds.isEmpty {
            try await SupabaseClient.shared.snapshotEventScopeMembers(eventId: eventId, memberIds: memberIds)
        }
        if !profileRows.isEmpty {
            try? await SupabaseClient.shared.upsertMemberProfiles(profileRows)
        }
        await treeSync
        return (memberCount: memberIds.count, previousCount: previousCount)
    }

    // MARK: - Neo4j Proxy Client

    private func callNeo4jProxy(action: String, params: [String: Any]) async throws -> [String: Any]? {
        let endpoint = AppConfig.neo4jProxyURL
        guard !endpoint.isEmpty,
              let flcToken = KeychainStore.get(KeychainKeys.accessToken),
              let url = URL(string: endpoint)
        else { return nil }

        let sbKey = AppConfig.supabasePublishableKey
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !sbKey.isEmpty {
            req.setValue(sbKey, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(sbKey)", forHTTPHeaderField: "Authorization")
            req.setValue(flcToken, forHTTPHeaderField: "x-flc-token")
            if let raw = KeychainStore.get(KeychainKeys.supabaseMintedToken),
               let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let minted = obj["token"] as? String,
               let exp = obj["exp"] as? Double,
               exp - 30 > Date().timeIntervalSince1970 {
                req.setValue(minted, forHTTPHeaderField: "x-supabase-token")
            }
        } else {
            req.setValue("Bearer \(flcToken)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["action": action, "params": params])

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            guard (200..<300).contains(http.statusCode) else { return nil }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            return nil
        }
    }

    private func tryNeo4jProxyMember(action: String, params: [String: Any]) async throws -> GraphMember? {
        guard let json = try await callNeo4jProxy(action: action, params: params),
              let raw = json["member"] as? [String: Any]
        else { return nil }
        return parseGraphMember(raw)
    }

    private func tryNeo4jProxyMembers(action: String, params: [String: Any]) async throws -> [GraphMember]? {
        guard let json = try await callNeo4jProxy(action: action, params: params),
              let list = json["members"] as? [[String: Any]]
        else { return nil }
        return list.compactMap(parseGraphMember)
    }

    private func tryNeo4jProxyChurches(action: String, params: [String: Any]) async throws -> [ChurchSearchResult]? {
        guard let json = try await callNeo4jProxy(action: action, params: params),
              let list = json["churches"] as? [[String: Any]]
        else { return nil }
        return list.compactMap { row in
            guard let id = row["id"] as? String,
                  let name = row["name"] as? String,
                  let lvlStr = row["level"] as? String,
                  let lvl = ScopeLevel(rawValue: lvlStr)
            else { return nil }
            return ChurchSearchResult(id: id, name: name, level: lvl)
        }
    }

    // MARK: - GraphQL Client

    private func gqlRequest(query: String, variables: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: AppConfig.graphqlURL) else {
            throw AuthServiceError.message("Invalid GraphQL URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = KeychainStore.get(KeychainKeys.accessToken) {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query,
            "variables": variables,
        ])

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw AuthServiceError.message("GraphQL network error")
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(http.statusCode) else {
            throw AuthServiceError.message("GraphQL HTTP \(http.statusCode)")
        }
        if let errors = json["errors"] as? [[String: Any]], let firstMsg = errors.first?["message"] as? String {
            throw AuthServiceError.message(firstMsg)
        }
        return (json["data"] as? [String: Any]) ?? [:]
    }

    // MARK: - Parsing Helpers

    private nonisolated func parseGraphMember(_ raw: [String: Any]) -> GraphMember? {
        guard let id = raw["id"] as? String, !id.isEmpty else { return nil }

        func refs(_ key: String) -> [ChurchNodeRef] {
            guard let arr = raw[key] as? [[String: Any]] else { return [] }
            return arr.compactMap { item in
                guard let cid = item["id"] as? String, !cid.isEmpty else { return nil }
                return ChurchNodeRef(id: cid, name: item["name"] as? String)
            }
        }

        func singleRef(_ key: String) -> ChurchNodeRef? {
            guard let dict = raw[key] as? [String: Any], let cid = dict["id"] as? String, !cid.isEmpty else { return nil }
            return ChurchNodeRef(id: cid, name: dict["name"] as? String)
        }

        func chainFromNode(_ node: [String: Any], startLevel: String) -> [String: ChurchNodeRef]? {
            guard let nid = node["id"] as? String, !nid.isEmpty else { return nil }
            let levels = ["bacenta", "governorship", "council", "stream", "campus", "oversight", "denomination"]
            guard var idx = levels.firstIndex(of: startLevel) else { return nil }
            var path: [String: ChurchNodeRef] = [:]
            var cur: [String: Any]? = node
            while let c = cur, let cid = c["id"] as? String, !cid.isEmpty, idx < levels.count {
                path[levels[idx]] = ChurchNodeRef(id: cid, name: c["name"] as? String)
                idx += 1
                if idx >= levels.count { break }
                cur = c[levels[idx]] as? [String: Any]
            }
            return path
        }

        var chains: [ScopeChain] = []
        var seenChains = Set<String>()
        func addEdges(_ rawKey: String, level: String, source: String) {
            guard let arr = raw[rawKey] as? [[String: Any]] else { return }
            for item in arr {
                guard let cid = item["id"] as? String, !cid.isEmpty else { continue }
                let key = "\(source):\(level):\(cid)"
                guard seenChains.insert(key).inserted,
                      let path = chainFromNode(item, startLevel: level) else { continue }
                chains.append(ScopeChain(source: source, level: level, path: path))
            }
        }
        addEdges("leadsBacenta", level: "bacenta", source: "leader")
        addEdges("leadsGovernorship", level: "governorship", source: "leader")
        addEdges("isAdminForGovernorship", level: "governorship", source: "admin")
        addEdges("leadsCouncil", level: "council", source: "leader")
        addEdges("isAdminForCouncil", level: "council", source: "admin")
        addEdges("leadsStream", level: "stream", source: "leader")
        addEdges("isAdminForStream", level: "stream", source: "admin")
        addEdges("leadsCampus", level: "campus", source: "leader")
        addEdges("isAdminForCampus", level: "campus", source: "admin")
        addEdges("leadsOversight", level: "oversight", source: "leader")
        addEdges("isAdminForOversight", level: "oversight", source: "admin")
        addEdges("leadsDenomination", level: "denomination", source: "leader")
        addEdges("isAdminForDenomination", level: "denomination", source: "admin")

        let levelOrder = ["bacenta", "governorship", "council", "stream", "campus", "oversight", "denomination"]
        let sourceRank = ["leader": 0, "admin": 1, "member": 2]
        chains.sort { a, b in
            let la = levelOrder.firstIndex(of: a.level) ?? 99
            let lb = levelOrder.firstIndex(of: b.level) ?? 99
            if la != lb { return la < lb }
            let sa = sourceRank[a.source] ?? 9
            let sb = sourceRank[b.source] ?? 9
            if sa != sb { return sa < sb }
            return (a.path[a.level]?.id ?? "") < (b.path[b.level]?.id ?? "")
        }

        let titleName: String? = {
            if let dict = raw["title"] as? [String: Any] { return dict["name"] as? String }
            if let arr = raw["title"] as? [[String: Any]] { return arr.first?["name"] as? String }
            return raw["title"] as? String
        }()

        let specialistRoleFields: [(field: String, level: ScopeLevel, roleCode: String)] = [
            ("isArrivalsAdminForGovernorship", .governorship, "arrivalsAdminGovernorship"),
            ("isArrivalsAdminForCouncil", .council, "arrivalsAdminCouncil"),
            ("isArrivalsAdminForStream", .stream, "arrivalsAdminStream"),
            ("isArrivalsAdminForCampus", .campus, "arrivalsAdminCampus"),
            ("isArrivalsCounterForStream", .stream, "arrivalsCounterStream"),
            ("isArrivalsPayerForCouncil", .council, "arrivalsPayerCouncil"),
            ("isTellerForStream", .stream, "tellerStream"),
        ]
        var specialistRoles: [GraphSpecialistRoleAssignment] = []
        var seenSpecialistRoles = Set<String>()
        for field in specialistRoleFields {
            for ref in refs(field.field) {
                guard let name = ref.name, !name.isEmpty else { continue }
                let key = "\(field.roleCode):\(ref.id)"
                guard seenSpecialistRoles.insert(key).inserted else { continue }
                specialistRoles.append(GraphSpecialistRoleAssignment(
                    roleCode: field.roleCode,
                    level: field.level,
                    churchId: ref.id,
                    churchName: name
                ))
            }
        }

        return GraphMember(
            id: id,
            titleName: titleName,
            firstName: raw["firstName"] as? String,
            middleName: raw["middleName"] as? String,
            lastName: raw["lastName"] as? String,
            fullName: raw["fullName"] as? String,
            email: raw["email"] as? String,
            phoneNumber: raw["phoneNumber"] as? String,
            whatsappNumber: raw["whatsappNumber"] as? String,
            pictureUrl: raw["pictureUrl"] as? String,
            bacenta: singleRef("bacenta"),
            leadsBacenta: refs("leadsBacenta"),
            leadsGovernorship: refs("leadsGovernorship"),
            leadsCouncil: refs("leadsCouncil"),
            leadsStream: refs("leadsStream"),
            leadsCampus: refs("leadsCampus"),
            leadsOversight: refs("leadsOversight"),
            leadsDenomination: refs("leadsDenomination"),
            isAdminForGovernorship: refs("isAdminForGovernorship"),
            isAdminForCouncil: refs("isAdminForCouncil"),
            isAdminForStream: refs("isAdminForStream"),
            isAdminForCampus: refs("isAdminForCampus"),
            isAdminForOversight: refs("isAdminForOversight"),
            isAdminForDenomination: refs("isAdminForDenomination"),
            specialistRoles: specialistRoles,
            scopeChains: chains
        )
    }

    // MARK: - GraphQL Documents

    private static let memberFieldsFragment = """
    fragment MemberFields on Member {
      id
      title { name }
      firstName
      middleName
      lastName
      fullName
      email
      phoneNumber
      whatsappNumber
      pictureUrl
      bacenta { id name }
      leadsBacenta { id name governorship { id name council { id name stream { id name campus { id name oversight { id name denomination { id name } } } } } } }
      leadsGovernorship { id name council { id name stream { id name campus { id name oversight { id name denomination { id name } } } } } }
      leadsCouncil { id name stream { id name campus { id name oversight { id name denomination { id name } } } } }
      leadsStream { id name campus { id name oversight { id name denomination { id name } } } }
      leadsCampus { id name oversight { id name denomination { id name } } }
      leadsOversight { id name denomination { id name } }
      leadsDenomination { id name }
      isAdminForGovernorship { id name council { id name stream { id name campus { id name oversight { id name denomination { id name } } } } } }
      isAdminForCouncil { id name stream { id name campus { id name oversight { id name denomination { id name } } } } }
      isAdminForStream { id name campus { id name oversight { id name denomination { id name } } } }
      isAdminForCampus { id name oversight { id name denomination { id name } } }
      isAdminForOversight { id name denomination { id name } }
      isAdminForDenomination { id name }
      isArrivalsAdminForGovernorship { id name }
      isArrivalsAdminForCouncil { id name }
      isArrivalsAdminForStream { id name }
      isArrivalsAdminForCampus { id name }
      isArrivalsCounterForStream { id name }
      isArrivalsPayerForCouncil { id name }
      isTellerForStream { id name }
    }
    """

    private static func scopeQuery(for level: ScopeLevel) -> String? {
        let clauses: [String]
        switch level {
        case .bacenta:
            clauses = ["{ leadsBacenta: { some: { id: { eq: $churchId } } } }"]
        case .governorship:
            clauses = [
                "{ leadsGovernorship: { some: { id: { eq: $churchId } } } }",
                "{ isAdminForGovernorship: { some: { id: { eq: $churchId } } } }",
                "{ leadsBacenta: { some: { governorship: { id: { eq: $churchId } } } } }",
            ]
        case .council:
            clauses = [
                "{ leadsCouncil: { some: { id: { eq: $churchId } } } }",
                "{ isAdminForCouncil: { some: { id: { eq: $churchId } } } }",
                "{ leadsGovernorship: { some: { council: { id: { eq: $churchId } } } } }",
                "{ isAdminForGovernorship: { some: { council: { id: { eq: $churchId } } } } }",
                "{ leadsBacenta: { some: { governorship: { council: { id: { eq: $churchId } } } } } }",
            ]
        case .stream:
            clauses = [
                "{ leadsStream: { some: { id: { eq: $churchId } } } }",
                "{ isAdminForStream: { some: { id: { eq: $churchId } } } }",
                "{ leadsCouncil: { some: { stream: { id: { eq: $churchId } } } } }",
                "{ isAdminForCouncil: { some: { stream: { id: { eq: $churchId } } } } }",
                "{ leadsGovernorship: { some: { council: { stream: { id: { eq: $churchId } } } } } }",
                "{ isAdminForGovernorship: { some: { council: { stream: { id: { eq: $churchId } } } } } }",
                "{ leadsBacenta: { some: { governorship: { council: { stream: { id: { eq: $churchId } } } } } } }",
            ]
        case .campus:
            clauses = [
                "{ leadsCampus: { some: { id: { eq: $churchId } } } }",
                "{ isAdminForCampus: { some: { id: { eq: $churchId } } } }",
                "{ leadsStream: { some: { campus: { id: { eq: $churchId } } } } }",
                "{ isAdminForStream: { some: { campus: { id: { eq: $churchId } } } } }",
                "{ leadsCouncil: { some: { stream: { campus: { id: { eq: $churchId } } } } } }",
                "{ isAdminForCouncil: { some: { stream: { campus: { id: { eq: $churchId } } } } } }",
                "{ leadsGovernorship: { some: { council: { stream: { campus: { id: { eq: $churchId } } } } } } }",
                "{ isAdminForGovernorship: { some: { council: { stream: { campus: { id: { eq: $churchId } } } } } } }",
                "{ leadsBacenta: { some: { governorship: { council: { stream: { campus: { id: { eq: $churchId } } } } } } } }",
            ]
        case .oversight:
            clauses = [
                "{ leadsOversight: { some: { id: { eq: $churchId } } } }",
                "{ isAdminForOversight: { some: { id: { eq: $churchId } } } }",
                "{ leadsCampus: { some: { oversight: { id: { eq: $churchId } } } } }",
                "{ isAdminForCampus: { some: { oversight: { id: { eq: $churchId } } } } }",
                "{ leadsStream: { some: { campus: { oversight: { id: { eq: $churchId } } } } } }",
                "{ isAdminForStream: { some: { campus: { oversight: { id: { eq: $churchId } } } } } }",
                "{ leadsCouncil: { some: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } }",
                "{ isAdminForCouncil: { some: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } }",
                "{ leadsGovernorship: { some: { council: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } } }",
                "{ isAdminForGovernorship: { some: { council: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } } }",
                "{ leadsBacenta: { some: { governorship: { council: { stream: { campus: { oversight: { id: { eq: $churchId } } } } } } } } }",
            ]
        case .denomination:
            clauses = [
                "{ leadsDenomination: { some: { id: { eq: $churchId } } } }",
                "{ isAdminForDenomination: { some: { id: { eq: $churchId } } } }",
                "{ leadsOversight: { some: { denomination: { id: { eq: $churchId } } } } }",
                "{ isAdminForOversight: { some: { denomination: { id: { eq: $churchId } } } } }",
                "{ leadsCampus: { some: { oversight: { denomination: { id: { eq: $churchId } } } } } }",
                "{ isAdminForCampus: { some: { oversight: { denomination: { id: { eq: $churchId } } } } } }",
                "{ leadsStream: { some: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } }",
                "{ isAdminForStream: { some: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } }",
                "{ leadsCouncil: { some: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } }",
                "{ isAdminForCouncil: { some: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } }",
                "{ leadsGovernorship: { some: { council: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } } }",
                "{ isAdminForGovernorship: { some: { council: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } } }",
                "{ leadsBacenta: { some: { governorship: { council: { stream: { campus: { oversight: { denomination: { id: { eq: $churchId } } } } } } } } } }",
            ]
        case .special_group:
            return nil
        }

        return """
        \(memberFieldsFragment)
        query GetMembersForScope($churchId: ID!) {
          members(where: { OR: [\(clauses.joined(separator: ", "))] }) {
            ...MemberFields
          }
        }
        """
    }
}
