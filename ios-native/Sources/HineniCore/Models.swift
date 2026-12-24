import Foundation

// MARK: - Scope Hierarchy

public enum ScopeLevel: String, Codable, CaseIterable, Sendable, Hashable {
    case bacenta
    case governorship
    case council
    case stream
    case campus
    case oversight
    case denomination
    case special_group

    public static let hierarchyOrder: [ScopeLevel] = [
        .bacenta, .governorship, .council, .stream, .campus, .oversight, .denomination, .special_group,
    ]

    public static let churchLevels: [ScopeLevel] = [
        .bacenta, .governorship, .council, .stream, .campus, .oversight, .denomination,
    ]

    public var orderIndex: Int {
        Self.hierarchyOrder.firstIndex(of: self) ?? 0
    }

    public var displayName: String {
        switch self {
        case .bacenta: return "Bacenta"
        case .governorship: return "Governorship"
        case .council: return "Council"
        case .stream: return "Stream"
        case .campus: return "Campus"
        case .oversight: return "Oversight"
        case .denomination: return "Denomination"
        case .special_group: return "Special Group"
        }
    }

    public var childLevel: ScopeLevel? {
        switch self {
        case .denomination: return .oversight
        case .oversight: return .campus
        case .campus: return .stream
        case .stream: return .council
        case .council: return .governorship
        case .governorship: return .bacenta
        case .bacenta, .special_group: return nil
        }
    }

    public var childLabel: String? {
        switch self {
        case .denomination: return "Oversights"
        case .oversight: return "Campuses"
        case .campus: return "Streams"
        case .stream: return "Councils"
        case .council: return "Governorships"
        case .governorship: return "Bacentas"
        case .bacenta, .special_group: return nil
        }
    }

    public var allowedRolesForScope: [String] {
        guard self != .special_group else {
            return Self.churchLevels.flatMap { lvl -> [String] in
                let cap = lvl.displayName
                return lvl == .bacenta ? ["leader\(cap)"] : ["leader\(cap)", "admin\(cap)"]
            }
        }
        let idx = orderIndex
        guard idx > 0 else { return [] }
        return Self.hierarchyOrder.prefix(idx).flatMap { lvl -> [String] in
            let cap = lvl.displayName
            if lvl == .bacenta { return ["leader\(cap)"] }
            return ["leader\(cap)", "admin\(cap)"]
        }
    }
}

// MARK: - User & Church Context

public struct ChurchRef: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let level: ScopeLevel?
    public let source: String?

    public init(id: String, name: String, level: ScopeLevel? = nil, source: String? = nil) {
        self.id = id
        self.name = name
        self.level = level
        self.source = source
    }
}

public struct ChurchNodeRef: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String?

    public init(id: String, name: String? = nil) {
        self.id = id
        self.name = name
    }
}

public struct ScopeChain: Codable, Sendable, Equatable, Hashable {
    public let source: String
    public let level: String
    public let path: [String: ChurchNodeRef]

    public init(source: String, level: String, path: [String: ChurchNodeRef]) {
        self.source = source
        self.level = level
        self.path = path
    }
}

public struct ChurchScopes: Codable, Sendable, Equatable {
    public var isAdminForDenominationOf: ChurchNodeRef?
    public var isAdminForOversightOf: ChurchNodeRef?
    public var isAdminForCampusOf: ChurchNodeRef?
    public var isAdminForStreamOf: ChurchNodeRef?
    public var isAdminForCouncilOf: ChurchNodeRef?
    public var isAdminForGovernorshipOf: ChurchNodeRef?

    public var leadsDenominationOf: ChurchNodeRef?
    public var leadsOversightOf: ChurchNodeRef?
    public var leadsCampusOf: ChurchNodeRef?
    public var leadsStreamOf: ChurchNodeRef?
    public var leadsCouncilOf: ChurchNodeRef?
    public var leadsGovernorshipOf: ChurchNodeRef?
    public var leadsBacentaOf: ChurchNodeRef?

    public init(
        isAdminForDenominationOf: ChurchNodeRef? = nil,
        isAdminForOversightOf: ChurchNodeRef? = nil,
        isAdminForCampusOf: ChurchNodeRef? = nil,
        isAdminForStreamOf: ChurchNodeRef? = nil,
        isAdminForCouncilOf: ChurchNodeRef? = nil,
        isAdminForGovernorshipOf: ChurchNodeRef? = nil,
        leadsDenominationOf: ChurchNodeRef? = nil,
        leadsOversightOf: ChurchNodeRef? = nil,
        leadsCampusOf: ChurchNodeRef? = nil,
        leadsStreamOf: ChurchNodeRef? = nil,
        leadsCouncilOf: ChurchNodeRef? = nil,
        leadsGovernorshipOf: ChurchNodeRef? = nil,
        leadsBacentaOf: ChurchNodeRef? = nil
    ) {
        self.isAdminForDenominationOf = isAdminForDenominationOf
        self.isAdminForOversightOf = isAdminForOversightOf
        self.isAdminForCampusOf = isAdminForCampusOf
        self.isAdminForStreamOf = isAdminForStreamOf
        self.isAdminForCouncilOf = isAdminForCouncilOf
        self.isAdminForGovernorshipOf = isAdminForGovernorshipOf
        self.leadsDenominationOf = leadsDenominationOf
        self.leadsOversightOf = leadsOversightOf
        self.leadsCampusOf = leadsCampusOf
        self.leadsStreamOf = leadsStreamOf
        self.leadsCouncilOf = leadsCouncilOf
        self.leadsGovernorshipOf = leadsGovernorshipOf
        self.leadsBacentaOf = leadsBacentaOf
    }
}

