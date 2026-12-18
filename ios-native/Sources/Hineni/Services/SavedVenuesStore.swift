import Foundation
import HineniCore
#if canImport(Combine)
import Combine

@MainActor
final class SavedVenuesStore: ObservableObject {
    static let shared = SavedVenuesStore()

    private enum Keys {
        static let customVenues = "hineni.customVenues.v1"
        static let favoriteIds = "hineni.favoriteVenueIds.v1"
    }

    @Published private(set) var customVenues: [SavedVenue]
    @Published private(set) var favoriteIds: Set<String>

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.customVenues),
           let decoded = try? JSONDecoder().decode([SavedVenue].self, from: data) {
            self.customVenues = decoded.map { SavedVenue(id: $0.id, name: $0.name, shape: $0.shape, isCustom: true) }
        } else {
            self.customVenues = []
        }

        if let ids = UserDefaults.standard.stringArray(forKey: Keys.favoriteIds) {
            self.favoriteIds = Set(ids)
        } else {
            self.favoriteIds = []
        }
    }

    var allVenues: [SavedVenue] {
        PresetVenues.sorted(custom: customVenues, favoriteIds: favoriteIds)
    }

    func isFavorite(_ id: String) -> Bool {
        favoriteIds.contains(id)
    }

    func toggleFavorite(_ id: String) {
        if favoriteIds.contains(id) {
            favoriteIds.remove(id)
        } else {
            favoriteIds.insert(id)
        }
        UserDefaults.standard.set(Array(favoriteIds), forKey: Keys.favoriteIds)
    }

    func saveCustomVenue(name: String, geofence: GeofenceInput) -> SavedVenue? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let shape: SavedVenue.Shape
        switch geofence {
        case .circle(let lat, let lng, let r):
            shape = .circle(lat: lat, lng: lng, defaultRadiusM: r)
        case .polygon(let verts):
            guard verts.count >= 3 else { return nil }
            shape = .polygon(vertices: verts)
        }
        let venue = SavedVenue(
            id: "custom-\(Int(Date().timeIntervalSince1970 * 1000))",
            name: trimmed,
            shape: shape,
            isCustom: true
        )
        customVenues.insert(venue, at: 0)
        persistCustomVenues()
        return venue
    }

    func deleteCustomVenue(id: String) {
        customVenues.removeAll { $0.id == id }
        favoriteIds.remove(id)
        persistCustomVenues()
        UserDefaults.standard.set(Array(favoriteIds), forKey: Keys.favoriteIds)
    }

    private func persistCustomVenues() {
        if let data = try? JSONEncoder().encode(customVenues) {
            UserDefaults.standard.set(data, forKey: Keys.customVenues)
        }
    }
}
#endif
