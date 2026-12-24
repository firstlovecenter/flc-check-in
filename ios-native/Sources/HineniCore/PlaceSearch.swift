import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Place: Sendable, Equatable {
    public let name: String
    public let address: String
    public let lat: Double
    public let lng: Double
    /// Typed or pasted coordinates, which have no real name.
    public let isPin: Bool

    public init(name: String, address: String, lat: Double, lng: Double, isPin: Bool = false) {
        self.name = name
        self.address = address
        self.lat = lat
        self.lng = lng
        self.isPin = isPin
    }
}

/// Venue lookup on OpenStreetMap data. Photon handles typing and typos and ranks by distance, so it
/// is safe to call as the user types; Nominatim, which forbids that, is only the fallback.
public enum PlaceSearch {
    public static let minimumQuery = 3
    private static let limit = 8

    /// Places matching the query, nearest to the given point first. Throws when no service answered.
    public static func search(_ query: String, nearLat: Double, nearLng: Double) async throws -> [Place] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        if let pin = parseCoordinates(q) { return [pin] }

        let inGhana = (4.5...11.2).contains(nearLat) && (-3.3...1.3).contains(nearLng)
        var attempts: [(URL?, (Data) throws -> [Place])] = [
            (photonURL(q, nearLat, nearLng, ghanaOnly: false), parsePhoton),
            (nominatimURL(q), parseNominatim),
        ]
        if inGhana { attempts.insert((photonURL(q, nearLat, nearLng, ghanaOnly: true), parsePhoton), at: 0) }

        var answered = false
        for (url, parse) in attempts {
            guard let url else { continue }
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 10
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                let places = try parse(data)
                if !places.isEmpty { return places }
                answered = true
            } catch {
                try Task.checkCancellation()
            }
        }
        guard answered else { throw URLError(.cannotConnectToHost) }
        return []
    }

    private static func photonURL(_ q: String, _ lat: Double, _ lng: Double, ghanaOnly: Bool) -> URL? {
        var parts = URLComponents(string: "https://photon.komoot.io/api/")
        parts?.queryItems = [
            URLQueryItem(name: "q", value: q),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "lang", value: "en"),
            // Two decimals (about 1 km) is enough to rank by distance.
            URLQueryItem(name: "lat", value: fixed(lat, 2)),
            URLQueryItem(name: "lon", value: fixed(lng, 2)),
        ] + (ghanaOnly ? [URLQueryItem(name: "bbox", value: "-3.3,4.5,1.3,11.2")] : [])
        return parts?.url
    }

    private static func nominatimURL(_ q: String) -> URL? {
        var parts = URLComponents(string: "https://nominatim.openstreetmap.org/search")
        parts?.queryItems = [
            URLQueryItem(name: "q", value: q),
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "accept-language", value: "en"),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        return parts?.url
    }

    private static func fixed(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static let pair = #"^\(?\s*(-?\d{1,2}(?:\.\d+)?)°?\s*[,\s]\s*(-?\d{1,3}(?:\.\d+)?)°?\s*\)?$"#
    private static let links = [
        #"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)"#,
        #"(?i)[?&](?:q|query|ll|daddr|destination)=(?:loc:)?(-?\d+\.\d+)(?:,|%2C)\+?(-?\d+\.\d+)"#,
        #"@(-?\d+\.\d+),(-?\d+\.\d+)"#,
    ]

    /// "5.6037, -0.1870", or a full Google/Apple Maps link that carries coordinates.
    public static func parseCoordinates(_ text: String) -> Place? {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in q.lowercased().hasPrefix("http") ? links : [pair] {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)),
                  let latRange = Range(match.range(at: 1), in: q), let lngRange = Range(match.range(at: 2), in: q),
                  let lat = Double(q[latRange]), let lng = Double(q[lngRange]),
                  abs(lat) <= 90, abs(lng) <= 180
            else { continue }
            return Place(name: "Pinned location", address: "\(fixed(lat, 6)), \(fixed(lng, 6))", lat: lat, lng: lng, isPin: true)
        }
        return nil
    }

    public static func parsePhoton(_ data: Data) throws -> [Place] {
        struct Reply: Decodable {
            struct Feature: Decodable {
                struct Properties: Decodable {
                    var name, housenumber, street, district, city, state, country: String?
                }
                struct Geometry: Decodable { let coordinates: [Double] }
                let properties: Properties
                let geometry: Geometry
            }
            let features: [Feature]
        }
        return withoutDuplicates(try JSONDecoder().decode(Reply.self, from: data).features.compactMap { feature in
            let p = feature.properties
            guard feature.geometry.coordinates.count >= 2 else { return nil }
            let street = [p.housenumber, p.street].compactMap { $0 }.joined(separator: " ")
            guard let name = p.name ?? (street.isEmpty ? nil : street) else { return nil }
            var address: [String] = []
            for part in [street, p.district, p.city, p.state, p.country].compactMap({ $0 })
            where !part.isEmpty && part != name && !address.contains(part) {
                address.append(part)
            }
            return Place(name: name, address: address.joined(separator: ", "),
                         lat: feature.geometry.coordinates[1], lng: feature.geometry.coordinates[0])
        })
    }

    public static func parseNominatim(_ data: Data) throws -> [Place] {
        struct Row: Decodable {
            let lat, lon, display_name: String
            let name: String?
        }
        return withoutDuplicates(try JSONDecoder().decode([Row].self, from: data).compactMap { row in
            guard let lat = Double(row.lat), let lng = Double(row.lon) else { return nil }
            let first = row.display_name.split(separator: ",").first.map(String.init) ?? row.display_name
            let name = row.name.flatMap { $0.isEmpty ? nil : $0 } ?? first
            return Place(name: name, address: row.display_name, lat: lat, lng: lng)
        })
    }

    /// OpenStreetMap often lists one place several times: as a building, an area and a point.
    public static func withoutDuplicates(_ places: [Place]) -> [Place] {
        places.reduce(into: []) { kept, place in
            let repeated = kept.contains {
                $0.name.lowercased() == place.name.lowercased() && abs($0.lat - place.lat) < 0.003 && abs($0.lng - place.lng) < 0.003
            }
            if !repeated { kept.append(place) }
        }
    }
}
