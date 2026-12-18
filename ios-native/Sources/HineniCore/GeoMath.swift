import Foundation

public struct LatLng: Sendable, Equatable, Codable {
    public let lat: Double
    public let lng: Double
    public let accuracy: Double?

    public init(lat: Double, lng: Double, accuracy: Double? = nil) {
        self.lat = lat
        self.lng = lng
        self.accuracy = accuracy
    }
}

/// Geofence math matching `src/utils/geo.ts`.
public enum GeoMath {
    private static let earthRadiusMeters = 6_371_000.0

    public static func haversineMeters(lat1: Double, lng1: Double, lat2: Double, lng2: Double) -> Double {
        let toRad: (Double) -> Double = { ($0 * .pi) / 180.0 }
        let dLat = toRad(lat2 - lat1)
        let dLng = toRad(lng2 - lng1)
        let a = pow(sin(dLat / 2.0), 2)
            + cos(toRad(lat1)) * cos(toRad(lat2)) * pow(sin(dLng / 2.0), 2)
        return earthRadiusMeters * 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
    }

    public static func pointInCircle(_ point: LatLng, centerLat: Double, centerLng: Double, radiusM: Double) -> Bool {
        haversineMeters(lat1: point.lat, lng1: point.lng, lat2: centerLat, lng2: centerLng) <= radiusM
    }

    /// Polygon vertices are `[[lat, lng], ...]` — matching Supabase jsonb storage.
    public static func pointInPolygon(_ point: LatLng, vertices: [[Double]]?) -> Bool {
        guard let vertices, vertices.count >= 3 else { return false }
        var inside = false
        var j = vertices.count - 1
        for i in 0..<vertices.count {
            guard vertices[i].count >= 2, vertices[j].count >= 2 else {
                j = i
                continue
            }
            let yi = vertices[i][0]
            let xi = vertices[i][1]
            let yj = vertices[j][0]
            let xj = vertices[j][1]
            let denom = (yj - yi) == 0 ? 1e-12 : (yj - yi)
            let intersect = (yi > point.lat) != (yj > point.lat)
                && point.lng < ((xj - xi) * (point.lat - yi)) / denom + xi
            if intersect {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    public static func pointInGeofence(_ point: LatLng, event: CheckinEventRow) -> Bool {
        switch event.geofence_type {
        case .circle:
            guard let lat = event.geofence_center_lat,
                  let lng = event.geofence_center_lng,
                  let radius = event.geofence_radius_m
            else { return false }
            return pointInCircle(point, centerLat: lat, centerLng: lng, radiusM: radius)
        case .polygon:
            return pointInPolygon(point, vertices: event.geofence_polygon)
        }
    }

    public static func distanceToEventMeters(_ point: LatLng, event: CheckinEventRow) -> Double? {
        if let lat = event.geofence_center_lat, let lng = event.geofence_center_lng {
            return haversineMeters(lat1: point.lat, lng1: point.lng, lat2: lat, lng2: lng)
        }
        guard let poly = event.geofence_polygon, !poly.isEmpty else { return nil }
        let valid = poly.filter { $0.count >= 2 }
        guard !valid.isEmpty else { return nil }
        let avgLat = valid.map { $0[0] }.reduce(0, +) / Double(valid.count)
        let avgLng = valid.map { $0[1] }.reduce(0, +) / Double(valid.count)
        return haversineMeters(lat1: point.lat, lng1: point.lng, lat2: avgLat, lng2: avgLng)
    }
}
