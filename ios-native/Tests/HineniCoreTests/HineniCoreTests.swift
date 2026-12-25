import XCTest
@testable import HineniCore

final class HineniCoreTests: XCTestCase {
    private let testSecretHex = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"

    // MARK: - Crypto Parity Tests (Cross-checked with Node src/utils/checkinsCrypto.ts)

    func testPureSHA256MatchesRFCVector() {
        XCTAssertEqual(
            PureCrypto.sha256Hex("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testQrTokenMatchesNodeVector() {
        let token = CheckinsCrypto.generateQrToken(secretHex: testSecretHex, eventId: "evt-1234", bucket: 29_000_000)
        XCTAssertEqual(
            token,
            "evt-1234:29000000:0e427ddad24af811c1c2eb1b5d5ae7261507023c8122fdbc57f98ac44906ab48"
        )
    }

    func testVerifyQrTokenAcceptsCurrentAndPreviousBucketOnly() {
        let nowMs = Double(29_000_000) * 60_000.0 + 10_000.0
        let currentToken = CheckinsCrypto.generateQrToken(secretHex: testSecretHex, eventId: "evt-1234", bucket: 29_000_000)!
        let prevToken = CheckinsCrypto.generateQrToken(secretHex: testSecretHex, eventId: "evt-1234", bucket: 28_999_999)!
        let staleToken = CheckinsCrypto.generateQrToken(secretHex: testSecretHex, eventId: "evt-1234", bucket: 28_999_998)!

        XCTAssertTrue(CheckinsCrypto.verifyQrToken(currentToken, secretHex: testSecretHex, eventId: "evt-1234", timestampMs: nowMs))
        XCTAssertTrue(CheckinsCrypto.verifyQrToken(prevToken, secretHex: testSecretHex, eventId: "evt-1234", timestampMs: nowMs))
        XCTAssertFalse(CheckinsCrypto.verifyQrToken(staleToken, secretHex: testSecretHex, eventId: "evt-1234", timestampMs: nowMs))
        XCTAssertFalse(CheckinsCrypto.verifyQrToken(currentToken, secretHex: testSecretHex, eventId: "other-evt", timestampMs: nowMs))
        XCTAssertFalse(CheckinsCrypto.verifyQrToken(currentToken + "0", secretHex: testSecretHex, eventId: "evt-1234", timestampMs: nowMs))
    }

    func testRotatingPinMatchesNodeVector() {
        let pin = CheckinsCrypto.generateRotatingPin(secretHex: testSecretHex, eventId: "evt-1234", bucket: 116_000_000)
        XCTAssertEqual(pin, "123687")
    }

    // MARK: - GeoMath Tests

    func testCircleGeofence() {
        let center = LatLng(lat: 5.6037, lng: -0.1870)
        XCTAssertTrue(GeoMath.pointInCircle(center, centerLat: 5.6037, centerLng: -0.1870, radiusM: 50))
        // ~111m north
        let outside = LatLng(lat: 5.6047, lng: -0.1870)
        XCTAssertFalse(GeoMath.pointInCircle(outside, centerLat: 5.6037, centerLng: -0.1870, radiusM: 50))
        XCTAssertTrue(GeoMath.pointInCircle(outside, centerLat: 5.6037, centerLng: -0.1870, radiusM: 150))
    }

    func testPolygonGeofence() {
        let square: [[Double]] = [
            [5.600, -0.190],
            [5.600, -0.180],
            [5.610, -0.180],
            [5.610, -0.190],
        ]
        XCTAssertTrue(GeoMath.pointInPolygon(LatLng(lat: 5.605, lng: -0.185), vertices: square))
        XCTAssertFalse(GeoMath.pointInPolygon(LatLng(lat: 5.615, lng: -0.185), vertices: square))
        XCTAssertFalse(GeoMath.pointInPolygon(LatLng(lat: 5.605, lng: -0.185), vertices: [[5.6, -0.19], [5.6, -0.18]]))
    }

    // MARK: - JWT & RoleScopes Tests

    func testJWTDecodeAndEnrichUser() {
        let payloadJSON = """
        {"userId":"u1","email":"leader@flc.org","firstName":"John","lastName":"Doe","roles":["leaderBacenta","adminStream"],"exp":4102444800}
        """
        let b64 = Data(payloadJSON.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let fakeToken = "header.\(b64).sig"

        XCTAssertFalse(JWTDecoder.isTokenExpired(fakeToken))
        XCTAssertTrue(JWTDecoder.hasLeaderOrAdminRole(["leaderBacenta"]))
        XCTAssertFalse(JWTDecoder.hasLeaderOrAdminRole(["arrivalsCounter"]))

        let user = JWTDecoder.enrichUser(fromToken: fakeToken)
        XCTAssertNotNil(user)
        XCTAssertEqual(user?.userId, "u1")
        XCTAssertEqual(user?.level, .stream)
        XCTAssertTrue(user?.isAdmin == true)
        XCTAssertTrue(user?.isSuperAdmin == false)
    }

    func testRoleScopesOrderingLowestFirstAndLeaderBeforeAdmin() {
        let user = AppUser(
            userId: "u1",
            roles: ["leaderBacenta", "leaderCouncil", "adminCouncil", "adminStream"],
            isAdmin: true,
            churchScopes: ChurchScopes(
                isAdminForStreamOf: ChurchNodeRef(id: "s1", name: "Colossians"),
                leadsCouncilOf: ChurchNodeRef(id: "c1", name: "Zion"),
                leadsBacentaOf: ChurchNodeRef(id: "b1", name: "Grace")
            ),
            isAdminForCouncil: [ChurchNodeRef(id: "c1", name: "Zion")]
        )
        let scopes = RoleScopes.getUserRoleScopes(user)
        XCTAssertEqual(scopes.map(\.key), [
            "leader:bacenta:b1",
            "leader:council:c1",
            "admin:council:c1",
            "admin:stream:s1",
        ])
        XCTAssertEqual(RoleScopes.defaultRoleScope(user)?.key, "leader:bacenta:b1")
        XCTAssertTrue(RoleScopes.isMultiRole(scopes))
    }

    // MARK: - EventCaps & Routing Tests

    func testEventCapsAndRouting() {
        let bacentaHat = RoleScope(source: .leader, level: .bacenta, churchId: "b1", name: "Grace")
        let adminHat = RoleScope(source: .admin, level: .stream, churchId: "s1", name: "Colossians")

        let descendantCaps = EventCaps.capsFor(
            hat: bacentaHat,
            eventScopeLevel: "stream",
            eventScopeChurchId: "s1",
            relation: .descendant,
            eligibleForCheckin: true
        )
        XCTAssertTrue(descendantCaps.canCheckIn)
        XCTAssertFalse(descendantCaps.canManage)
        XCTAssertFalse(descendantCaps.canViewFullEvent)
        XCTAssertEqual(
            EventCaps.routeForCaps(caps: descendantCaps, eventStatus: "ACTIVE", checkinOpen: true, alreadyCheckedIn: false),
            .checkin
        )
        XCTAssertEqual(
            EventCaps.routeForCaps(caps: descendantCaps, eventStatus: "ACTIVE", checkinOpen: true, alreadyCheckedIn: true),
            .dashboard
        )

        let unverifiedAncestorCaps = EventCaps.capsFor(
            hat: adminHat,
            eventScopeLevel: "council",
            eventScopeChurchId: "c1",
            relation: .ancestor,
            relationVerified: false,
            eligibleForCheckin: false
        )
        XCTAssertTrue(unverifiedAncestorCaps.canView)
        XCTAssertFalse(unverifiedAncestorCaps.canManage)

        let superViewerCaps = EventCaps.capsFor(
            hat: nil,
            eventScopeLevel: "stream",
            eventScopeChurchId: "s1",
            relation: .unrelated,
            eligibleForCheckin: true,
            isSuperViewer: true
        )
        XCTAssertTrue(superViewerCaps.canView)
        XCTAssertFalse(superViewerCaps.canManage)
        XCTAssertFalse(superViewerCaps.canCheckIn)
    }

    func testPicksTheBestRoleForAnEvent() {
        let user = AppUser(userId: "u1")
        func role(
            _ source: RoleScopeSource, _ level: ScopeLevel, _ id: String, _ relation: ScopeRelation,
            inside: Bool = false, verified: Bool = true, eventLevel: String = "stream"
        ) -> EventRole {
            EventRole(
                hat: RoleScope(source: source, level: level, churchId: id, name: id),
                entry: EventEntryState(
                    found: true, eventStatus: "ACTIVE", scopeLevel: eventLevel, scopeChurchId: "s1",
                    scopeChurchName: nil, checkinOpen: true, eligibleForCheckin: true, alreadyCheckedIn: false,
                    scopeRelation: relation, scopeRelationVerified: verified
                ),
                inside: inside
            )
        }
        func pick(_ options: [EventRole]) -> String? {
            EventCaps.pickEventRole(user: user, options: options, focusedKey: options.first?.hat?.key)?.hat?.key
        }
        let bacenta = role(.leader, .bacenta, "b1", .descendant, inside: true)

        XCTAssertEqual(
            pick([bacenta, role(.leader, .stream, "s1", .exact), role(.admin, .stream, "s1", .exact)]),
            "admin:stream:s1"
        )
        XCTAssertEqual(pick([bacenta, role(.admin, .campus, "x1", .unrelated)]), "leader:bacenta:b1")
        XCTAssertEqual(pick([bacenta, role(.admin, .council, "c9", .descendant)]), "leader:bacenta:b1")
        XCTAssertEqual(pick([bacenta, role(.leader, .council, "c1", .descendant, inside: true)]), "leader:council:c1")
        XCTAssertEqual(
            pick([role(.leader, .stream, "s1", .exact), role(.leader, .oversight, "o1", .ancestor, verified: false)]),
            "leader:stream:s1"
        )
        XCTAssertEqual(
            pick([
                role(.leader, .bacenta, "b1", .exact, eventLevel: "special_group"),
                role(.admin, .stream, "s1", .exact, eventLevel: "special_group"),
            ]),
            "leader:bacenta:b1"
        )
        XCTAssertNil(pick([]))
    }

    // MARK: - CSVExporter Tests

    func testCSVExporterEscapesCommasAndQuotes() {
        let rec = CheckinRecordRow(
            id: "r1",
            event_id: "e1",
            member_id: "m1",
            member_name: "Doe, \"John\"",
            member_role: "leaderBacenta",
            member_unit_name: "Grace",
            checked_in_at: "2026-12-18T10:00:00Z",
            method: .QR
        )
        let absent = MemberProfileRow(
            id: "m2",
            first_name: "Jane",
            last_name: "Smith",
            roles: ["leaderBacenta"],
            bacenta_name: "Hope"
        )
        let csv = CSVExporter.buildEventCSV(
            records: [rec],
            scopeProfiles: [absent],
            absenceNotes: ["m2": "Travelling, excused"],
            riskyMemberIds: ["m1"]
        )
        XCTAssertTrue(csv.contains("\"Doe, \"\"John\"\"\""))
        XCTAssertTrue(csv.contains("Present,QR,2026-12-18T10:00:00Z,,,Yes"))
        XCTAssertTrue(csv.contains("Jane Smith,leaderBacenta,Hope,Absent,,,,\"Travelling, excused\",No"))
    }

    // MARK: - Resilient Production JSON Decoding & Parity Rules

    func testResilientEventRowDecodingIgnoresLegacyMethodsAndNullRoles() throws {
        let json = """
        {
          "id": "evt-999",
          "name": "Morning Prayer",
          "status": "active",
          "scope_level": "council",
          "scope_church_id": "c-1",
          "scope_church_name": "Zion",
          "starts_at": "2026-12-18T08:00:00.000Z",
          "ends_at": "2026-12-18T10:00:00Z",
          "allowed_check_in_methods": ["QR", "FACE", "pin"],
          "allowed_roles": null,
          "geofence_type": "CIRCLE",
          "geofence_center_lat": 5.6037,
          "geofence_center_lng": -0.1870,
          "geofence_radius_m": 100
        }
        """
        let decoded = try JSONDecoder().decode(CheckinEventRow.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.status, .ACTIVE)
        XCTAssertEqual(decoded.allowed_check_in_methods, [.QR, .PIN])
        XCTAssertEqual(decoded.allowed_roles, [])
        XCTAssertEqual(decoded.geofence_type, .circle)
        XCTAssertNotNil(decoded.startsAtDate)
        XCTAssertNotNil(decoded.endsAtDate)
    }

    func testResilientCheckinRecordAndAuditLogDecoding() throws {
        let recordJSON = """
        {"id":"rec-1","event_id":"evt-1","member_id":"m-1","checked_in_at":"2026-12-18T09:00:00Z","method":"FACE"}
        """
        let record = try JSONDecoder().decode(CheckinRecordRow.self, from: Data(recordJSON.utf8))
        XCTAssertEqual(record.method, .MANUAL)

        let auditJSON = """
        {"id":42,"action":"event.pause","actor_id":"u-1"}
        """
        let audit = try JSONDecoder().decode(AuditLogEntry.self, from: Data(auditJSON.utf8))
        XCTAssertEqual(audit.id, "42")
        XCTAssertEqual(audit.created_at, "")
    }

    func testCanCreateMeetingsAndAdminSelfCheckInCap() {
        let bacentaLeader = AppUser(userId: "u1", roles: ["leaderBacenta"])
        let councilLeader = AppUser(userId: "u2", roles: ["leaderCouncil"])
        let streamAdmin = AppUser(userId: "u3", roles: ["adminStream"], isAdmin: true)
        let superViewer = AppUser(userId: "u4", roles: ["adminStream"], isAdmin: true, isSuperViewer: true)

        XCTAssertFalse(RoleScopes.canCreateMeetings(nil))
        XCTAssertFalse(RoleScopes.canCreateMeetings(bacentaLeader))
        XCTAssertTrue(RoleScopes.canCreateMeetings(councilLeader))
        XCTAssertTrue(RoleScopes.canCreateMeetings(streamAdmin))
        XCTAssertFalse(RoleScopes.canCreateMeetings(superViewer))

        let hat = RoleScope(source: .admin, level: .stream, churchId: "s1", name: "Colossians")
        let adminCreatorCaps = EventCaps.capsFor(
            hat: hat,
            eventScopeLevel: "stream",
            eventScopeChurchId: "s1",
            relation: .exact,
            eligibleForCheckin: true
        )
        XCTAssertTrue(adminCreatorCaps.canManage)
        XCTAssertTrue(adminCreatorCaps.canCheckIn)
    }

    func testOpenCheckInResponseDecodesRecordWithoutEventId() throws {
        let json = """
        {
          "found": true,
          "event": {
            "id": "evt-100",
            "name": "Sunday Service",
            "status": "ACTIVE",
            "scope_level": "campus",
            "scope_church_id": "camp-1",
            "starts_at": "2026-12-18T10:00:00Z",
            "ends_at": "2026-12-18T12:00:00Z",
            "allowed_check_in_methods": ["QR", "PIN"],
            "allowed_roles": ["leaderCampus"],
            "geofence_type": "circle"
          },
          "entry": {
            "event_status": "ACTIVE",
            "scope_level": "campus",
            "scope_church_id": "camp-1",
            "eligible_for_checkin": true,
            "already_checked_in": true,
            "scope_relation": "exact",
            "scope_relation_verified": true
          },
          "record": {
            "id": "rec-99",
            "member_id": "m-1",
            "method": "PIN",
            "checked_in_at": "2026-12-18T10:15:00Z",
            "is_late": false
          }
        }
        """
        let decoded = try JSONDecoder().decode(OpenCheckInResponse.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.found)
        XCTAssertNotNil(decoded.record)
        XCTAssertEqual(decoded.record?.id, "rec-99")
        XCTAssertEqual(decoded.record?.event_id, "")
        XCTAssertEqual(decoded.record?.method, .PIN)
        XCTAssertEqual(decoded.entry?.already_checked_in, true)
    }

    // MARK: - PresetVenues Parity Tests

    func testBuiltInPresetVenuesMatchWebAndSortFavoritesFirst() {
        XCTAssertEqual(
            PresetVenues.builtIn.map(\.id),
            ["flc-accra", "the-qodesh", "anagkazo-great-hall", "anagkazo-congress-hall"]
        )
        for venue in PresetVenues.builtIn {
            XCTAssertTrue(venue.isPolygon)
            let c = venue.centroid
            XCTAssertGreaterThan(c.lat, 5.4)
            XCTAssertLessThan(c.lat, 6.1)
            XCTAssertGreaterThan(c.lng, -0.4)
            XCTAssertLessThan(c.lng, 0.0)
            if case .polygon(let verts) = venue.geofenceInput {
                XCTAssertGreaterThanOrEqual(verts.count, 3)
            } else {
                XCTFail("Expected polygon geofence for built-in venue \(venue.id)")
            }
        }

        let custom = SavedVenue(
            id: "custom-1",
            name: "Custom Hall",
            shape: .circle(lat: 5.61, lng: -0.18, defaultRadiusM: 75),
            isCustom: true
        )
        let sorted = PresetVenues.sorted(custom: [custom], favoriteIds: ["anagkazo-great-hall", "custom-1"])
        XCTAssertEqual(sorted.prefix(2).map(\.id), ["anagkazo-great-hall", "custom-1"])
    }

    func testAppUserMergingGraphMemberHydratesAllMultiHierarchyRoles() {
        let jwtUser = AppUser(
            userId: "auth-1",
            email: "leader@flc.org",
            roles: ["leaderBacenta"],
            level: .bacenta,
            churchScopes: ChurchScopes(leadsBacentaOf: ChurchNodeRef(id: "b-1", name: "Grace"))
        )
        let neo4jMember = GraphMember(
            id: "member-42",
            firstName: "Samuel",
            lastName: "Aduteye",
            email: "leader@flc.org",
            leadsBacenta: [ChurchNodeRef(id: "b-1", name: "Grace"), ChurchNodeRef(id: "b-2", name: "Faith")],
            leadsGovernorship: [ChurchNodeRef(id: "g-1", name: "Zion")],
            isAdminForStream: [ChurchNodeRef(id: "s-1", name: "Colossians")],
            isAdminForDenomination: [ChurchNodeRef(id: "d-1", name: "FLC Global")]
        )
        let hydrated = jwtUser.mergingGraphMember(neo4jMember)
        XCTAssertEqual(hydrated.graphMemberId, "member-42")
        XCTAssertTrue(hydrated.isAdmin)
        XCTAssertTrue(hydrated.isSuperAdmin)
        XCTAssertTrue(RoleScopes.canCreateMeetings(hydrated))
        let hats = RoleScopes.getUserRoleScopes(hydrated)
        XCTAssertEqual(hats.count, 5)
        XCTAssertTrue(hats.contains(where: { $0.churchId == "b-2" && $0.level == .bacenta }))
        XCTAssertTrue(hats.contains(where: { $0.churchId == "g-1" && $0.level == .governorship && $0.source == .leader }))
        XCTAssertTrue(hats.contains(where: { $0.churchId == "s-1" && $0.level == .stream && $0.source == .admin }))
        XCTAssertTrue(hats.contains(where: { $0.churchId == "d-1" && $0.level == .denomination && $0.source == .admin }))
    }

    // MARK: - Place search, biometric check-in, error text

    func testReadsCoordinatesAndMapLinks() {
        let pin = PlaceSearch.parseCoordinates("5.6037, -0.1870")
        XCTAssertEqual(pin?.lat, 5.6037)
        XCTAssertEqual(pin?.lng, -0.187)
        let link = PlaceSearch.parseCoordinates("https://www.google.com/maps/place/X/@5.60,-0.20,17z/data=!3m1!3d5.6223!4d-0.1734")
        XCTAssertEqual(link?.lat, 5.6223)
        for name in ["Accra Mall", "37 Military Hospital", "95.0, 10.0", "https://maps.app.goo.gl/abc"] {
            XCTAssertNil(PlaceSearch.parseCoordinates(name), name)
        }
    }

    func testParsesPhotonAndDropsDuplicates() throws {
        func feature(_ lng: String) -> String {
            """
            {"properties":{"name":"Accra Mall","district":"East Legon","city":"Accra","country":"Ghana"},"geometry":{"coordinates":[\(lng),5.6223]}}
            """
        }
        let body = "{\"features\":[\(feature("-0.1734")),\(feature("-0.1735"))]}"
        XCTAssertEqual(
            try PlaceSearch.parsePhoton(Data(body.utf8)),
            [Place(name: "Accra Mall", address: "East Legon, Accra, Ghana", lat: 5.6223, lng: -0.1734)]
        )
    }

    func testReadsOnlyWhatTheCameraPageSends() {
        func body(_ sizes: [Int]) -> String {
            let templates = sizes.map { "[" + Array(repeating: "0.5", count: $0).joined(separator: ",") + "]" }
            return "{\"templates\":[\(templates.joined(separator: ","))]}"
        }
        XCTAssertEqual(FaceScan(json: body([128, 128, 128]))?.templates.count, 3)
        for bad in [body([]), body([127]), "nonsense"] { XCTAssertNil(FaceScan(json: bad)) }
    }

    func testErrorsNeverNameTheServer() {
        let error = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "failed https://abc.supabase.co/rest"])
        XCTAssertFalse(error.userMessage.contains("supabase"))
        let database = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "new row for relation \"checkin_events\" violates check constraint \"x\""])
        XCTAssertEqual(database.userMessage, "Something went wrong. Please try again.")
        let readable = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "Only an admin can edit this event"])
        XCTAssertEqual(readable.userMessage, "Only an admin can edit this event")
    }

    func testPhoneLockRefusals() {
        XCTAssertEqual(PhoneLock.message(for: "phone_of_other", owner: "Ama Owusu"), "This phone is locked to Ama Owusu. Check in on your own phone, or ask an admin to release it.")
        XCTAssertEqual(PhoneLock.message(for: "phone_of_other"), PhoneLock.message(for: "phone_of_other", owner: ""))
        XCTAssertNil(PhoneLock.message(for: "wrong_pin"))
        XCTAssertTrue(PhoneLock.isFinal("phone_not_yours"))
        XCTAssertFalse(PhoneLock.isFinal("wrong_pin"))
        XCTAssertFalse(PhoneLock.isFinal(nil))
    }
}