public struct AppUser: Codable, Sendable, Equatable {
    public var userId: String
    public var email: String?
    public var firstName: String?
    public var lastName: String?
    public var title: String?
    public var pictureUrl: String?
    public var roles: [String]
    public var level: ScopeLevel
    public var unitName: String?
    public var isAdmin: Bool
    public var isSuperAdmin: Bool
    public var isSuperViewer: Bool
    public var graphMemberId: String?

    public var bacenta: ChurchNodeRef?
    public var governorship: ChurchNodeRef?
    public var council: ChurchNodeRef?
    public var stream: ChurchNodeRef?
    public var campus: ChurchNodeRef?
    public var oversight: ChurchNodeRef?
    public var denomination: ChurchNodeRef?

    public var churchScopes: ChurchScopes?

    public var isAdminForDenomination: [ChurchNodeRef]?
    public var isAdminForOversight: [ChurchNodeRef]?
    public var isAdminForCampus: [ChurchNodeRef]?
    public var isAdminForStream: [ChurchNodeRef]?
    public var isAdminForCouncil: [ChurchNodeRef]?
    public var isAdminForGovernorship: [ChurchNodeRef]?

    public var leadsDenomination: [ChurchNodeRef]?
    public var leadsOversight: [ChurchNodeRef]?
    public var leadsCampus: [ChurchNodeRef]?
    public var leadsStream: [ChurchNodeRef]?
    public var leadsCouncil: [ChurchNodeRef]?
    public var leadsGovernorship: [ChurchNodeRef]?
    public var leadsBacenta: [ChurchNodeRef]?

    public init(
        userId: String,
        email: String? = nil,
        firstName: String? = nil,
        lastName: String? = nil,
        title: String? = nil,
        pictureUrl: String? = nil,
        roles: [String] = [],
        level: ScopeLevel = .bacenta,
        unitName: String? = nil,
        isAdmin: Bool = false,
        isSuperAdmin: Bool = false,
        isSuperViewer: Bool = false,
        graphMemberId: String? = nil,
        bacenta: ChurchNodeRef? = nil,
        governorship: ChurchNodeRef? = nil,
        council: ChurchNodeRef? = nil,
        stream: ChurchNodeRef? = nil,
        campus: ChurchNodeRef? = nil,
        oversight: ChurchNodeRef? = nil,
        denomination: ChurchNodeRef? = nil,
        churchScopes: ChurchScopes? = nil,
        isAdminForDenomination: [ChurchNodeRef]? = nil,
        isAdminForOversight: [ChurchNodeRef]? = nil,
        isAdminForCampus: [ChurchNodeRef]? = nil,
        isAdminForStream: [ChurchNodeRef]? = nil,
        isAdminForCouncil: [ChurchNodeRef]? = nil,
        isAdminForGovernorship: [ChurchNodeRef]? = nil,
        leadsDenomination: [ChurchNodeRef]? = nil,
        leadsOversight: [ChurchNodeRef]? = nil,
        leadsCampus: [ChurchNodeRef]? = nil,
        leadsStream: [ChurchNodeRef]? = nil,
        leadsCouncil: [ChurchNodeRef]? = nil,
        leadsGovernorship: [ChurchNodeRef]? = nil,
        leadsBacenta: [ChurchNodeRef]? = nil
    ) {
        self.userId = userId
        self.email = email
        self.firstName = firstName
        self.lastName = lastName
        self.title = title
        self.pictureUrl = pictureUrl
        self.roles = roles
        self.level = level
        self.unitName = unitName
        self.isAdmin = isAdmin
        self.isSuperAdmin = isSuperAdmin
        self.isSuperViewer = isSuperViewer
        self.graphMemberId = graphMemberId
        self.bacenta = bacenta
        self.governorship = governorship
        self.council = council
        self.stream = stream
        self.campus = campus
        self.oversight = oversight
        self.denomination = denomination
        self.churchScopes = churchScopes
        self.isAdminForDenomination = isAdminForDenomination
        self.isAdminForOversight = isAdminForOversight
        self.isAdminForCampus = isAdminForCampus
        self.isAdminForStream = isAdminForStream
        self.isAdminForCouncil = isAdminForCouncil
        self.isAdminForGovernorship = isAdminForGovernorship
        self.leadsDenomination = leadsDenomination
        self.leadsOversight = leadsOversight
        self.leadsCampus = leadsCampus
        self.leadsStream = leadsStream
        self.leadsCouncil = leadsCouncil
        self.leadsGovernorship = leadsGovernorship
        self.leadsBacenta = leadsBacenta
    }

