import Foundation
import HineniCore
#if canImport(Combine)
import Combine
#endif
#if canImport(CoreLocation)
import CoreLocation
#endif

enum LocationAuthState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

#if canImport(CoreLocation) && canImport(Combine)
@MainActor
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var currentPosition: LatLng?
    @Published private(set) var authState: LocationAuthState = .notDetermined
    @Published private(set) var lastError: String?
    @Published private(set) var isAcquiring: Bool = false

    private let manager = CLLocationManager()
    private var lastFixDate: Date?
    private var lastPublishedDate: Date?
    private var continuations: [CheckedContinuation<LatLng, Error>] = []
    private let cacheMaxAgeSeconds: TimeInterval = 120
    private let defaultDistanceFilter: CLLocationDistance = 15
    private var isContinuouslyUpdating = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = defaultDistanceFilter
        updateAuthState(manager.authorizationStatus)
        seedFromManagerLastLocationIfFresh()
    }

    private func seedFromManagerLastLocationIfFresh(maxAge: TimeInterval = 120) {
        guard currentPosition == nil,
              let loc = manager.location,
              loc.horizontalAccuracy >= 0,
              abs(loc.timestamp.timeIntervalSinceNow) <= maxAge
        else { return }
        currentPosition = LatLng(
            lat: loc.coordinate.latitude,
            lng: loc.coordinate.longitude,
            accuracy: loc.horizontalAccuracy
        )
        lastFixDate = loc.timestamp
        lastPublishedDate = Date()
    }

    func requestPermissionIfNeeded() {
        let status = manager.authorizationStatus
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        updateAuthState(status)
    }

    func startUpdating() {
        requestPermissionIfNeeded()
        seedFromManagerLastLocationIfFresh()
        if authState == .authorized {
            isContinuouslyUpdating = true
            manager.distanceFilter = defaultDistanceFilter
            isAcquiring = currentPosition == nil
            manager.startUpdatingLocation()
        }
    }

    func stopUpdating() {
        isContinuouslyUpdating = false
        manager.stopUpdatingLocation()
        isAcquiring = false
    }

    func getCurrentPosition(forceRefresh: Bool = false, maxAge: TimeInterval = 120) async throws -> LatLng {
        if !forceRefresh {
            if let pos = currentPosition,
               let ts = lastFixDate,
               Date().timeIntervalSince(ts) <= maxAge {
                return pos
            }
            seedFromManagerLastLocationIfFresh(maxAge: maxAge)
            if let pos = currentPosition {
                return pos
            }
        }

        requestPermissionIfNeeded()
        if authState == .denied || authState == .restricted {
            throw NSError(
                domain: "HineniLocation",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Location access is disabled. Enable Location Services in Settings to check in."]
            )
        }

        isAcquiring = true
        if isContinuouslyUpdating {
            manager.stopUpdatingLocation()
            manager.distanceFilter = kCLDistanceFilterNone
            manager.startUpdatingLocation()
        } else {
            manager.requestLocation()
        }

        let timeoutNs: UInt64 = currentPosition != nil ? 3_000_000_000 : 10_000_000_000

        return try await withCheckedThrowingContinuation { continuation in
            continuations.append(continuation)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: timeoutNs)
                guard let self else { return }
                if !self.continuations.isEmpty {
                    let pending = self.continuations
                    self.continuations.removeAll()
                    self.isAcquiring = false
                    if self.isContinuouslyUpdating {
                        self.manager.distanceFilter = self.defaultDistanceFilter
                    }
                    if let cached = self.currentPosition {
                        pending.forEach { $0.resume(returning: cached) }
                    } else if let loc = self.manager.location,
                              loc.horizontalAccuracy >= 0,
                              abs(loc.timestamp.timeIntervalSinceNow) <= 300 {
                        let fallback = LatLng(
                            lat: loc.coordinate.latitude,
                            lng: loc.coordinate.longitude,
                            accuracy: loc.horizontalAccuracy
                        )
                        self.currentPosition = fallback
                        self.lastFixDate = loc.timestamp
                        self.lastPublishedDate = Date()
                        pending.forEach { $0.resume(returning: fallback) }
                    } else {
                        let err = NSError(
                            domain: "HineniLocation",
                            code: 2,
                            userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for GPS signal. Step near a window or outdoors and retry."]
                        )
                        self.lastError = err.localizedDescription
                        pending.forEach { $0.resume(throwing: err) }
                    }
                }
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.updateAuthState(status)
            if self.authState == .authorized {
                self.isContinuouslyUpdating = true
                self.manager.distanceFilter = self.defaultDistanceFilter
                self.manager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let pos = LatLng(lat: loc.coordinate.latitude, lng: loc.coordinate.longitude, accuracy: loc.horizontalAccuracy)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let now = Date()
            let awaitingFix = !self.continuations.isEmpty
            let shouldPublish: Bool = {
                if awaitingFix {
                    return true
                }
                guard let prev = self.currentPosition, let lastPub = self.lastPublishedDate else {
                    return true
                }
                let moved = GeoMath.haversineMeters(lat1: prev.lat, lng1: prev.lng, lat2: pos.lat, lng2: pos.lng)
                return moved >= 8 || now.timeIntervalSince(lastPub) >= 8
            }()
            if shouldPublish {
                self.currentPosition = pos
                self.lastPublishedDate = now
            }
            self.lastFixDate = now
            self.lastError = nil
            self.isAcquiring = false
            if awaitingFix && self.isContinuouslyUpdating {
                self.manager.distanceFilter = self.defaultDistanceFilter
            }
            let pending = self.continuations
            self.continuations.removeAll()
            pending.forEach { $0.resume(returning: pos) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastError = message
            self.isAcquiring = false
            if self.isContinuouslyUpdating {
                self.manager.distanceFilter = self.defaultDistanceFilter
            }
            let pending = self.continuations
            self.continuations.removeAll()
            let err = NSError(domain: "HineniLocation", code: 3, userInfo: [NSLocalizedDescriptionKey: message])
            pending.forEach { $0.resume(throwing: err) }
        }
    }

    private func updateAuthState(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            authState = .authorized
        case .denied:
            authState = .denied
        case .restricted:
            authState = .restricted
        default:
            authState = .notDetermined
        }
    }
}
#elseif canImport(Combine)
@MainActor
final class LocationService: ObservableObject {
    @Published private(set) var currentPosition: LatLng?
    @Published private(set) var authState: LocationAuthState = .notDetermined
    @Published private(set) var lastError: String?
    @Published private(set) var isAcquiring: Bool = false

    func requestPermissionIfNeeded() {}
    func startUpdating() {}
    func stopUpdating() {}
    func getCurrentPosition(forceRefresh: Bool = false, maxAge: TimeInterval = 120) async throws -> LatLng {
        throw NSError(domain: "HineniLocation", code: 0, userInfo: [NSLocalizedDescriptionKey: "Location unavailable"])
    }
}
#endif
