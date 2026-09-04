import MapKit
import SwiftUI

/// The shared color language: House A, House B, and destinations.
enum Palette {
    static let houses: [Color] = [.blue, .orange]

    static func house(at index: Int) -> Color {
        houses[index % houses.count]
    }

    static let destination = Color.purple
}

/// Map of both houses, every destination, and the driving routes between them.
struct RouteMapView: View {
    @ObservedObject var store: CommuteStore
    /// Which house's routes to draw, or nil for all of them.
    @Binding var focusedHouse: UUID?

    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        Map(position: $camera) {
            ForEach(Array(store.houses.enumerated()), id: \.element.id) { index, house in
                if let point = house.point {
                    Marker(house.label, systemImage: "house.fill", coordinate: point.coordinate)
                        .tint(Palette.house(at: index))
                }
            }

            ForEach(store.destinations) { destination in
                if let point = destination.point {
                    Marker(destination.label, systemImage: "mappin", coordinate: point.coordinate)
                        .tint(Palette.destination)
                }
            }

            ForEach(Array(store.houses.enumerated()), id: \.element.id) { index, house in
                ForEach(store.destinations) { destination in
                    if let commute = store.commute(house: house, destination: destination) {
                        MapPolyline(commute.polyline)
                            .stroke(
                                Palette.house(at: index).opacity(isDimmed(house) ? 0.18 : 0.85),
                                style: StrokeStyle(lineWidth: isDimmed(house) ? 3 : 5, lineCap: .round)
                            )
                    }
                }
            }
        }
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onChange(of: coordinateSignature) { _, _ in
            camera = .automatic
        }
    }

    private func isDimmed(_ house: Place) -> Bool {
        guard let focusedHouse else { return false }
        return house.id != focusedHouse
    }

    /// Changes whenever the set of plotted points changes, so the camera refits.
    private var coordinateSignature: String {
        (store.houses + store.destinations)
            .compactMap(\.point)
            .map { String(format: "%.4f,%.4f", $0.latitude, $0.longitude) }
            .joined(separator: "|")
    }
}
