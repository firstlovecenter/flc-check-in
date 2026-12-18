import Foundation
import HineniCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
enum SelfTestRunner {
    private static var hasRun = false

    static func runIfRequested() async {
        let args = CommandLine.arguments
        guard args.contains("--self-test"), !hasRun else { return }
        hasRun = true

        var passed = 0
        var failed = 0

        func record(_ name: String, ok: Bool, detail: String) {
            if ok {
                passed += 1
                NSLog("[HINENI_SELFTEST] PASS %@: %@", name, detail)
            } else {
                failed += 1
                NSLog("[HINENI_SELFTEST] FAIL %@: %@", name, detail)
            }
        }

        // 1. Configuration check (never logs publishable key value)
        let cfgOK = !AppConfig.apiOrigin.isEmpty && !AppConfig.supabaseURL.isEmpty && AppConfig.isSupabaseConfigured && AppConfig.useSupabaseTokenExchange
        record(
            "config",
            ok: cfgOK,
            detail: "apiOrigin=\(AppConfig.apiOrigin) supabaseConfigured=\(AppConfig.isSupabaseConfigured) tokenExchange=\(AppConfig.useSupabaseTokenExchange)"
        )

        // 2. Keychain round-trip check
        let scratchKey = "flc.selftest.probe"
        let scratchVal = UUID().uuidString
        KeychainStore.set(scratchVal, for: scratchKey)
        let readBack = KeychainStore.get(scratchKey)
        KeychainStore.delete(scratchKey)
        let afterDelete = KeychainStore.get(scratchKey)
        record(
            "keychain",
            ok: readBack == scratchVal && afterDelete == nil,
            detail: "roundTrip=\(readBack == scratchVal) cleanup=\(afterDelete == nil)"
        )

        // 3. Crypto determinism check
        let secret = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"
        let qr = CheckinsCrypto.generateQrToken(secretHex: secret, eventId: "evt-1234", bucket: 29_000_000)
        let pin = CheckinsCrypto.generateRotatingPin(secretHex: secret, eventId: "evt-1234", bucket: 116_000_000)
        let qrOK = qr == "evt-1234:29000000:0e427ddad24af811c1c2eb1b5d5ae7261507023c8122fdbc57f98ac44906ab48"
        let pinOK = pin == "123687"
        record("crypto", ok: qrOK && pinOK, detail: "qr=\(qrOK) pin=\(pinOK)")

        // 4. GeoMath check
        let inside = GeoMath.pointInCircle(LatLng(lat: 5.6037, lng: -0.1870), centerLat: 5.6037, centerLng: -0.1870, radiusM: 50)
        let outside = !GeoMath.pointInCircle(LatLng(lat: 5.6047, lng: -0.1870), centerLat: 5.6037, centerLng: -0.1870, radiusM: 50)
        record("geomath", ok: inside && outside, detail: "inside=\(inside) outside=\(outside)")

        // 5. Production Supabase public events fetch + decoding check
        do {
            let publicEvents = try await SupabaseClient.shared.listActiveEvents(user: nil)
            record("supabase_public_events", ok: true, detail: "decoded \(publicEvents.count) active public event(s)")
        } catch {
            record("supabase_public_events", ok: false, detail: error.localizedDescription)
        }

        // 6. Production auth endpoint reachability
        if let url = URL(string: "\(AppConfig.authApiBase)/refresh-token") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 10
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("{}".utf8)
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                record("auth_endpoint_reachable", ok: (200..<500).contains(code), detail: "HTTP \(code)")
            } catch {
                record("auth_endpoint_reachable", ok: false, detail: error.localizedDescription)
            }
        } else {
            record("auth_endpoint_reachable", ok: false, detail: "Invalid URL")
        }

        // 7. Production GraphQL endpoint reachability
        if let url = URL(string: AppConfig.graphqlURL) {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 10
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("{\"query\":\"{ __typename }\"}".utf8)
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                record("graphql_reachable", ok: (200..<500).contains(code), detail: "HTTP \(code)")
            } catch {
                record("graphql_reachable", ok: false, detail: error.localizedDescription)
            }
        } else {
            record("graphql_reachable", ok: false, detail: "Invalid URL")
        }

        // 8. Optional authenticated flow via launch arguments
        if let emailIdx = args.firstIndex(of: "--test-email"), emailIdx + 1 < args.count,
           let pwIdx = args.firstIndex(of: "--test-password"), pwIdx + 1 < args.count {
            let email = args[emailIdx + 1]
            let password = args[pwIdx + 1]
            do {
                let user = try await AuthService.shared.login(email: email, password: password)
                let eligible = try await AuthService.shared.verifyLoginEligibility(user: user)
                let events = try await SupabaseClient.shared.listAllEvents(user: user, limit: 20)
                if let first = events.first {
                    let entry = try await SupabaseClient.shared.getEventEntryState(
                        eventId: first.id,
                        memberIds: EventCaps.candidateMemberIds(user: user),
                        email: user.email,
                        hatLevel: nil,
                        hatId: nil
                    )
                    let stats = try await SupabaseClient.shared.getEventDashboardStats(
                        eventId: first.id,
                        allowedRoles: first.scope_level == "special_group" ? nil : first.allowed_roles,
                        notStarted: false,
                        viewerMemberIds: EventCaps.candidateMemberIds(user: user)
                    )
                    record(
                        "auth_e2e_flow",
                        ok: eligible,
                        detail: "eligible=\(eligible) events=\(events.count) firstFound=\(entry.found) attended=\(stats.attended)"
                    )
                } else {
                    record("auth_e2e_flow", ok: eligible, detail: "eligible=\(eligible) events=0")
                }
                AuthService.shared.logout()
            } catch {
                AuthService.shared.logout()
                record("auth_e2e_flow", ok: false, detail: error.localizedDescription)
            }
        }

        NSLog("[HINENI_SELFTEST] SUMMARY passed=%d failed=%d", passed, failed)
    }
}