    public var fullName: String {
        let parts = [title, firstName, lastName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? (email ?? "Leader") : parts.joined(separator: " ")
    }

    public var displayName: String {
        let parts = [firstName, lastName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? (email ?? "Leader") : parts.joined(separator: " ")
    }

    /// Merges live Neo4j `GraphMember` role edges and primary hierarchy chain onto this user
    /// so `RoleScopes.getUserRoleScopes(_:)`, `isAdmin`, `isSuperAdmin`, and `canCreateMeetings`
    /// reflect every role across all hierarchies (matching Synago & Poimen).
    public func mergingGraphMember(_ member: GraphMember) -> AppUser {
        func mergeRefs(_ existing: [ChurchNodeRef]?, _ incoming: [ChurchNodeRef]) -> [ChurchNodeRef]? {
            var seen = Set<String>()
            var out: [ChurchNodeRef] = []
            for ref in incoming where !ref.id.isEmpty {
                if seen.insert(ref.id).inserted { out.append(ref) }
            }
            for ref in existing ?? [] where !ref.id.isEmpty {
                if seen.insert(ref.id).inserted { out.append(ref) }
            }
            return out.isEmpty ? nil : out
        }

        var copy = self
        copy.graphMemberId = member.id
        if let pic = member.pictureUrl, !pic.isEmpty { copy.pictureUrl = pic }
        if let t = member.titleName, !t.isEmpty, (copy.title ?? "").isEmpty { copy.title = t }
        if let f = member.firstName, !f.isEmpty, (copy.firstName ?? "").isEmpty { copy.firstName = f }
        if let l = member.lastName, !l.isEmpty, (copy.lastName ?? "").isEmpty { copy.lastName = l }

        copy.leadsBacenta = mergeRefs(copy.leadsBacenta, member.leadsBacenta)
        copy.leadsGovernorship = mergeRefs(copy.leadsGovernorship, member.leadsGovernorship)
        copy.leadsCouncil = mergeRefs(copy.leadsCouncil, member.leadsCouncil)
        copy.leadsStream = mergeRefs(copy.leadsStream, member.leadsStream)
        copy.leadsCampus = mergeRefs(copy.leadsCampus, member.leadsCampus)
        copy.leadsOversight = mergeRefs(copy.leadsOversight, member.leadsOversight)
        copy.leadsDenomination = mergeRefs(copy.leadsDenomination, member.leadsDenomination)

        copy.isAdminForGovernorship = mergeRefs(copy.isAdminForGovernorship, member.isAdminForGovernorship)
        copy.isAdminForCouncil = mergeRefs(copy.isAdminForCouncil, member.isAdminForCouncil)
        copy.isAdminForStream = mergeRefs(copy.isAdminForStream, member.isAdminForStream)
        copy.isAdminForCampus = mergeRefs(copy.isAdminForCampus, member.isAdminForCampus)
        copy.isAdminForOversight = mergeRefs(copy.isAdminForOversight, member.isAdminForOversight)
        copy.isAdminForDenomination = mergeRefs(copy.isAdminForDenomination, member.isAdminForDenomination)

        let mergedRoles = JWTDecoder.mergeRoleLists([copy.roles, member.structuralRoles])
        copy.roles = mergedRoles
        copy.level = JWTDecoder.getLevelFromRoles(mergedRoles)
        copy.isSuperAdmin = copy.isSuperAdmin || mergedRoles.contains("superAdmin") || mergedRoles.contains("adminDenomination")
        copy.isAdmin = copy.isAdmin || copy.isSuperAdmin || mergedRoles.contains(where: { $0.hasPrefix("admin") })

        if let primary = member.effectiveScopeChains.first?.path {
            if copy.bacenta == nil, let ref = primary["bacenta"] { copy.bacenta = ref }
            if copy.governorship == nil, let ref = primary["governorship"] { copy.governorship = ref }
            if copy.council == nil, let ref = primary["council"] { copy.council = ref }
            if copy.stream == nil, let ref = primary["stream"] { copy.stream = ref }
            if copy.campus == nil, let ref = primary["campus"] { copy.campus = ref }
            if copy.oversight == nil, let ref = primary["oversight"] { copy.oversight = ref }
            if copy.denomination == nil, let ref = primary["denomination"] { copy.denomination = ref }
        }
        return copy
    }
}

// MARK: - Events & Check-ins

public enum EventStatus: String, Codable, Sendable, Equatable {
    case ACTIVE
    case PAUSED
    case ENDED
}

public enum CheckInMethod: String, Codable, Sendable, Equatable, CaseIterable {
    case QR
    case PIN
    /// Face ID or Touch ID, checked by the phone itself.
    case BIOMETRIC
    case MANUAL

    public var label: String {
        switch self {
        case .QR: return "QR Scan"
        case .PIN: return "6-Digit PIN"
        case .BIOMETRIC: return "Biometric"
        case .MANUAL: return "Manual"
        }
    }
}

public enum GeofenceType: String, Codable, Sendable, Equatable {
    case circle
    case polygon
}

public enum GeofenceInput: Sendable, Equatable {
    case circle(centerLat: Double, centerLng: Double, radiusM: Double)
    case polygon(vertices: [[Double]])
}

public struct CheckinEventRow: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let id: String
    public var name: String
    public var event_type: String?
    public var status: EventStatus
    public var scope_level: String
    public var scope_church_id: String
    public var scope_church_name: String?
    public var venue_name: String?
    public var starts_at: String
    public var ends_at: String
    public var grace_period_min: Int?
    public var auto_checkout_min: Int?
    public var allowed_check_in_methods: [CheckInMethod]
    public var allowed_roles: [String]
    public var geofence_type: GeofenceType
    public var geofence_center_lat: Double?
    public var geofence_center_lng: Double?
    public var geofence_radius_m: Double?
    public var geofence_polygon: [[Double]]?
    public var pin_hash: String?
    public var pin_set_at: String?
    public var qr_secret: String?
    public var created_by_id: String?
    public var created_by_name: String?
    public var created_at: String?
    public var series_id: String?
    public var series_index: Int?
    public var is_public: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, event_type, status, scope_level, scope_church_id, scope_church_name
        case venue_name, starts_at, ends_at, grace_period_min, auto_checkout_min
        case allowed_check_in_methods, allowed_roles
        case geofence_type, geofence_center_lat, geofence_center_lng, geofence_radius_m, geofence_polygon
        case pin_hash, pin_set_at, qr_secret
        case created_by_id, created_by_name, created_at, series_id, series_index, is_public
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        event_type = try c.decodeIfPresent(String.self, forKey: .event_type)
        let rawStatus = (try? c.decodeIfPresent(String.self, forKey: .status))?.uppercased() ?? "ACTIVE"
        status = EventStatus(rawValue: rawStatus) ?? .ACTIVE
        scope_level = try c.decodeIfPresent(String.self, forKey: .scope_level) ?? "bacenta"
        scope_church_id = try c.decodeIfPresent(String.self, forKey: .scope_church_id) ?? ""
        scope_church_name = try c.decodeIfPresent(String.self, forKey: .scope_church_name)
        venue_name = try c.decodeIfPresent(String.self, forKey: .venue_name)
        starts_at = try c.decodeIfPresent(String.self, forKey: .starts_at) ?? ""
        ends_at = try c.decodeIfPresent(String.self, forKey: .ends_at) ?? ""
        grace_period_min = try c.decodeIfPresent(Int.self, forKey: .grace_period_min)
        auto_checkout_min = try c.decodeIfPresent(Int.self, forKey: .auto_checkout_min)
        let rawMethods = (try? c.decodeIfPresent([String].self, forKey: .allowed_check_in_methods)) ?? []
        allowed_check_in_methods = rawMethods.compactMap { CheckInMethod(rawValue: $0.uppercased()) }
        allowed_roles = (try? c.decodeIfPresent([String].self, forKey: .allowed_roles)) ?? []
        let rawGeoType = (try? c.decodeIfPresent(String.self, forKey: .geofence_type))?.lowercased() ?? "circle"
        geofence_type = GeofenceType(rawValue: rawGeoType) ?? .circle
        geofence_center_lat = try c.decodeIfPresent(Double.self, forKey: .geofence_center_lat)
        geofence_center_lng = try c.decodeIfPresent(Double.self, forKey: .geofence_center_lng)
        geofence_radius_m = try c.decodeIfPresent(Double.self, forKey: .geofence_radius_m)
        geofence_polygon = try? c.decodeIfPresent([[Double]].self, forKey: .geofence_polygon)
        pin_hash = try c.decodeIfPresent(String.self, forKey: .pin_hash)
        pin_set_at = try c.decodeIfPresent(String.self, forKey: .pin_set_at)
        qr_secret = try c.decodeIfPresent(String.self, forKey: .qr_secret)
        created_by_id = try c.decodeIfPresent(String.self, forKey: .created_by_id)
        created_by_name = try c.decodeIfPresent(String.self, forKey: .created_by_name)
        created_at = try c.decodeIfPresent(String.self, forKey: .created_at)
        series_id = try c.decodeIfPresent(String.self, forKey: .series_id)
        series_index = try c.decodeIfPresent(Int.self, forKey: .series_index)
        is_public = try c.decodeIfPresent(Bool.self, forKey: .is_public)
    }

