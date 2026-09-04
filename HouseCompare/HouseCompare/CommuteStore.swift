import Foundation
import MapKit
import SwiftUI

/// Owns the two candidate houses, the destinations, and every route between them.
@MainActor
final class CommuteStore: ObservableObject {
    static let maxDestinations = 3

    @Published var houses: [Place]
    @Published var destinations: [Place]
    @Published var departure: Departure { didSet { results.removeAll() } }

    /// Routes keyed by house/destination pair. Cleared whenever an input changes.
    @Published private(set) var results: [CommuteKey: Commute] = [:]
    @Published private(set) var isCalculating = false
    @Published var errorMessage: String?

    private static let storageKey = "HouseCompare.state.v1"

    init() {
        if let saved = Self.loadState() {
            houses = saved.houses
            destinations = saved.destinations
            departure = saved.departure
        } else {
            houses = [Place(label: "House A"), Place(label: "House B")]
            destinations = [Place(label: "Work", tripsPerWeek: 5)]
            departure = .now
        }
    }

    // MARK: - Editing

    func addDestination() {
        guard destinations.count < Self.maxDestinations else { return }
        destinations.append(Place(label: "Destination \(destinations.count + 1)", tripsPerWeek: 3))
        save()
    }

    func removeDestination(_ id: UUID) {
        destinations.removeAll { $0.id == id }
        results = results.filter { $0.key.destination != id }
        save()
    }

    /// Applies an edit to a place and drops any route that the edit invalidated.
    func update(_ place: Place) {
        var edited = place
        edited.invalidateIfQueryChanged()

        if let index = houses.firstIndex(where: { $0.id == edited.id }) {
            houses[index] = edited
        } else if let index = destinations.firstIndex(where: { $0.id == edited.id }) {
            destinations[index] = edited
        } else {
            return
        }

        if !edited.isResolved {
            results = results.filter { $0.key.house != edited.id && $0.key.destination != edited.id }
        }
        save()
    }

    // MARK: - Geocoding

    /// Resolves a free-text address, or a suggestion picked from the completer, to a coordinate.
    func resolve(_ place: Place, completion: MKLocalSearchCompletion? = nil) async {
        let trimmed = place.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let request: MKLocalSearch.Request
        if let completion {
            request = MKLocalSearch.Request(completion: completion)
        } else {
            request = MKLocalSearch.Request()
            request.naturalLanguageQuery = trimmed
            if let searchRegion {
                request.region = searchRegion
            }
        }

        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let item = response.mapItems.first else {
                errorMessage = "No match for \"\(trimmed)\"."
                return
            }
            var resolved = place
            resolved.point = GeoPoint(item.placemark.coordinate)
            resolved.resolvedAddress = Self.format(item.placemark)
            resolved.resolvedQuery = place.query
            update(resolved)
        } catch {
            errorMessage = "Could not look up \"\(trimmed)\": \(error.localizedDescription)"
        }
    }

    /// Biases address lookups toward places already on the board, so "Main St" means the right Main St.
    var searchRegion: MKCoordinateRegion? {
        let points = (houses + destinations).compactMap(\.point).map(\.coordinate)
        guard let first = points.first else { return nil }
        var rect = MKMapRect(origin: MKMapPoint(first), size: MKMapSize(width: 0, height: 0))
        for point in points.dropFirst() {
            rect = rect.union(MKMapRect(origin: MKMapPoint(point), size: MKMapSize(width: 0, height: 0)))
        }
        let region = MKCoordinateRegion(rect)
        return MKCoordinateRegion(
            center: region.center,
            span: MKCoordinateSpan(
                latitudeDelta: max(region.span.latitudeDelta * 3, 0.5),
                longitudeDelta: max(region.span.longitudeDelta * 3, 0.5)
            )
        )
    }

    private static func format(_ placemark: MKPlacemark) -> String {
        let parts = [
            [placemark.subThoroughfare, placemark.thoroughfare].compactMap { $0 }.joined(separator: " "),
            placemark.locality,
            placemark.administrativeArea,
            placemark.postalCode
        ]
        let joined = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return joined.isEmpty ? (placemark.name ?? "Unknown location") : joined
    }

    // MARK: - Routing

    var canCalculate: Bool {
        houses.contains(where: \.isResolved) && destinations.contains(where: \.isResolved)
    }

    /// Requests one driving route per house/destination pair, sequentially.
    ///
    /// MapKit throttles bursts of directions requests, and the worst case here is
    /// 2 houses x 3 destinations = 6, so serial requests stay well inside the limit.
    func calculateRoutes() async {
        guard !isCalculating else { return }
        isCalculating = true
        errorMessage = nil
        defer { isCalculating = false }

        let departureDate = departure.date()
        var computed: [CommuteKey: Commute] = [:]
        var failures: [String] = []

        for house in houses where house.isResolved {
            for destination in destinations where destination.isResolved {
                guard let source = house.mapItem, let target = destination.mapItem else { continue }

                let request = MKDirections.Request()
                request.source = source
                request.destination = target
                request.transportType = .automobile
                request.departureDate = departureDate

                do {
                    let response = try await MKDirections(request: request).calculate()
                    if let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) {
                        computed[CommuteKey(house: house.id, destination: destination.id)] = Commute(
                            travelTime: route.expectedTravelTime,
                            distance: route.distance,
                            polyline: route.polyline
                        )
                    }
                } catch {
                    failures.append("\(house.label) to \(destination.label)")
                }
            }
        }

        results = computed
        if !failures.isEmpty {
            errorMessage = "No driving route found for: \(failures.joined(separator: ", "))."
        }
    }

    func commute(house: Place, destination: Place) -> Commute? {
        results[CommuteKey(house: house.id, destination: destination.id)]
    }

    // MARK: - Scoring

    /// Weekly driving time for a house: every destination's round trip times how often you make it.
    func weeklySeconds(for house: Place) -> TimeInterval? {
        var total: TimeInterval = 0
        var counted = 0
        for destination in destinations {
            guard let commute = commute(house: house, destination: destination) else { continue }
            total += commute.travelTime * 2 * Double(destination.tripsPerWeek)
            counted += 1
        }
        return counted > 0 ? total : nil
    }

    /// The house with the lower weekly total, once every house has a comparable set of routes.
    var bestHouse: Place? {
        let scored = houses.compactMap { house -> (Place, TimeInterval)? in
            guard let seconds = weeklySeconds(for: house) else { return nil }
            return (house, seconds)
        }
        guard scored.count == houses.count, scored.count > 1 else { return nil }
        let sorted = scored.sorted { $0.1 < $1.1 }
        guard sorted[0].1 < sorted[1].1 else { return nil }
        return sorted[0].0
    }

    /// The faster house for a single destination, or nil when it is a tie or incomplete.
    func winner(for destination: Place) -> UUID? {
        let times = houses.compactMap { house -> (UUID, TimeInterval)? in
            guard let commute = commute(house: house, destination: destination) else { return nil }
            return (house.id, commute.travelTime)
        }
        guard times.count == houses.count, times.count > 1 else { return nil }
        let sorted = times.sorted { $0.1 < $1.1 }
        guard sorted[0].1 < sorted[1].1 else { return nil }
        return sorted[0].0
    }

    // MARK: - Persistence

    private struct State: Codable {
        var houses: [Place]
        var destinations: [Place]
        var departure: Departure
    }

    func save() {
        let state = State(houses: houses, destinations: destinations, departure: departure)
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    private static func loadState() -> State? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }
}
