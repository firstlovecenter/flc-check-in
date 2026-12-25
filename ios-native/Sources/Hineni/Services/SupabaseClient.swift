import Foundation
import HineniCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum SupabaseError: LocalizedError {
    case notConfigured
    case rpcError(String)
    case httpError(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Supabase URL/key not configured. Run scripts/sync-config.sh before building."
        case .rpcError(let msg): return msg
        case .httpError(_, let msg): return msg
        }
    }
}

struct EventDisplayCodes: Decodable, Sendable {
    struct Code: Decodable, Sendable {
        let bucket: Int64
        let value: String
    }

    let ok: Bool
    var reason: String?
    var server_time: Double?
    var qr: [Code]?
    var pin: [Code]?
    /// Codes rotate on the server's clock, not the phone's.
    var clockOffset: TimeInterval = 0

    private enum CodingKeys: String, CodingKey {
        case ok, reason, server_time, qr, pin
    }

    init(ok: Bool, reason: String?) {
        self.ok = ok
        self.reason = reason
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decode(Bool.self, forKey: .ok)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        server_time = try c.decodeIfPresent(Double.self, forKey: .server_time)
        qr = try c.decodeIfPresent([Code].self, forKey: .qr)
        pin = try c.decodeIfPresent([Code].self, forKey: .pin)
        if let server_time { clockOffset = server_time - Date().timeIntervalSince1970 }
    }

    init(secretHex: String, eventId: String) {
        ok = true
        let qrBucket = CheckinsCrypto.currentBucket(windowSec: 60)
        let pinBucket = CheckinsCrypto.currentBucket(windowSec: 15)
        qr = (qrBucket...(qrBucket + 1)).compactMap { bucket in
            CheckinsCrypto.generateQrToken(secretHex: secretHex, eventId: eventId, bucket: bucket)
                .map { Code(bucket: bucket, value: $0) }
        }
        pin = (pinBucket...(pinBucket + 7)).compactMap { bucket in
            CheckinsCrypto.generateRotatingPin(secretHex: secretHex, eventId: eventId, bucket: bucket)
                .map { Code(bucket: bucket, value: $0) }
        }
    }

    func qrToken(at now: Date) -> String? { value(in: qr, at: now, windowSec: 60) }
    func rotatingPin(at now: Date) -> String? { value(in: pin, at: now, windowSec: 15) }

    func pinSecondsLeft(at now: Date) -> Int {
        15 - Int(now.timeIntervalSince1970 + clockOffset) % 15
    }

    private func value(in codes: [Code]?, at now: Date, windowSec: Int) -> String? {
        let ms = (now.timeIntervalSince1970 + clockOffset) * 1000.0
        let bucket = CheckinsCrypto.currentBucket(timestampMs: ms, windowSec: windowSec)
        return codes?.first { $0.bucket == bucket }?.value
    }

    /// One fetch always covers at least 60 s. Randomised so that a full venue does
    /// not ask for new codes in the same second.
    static func refetchDelay(afterFailure: Bool) -> UInt64 {
        UInt64((afterFailure ? Double.random(in: 5...10) : Double.random(in: 40...52)) * 1_000_000_000)
    }
}

struct MemberProfileUpsert: Sendable, Encodable {
    let id: String
    let is_active: Bool
    let email: String?
    let title: String?
    let first_name: String?
    let last_name: String?
    let phone: String?
    let picture_url: String?
    let roles: [String]
    let bacenta_id: String?
    let bacenta_name: String?
    let governorship_id: String?
    let governorship_name: String?
    let council_id: String?
    let council_name: String?
    let stream_id: String?
    let stream_name: String?
    let campus_id: String?
    let campus_name: String?
    let oversight_id: String?
    let oversight_name: String?
    let denomination_id: String?
    let denomination_name: String?
    let scope_ids: [String: [String]]
    let scope_paths: [ScopeChain]
}

struct EventUpdatePatch: Sendable, Encodable {
    var name: String?
    var venue_name: String?
    var starts_at: String?
    var ends_at: String?
    var is_public: Bool?
    var status: String?
    var allowed_check_in_methods: [String]?
    var allowed_roles: [String]?
    var geofence_type: String?
    var geofence_center_lat: Double?
    var geofence_center_lng: Double?
    var geofence_radius_m: Double?
    var geofence_polygon: [[Double]]?
    var series_id: String?
    var series_index: Int?
}

private struct MintedSupabaseToken: Codable, Sendable {
    let token: String
    let exp: TimeInterval
    let uid: String
    let refreshAt: TimeInterval
}