    public init(
        id: String,
        name: String,
        event_type: String? = nil,
        status: EventStatus,
        scope_level: String,
        scope_church_id: String,
        scope_church_name: String? = nil,
        venue_name: String? = nil,
        starts_at: String,
        ends_at: String,
        grace_period_min: Int? = 15,
        auto_checkout_min: Int? = 0,
        allowed_check_in_methods: [CheckInMethod] = [.QR, .PIN],
        allowed_roles: [String] = [],
        geofence_type: GeofenceType = .circle,
        geofence_center_lat: Double? = nil,
        geofence_center_lng: Double? = nil,
        geofence_radius_m: Double? = nil,
        geofence_polygon: [[Double]]? = nil,
        pin_hash: String? = nil,
        pin_set_at: String? = nil,
        qr_secret: String? = nil,
        created_by_id: String? = nil,
        created_by_name: String? = nil,
        created_at: String? = nil,
        series_id: String? = nil,
        series_index: Int? = nil,
        is_public: Bool? = true
    ) {
        self.id = id
        self.name = name
        self.event_type = event_type
        self.status = status
        self.scope_level = scope_level
        self.scope_church_id = scope_church_id
        self.scope_church_name = scope_church_name
        self.venue_name = venue_name
        self.starts_at = starts_at
        self.ends_at = ends_at
        self.grace_period_min = grace_period_min
        self.auto_checkout_min = auto_checkout_min
        self.allowed_check_in_methods = allowed_check_in_methods
        self.allowed_roles = allowed_roles
        self.geofence_type = geofence_type
        self.geofence_center_lat = geofence_center_lat
        self.geofence_center_lng = geofence_center_lng
        self.geofence_radius_m = geofence_radius_m
        self.geofence_polygon = geofence_polygon
        self.pin_hash = pin_hash
        self.pin_set_at = pin_set_at
        self.qr_secret = qr_secret
        self.created_by_id = created_by_id
        self.created_by_name = created_by_name
        self.created_at = created_at
        self.series_id = series_id
        self.series_index = series_index
        self.is_public = is_public
    }

