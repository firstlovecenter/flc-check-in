#if canImport(SwiftUI) && canImport(MapKit) && canImport(UIKit)
import SwiftUI
import MapKit
import UIKit
import HineniCore

struct GeofenceMapPickerView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case circle = "Circle"
        case polygon = "Polygon"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var locationService: LocationService
    @ObservedObject private var venuesStore = SavedVenuesStore.shared

    @Binding var geofence: GeofenceInput
    @Binding var venueName: String

    @State private var mode: Mode = .circle
    @State private var centerCoord = CLLocationCoordinate2D(latitude: 5.6037, longitude: -0.1870)
    @State private var radiusM: Double = 100
    @State private var polygonCoords: [CLLocationCoordinate2D] = []
    @State private var searchQuery = ""
    @State private var searchResults: [MKMapItem] = []
    @State private var selectedVenueId: String? = nil
    @State private var cameraRevision = 0
    @State private var showSavePrompt = false
    @State private var saveVenueTitle = ""
    @State private var applyState: MorphButtonState = .idle

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                SearchExpandBar(
                    text: $searchQuery,
                    placeholder: "Search venue (Apple Maps)…",
                    collapsedLabel: "Search place or address"
                ) {
                    Task { await runSearch() }
                }

                if !searchResults.isEmpty {
                    List(searchResults.prefix(5), id: \.self) { item in
                        Button {
                            let coord = item.placemark.coordinate
                            centerCoord = coord
                            if venueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               let n = item.name {
                                venueName = n
                            }
                            selectedVenueId = nil
                            cameraRevision += 1
                            searchResults = []
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name ?? "Venue").font(.subheadline.weight(.semibold))
                                if let title = item.placemark.title {
                                    Text(title).font(.caption).foregroundStyle(HineniTheme.mutedForeground)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                    .listStyle(.plain)
                }

                TabPillGlide(items: Mode.allCases, selection: $mode) { m in
                    m.rawValue
                }

                savedLocationsStrip
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(HineniTheme.background)

            GeofenceMKMapRepresentable(
                mode: mode,
                centerCoord: $centerCoord,
                radiusM: radiusM,
                polygonCoords: $polygonCoords,
                cameraRevision: cameraRevision
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 10) {
                if mode == .circle {
                    HStack {
                        Text("Radius: \(Int(radiusM))m")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        Slider(value: $radiusM, in: 25...1000, step: 25)
                            .tint(HineniTheme.brandPink)
                            .onChange(of: radiusM) { _ in selectedVenueId = nil }
                    }
                } else {
                    HStack {
                        Text("Tap map to add vertices (\(polygonCoords.count))")
                            .font(.caption)
                            .foregroundStyle(HineniTheme.mutedForeground)
                        Spacer()
                        Button("Undo") {
                            if !polygonCoords.isEmpty { polygonCoords.removeLast() }
                            selectedVenueId = nil
                        }
                        .disabled(polygonCoords.isEmpty)
                        Button("Clear") {
                            polygonCoords.removeAll()
                            selectedVenueId = nil
                        }
                        .disabled(polygonCoords.isEmpty)
                    }
                }

                HStack(spacing: 10) {
                    HineniSecondaryButton(title: "My GPS", systemImage: "location.fill") {
                        Task {
                            if let pos = try? await locationService.getCurrentPosition(forceRefresh: true) {
                                centerCoord = CLLocationCoordinate2D(latitude: pos.lat, longitude: pos.lng)
                                selectedVenueId = nil
                                cameraRevision += 1
                            }
                        }
                    }
                    .buttonStyle(MagneticButtonStyle())

                    ProgressMorphButton(
                        state: applyState,
                        idleTitle: "Apply Fence",
                        loadingTitle: "Applying…",
                        successTitle: "Applied",
                        systemImage: "checkmark.circle.fill"
                    ) {
                        applyAndClose()
                    }
                }
            }
            .padding(14)
            .background(HineniTheme.card)
        }
        .navigationTitle("Venue Geofence")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .onAppear {
            switch geofence {
            case .circle(let lat, let lng, let r):
                mode = .circle
                centerCoord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                radiusM = r
            case .polygon(let verts):
                mode = .polygon
                polygonCoords = verts.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil }
                if let first = polygonCoords.first { centerCoord = first }
            }
            selectedVenueId = matchingSavedVenueId()
            cameraRevision += 1
        }
    }

    private var savedLocationsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("SAVED LOCATIONS")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HineniTheme.mutedForeground)
                Spacer()
                Button(showSavePrompt ? "Cancel" : "+ Save current") {
                    if !showSavePrompt {
                        saveVenueTitle = venueName.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    showSavePrompt.toggle()
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(HineniTheme.brandPink)
            }

            if showSavePrompt {
                HStack(spacing: 8) {
                    TextField("Location name", text: $saveVenueTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button("Save") {
                        saveCurrentBoundary()
                    }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .tint(HineniTheme.brandPink)
                    .disabled(saveVenueTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (mode == .polygon && polygonCoords.count < 3))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(venuesStore.allVenues) { venue in
                        let selected = selectedVenueId == venue.id
                        HStack(spacing: 4) {
                            Button {
                                applySavedVenue(venue)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: venue.isPolygon ? "hexagon.fill" : "circle.inset.filled")
                                        .font(.caption2)
                                    Text(venue.name)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(selected ? .white : HineniTheme.foreground)
                            }
                            .buttonStyle(.plain)

                            LiquidHeartButton(
                                isActive: venuesStore.isFavorite(venue.id),
                                size: 13,
                                activeColor: selected ? .white : HineniTheme.brandPink,
                                inactiveColor: selected ? .white.opacity(0.75) : HineniTheme.mutedForeground
                            ) {
                                venuesStore.toggleFavorite(venue.id)
                            }

                            if venue.isCustom {
                                Button {
                                    venuesStore.deleteCustomVenue(id: venue.id)
                                    if selectedVenueId == venue.id { selectedVenueId = nil }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(selected ? .white.opacity(0.8) : HineniTheme.mutedForeground)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 4)
                        .padding(.vertical, 5)
                        .background(selected ? HineniTheme.brandPink : HineniTheme.card)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(selected ? HineniTheme.brandPink : HineniTheme.border, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private func applySavedVenue(_ venue: SavedVenue) {
        Haptics.lightTap()
        selectedVenueId = venue.id
        venueName = venue.name
        switch venue.shape {
        case .circle(let lat, let lng, let r):
            mode = .circle
            centerCoord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            radiusM = r
        case .polygon(let verts):
            mode = .polygon
            polygonCoords = verts.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil }
            let c = venue.centroid
            centerCoord = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lng)
        }
        cameraRevision += 1
    }

    private func saveCurrentBoundary() {
        let input: GeofenceInput = (mode == .polygon && polygonCoords.count >= 3)
            ? .polygon(vertices: polygonCoords.map { [$0.latitude, $0.longitude] })
            : .circle(centerLat: centerCoord.latitude, centerLng: centerCoord.longitude, radiusM: radiusM)
        if let created = venuesStore.saveCustomVenue(name: saveVenueTitle, geofence: input) {
            selectedVenueId = created.id
            venueName = created.name
            Haptics.success()
        }
        saveVenueTitle = ""
        showSavePrompt = false
    }

    private func matchingSavedVenueId() -> String? {
        for venue in venuesStore.allVenues {
            switch (venue.shape, geofence) {
            case (.circle(let lat, let lng, _), .circle(let cLat, let cLng, _)):
                if abs(lat - cLat) < 1e-6 && abs(lng - cLng) < 1e-6 { return venue.id }
            case (.polygon(let verts), .polygon(let current)):
                if verts.count == current.count && zip(verts, current).allSatisfy({ a, b in
                    a.count >= 2 && b.count >= 2 && abs(a[0] - b[0]) < 1e-6 && abs(a[1] - b[1]) < 1e-6
                }) {
                    return venue.id
                }
            default:
                continue
            }
        }
        return nil
    }

    private func runSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        let response = try? await MKLocalSearch(request: req).start()
        searchResults = response?.mapItems ?? []
    }

    private func applyAndClose() {
        if mode == .polygon && polygonCoords.count >= 3 {
            geofence = .polygon(vertices: polygonCoords.map { [$0.latitude, $0.longitude] })
        } else {
            geofence = .circle(centerLat: centerCoord.latitude, centerLng: centerCoord.longitude, radiusM: radiusM)
        }
        Haptics.success()
        applyState = .success
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            dismiss()
        }
    }
}

private struct GeofenceMKMapRepresentable: UIViewRepresentable {
    let mode: GeofenceMapPickerView.Mode
    @Binding var centerCoord: CLLocationCoordinate2D
    let radiusM: Double
    @Binding var polygonCoords: [CLLocationCoordinate2D]
    let cameraRevision: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        let region = MKCoordinateRegion(center: centerCoord, latitudinalMeters: 600, longitudinalMeters: 600)
        map.setRegion(region, animated: false)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)

        if mode == .circle {
            let circle = MKCircle(center: centerCoord, radius: radiusM)
            map.addOverlay(circle)
            let pin = MKPointAnnotation()
            pin.coordinate = centerCoord
            map.addAnnotation(pin)
        } else if polygonCoords.count >= 2 {
            var coords = polygonCoords
            let poly = MKPolygon(coordinates: &coords, count: coords.count)
            map.addOverlay(poly)
            for c in polygonCoords {
                let pin = MKPointAnnotation()
                pin.coordinate = c
                map.addAnnotation(pin)
            }
        }

        if cameraRevision != context.coordinator.lastCameraRevision {
            context.coordinator.lastCameraRevision = cameraRevision
            if mode == .polygon, polygonCoords.count >= 3 {
                var coords = polygonCoords
                let poly = MKPolygon(coordinates: &coords, count: coords.count)
                let rect = poly.boundingMapRect
                if !rect.isNull && !rect.isEmpty {
                    map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 48, left: 48, bottom: 48, right: 48), animated: true)
                }
            } else {
                let spanMeters = max(radiusM * 3.5, 450)
                let region = MKCoordinateRegion(center: centerCoord, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters)
                map.setRegion(region, animated: true)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: GeofenceMKMapRepresentable
        var lastCameraRevision = -1
        init(_ parent: GeofenceMKMapRepresentable) { self.parent = parent }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MKMapView else { return }
            let pt = gesture.location(in: map)
            let coord = map.convert(pt, toCoordinateFrom: map)
            if parent.mode == .circle {
                parent.centerCoord = coord
            } else {
                parent.polygonCoords.append(coord)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let pink = UIColor(red: 1.0, green: 66.0 / 255.0, blue: 102.0 / 255.0, alpha: 1.0)
            if let circle = overlay as? MKCircle {
                let r = MKCircleRenderer(circle: circle)
                r.fillColor = pink.withAlphaComponent(0.18)
                r.strokeColor = pink
                r.lineWidth = 2
                return r
            }
            if let poly = overlay as? MKPolygon {
                let r = MKPolygonRenderer(polygon: poly)
                r.fillColor = pink.withAlphaComponent(0.18)
                r.strokeColor = pink
                r.lineWidth = 2
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
#elseif canImport(SwiftUI)
import SwiftUI
import HineniCore

struct GeofenceMapPickerView: View {
    @Binding var geofence: GeofenceInput
    @Binding var venueName: String

    var body: some View {
        EmptyStateView(icon: "map", title: "Map Unavailable", message: "MapKit is only available on Apple platforms.")
    }
}
#endif