actor SupabaseClient {
    static let shared = SupabaseClient()

    private let session: URLSession
    private let decoder = JSONDecoder()

    private var cachedMinted: MintedSupabaseToken?
    private var exchangeInflight: Task<String?, Never>?
    private var exchangeFailures = 0
    private var retryAfterEpochMs: Double = 0
    private var rejectedFlcToken: String?

    private static let eventListColumns =
        "id,name,event_type,status,scope_level,scope_church_id,scope_church_name," +
        "venue_name,starts_at,ends_at,grace_period_min,auto_checkout_min," +
        "allowed_check_in_methods,allowed_roles," +
        "geofence_type,geofence_center_lat,geofence_center_lng,geofence_radius_m," +
        "created_by_id,created_by_name,created_at,series_id,series_index,is_public"

    private static let eventFullColumns = eventListColumns + ",geofence_polygon"

    private static let checkinRecordColumns =
        "id,event_id,member_id,member_name,member_role,member_unit_name," +
        "checked_in_at,method,geo_verified,check_in_lat,check_in_lng,device_fingerprint,manual_reason,verified_by"

    private static let memberProfileColumns =
        "id,email,title,first_name,last_name,phone,picture_url,roles," +
        "bacenta_id,bacenta_name,governorship_id,governorship_name," +
        "council_id,council_name,stream_id,stream_name," +
        "campus_id,campus_name,oversight_id,oversight_name," +
        "denomination_id,denomination_name,scope_ids,is_active,updated_at"

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: cfg)
    }

    func clearMintedToken() {
        cachedMinted = nil
        exchangeFailures = 0
        retryAfterEpochMs = 0
        rejectedFlcToken = nil
        KeychainStore.delete(KeychainKeys.supabaseMintedToken)
    }

    // MARK: - Token Exchange (matches src/utils/supabaseTokenExchange.ts)

    private func accessToken() async -> String {
        let anon = AppConfig.supabasePublishableKey
        guard AppConfig.useSupabaseTokenExchange,
              var flcToken = KeychainStore.get(KeychainKeys.accessToken),
              let payload = JWTDecoder.decodePayload(flcToken),
              let uid = (payload["userId"] as? String) ?? (payload["sub"] as? String),
              !uid.isEmpty
        else {
            return anon
        }

        let now = Date().timeIntervalSince1970
        let candidate = cachedMinted ?? KeychainStore.getJSON(MintedSupabaseToken.self, for: KeychainKeys.supabaseMintedToken)
        if let candidate, candidate.uid == uid, (candidate.exp - 60) > now {
            cachedMinted = candidate
            if now >= candidate.refreshAt {
                Task { await self.performTokenExchange(flcToken: flcToken, uid: uid) }
            }
            return candidate.token
        }

        // A lapsed sign-in is renewed first. Without this the request goes out as nobody and
        // the figures come back empty.
        if JWTDecoder.isTokenExpired(flcToken) {
            guard now * 1000.0 >= retryAfterEpochMs else { return anon }
            guard case .ok = await AuthService.shared.refreshSessionDetailed(),
                  let fresh = KeychainStore.get(KeychainKeys.accessToken) else {
                noteExchangeFailure()
                return anon
            }
            flcToken = fresh
        }
        if let minted = await performTokenExchange(flcToken: flcToken, uid: uid) {
            return minted
        }
        return anon
    }

    /// Row security answers an unidentified reader with an empty list, which would show
    /// everyone as absent. Fail instead.
    private func requireIdentity() async throws {
        guard AppConfig.useSupabaseTokenExchange else { return }
        if await accessToken() == AppConfig.supabasePublishableKey {
            throw SupabaseError.rpcError(Self.identityMessage)
        }
    }

    private static let identityMessage = "We couldn't confirm your sign-in. Check your connection and try again."

    /// Call after the server answers `identity_required`. Skips the failure
    /// backoff once, because someone is waiting at the door.
    private func renewIdentity() async -> Bool {
        guard AppConfig.useSupabaseTokenExchange else { return false }
        retryAfterEpochMs = 0
        return await accessToken() != AppConfig.supabasePublishableKey
    }

    /// Sends a check-in, waiting and retrying when it got no answer or the server
    /// was too busy. Safe because submit_checkin is idempotent. The random
    /// waits keep a crowd that failed together from retrying together.
    private func sendCheckIn(_ name: String, params: [String: Any], root: String) async throws -> [String: Any]? {
        for maxWaitSeconds in [1.0, 3.0] {
            do {
                return try await postCheckIn(name, params: params, root: root)
            } catch {
                guard isTransientNetworkError(error) || isServerBusy(error) else { throw error }
                let wait = maxWaitSeconds * Double.random(in: 0.4...1.0)
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        return try await postCheckIn(name, params: params, root: root)
    }

    private func postCheckIn(_ name: String, params: [String: Any], root: String) async throws -> [String: Any]? {
        let (data, _) = try await restRequest(path: name, method: "POST", body: params, retries: 0, root: root)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func isServerBusy(_ error: Error) -> Bool {
        guard case SupabaseError.httpError(let status, _) = error else { return false }
        return status == 429 || status >= 500
    }

    /// Runs a check-in RPC, renewing the identity token once if the server asks.
    private func checkInRPC(
        _ name: String,
        params: [String: Any],
        retrying: Bool = true,
        root: String = "rest/v1/rpc"
    ) async throws -> [String: Any]? {
        let first = retrying
            ? try await sendCheckIn(name, params: params, root: root)
            : try await postCheckIn(name, params: params, root: root)
        guard first?["reason"] as? String == "identity_required", await renewIdentity() else {
            return first
        }
        return try await sendCheckIn(name, params: params, root: root)
    }

    @discardableResult
    private func performTokenExchange(flcToken: String, uid: String) async -> String? {
        if let inflight = exchangeInflight {
            return await inflight.value
        }
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        if flcToken == rejectedFlcToken || nowMs < retryAfterEpochMs {
            return nil
        }

        let task = Task<String?, Never> {
            defer { self.clearExchangeInflight() }
            guard let url = URL(string: "\(AppConfig.supabaseURL)/functions/v1/flc-token-exchange") else {
                return nil
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 5
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(AppConfig.supabasePublishableKey, forHTTPHeaderField: "apikey")
            req.setValue("Bearer \(AppConfig.supabasePublishableKey)", forHTTPHeaderField: "Authorization")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["token": flcToken])

            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else { return nil }
                if http.statusCode == 401 {
                    self.markRejectedToken(flcToken)
                    return nil
                }
                guard (200..<300).contains(http.statusCode),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let mintedToken = json["access_token"] as? String,
                      let exp = json["expires_at"] as? TimeInterval
                else {
                    self.noteExchangeFailure()
                    return nil
                }
                let lifetime = exp - Date().timeIntervalSince1970
                let lead = Double.random(in: 300...900)
                let refreshAt = exp - min(lead, lifetime / 2.0)
                let minted = MintedSupabaseToken(token: mintedToken, exp: exp, uid: uid, refreshAt: refreshAt)
                self.storeMinted(minted)
                return mintedToken
            } catch {
                self.noteExchangeFailure()
                return nil
            }
        }
        exchangeInflight = task
        return await task.value
    }

    private func clearExchangeInflight() { exchangeInflight = nil }
    private func markRejectedToken(_ token: String) { rejectedFlcToken = token }
    private func storeMinted(_ minted: MintedSupabaseToken) {
        exchangeFailures = 0
        retryAfterEpochMs = 0
        rejectedFlcToken = nil
        cachedMinted = minted
        KeychainStore.setJSON(minted, for: KeychainKeys.supabaseMintedToken)
    }

    private func noteExchangeFailure() {
        exchangeFailures += 1
        let base = min(300_000.0, 15_000.0 * pow(2.0, Double(exchangeFailures - 1)))
        retryAfterEpochMs = Date().timeIntervalSince1970 * 1000.0 + base * Double.random(in: 0.5...1.0)
    }

    // MARK: - Core PostgREST & RPC Transport

    private func restRequest(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        body: Any? = nil,
        extraHeaders: [String: String] = [:],
        retries: Int = 1,
        root: String = "rest/v1"
    ) async throws -> (Data, HTTPURLResponse) {
        let bodyData = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await restRequestRawBody(
            path: path,
            method: method,
            queryItems: queryItems,
            bodyData: bodyData,
            extraHeaders: extraHeaders,
            retries: retries,
            root: root
        )
    }

    private func restRequestRawBody(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        bodyData: Data? = nil,
        extraHeaders: [String: String] = [:],
        retries: Int = 1,
        root: String = "rest/v1"
    ) async throws -> (Data, HTTPURLResponse) {
        guard AppConfig.isSupabaseConfigured else { throw SupabaseError.notConfigured }
        var comps = URLComponents(string: "\(AppConfig.supabaseURL)/\(root)/\(path)")!
        if !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        guard let url = comps.url else { throw SupabaseError.rpcError("Invalid Supabase URL") }

        let bearer = await accessToken()
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 12
        req.setValue(AppConfig.supabasePublishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = bodyData

        var lastError: Error?
        for attempt in 0...retries {
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw SupabaseError.rpcError("Invalid HTTP response")
                }
                if (200..<300).contains(http.statusCode) {
                    return (data, http)
                }
                let errJson = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let msg = (errJson?["message"] as? String)
                    ?? (errJson?["error"] as? String)
                    ?? String(data: data, encoding: .utf8)
                    ?? "Request failed"
                throw SupabaseError.httpError(http.statusCode, msg == "identity_required" ? Self.identityMessage : msg)
            } catch {
                lastError = error
                if attempt < retries && isTransientNetworkError(error) {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    continue
                }
                throw error
            }
        }
        throw lastError ?? SupabaseError.rpcError("Unknown error")
    }

    private func rpc(_ name: String, params: [String: Any], retries: Int = 1) async throws -> Data {
        let cleaned = params.mapValues { val -> Any in val }
        let (data, _) = try await restRequest(
            path: "rpc/\(name)",
            method: "POST",
            body: cleaned,
            retries: retries
        )
        return data
    }

    private func rpcJSON(_ name: String, params: [String: Any], retries: Int = 1) async throws -> Any {
        let data = try await rpc(name, params: params, retries: retries)
        return (try? JSONSerialization.jsonObject(with: data)) ?? NSNull()
    }

    private func isTransientNetworkError(_ err: Error) -> Bool {
        let ns = err as NSError
        return ns.domain == NSURLErrorDomain
    }

    // MARK: - Events & Entry Gate

    func listActiveEvents(user: AppUser?) async throws -> [CheckinEventRow] {
        let now = Date()
        let oneHourLater = HineniDateParser.toISOString(now.addingTimeInterval(3600))
        let nowIso = HineniDateParser.toISOString(now)

        if let user, !user.isSuperAdmin, !user.isSuperViewer {
            let hats = RoleScopes.getUserRoleScopes(user).map { ["level": $0.level.rawValue, "id": $0.churchId] }
            let scopesEvents = hats.isEmpty ? [] : try await listEventsForScopes(hats, statuses: ["ACTIVE"])
            let groupEvents = try await listActiveSpecialGroupEvents(memberId: user.graphMemberId ?? user.userId)
            var seen = Set(scopesEvents.map(\.id))
            let merged = scopesEvents + groupEvents.filter { seen.insert($0.id).inserted }
            return merged
                .filter { evt in
                    guard let s = evt.startsAtDate, let e = evt.endsAtDate else { return false }
                    return s <= now.addingTimeInterval(3600) && e >= now && evt.effectiveStatus(now: now) == .ACTIVE
                }
                .sorted { ($0.endsAtDate ?? .distantFuture) < ($1.endsAtDate ?? .distantFuture) }
        }

        var queryItems = [
            URLQueryItem(name: "select", value: Self.eventListColumns),
            URLQueryItem(name: "status", value: "eq.ACTIVE"),
            URLQueryItem(name: "starts_at", value: "lte.\(oneHourLater)"),
            URLQueryItem(name: "ends_at", value: "gte.\(nowIso)"),
            URLQueryItem(name: "order", value: "ends_at.asc"),
        ]
        if user == nil {
            queryItems.append(URLQueryItem(name: "is_public", value: "eq.true"))
            queryItems.append(URLQueryItem(name: "scope_level", value: "neq.special_group"))
        }
        let (data, _) = try await restRequest(path: "checkin_events", queryItems: queryItems)
        return try decoder.decode([CheckinEventRow].self, from: data)
    }

    func listAllEvents(user: AppUser?, focusedScope: RoleScope? = nil, limit: Int = 200) async throws -> [CheckinEventRow] {
        if let focusedScope {
            if focusedScope.level == .special_group {
                let (data, _) = try await restRequest(
                    path: "checkin_events",
                    queryItems: [
                        URLQueryItem(name: "select", value: Self.eventListColumns),
                        URLQueryItem(name: "scope_level", value: "eq.special_group"),
                        URLQueryItem(name: "scope_church_id", value: "eq.\(focusedScope.churchId)"),
                        URLQueryItem(name: "order", value: "starts_at.desc"),
                        URLQueryItem(name: "limit", value: String(limit)),
                    ]
                )
                return try decoder.decode([CheckinEventRow].self, from: data)
            }
            let scopeRows = try await listEventsForScope(
                level: focusedScope.level.rawValue,
                id: focusedScope.churchId,
                statuses: nil,
                limit: max(200, limit)
            )
            let memberId = user?.graphMemberId ?? user?.userId ?? ""
            let groupRows = memberId.isEmpty ? [] : (try? await listAllSpecialGroupEvents(memberId: memberId)) ?? []
            var seen = Set(scopeRows.map(\.id))
            let merged = scopeRows + groupRows.filter { seen.insert($0.id).inserted }
            return merged.sorted { ($0.startsAtDate ?? .distantPast) > ($1.startsAtDate ?? .distantPast) }
        }

        if let user, !user.isSuperAdmin, !user.isSuperViewer {
            let hats = RoleScopes.getUserRoleScopes(user).map { ["level": $0.level.rawValue, "id": $0.churchId] }
            async let scopeRowsTask: [CheckinEventRow] = hats.isEmpty ? [] : listEventsForScopes(hats, statuses: nil, limit: limit)
            async let groupRowsTask: [CheckinEventRow] = listAllSpecialGroupEvents(memberId: user.graphMemberId ?? user.userId)
            let (scopeRows, groupRows) = try await (scopeRowsTask, groupRowsTask)
            var seen = Set(scopeRows.map(\.id))
            let merged = scopeRows + groupRows.filter { seen.insert($0.id).inserted }
            return merged.sorted { ($0.startsAtDate ?? .distantPast) > ($1.startsAtDate ?? .distantPast) }
        }

        let (data, _) = try await restRequest(
            path: "checkin_events",
            queryItems: [
                URLQueryItem(name: "select", value: Self.eventListColumns),
                URLQueryItem(name: "order", value: "starts_at.desc"),
                URLQueryItem(name: "limit", value: String(limit)),
            ]
        )
        return try decoder.decode([CheckinEventRow].self, from: data)
    }

    func listEventsForScope(level: String, id: String, statuses: [String]? = nil, limit: Int = 200) async throws -> [CheckinEventRow] {
        let params: [String: Any] = [
            "p_level": level,
            "p_id": id,
            "p_statuses": statuses ?? NSNull(),
            "p_exclude_special_group": true,
            "p_limit": limit,
        ]
        let data = try await rpc("list_events_for_scope", params: params)
        return try decoder.decode([CheckinEventRow].self, from: data)
    }

    func listEventsForScopes(_ scopes: [[String: String]], statuses: [String]?, limit: Int = 200) async throws -> [CheckinEventRow] {
        guard !scopes.isEmpty else { return [] }
        let params: [String: Any] = [
            "p_scopes": scopes,
            "p_statuses": statuses ?? NSNull(),
            "p_exclude_special_group": true,
            "p_limit": limit,
        ]
        let data = try await rpc("list_events_for_scopes", params: params)
        return try decoder.decode([CheckinEventRow].self, from: data)
    }

    private func listActiveSpecialGroupEvents(memberId: String) async throws -> [CheckinEventRow] {
        guard !memberId.isEmpty else { return [] }
        let (memData, _) = try await restRequest(
            path: "special_group_members",
            queryItems: [
                URLQueryItem(name: "select", value: "group_id"),
                URLQueryItem(name: "member_id", value: "eq.\(memberId)"),
            ]
        )
        let rows = (try? JSONSerialization.jsonObject(with: memData) as? [[String: Any]]) ?? []
        let groupIds = rows.compactMap { $0["group_id"] as? String }
        guard !groupIds.isEmpty else { return [] }
        let now = Date()
        let oneHourLater = HineniDateParser.toISOString(now.addingTimeInterval(3600))
        let nowIso = HineniDateParser.toISOString(now)
        let (data, _) = try await restRequest(
            path: "checkin_events",
            queryItems: [
                URLQueryItem(name: "select", value: Self.eventListColumns),
                URLQueryItem(name: "status", value: "eq.ACTIVE"),
                URLQueryItem(name: "scope_level", value: "eq.special_group"),
                URLQueryItem(name: "scope_church_id", value: "in.(\(groupIds.joined(separator: ",")))"),
                URLQueryItem(name: "starts_at", value: "lte.\(oneHourLater)"),
                URLQueryItem(name: "ends_at", value: "gte.\(nowIso)"),
                URLQueryItem(name: "order", value: "ends_at.asc"),
            ]
        )
        return try decoder.decode([CheckinEventRow].self, from: data)
    }

    private func listAllSpecialGroupEvents(memberId: String) async throws -> [CheckinEventRow] {
        guard !memberId.isEmpty else { return [] }
        let (memData, _) = try await restRequest(
            path: "special_group_members",
            queryItems: [
                URLQueryItem(name: "select", value: "group_id"),
                URLQueryItem(name: "member_id", value: "eq.\(memberId)"),
            ]
        )
        let rows = (try? JSONSerialization.jsonObject(with: memData) as? [[String: Any]]) ?? []
        let groupIds = rows.compactMap { $0["group_id"] as? String }
        guard !groupIds.isEmpty else { return [] }
        let (data, _) = try await restRequest(
            path: "checkin_events",
            queryItems: [
                URLQueryItem(name: "select", value: Self.eventListColumns),
                URLQueryItem(name: "scope_level", value: "eq.special_group"),
                URLQueryItem(name: "scope_church_id", value: "in.(\(groupIds.joined(separator: ",")))"),
                URLQueryItem(name: "order", value: "starts_at.desc"),
                URLQueryItem(name: "limit", value: "30"),
            ]
        )
        return try decoder.decode([CheckinEventRow].self, from: data)
    }

    func getEvent(eventId: String) async throws -> CheckinEventRow {
        let (data, _) = try await restRequest(
            path: "checkin_events",
            queryItems: [
                URLQueryItem(name: "select", value: Self.eventFullColumns),
                URLQueryItem(name: "id", value: "eq.\(eventId)"),
                URLQueryItem(name: "limit", value: "1"),
            ]
        )
        let list = try decoder.decode([CheckinEventRow].self, from: data)
        guard let evt = list.first else { throw SupabaseError.rpcError("Event not found") }
        return evt
    }

    func getEventScopes(eventId: String) async throws -> [EventScopeRef] {
        let (data, _) = try await restRequest(
            path: "event_scopes",
            queryItems: [
                URLQueryItem(name: "select", value: "scope_level,scope_church_id,scope_church_name"),
                URLQueryItem(name: "event_id", value: "eq.\(eventId)"),
                URLQueryItem(name: "order", value: "is_primary.desc"),
            ]
        )
        let rows = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        return rows.compactMap { r in
            guard let lvl = r["scope_level"] as? String, let id = r["scope_church_id"] as? String else { return nil }
            return EventScopeRef(level: lvl, id: id, name: r["scope_church_name"] as? String)
        }
    }

    /// A church's own id plus every church above it; empty when the tree does not know it.
    func getChurchAncestorIds(level: String, id: String) async throws -> [String] {
        let rows = try await rpcJSON("get_ancestor_scopes", params: ["p_level": level, "p_id": id])
        return (rows as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    func setEventScopes(eventId: String, scopes: [EventScopeRef]) async throws {
        let payload = scopes.map { ["level": $0.level, "id": $0.id, "name": $0.name ?? NSNull()] as [String: Any] }
        let res = try await rpcJSON("set_event_scopes", params: [
            "p_event_id": eventId,
            "p_scopes": payload,
        ])
        if let dict = res as? [String: Any], dict["ok"] as? Bool == false {
            throw SupabaseError.rpcError((dict["reason"] as? String) ?? "set_event_scopes failed")
        }
    }

    func getEventEntryState(
        eventId: String,
        memberIds: [String],
        email: String?,
        hatLevel: String?,
        hatId: String?
    ) async throws -> EventEntryState {
        let data = try await rpc("get_event_entry_state", params: [
            "p_event_id": eventId,
            "p_member_ids": memberIds,
            "p_email": email ?? NSNull(),
            "p_hat_level": hatLevel ?? NSNull(),
            "p_hat_id": hatId ?? NSNull(),
        ])
        let dto = try decoder.decode(EventEntryStateDTO.self, from: data)
        return EventEntryState(dto: dto)
    }

    func openCheckIn(
        eventId: String,
        memberIds: [String],
        email: String?,
        hatLevel: String?,
        hatId: String?
    ) async throws -> OpenCheckInResponse {
        let data = try await rpc("open_checkin", params: [
            "p_event_id": eventId,
            "p_member_ids": memberIds,
            "p_email": email ?? NSNull(),
            "p_hat_level": hatLevel ?? NSNull(),
            "p_hat_id": hatId ?? NSNull(),
        ])
        return try decoder.decode(OpenCheckInResponse.self, from: data)
    }

    /// Codes for the next couple of minutes: for an event manager, or, PIN only,
    /// an eligible attendee at the venue. Falls back to deriving them on the
    /// device until the server function exists.
    func getEventDisplayCodes(eventId: String, position: LatLng? = nil) async throws -> EventDisplayCodes {
        do {
            let data = try await rpc("get_event_display_codes", params: [
                "p_event_id": eventId,
                "p_lat": (position?.lat as Any?) ?? NSNull(),
                "p_lng": (position?.lng as Any?) ?? NSNull(),
            ])
            return try decoder.decode(EventDisplayCodes.self, from: data)
        } catch SupabaseError.httpError(404, _) {
            guard let secret = try await getEventDisplaySecret(eventId: eventId) else {
                return EventDisplayCodes(ok: false, reason: "event_not_found")
            }
            return EventDisplayCodes(secretHex: secret, eventId: eventId)
        }
    }

    private func getEventDisplaySecret(eventId: String) async throws -> String? {
        let data = try await rpc("get_event_display_secret", params: ["p_event_id": eventId])
        if let str = try? decoder.decode(String.self, from: data) {
            return str.hasPrefix("\\x") ? String(str.dropFirst(2)) : str
        }
        return nil
    }

    // MARK: - Check-in Submission

    func submitCheckIn(
        eventId: String,
        memberId: String,
        memberName: String?,
        memberRole: String?,
        memberUnit: String?,
        method: CheckInMethod,
        lat: Double,
        lng: Double,
        fingerprint: String,
        qrToken: String? = nil,
        pinPlain: String? = nil,
        face: FaceScan? = nil
    ) async -> SubmitCheckInResult {
        if let face {
            var params = faceCheckInParams(eventId: eventId, scan: face, position: LatLng(lat: lat, lng: lng), fingerprint: fingerprint)
            params["p_member_id"] = memberId
            params["p_member_name"] = memberName ?? NSNull()
            params["p_member_role"] = memberRole ?? NSNull()
            params["p_member_unit"] = memberUnit ?? NSNull()
            return await checkInResult("face_checkin", params: params).result
        }
        let params: [String: Any] = [
            "p_event_id": eventId,
            "p_member_id": memberId,
            "p_member_name": memberName ?? NSNull(),
            "p_member_role": memberRole ?? NSNull(),
            "p_member_unit": memberUnit ?? NSNull(),
            "p_method": method.rawValue,
            "p_lat": lat,
            "p_lng": lng,
            "p_fingerprint": fingerprint,
            "p_qr_token": qrToken ?? NSNull(),
            "p_pin_plain": pinPlain ?? NSNull(),
        ]
        return await checkInResult("submit_checkin", params: params).result
    }

    /// Nil when the server can't say.
    func isFaceSetUp() async -> Bool? {
        guard let dict = try? await checkInRPC("face_status", params: [:], root: "rest/v1/rpc"),
              dict["ok"] as? Bool == true else { return nil }
        return dict["registered"] as? Bool
    }

    /// Only called after the person agreed on screen.
    func enrolFace(_ scan: FaceScan) async -> SubmitCheckInResult {
        await checkInResult("face_enrol", params: ["p_templates": scan.templates, "p_consent": true]).result
    }

    /// Admins only; the server checks that they administer one of this member's churches.
    func clearFace(memberId: String) async -> SubmitCheckInResult {
        await checkInResult("face_delete", params: ["p_member_id": memberId]).result
    }

    /// Admins only. The member's next check-in then locks to the phone they use.
    func releasePhone(memberId: String) async -> SubmitCheckInResult {
        await checkInResult("device_release", params: ["p_member_id": memberId]).result
    }

    /// At a manager's device: the server finds who this is.
    func entranceFaceCheckIn(
        eventId: String, scan: FaceScan, position: LatLng, fingerprint: String
    ) async -> (result: SubmitCheckInResult, memberName: String?) {
        await checkInResult(
            "face_kiosk_checkin", params: faceCheckInParams(eventId: eventId, scan: scan, position: position, fingerprint: fingerprint))
    }

    private func faceCheckInParams(eventId: String, scan: FaceScan, position: LatLng, fingerprint: String) -> [String: Any] {
        [
            "p_event_id": eventId, "p_template": scan.templates[0],
            "p_lat": position.lat, "p_lng": position.lng, "p_fingerprint": fingerprint,
        ]
    }

    private func checkInResult(
        _ name: String, params: [String: Any], root: String = "rest/v1/rpc"
    ) async -> (result: SubmitCheckInResult, memberName: String?) {
        do {
            guard let dict = try await checkInRPC(name, params: params, root: root) else {
                return (SubmitCheckInResult(ok: false, reason: "rpc_error", error: "Unexpected response"), nil)
            }
            return (SubmitCheckInResult(
                ok: dict["ok"] as? Bool ?? false,
                reason: dict["reason"] as? String,
                recordId: (dict["record_id"] as? String) ?? ((dict["record"] as? [String: Any])?["id"] as? String),
                error: dict["error"] as? String,
                lockedUntil: (dict["lockout_until"] as? String) ?? (dict["locked_until"] as? String),
                attemptsRemaining: (dict["attempts_left"] as? Int) ?? (dict["attempts_remaining"] as? Int),
                opensAt: dict["opens_at"] as? String,
                claimedByName: dict["claimed_by_name"] as? String,
                status: dict["status"] as? String,
                detail: dict["detail"] as? String
            ), dict["member_name"] as? String)
        } catch {
            return (SubmitCheckInResult(ok: false, reason: "rpc_error", error: error.userMessage), nil)
        }
    }

    /// Uses the submit_manual_checkin RPC (migration 048), which enforces the
    /// admin's scope, geofence and roster server-side. Falls back to the
    /// pre-048 direct insert while the RPC is not deployed or token exchange is
    /// off. Migration 049 revokes that insert; delete the fallback after it.
    func submitManualCheckIn(
        eventId: String,
        adminId: String,
        memberId: String,
        memberName: String?,
        memberRole: String?,
        memberUnit: String?,
        lat: Double,
        lng: Double,
        fingerprint: String?,
        reason: String,
        event: CheckinEventRow?
    ) async -> SubmitCheckInResult {
        if let event, !GeoMath.pointInGeofence(LatLng(lat: lat, lng: lng), event: event) {
            return SubmitCheckInResult(ok: false, reason: "admin_outside_fence")
        }
        let params: [String: Any] = [
            "p_event_id": eventId,
            "p_member_id": memberId,
            "p_lat": lat,
            "p_lng": lng,
            "p_reason": reason,
            "p_fingerprint": fingerprint ?? NSNull(),
        ]
        do {
            guard let dict = try await checkInRPC("submit_manual_checkin", params: params, retrying: false) else {
                return SubmitCheckInResult(ok: false, reason: "db_error", error: "Unexpected response")
            }
            let rejection = dict["reason"] as? String
            if rejection != "identity_required" {
                return SubmitCheckInResult(
                    ok: dict["ok"] as? Bool ?? false,
                    reason: rejection,
                    recordId: (dict["record"] as? [String: Any])?["id"] as? String
                )
            }
        } catch SupabaseError.httpError(404, _) {
            // RPC not deployed yet: use the legacy insert below.
        } catch {
            return SubmitCheckInResult(ok: false, reason: "db_error", error: error.userMessage)
        }

        let body: [String: Any] = [
            "event_id": eventId,
            "member_id": memberId,
            "member_name": memberName ?? NSNull(),
            "member_role": memberRole ?? NSNull(),
            "member_unit_name": memberUnit ?? NSNull(),
            "method": "MANUAL",
            "geo_verified": true,
            "check_in_lat": lat,
            "check_in_lng": lng,
            "device_fingerprint": fingerprint ?? "manual:\(adminId)",
            "manual_reason": reason,
            "verified_by": "admin:\(adminId)",
        ]
        do {
            let (data, _) = try await restRequest(
                path: "checkin_records",
                method: "POST",
                body: body,
                extraHeaders: ["Prefer": "return=representation"]
            )
            let rows = try? decoder.decode([CheckinRecordRow].self, from: data)
            return SubmitCheckInResult(ok: true, recordId: rows?.first?.id)
        } catch let SupabaseError.httpError(code, msg) {
            if code == 409 || msg.contains("23505") {
                return SubmitCheckInResult(ok: false, reason: "already_checked_in")
            }
            if code == 401 || code == 403 {
                return SubmitCheckInResult(ok: false, reason: "identity_required")
            }
            return SubmitCheckInResult(ok: false, reason: "db_error", error: msg)
        } catch {
            return SubmitCheckInResult(ok: false, reason: "db_error", error: error.userMessage)
        }
    }

    // MARK: - Event Creation & Lifecycle

    func createEvent(
        name: String,
        eventType: String?,
        scopeLevel: String,
        scopeChurchId: String,
        scopeChurchName: String,
        venueName: String?,
        startsAt: Date,
        endsAt: Date,
        gracePeriodMin: Int = 15,
        allowedMethods: [CheckInMethod],
        allowedRoles: [String],
        geofence: GeofenceInput,
        pin: String?,
        createdById: String,
        createdByName: String,
        isPublic: Bool,
        seriesId: String? = nil,
        seriesIndex: Int? = nil
    ) async throws -> (eventId: String, qrSecretHex: String) {
        let qrSecretHex = CheckinsCrypto.generateQrSecretHex()
        var params: [String: Any] = [
            "p_name": name,
            "p_event_type": eventType ?? NSNull(),
            "p_scope_level": scopeLevel,
            "p_scope_church_id": scopeChurchId,
            "p_scope_church_name": scopeChurchName,
            "p_venue_name": venueName ?? NSNull(),
            "p_starts_at": HineniDateParser.toISOString(startsAt),
            "p_ends_at": HineniDateParser.toISOString(endsAt),
            "p_grace_period_min": gracePeriodMin,
            "p_auto_checkout_min": 0,
            "p_allowed_check_in_methods": allowedMethods.map(\.rawValue),
            "p_allowed_roles": allowedRoles,
            "p_pin_plain": pin ?? NSNull(),
            "p_qr_secret_hex": qrSecretHex,
            "p_created_by_id": createdById,
            "p_created_by_name": createdByName,
            "p_is_public": isPublic,
        ]
        switch geofence {
        case .circle(let lat, let lng, let radius):
            params["p_geofence_type"] = "circle"
            params["p_geofence_center_lat"] = lat
            params["p_geofence_center_lng"] = lng
            params["p_geofence_radius_m"] = radius
            params["p_geofence_polygon"] = NSNull()
        case .polygon(let vertices):
            params["p_geofence_type"] = "polygon"
            params["p_geofence_center_lat"] = NSNull()
            params["p_geofence_center_lng"] = NSNull()
            params["p_geofence_radius_m"] = NSNull()
            params["p_geofence_polygon"] = vertices
        }
        let data = try await rpc("create_checkin_event", params: params, retries: 0)
        guard let eventId = try? decoder.decode(String.self, from: data) else {
            throw SupabaseError.rpcError("Failed to decode created event ID")
        }
        if let seriesId {
            _ = try? await updateEvent(
                eventId: eventId,
                patch: EventUpdatePatch(series_id: seriesId, series_index: seriesIndex)
            )
        }
        return (eventId, qrSecretHex)
    }

    func updateEvent(eventId: String, patch: EventUpdatePatch) async throws -> CheckinEventRow {
        let bodyData = try JSONEncoder().encode(patch)
        let (data, _) = try await restRequestRawBody(
            path: "checkin_events",
            method: "PATCH",
            queryItems: [
                URLQueryItem(name: "id", value: "eq.\(eventId)"),
                // Named columns: qr_secret and pin_hash are not readable by clients.
                URLQueryItem(name: "select", value: Self.eventFullColumns),
            ],
            bodyData: bodyData,
            extraHeaders: ["Prefer": "return=representation"]
        )
        let rows = try decoder.decode([CheckinEventRow].self, from: data)
        guard let updated = rows.first else { throw SupabaseError.rpcError("Event update failed") }
        return updated
    }

    func pauseEvent(eventId: String) async throws -> CheckinEventRow {
        try await updateEvent(eventId: eventId, patch: EventUpdatePatch(status: "PAUSED"))
    }

    func resumeEvent(eventId: String) async throws -> CheckinEventRow {
        try await updateEvent(eventId: eventId, patch: EventUpdatePatch(status: "ACTIVE"))
    }

    func extendEvent(eventId: String, newEndsAt: Date) async throws -> CheckinEventRow {
        var patch = EventUpdatePatch(ends_at: HineniDateParser.toISOString(newEndsAt))
        if newEndsAt > Date() {
            let current = try await getEvent(eventId: eventId)
            if current.status == .ENDED {
                patch.status = "ACTIVE"
            }
        }
        return try await updateEvent(eventId: eventId, patch: patch)
    }

    func endEvent(eventId: String) async throws -> CheckinEventRow {
        _ = try await rpc("end_event_now", params: ["p_event_id": eventId], retries: 0)
        return try await getEvent(eventId: eventId)
    }

    func deleteEvent(eventId: String, adminEmail: String?, memberId: String?) async throws {
        let res = try await rpcJSON("delete_event", params: [
            "p_event_id": eventId,
            "p_admin_email": adminEmail ?? NSNull(),
            "p_member_id": memberId ?? NSNull(),
        ], retries: 0)
        if let dict = res as? [String: Any], dict["ok"] as? Bool == false {
            let reason = dict["reason"] as? String
            if reason == "forbidden" {
                throw SupabaseError.rpcError("Only the event creator or a denomination admin can delete this event.")
            }
            throw SupabaseError.rpcError(reason ?? "Delete failed.")
        }
    }

    /// Lets people locked out by wrong PINs try again. Attendees enter the rotating
    /// code, so the PIN this function requires is never shown to anyone.
    func unlockPinEntry(eventId: String) async throws {
        _ = try await rpc("reset_event_pin", params: [
            "p_event_id": eventId,
            "p_pin_plain": CheckinsCrypto.generatePin(),
        ], retries: 0)
    }

    // MARK: - Dashboard, Rollups & Reports

    func getEventDashboardStats(
        eventId: String,
        memberIds: [String]? = nil,
        allowedRoles: [String]? = nil,
        notStarted: Bool = false,
        viewerMemberIds: [String] = []
    ) async throws -> DashboardStats {
        let data = try await rpc("get_event_dashboard_stats", params: [
            "p_event_id": eventId,
            "p_member_ids": memberIds ?? NSNull(),
            "p_allowed_roles": allowedRoles ?? NSNull(),
            "p_not_started": notStarted,
            "p_viewer_member_ids": viewerMemberIds,
        ])
        if let arr = try? decoder.decode([DashboardStats].self, from: data), let first = arr.first {
            return first
        }
        return try decoder.decode(DashboardStats.self, from: data)
    }

    func getEventCheckInRate(eventId: String, windowMin: Int = 5) async throws -> CheckInRate? {
        let res = try await rpcJSON("get_event_checkin_rate", params: [
            "p_event_id": eventId,
            "p_window_min": windowMin,
        ])
        let row: [String: Any]? = (res as? [[String: Any]])?.first ?? (res as? [String: Any])
        guard let row else { return nil }
        return CheckInRate(
            recent: (row["recent"] as? Int) ?? Int((row["recent"] as? Double) ?? 0),
            windowMin: (row["window_min"] as? Int) ?? windowMin
        )
    }

    /// `scope` limits the rows to one church's own sub-churches. `includeUnassigned` adds a row
    /// with an empty church_id for people with no church at this level.
    func getEventScopeRollup(
        eventId: String,
        childLevel: String,
        allowedRoles: [String]?,
        scope: EventScopeRef? = nil,
        includeUnassigned: Bool = false
    ) async throws -> [ScopeRollupRow] {
        let data = try await rpc("get_event_scope_rollup", params: [
            "p_event_id": eventId,
            "p_child_level": childLevel,
            "p_allowed_roles": allowedRoles ?? NSNull(),
            "p_scope_level": scope?.level ?? NSNull(),
            "p_scope_church_id": scope?.id ?? NSNull(),
            "p_include_unassigned": includeUnassigned,
        ])
        return try decoder.decode([ScopeRollupRow].self, from: data)
    }

    /// Pages by query, not by the Range header: the server ignores that header on POST calls,
    /// so a list of 1,000 or more kept fetching its first page for ever.
    private func pageItems(_ offset: Int, _ limit: Int) -> [URLQueryItem] {
        [URLQueryItem(name: "offset", value: String(offset)), URLQueryItem(name: "limit", value: String(limit))]
    }

    func getRiskyCheckIns(eventId: String) async throws -> Set<String> {
        let data = try await rpc("get_risky_checkin_member_ids", params: ["p_event_id": eventId])
        let ids = (try? decoder.decode([String].self, from: data)) ?? []
        return Set(ids)
    }

    func getRiskyCheckInCount(eventId: String) async throws -> Int {
        let data = try await rpc("get_risky_checkin_count", params: ["p_event_id": eventId])
        return (try? decoder.decode(Int.self, from: data)) ?? 0
    }

    func listCheckedIn(eventId: String) async throws -> [CheckinRecordRow] {
        try await requireIdentity()
        var all: [CheckinRecordRow] = []
        var offset = 0
        let pageSize = 1000
        while true {
            let (data, _) = try await restRequest(
                path: "checkin_records",
                queryItems: [
                    URLQueryItem(name: "select", value: Self.checkinRecordColumns),
                    URLQueryItem(name: "event_id", value: "eq.\(eventId)"),
                    URLQueryItem(name: "order", value: "checked_in_at.desc,id.asc"),
                ] + pageItems(offset, pageSize)
            )
            let page = try decoder.decode([CheckinRecordRow].self, from: data)
            all.append(contentsOf: page)
            if page.count < pageSize { break }
            offset += pageSize
        }
        return all
    }

    func listEventScopeMembersWithProfiles(
        eventId: String,
        allowedRoles: [String]? = nil,
        scopeLevel: String? = nil,
        scopeChurchId: String? = nil,
        search: String? = nil
    ) async throws -> [MemberProfileRow] {
        var all: [MemberProfileRow] = []
        var offset = 0
        let pageSize = 1000
        while true {
            let rpcBody: [String: Any] = [
                "p_event_id": eventId,
                "p_allowed_roles": (allowedRoles as Any?) ?? NSNull(),
                "p_scope_level": (scopeLevel as Any?) ?? NSNull(),
                "p_scope_church_id": (scopeChurchId as Any?) ?? NSNull(),
                "p_search": (search as Any?) ?? NSNull(),
            ]
            let (data, _) = try await restRequest(
                path: "rpc/get_event_scope_profiles",
                method: "POST",
                queryItems: pageItems(offset, pageSize),
                body: rpcBody
            )
            let page = try decoder.decode([MemberProfileRow].self, from: data)
            all.append(contentsOf: page)
            if page.count < pageSize { break }
            offset += pageSize
        }
        return all
    }

    func snapshotEventScopeMembers(eventId: String, memberIds: [String]) async throws {
        guard !memberIds.isEmpty else { return }
        let chunks = stride(from: 0, to: memberIds.count, by: 200).map {
            Array(memberIds[$0..<min($0 + 200, memberIds.count)])
        }
        for chunk in chunks {
            let rows = chunk.map { ["event_id": eventId, "member_id": $0] }
            _ = try await restRequest(
                path: "event_scope_members",
                method: "POST",
                queryItems: [URLQueryItem(name: "on_conflict", value: "event_id,member_id")],
                body: rows,
                extraHeaders: ["Prefer": "resolution=merge-duplicates"]
            )
        }
    }

    func countEventScopeMembers(eventId: String) async throws -> Int {
        let (_, resp) = try await restRequest(
            path: "event_scope_members",
            method: "HEAD",
            queryItems: [
                URLQueryItem(name: "select", value: "member_id"),
                URLQueryItem(name: "event_id", value: "eq.\(eventId)"),
            ],
            extraHeaders: ["Prefer": "count=exact"]
        )
        if let range = resp.value(forHTTPHeaderField: "Content-Range"),
           let slash = range.lastIndex(of: "/"),
           let count = Int(range[range.index(after: slash)...]) {
            return count
        }
        return 0
    }

    func listEventScopeMemberIds(eventId: String) async throws -> [String] {
        var all: [String] = []
        var offset = 0
        let pageSize = 1000
        while true {
            let (data, _) = try await restRequest(
                path: "event_scope_members",
                queryItems: [
                    URLQueryItem(name: "select", value: "member_id"),
                    URLQueryItem(name: "event_id", value: "eq.\(eventId)"),
                    URLQueryItem(name: "order", value: "member_id.asc"),
                ] + pageItems(offset, pageSize)
            )
            let rows = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
            let page = rows.compactMap { $0["member_id"] as? String }
            all.append(contentsOf: page)
            if page.count < pageSize { break }
            offset += pageSize
        }
        return all
    }

    // MARK: - Absence Notes & Audit Log

    func upsertAbsenceNote(eventId: String, memberId: String, reason: String, recordedBy: String) async throws {
        let body: [String: Any] = [
            "event_id": eventId,
            "member_id": memberId,
            "reason": reason,
            "recorded_by": recordedBy,
            "recorded_at": HineniDateParser.toISOString(Date()),
        ]
        _ = try await restRequest(
            path: "absence_notes",
            method: "POST",
            queryItems: [URLQueryItem(name: "on_conflict", value: "event_id,member_id")],
            body: body,
            extraHeaders: ["Prefer": "resolution=merge-duplicates"]
        )
    }

    func listAbsenceNotes(eventId: String) async throws -> [String: String] {
        let (data, _) = try await restRequest(
            path: "absence_notes",
            queryItems: [
                URLQueryItem(name: "select", value: "member_id,reason"),
                URLQueryItem(name: "event_id", value: "eq.\(eventId)"),
            ]
        )
        let rows = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        var map: [String: String] = [:]
        for r in rows {
            if let mid = r["member_id"] as? String, let reason = r["reason"] as? String {
                map[mid] = reason
            }
        }
        return map
    }

    func addAuditLog(
        action: String,
        actorId: String,
        actorName: String?,
        eventId: String? = nil,
        targetId: String? = nil,
        targetName: String? = nil,
        details: [String: String]? = nil
    ) async {
        let body: [String: Any] = [
            "action": action,
            "actor_id": actorId,
            "actor_name": actorName ?? NSNull(),
            "event_id": eventId ?? NSNull(),
            "target_id": targetId ?? NSNull(),
            "target_name": targetName ?? NSNull(),
            "details": (details as Any?) ?? NSNull(),
        ]
        _ = try? await restRequest(path: "audit_log", method: "POST", body: body, retries: 0)
    }

    func listAuditLog(eventId: String) async throws -> [AuditLogEntry] {
        let (data, _) = try await restRequest(
            path: "audit_log",
            queryItems: [
                URLQueryItem(name: "select", value: "id,action,actor_id,actor_name,event_id,target_id,target_name,created_at"),
                URLQueryItem(name: "event_id", value: "eq.\(eventId)"),
                URLQueryItem(name: "order", value: "created_at.desc"),
                URLQueryItem(name: "limit", value: "100"),
            ]
        )
        return try decoder.decode([AuditLogEntry].self, from: data)
    }

    // MARK: - Member Profiles & Attendance Stats

    func getMemberProfile(memberId: String) async throws -> MemberProfileRow? {
        let (data, _) = try await restRequest(
            path: "member_profiles",
            queryItems: [
                URLQueryItem(name: "select", value: Self.memberProfileColumns),
                URLQueryItem(name: "id", value: "eq.\(memberId)"),
                URLQueryItem(name: "limit", value: "1"),
            ]
        )
        return try decoder.decode([MemberProfileRow].self, from: data).first
    }

    /// Refreshes the signed-in member's own profile. The server takes email, roles
    /// and churches from the token and the synced tree; only display fields are sent.
    func syncOwnProfile(_ row: MemberProfileUpsert) async throws {
        // Typed on its own: nested in the call, this literal is very slow to type-check.
        let display: [String: Any] = [
            "title": (row.title as Any?) ?? NSNull(),
            "first_name": (row.first_name as Any?) ?? NSNull(),
            "last_name": (row.last_name as Any?) ?? NSNull(),
            "phone": (row.phone as Any?) ?? NSNull(),
            "picture_url": (row.picture_url as Any?) ?? NSNull(),
        ]
        do {
            let res = try await rpcJSON("sync_own_profile", params: ["p_display": display]) as? [String: Any]
            if res?["ok"] as? Bool == true { return }
        } catch SupabaseError.httpError(404, _) {
            // Not deployed yet: fall through to the direct write.
        }
        try await upsertMemberProfiles([row])
    }

    func upsertMemberProfiles(_ rows: [MemberProfileUpsert]) async throws {
        guard !rows.isEmpty else { return }
        let encoder = JSONEncoder()
        let chunks = stride(from: 0, to: rows.count, by: 100).map {
            Array(rows[$0..<min($0 + 100, rows.count)])
        }
        for chunk in chunks {
            let bodyData = try encoder.encode(chunk)
            _ = try await restRequestRawBody(
                path: "member_profiles",
                method: "POST",
                queryItems: [URLQueryItem(name: "on_conflict", value: "id")],
                bodyData: bodyData,
                extraHeaders: ["Prefer": "resolution=merge-duplicates"]
            )
        }
    }

    func searchMemberProfiles(query: String, limit: Int = 50) async throws -> [MemberProfileRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let (data, _) = try await restRequest(
            path: "member_profiles",
            queryItems: [
                URLQueryItem(name: "select", value: Self.memberProfileColumns),
                URLQueryItem(name: "or", value: "(first_name.ilike.*\(q)*,last_name.ilike.*\(q)*,email.ilike.*\(q)*)"),
                URLQueryItem(name: "limit", value: String(limit)),
            ]
        )
        return try decoder.decode([MemberProfileRow].self, from: data)
    }

    func getAttendanceStats(graphMemberId: String) async throws -> AttendanceStats? {
        guard !graphMemberId.isEmpty else { return nil }
        let res = try await rpcJSON("get_member_attendance_stats", params: ["p_member_id": graphMemberId])
        let row: [String: Any]? = (res as? [[String: Any]])?.first ?? (res as? [String: Any])
        guard let row else { return nil }
        let scoped = (row["scoped_count"] as? Int) ?? 0
        let attended = (row["attended_count"] as? Int) ?? 0
        return AttendanceStats(
            presentCount: attended,
            absentCount: max(0, scoped - attended),
            lastCheckIn: row["last_check_in"] as? String
        )
    }

    func listEventsAttendedByMember(memberId: String) async throws -> [CheckinEventRow] {
        guard !memberId.isEmpty else { return [] }
        let (recData, _) = try await restRequest(
            path: "checkin_records",
            queryItems: [
                URLQueryItem(name: "select", value: "event_id"),
                URLQueryItem(name: "member_id", value: "eq.\(memberId)"),
                URLQueryItem(name: "order", value: "checked_in_at.desc"),
                URLQueryItem(name: "limit", value: "100"),
            ]
        )
        let recRows = (try? JSONSerialization.jsonObject(with: recData) as? [[String: Any]]) ?? []
        let ids = Array(Set(recRows.compactMap { $0["event_id"] as? String }))
        guard !ids.isEmpty else { return [] }
        let (data, _) = try await restRequest(
            path: "checkin_events",
            queryItems: [
                URLQueryItem(name: "select", value: Self.eventListColumns),
                URLQueryItem(name: "id", value: "in.(\(ids.joined(separator: ",")))"),
                URLQueryItem(name: "order", value: "starts_at.desc"),
            ]
        )
        return try decoder.decode([CheckinEventRow].self, from: data)
    }

    // MARK: - Canonical Graph Tables Read-Through (migration 046)

    func searchCanonicalChurches(query: String, limit: Int = 20) async throws -> [ChurchSearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }
        let (data, _) = try await restRequest(
            path: "graph_churches",
            queryItems: [
                URLQueryItem(name: "select", value: "id,level,name"),
                URLQueryItem(name: "removed_at", value: "is.null"),
                URLQueryItem(name: "level", value: "neq.bacenta"),
                URLQueryItem(name: "name", value: "ilike.*\(q)*"),
                URLQueryItem(name: "limit", value: String(limit)),
            ]
        )
        let rows = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        return rows.compactMap { r in
            guard let id = r["id"] as? String,
                  let name = r["name"] as? String,
                  let lvlStr = r["level"] as? String,
                  let lvl = ScopeLevel(rawValue: lvlStr)
            else { return nil }
            return ChurchSearchResult(id: id, name: name, level: lvl)
        }
    }

    func getCanonicalChildChurches(parentId: String, level: ScopeLevel) async throws -> [ChurchSearchResult] {
        let (data, _) = try await restRequest(
            path: "graph_churches",
            queryItems: [
                URLQueryItem(name: "select", value: "id,level,name"),
                URLQueryItem(name: "removed_at", value: "is.null"),
                URLQueryItem(name: "parent_id", value: "eq.\(parentId)"),
                URLQueryItem(name: "level", value: "eq.\(level.rawValue)"),
                URLQueryItem(name: "order", value: "name.asc"),
            ]
        )
        let rows = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        return rows.compactMap { r in
            guard let id = r["id"] as? String, let name = r["name"] as? String else { return nil }
            return ChurchSearchResult(id: id, name: name, level: level)
        }
    }

    // MARK: - Special Groups

    func listSpecialGroups() async throws -> [SpecialGroup] {
        let (data, _) = try await restRequest(
            path: "special_groups_with_counts",
            queryItems: [
                URLQueryItem(name: "select", value: "id,name,description,created_by,created_at,updated_at,member_count"),
                URLQueryItem(name: "order", value: "name.asc"),
            ]
        )
        return try decoder.decode([SpecialGroup].self, from: data)
    }

    func createSpecialGroup(name: String, description: String?, createdBy: String) async throws -> SpecialGroup {
        let groupBody: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": (description?.trimmingCharacters(in: .whitespacesAndNewlines) as Any?) ?? NSNull(),
            "created_by": createdBy,
        ]
        let (data, _) = try await restRequest(
            path: "special_groups",
            method: "POST",
            body: groupBody,
            extraHeaders: ["Prefer": "return=representation"]
        )
        let rows = try decoder.decode([SpecialGroup].self, from: data)
        guard let g = rows.first else { throw SupabaseError.rpcError("Failed to create special group") }
        return g
    }

    func deleteSpecialGroup(groupId: String) async throws {
        _ = try await restRequest(
            path: "special_groups",
            method: "DELETE",
            queryItems: [URLQueryItem(name: "id", value: "eq.\(groupId)")]
        )
    }

    func listSpecialGroupMembers(groupId: String) async throws -> [SpecialGroupMember] {
        let (data, _) = try await restRequest(
            path: "special_group_members",
            queryItems: [
                URLQueryItem(name: "select", value: "group_id,member_id,member_name,added_at"),
                URLQueryItem(name: "group_id", value: "eq.\(groupId)"),
                URLQueryItem(name: "order", value: "member_name.asc"),
            ]
        )
        return try decoder.decode([SpecialGroupMember].self, from: data)
    }

    func addMembersToSpecialGroup(groupId: String, members: [(id: String, name: String)]) async throws {
        guard !members.isEmpty else { return }
        let rows = members.map { ["group_id": groupId, "member_id": $0.id, "member_name": $0.name] }
        _ = try await restRequest(
            path: "special_group_members",
            method: "POST",
            queryItems: [URLQueryItem(name: "on_conflict", value: "group_id,member_id")],
            body: rows,
            extraHeaders: ["Prefer": "resolution=merge-duplicates"]
        )
    }

    func removeMemberFromSpecialGroup(groupId: String, memberId: String) async throws {
        _ = try await restRequest(
            path: "special_group_members",
            method: "DELETE",
            queryItems: [
                URLQueryItem(name: "group_id", value: "eq.\(groupId)"),
                URLQueryItem(name: "member_id", value: "eq.\(memberId)"),
            ]
        )
    }

    // MARK: - Superadmin Tree Sync Edge Function

    func triggerTreeSync(flcToken: String) async throws -> String {
        guard AppConfig.isSupabaseConfigured,
              let url = URL(string: "\(AppConfig.supabaseURL)/functions/v1/flc-tree-sync") else {
            throw SupabaseError.notConfigured
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(AppConfig.supabasePublishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(AppConfig.supabasePublishableKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["flcToken": flcToken])
        let (data, resp) = try await session.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SupabaseError.rpcError((json["error"] as? String) ?? "Tree sync failed")
        }
        if let churches = json["churches"] {
            return "\(churches)"
        }
        return "OK"
    }
}