    public var qrSecretHex: String? {
        guard let raw = qr_secret, !raw.isEmpty else { return nil }
        return raw.hasPrefix("\\x") ? String(raw.dropFirst(2)) : raw
    }

    public func effectiveStatus(now: Date = Date()) -> EventStatus {
        if status == .ACTIVE, let end = HineniDateParser.parse(ends_at), end <= now {
            return .ENDED
        }
        return status
    }

    public func isWithinCheckInWindow(now: Date = Date()) -> Bool {
        guard effectiveStatus(now: now) == .ACTIVE,
              let start = HineniDateParser.parse(starts_at),
              let end = HineniDateParser.parse(ends_at)
        else { return false }
        let earlyWindow = start.addingTimeInterval(-3600)
        return now >= earlyWindow && now <= end
    }

    public var startsAtDate: Date? { HineniDateParser.parse(starts_at) }
    public var endsAtDate: Date? { HineniDateParser.parse(ends_at) }
}

public struct CheckinRecordRow: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let event_id: String
    public let member_id: String
    public let member_name: String?
    public let member_role: String?
    public let member_unit_name: String?
    public let checked_in_at: String
    public let method: CheckInMethod
    public let geo_verified: Bool?
    public let check_in_lat: Double?
    public let check_in_lng: Double?
    public let device_fingerprint: String?
    public let manual_reason: String?
    public let verified_by: String?

    enum CodingKeys: String, CodingKey {
        case id, event_id, member_id, member_name, member_role, member_unit_name
        case checked_in_at, method, geo_verified, check_in_lat, check_in_lng
        case device_fingerprint, manual_reason, verified_by
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        event_id = (try? c.decodeIfPresent(String.self, forKey: .event_id)) ?? ""
        member_id = (try? c.decodeIfPresent(String.self, forKey: .member_id)) ?? ""
        member_name = try c.decodeIfPresent(String.self, forKey: .member_name)
        member_role = try c.decodeIfPresent(String.self, forKey: .member_role)
        member_unit_name = try c.decodeIfPresent(String.self, forKey: .member_unit_name)
        checked_in_at = try c.decodeIfPresent(String.self, forKey: .checked_in_at) ?? ""
        let rawMethod = (try? c.decodeIfPresent(String.self, forKey: .method))?.uppercased() ?? "MANUAL"
        method = CheckInMethod(rawValue: rawMethod) ?? .MANUAL
        geo_verified = try c.decodeIfPresent(Bool.self, forKey: .geo_verified)
        check_in_lat = try c.decodeIfPresent(Double.self, forKey: .check_in_lat)
        check_in_lng = try c.decodeIfPresent(Double.self, forKey: .check_in_lng)
        device_fingerprint = try c.decodeIfPresent(String.self, forKey: .device_fingerprint)
        manual_reason = try c.decodeIfPresent(String.self, forKey: .manual_reason)
        verified_by = try c.decodeIfPresent(String.self, forKey: .verified_by)
    }

    public init(
        id: String,
        event_id: String,
        member_id: String,
        member_name: String? = nil,
        member_role: String? = nil,
        member_unit_name: String? = nil,
        checked_in_at: String,
        method: CheckInMethod,
        geo_verified: Bool? = true,
        check_in_lat: Double? = nil,
        check_in_lng: Double? = nil,
        device_fingerprint: String? = nil,
        manual_reason: String? = nil,
        verified_by: String? = nil
    ) {
        self.id = id
        self.event_id = event_id
        self.member_id = member_id
        self.member_name = member_name
        self.member_role = member_role
        self.member_unit_name = member_unit_name
        self.checked_in_at = checked_in_at
        self.method = method
        self.geo_verified = geo_verified
        self.check_in_lat = check_in_lat
        self.check_in_lng = check_in_lng
        self.device_fingerprint = device_fingerprint
        self.manual_reason = manual_reason
        self.verified_by = verified_by
    }
}

