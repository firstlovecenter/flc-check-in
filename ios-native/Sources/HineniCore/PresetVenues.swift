import Foundation

public struct SavedVenue: Codable, Identifiable, Equatable, Sendable {
    public enum Shape: Equatable, Sendable, Codable {
        case circle(lat: Double, lng: Double, defaultRadiusM: Double)
        case polygon(vertices: [[Double]])

        private enum CodingKeys: String, CodingKey {
            case type, lat, lng, defaultRadiusM, polygon
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let type = try c.decode(String.self, forKey: .type)
            if type == "polygon" {
                let verts = try c.decode([[Double]].self, forKey: .polygon)
                self = .polygon(vertices: verts)
            } else {
                let lat = try c.decode(Double.self, forKey: .lat)
                let lng = try c.decode(Double.self, forKey: .lng)
                let r = try c.decodeIfPresent(Double.self, forKey: .defaultRadiusM) ?? 100
                self = .circle(lat: lat, lng: lng, defaultRadiusM: r)
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .circle(let lat, let lng, let r):
                try c.encode("circle", forKey: .type)
                try c.encode(lat, forKey: .lat)
                try c.encode(lng, forKey: .lng)
                try c.encode(r, forKey: .defaultRadiusM)
            case .polygon(let verts):
                try c.encode("polygon", forKey: .type)
                try c.encode(verts, forKey: .polygon)
            }
        }
    }

    public let id: String
    public let name: String
    public let shape: Shape
    public let isCustom: Bool

    public init(id: String, name: String, shape: Shape, isCustom: Bool = false) {
        self.id = id
        self.name = name
        self.shape = shape
        self.isCustom = isCustom
    }

    public var isPolygon: Bool {
        if case .polygon = shape { return true }
        return false
    }

    public var centroid: (lat: Double, lng: Double) {
        switch shape {
        case .circle(let lat, let lng, _):
            return (lat, lng)
        case .polygon(let vertices):
            let valid = vertices.filter { $0.count >= 2 }
            guard !valid.isEmpty else { return (5.6037, -0.1870) }
            let sumLat = valid.reduce(0.0) { $0 + $1[0] }
            let sumLng = valid.reduce(0.0) { $0 + $1[1] }
            return (sumLat / Double(valid.count), sumLng / Double(valid.count))
        }
    }

    public var geofenceInput: GeofenceInput {
        switch shape {
        case .circle(let lat, let lng, let radiusM):
            return .circle(centerLat: lat, centerLng: lng, radiusM: radiusM)
        case .polygon(let vertices):
            return .polygon(vertices: vertices)
        }
    }
}

public enum PresetVenues {
    /// Mirrors `src/data/venues.ts` `PRESET_VENUES`.
    public static let builtIn: [SavedVenue] = [
        SavedVenue(
            id: "flc-accra",
            name: "First Love Center, Accra",
            shape: .polygon(vertices: [
                [5.656660396591758,  -0.16837549330903834],
                [5.6558534748061815, -0.1683288860381498],
                [5.655865744980442,  -0.16587496543049524],
                [5.656570198526661,  -0.16607447530024344],
                [5.656375418890231,  -0.16670745436539672],
                [5.656425175853598,  -0.16728840262154124],
                [5.656422427594625,  -0.16729925503485035],
                [5.656847289253330,  -0.16739906617504400],
                [5.656724969899541,  -0.16834600388811530],
            ])
        ),
        SavedVenue(
            id: "the-qodesh",
            name: "The Qodesh",
            shape: .polygon(vertices: [
                [5.588827914018548,  -0.22999578806718726],
                [5.587664031431548,  -0.22936194417713293],
                [5.5865705884730135, -0.22915208737873840],
                [5.586535250347595,  -0.22945991797865725],
                [5.586817725414024,  -0.23043252206750742],
                [5.5883913216585475, -0.23084781088461437],
                [5.588795555387998,  -0.22988484922569974],
            ])
        ),
        SavedVenue(
            id: "anagkazo-great-hall",
            name: "Anagkazo Great Hall",
            shape: .polygon(vertices: [
                [5.9063626265913864, -0.15265185073874982],
                [5.906804006030331,  -0.15229395936502768],
                [5.906003239050045,  -0.15133966902739765],
                [5.905474829709134,  -0.15179290309029272],
                [5.906246750029382,  -0.15265701875469642],
            ])
        ),
        SavedVenue(
            id: "anagkazo-congress-hall",
            name: "Anagkazo Congress Hall",
            shape: .polygon(vertices: [
                [5.905392654140491, -0.14857558075579205],
                [5.904975879173656, -0.14808155867780542],
                [5.904418186725164, -0.14860675857794970],
                [5.904800892372125, -0.14903412950031530],
                [5.905373967097185, -0.14855913411843410],
            ])
        ),
    ]

    public static func sorted(
        builtIn: [SavedVenue] = PresetVenues.builtIn,
        custom: [SavedVenue],
        favoriteIds: Set<String>
    ) -> [SavedVenue] {
        let combined = builtIn + custom.map { SavedVenue(id: $0.id, name: $0.name, shape: $0.shape, isCustom: true) }
        return combined.enumerated().sorted { lhs, rhs in
            let lFav = favoriteIds.contains(lhs.element.id)
            let rFav = favoriteIds.contains(rhs.element.id)
            if lFav != rFav { return lFav && !rFav }
            if lhs.element.isCustom != rhs.element.isCustom { return !lhs.element.isCustom && rhs.element.isCustom }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