public struct MemberProfileRow: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var email: String?
    public var title: String?
    public var first_name: String?
    public var last_name: String?
    public var phone: String?
    public var picture_url: String?
    public var roles: [String]?
    public var bacenta_id: String?
    public var bacenta_name: String?
    public var governorship_id: String?
    public var governorship_name: String?
    public var council_id: String?
    public var council_name: String?
    public var stream_id: String?
    public var stream_name: String?
    public var campus_id: String?
    public var campus_name: String?
    public var oversight_id: String?
    public var oversight_name: String?
    public var denomination_id: String?
    public var denomination_name: String?
    public var scope_ids: [String: [String]]?
    public var is_active: Bool?
    public var updated_at: String?

    public init(
        id: String,
        email: String? = nil,
        title: String? = nil,
        first_name: String? = nil,
        last_name: String? = nil,
        phone: String? = nil,
        picture_url: String? = nil,
        roles: [String]? = nil,
        bacenta_id: String? = nil,
        bacenta_name: String? = nil,
        governorship_id: String? = nil,
        governorship_name: String? = nil,
        council_id: String? = nil,
        council_name: String? = nil,
        stream_id: String? = nil,
        stream_name: String? = nil,
        campus_id: String? = nil,
        campus_name: String? = nil,
        oversight_id: String? = nil,
        oversight_name: String? = nil,
        denomination_id: String? = nil,
        denomination_name: String? = nil,
        scope_ids: [String: [String]]? = nil,
        is_active: Bool? = true,
        updated_at: String? = nil
    ) {
        self.id = id
        self.email = email
        self.title = title
        self.first_name = first_name
        self.last_name = last_name
        self.phone = phone
        self.picture_url = picture_url
        self.roles = roles
        self.bacenta_id = bacenta_id
        self.bacenta_name = bacenta_name
        self.governorship_id = governorship_id
        self.governorship_name = governorship_name
        self.council_id = council_id
        self.council_name = council_name
        self.stream_id = stream_id
        self.stream_name = stream_name
        self.campus_id = campus_id
        self.campus_name = campus_name
        self.oversight_id = oversight_id
        self.oversight_name = oversight_name
        self.denomination_id = denomination_id
        self.denomination_name = denomination_name
        self.scope_ids = scope_ids
        self.is_active = is_active
        self.updated_at = updated_at
    }

    public var fullName: String {
        let parts = [title, first_name, last_name].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? (email ?? id) : parts.joined(separator: " ")
    }

    public var primaryUnitName: String {
        bacenta_name ?? governorship_name ?? council_name ?? stream_name ?? campus_name ?? oversight_name ?? denomination_name ?? ""
    }
}

public struct DashboardStats: Codable, Sendable, Equatable {
    public let attended: Int
    public let absent: Int
    public let viewer_checked_in: Bool
    public let updated_at: String

    enum CodingKeys: String, CodingKey {
        case attended, absent, viewer_checked_in, updated_at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        attended = (try? c.decodeIfPresent(Int.self, forKey: .attended)) ?? 0
        absent = (try? c.decodeIfPresent(Int.self, forKey: .absent)) ?? 0
        viewer_checked_in = (try? c.decodeIfPresent(Bool.self, forKey: .viewer_checked_in)) ?? false
        updated_at = (try? c.decodeIfPresent(String.self, forKey: .updated_at)) ?? ""
    }

    public init(attended: Int, absent: Int, viewer_checked_in: Bool, updated_at: String) {
        self.attended = attended
        self.absent = absent
        self.viewer_checked_in = viewer_checked_in
        self.updated_at = updated_at
    }
}

public struct CheckInRate: Sendable, Equatable {
    public let recent: Int
    public let windowMin: Int

    public init(recent: Int, windowMin: Int) {
        self.recent = recent
        self.windowMin = windowMin
    }
}

public struct ScopeRollupRow: Codable, Sendable, Equatable, Identifiable {
    public var id: String { church_id }
    public let church_id: String
    public let church_name: String?
    public let expected: Int
    public let attended: Int

    public var absent: Int { max(0, expected - attended) }

    public init(church_id: String, church_name: String?, expected: Int, attended: Int) {
        self.church_id = church_id
        self.church_name = church_name
        self.expected = expected
        self.attended = attended
    }
}

public struct AuditLogEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let action: String
    public let actor_id: String
    public let actor_name: String?
    public let event_id: String?
    public let target_id: String?
    public let target_name: String?
    public let created_at: String

    enum CodingKeys: String, CodingKey {
        case id, action, actor_id, actor_name, event_id, target_id, target_name, created_at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let strId = try? c.decode(String.self, forKey: .id) {
            id = strId
        } else if let intId = try? c.decode(Int64.self, forKey: .id) {
            id = String(intId)
        } else {
            id = UUID().uuidString
        }
        action = (try? c.decodeIfPresent(String.self, forKey: .action)) ?? ""
        actor_id = (try? c.decodeIfPresent(String.self, forKey: .actor_id)) ?? ""
        actor_name = try? c.decodeIfPresent(String.self, forKey: .actor_name)
        event_id = try? c.decodeIfPresent(String.self, forKey: .event_id)
        target_id = try? c.decodeIfPresent(String.self, forKey: .target_id)
        target_name = try? c.decodeIfPresent(String.self, forKey: .target_name)
        created_at = (try? c.decodeIfPresent(String.self, forKey: .created_at)) ?? ""
    }
}

public struct SpecialGroup: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let description: String?
    public let created_by: String
    public let created_at: String
    public let updated_at: String
    public let member_count: Int?
}

public struct SpecialGroupMember: Codable, Sendable, Equatable, Identifiable {
    public var id: String { member_id }
    public let group_id: String
    public let member_id: String
    public let member_name: String?
    public let added_at: String
    public var picture_url: String?
}

public struct EventScopeRef: Codable, Sendable, Equatable, Hashable {
    public let level: String
    public let id: String
    public let name: String?

    public init(level: String, id: String, name: String? = nil) {
        self.level = level
        self.id = id
        self.name = name
    }
}

public struct OpenCheckInResponse: Codable, Sendable {
    public let found: Bool
    public let event: CheckinEventRow?
    public let entry: EventEntryStateDTO?
    public let record: CheckinRecordRow?
}

public struct SubmitCheckInResult: Sendable, Equatable {
    public let ok: Bool
    public let reason: String?
    public let recordId: String?
    public let error: String?
    public let lockedUntil: String?
    public let attemptsRemaining: Int?
    public let opensAt: String?
    public let claimedByName: String?
    public let status: String?
    public let detail: String?

    public init(
        ok: Bool,
        reason: String? = nil,
        recordId: String? = nil,
        error: String? = nil,
        lockedUntil: String? = nil,
        attemptsRemaining: Int? = nil,
        opensAt: String? = nil,
        claimedByName: String? = nil,
        status: String? = nil,
        detail: String? = nil
    ) {
        self.ok = ok
        self.reason = reason
        self.recordId = recordId
        self.error = error
        self.lockedUntil = lockedUntil
        self.attemptsRemaining = attemptsRemaining
        self.opensAt = opensAt
        self.claimedByName = claimedByName
        self.status = status
        self.detail = detail
    }
}

public struct AttendanceStats: Sendable, Equatable {
    public let presentCount: Int
    public let absentCount: Int
    public let lastCheckIn: String?

    public init(presentCount: Int, absentCount: Int, lastCheckIn: String?) {
        self.presentCount = presentCount
        self.absentCount = absentCount
        self.lastCheckIn = lastCheckIn
    }
}

public struct ChurchSearchResult: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let level: ScopeLevel

    public init(id: String, name: String, level: ScopeLevel) {
        self.id = id
        self.name = name
        self.level = level
    }
}

/// Non-hierarchical ministry assignments exposed by Synago's member graph.
/// These are shown as member roles but do not create event-scope hats.
public struct GraphSpecialistRoleAssignment: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(roleCode):\(churchId)" }
    public let roleCode: String
    public let level: ScopeLevel
    public let churchId: String
    public let churchName: String

    public var displayRole: String {
        switch roleCode {
        case "arrivalsAdminGovernorship", "arrivalsAdminCouncil", "arrivalsAdminStream", "arrivalsAdminCampus":
            return "Arrivals Admin"
        case "arrivalsCounterStream": return "Arrivals Counter"
        case "arrivalsPayerCouncil": return "Arrivals Payer"
        case "tellerStream": return "Teller"
        default: return roleCode
        }
    }

    public init(roleCode: String, level: ScopeLevel, churchId: String, churchName: String) {
        self.roleCode = roleCode
        self.level = level
        self.churchId = churchId
        self.churchName = churchName
    }
}

public struct GraphMember: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var titleName: String?
    public var firstName: String?
    public var middleName: String?
    public var lastName: String?
    public var fullName: String?
    public var email: String?
    public var phoneNumber: String?
    public var whatsappNumber: String?
    public var pictureUrl: String?
    public var bacenta: ChurchNodeRef?
    public var leadsBacenta: [ChurchNodeRef]
    public var leadsGovernorship: [ChurchNodeRef]
    public var leadsCouncil: [ChurchNodeRef]
    public var leadsStream: [ChurchNodeRef]
    public var leadsCampus: [ChurchNodeRef]
    public var leadsOversight: [ChurchNodeRef]
    public var leadsDenomination: [ChurchNodeRef]
    public var isAdminForGovernorship: [ChurchNodeRef]
    public var isAdminForCouncil: [ChurchNodeRef]
    public var isAdminForStream: [ChurchNodeRef]
    public var isAdminForCampus: [ChurchNodeRef]
    public var isAdminForOversight: [ChurchNodeRef]
    public var isAdminForDenomination: [ChurchNodeRef]
    // Optional so cached GraphMember values written by older app versions still decode.
    public var specialistRoles: [GraphSpecialistRoleAssignment]?
    public var scopeChains: [ScopeChain]

    public init(
        id: String,
        titleName: String? = nil,
        firstName: String? = nil,
        middleName: String? = nil,
        lastName: String? = nil,
        fullName: String? = nil,
        email: String? = nil,
        phoneNumber: String? = nil,
        whatsappNumber: String? = nil,
        pictureUrl: String? = nil,
        bacenta: ChurchNodeRef? = nil,
        leadsBacenta: [ChurchNodeRef] = [],
        leadsGovernorship: [ChurchNodeRef] = [],
        leadsCouncil: [ChurchNodeRef] = [],
        leadsStream: [ChurchNodeRef] = [],
        leadsCampus: [ChurchNodeRef] = [],
        leadsOversight: [ChurchNodeRef] = [],
        leadsDenomination: [ChurchNodeRef] = [],
        isAdminForGovernorship: [ChurchNodeRef] = [],
        isAdminForCouncil: [ChurchNodeRef] = [],
        isAdminForStream: [ChurchNodeRef] = [],
        isAdminForCampus: [ChurchNodeRef] = [],
        isAdminForOversight: [ChurchNodeRef] = [],
        isAdminForDenomination: [ChurchNodeRef] = [],
        specialistRoles: [GraphSpecialistRoleAssignment] = [],
        scopeChains: [ScopeChain] = []
    ) {
        self.id = id
        self.titleName = titleName
        self.firstName = firstName
        self.middleName = middleName
        self.lastName = lastName
        self.fullName = fullName
        self.email = email
        self.phoneNumber = phoneNumber
        self.whatsappNumber = whatsappNumber
        self.pictureUrl = pictureUrl
        self.bacenta = bacenta
        self.leadsBacenta = leadsBacenta
        self.leadsGovernorship = leadsGovernorship
        self.leadsCouncil = leadsCouncil
        self.leadsStream = leadsStream
        self.leadsCampus = leadsCampus
        self.leadsOversight = leadsOversight
        self.leadsDenomination = leadsDenomination
        self.isAdminForGovernorship = isAdminForGovernorship
        self.isAdminForCouncil = isAdminForCouncil
        self.isAdminForStream = isAdminForStream
        self.isAdminForCampus = isAdminForCampus
        self.isAdminForOversight = isAdminForOversight
        self.isAdminForDenomination = isAdminForDenomination
        self.specialistRoles = specialistRoles
        self.scopeChains = scopeChains
    }

    public var effectiveScopeChains: [ScopeChain] {
        if !scopeChains.isEmpty { return scopeChains }
        var out: [ScopeChain] = []
        var seen = Set<String>()
        func push(_ refs: [ChurchNodeRef], _ lvl: String, _ src: String) {
            for r in refs where !r.id.isEmpty && seen.insert("\(src):\(lvl):\(r.id)").inserted {
                out.append(ScopeChain(source: src, level: lvl, path: [lvl: r]))
            }
        }
        push(leadsBacenta, "bacenta", "leader")
        push(leadsGovernorship, "governorship", "leader")
        push(isAdminForGovernorship, "governorship", "admin")
        push(leadsCouncil, "council", "leader")
        push(isAdminForCouncil, "council", "admin")
        push(leadsStream, "stream", "leader")
        push(isAdminForStream, "stream", "admin")
        push(leadsCampus, "campus", "leader")
        push(isAdminForCampus, "campus", "admin")
        push(leadsOversight, "oversight", "leader")
        push(isAdminForOversight, "oversight", "admin")
        push(leadsDenomination, "denomination", "leader")
        push(isAdminForDenomination, "denomination", "admin")
        if out.isEmpty, let bacenta, !bacenta.id.isEmpty {
            out.append(ScopeChain(source: "member", level: "bacenta", path: ["bacenta": bacenta]))
        }
        return out
    }

    public var scopeIdsByLevel: [String: [String]] {
        var sets: [String: [String]] = [:]
        for lvl in ScopeLevel.churchLevels {
            var seen = Set<String>()
            var ids: [String] = []
            for chain in effectiveScopeChains {
                if let node = chain.path[lvl.rawValue], !node.id.isEmpty, seen.insert(node.id).inserted {
                    ids.append(node.id)
                }
            }
            if !ids.isEmpty {
                sets[lvl.rawValue] = ids
            }
        }
        return sets
    }

    public var isLeaderOrAdmin: Bool {
        !leadsBacenta.isEmpty
            || !leadsGovernorship.isEmpty
            || !leadsCouncil.isEmpty
            || !leadsStream.isEmpty
            || !leadsCampus.isEmpty
            || !leadsOversight.isEmpty
            || !leadsDenomination.isEmpty
            || !isAdminForGovernorship.isEmpty
            || !isAdminForCouncil.isEmpty
            || !isAdminForStream.isEmpty
            || !isAdminForCampus.isEmpty
            || !isAdminForOversight.isEmpty
            || !isAdminForDenomination.isEmpty
    }

    public var displayName: String {
        if let full = fullName?.trimmingCharacters(in: .whitespacesAndNewlines), !full.isEmpty {
            return full
        }
        let parts = [firstName, lastName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? (email ?? id) : parts.joined(separator: " ")
    }

    /// Structural roles plus specialist codes, as stored on the Supabase member profile.
    public var derivedRoles: [String] {
        structuralRoles + (specialistRoles?.map(\.roleCode) ?? [])
    }

    /// Leader/admin roles only. Specialist codes are left out: `getLevelFromRoles` matches by
    /// substring, so e.g. "tellerStream" would otherwise raise the user's level to stream.
    public var structuralRoles: [String] {
        var roles: [String] = []
        if !leadsBacenta.isEmpty { roles.append("leaderBacenta") }
        if !leadsGovernorship.isEmpty { roles.append("leaderGovernorship") }
        if !leadsCouncil.isEmpty { roles.append("leaderCouncil") }
        if !leadsStream.isEmpty { roles.append("leaderStream") }
        if !leadsCampus.isEmpty { roles.append("leaderCampus") }
        if !leadsOversight.isEmpty { roles.append("leaderOversight") }
        if !leadsDenomination.isEmpty { roles.append("leaderDenomination") }
        if !isAdminForGovernorship.isEmpty { roles.append("adminGovernorship") }
        if !isAdminForCouncil.isEmpty { roles.append("adminCouncil") }
        if !isAdminForStream.isEmpty { roles.append("adminStream") }
        if !isAdminForCampus.isEmpty { roles.append("adminCampus") }
        if !isAdminForOversight.isEmpty { roles.append("adminOversight") }
        if !isAdminForDenomination.isEmpty { roles.append("adminDenomination") }
        return roles
    }
}

// MARK: - Date Helpers

public enum HineniDateParser {
    public static func parse(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: iso) { return d }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: iso)
    }

    public static func toISOString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }
}
