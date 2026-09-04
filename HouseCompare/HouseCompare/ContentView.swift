import MapKit
import SwiftUI

struct ContentView: View {
    @StateObject private var store = CommuteStore()
    @State private var focusedHouse: UUID?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    RouteMapView(store: store, focusedHouse: $focusedHouse)
                        .frame(height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                    if !store.results.isEmpty {
                        ComparisonView(store: store, focusedHouse: $focusedHouse)
                    }

                    housesSection
                    destinationsSection
                    departureSection
                    calculateButton

                    if let error = store.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("House Compare")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Sections

    private var housesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Houses", subtitle: "The two places you are choosing between")

            ForEach(Array(store.houses.enumerated()), id: \.element.id) { index, house in
                AddressSearchField(
                    place: houseBinding(house),
                    tint: Palette.house(at: index),
                    searchRegion: store.searchRegion,
                    onResolve: { completion in
                        Task { await store.resolve(currentHouse(house.id), completion: completion) }
                    }
                )
            }
        }
    }

    private var destinationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Destinations", subtitle: "Up to \(CommuteStore.maxDestinations) places you drive to regularly")

            ForEach(store.destinations) { destination in
                AddressSearchField(
                    place: destinationBinding(destination),
                    tint: Palette.destination,
                    searchRegion: store.searchRegion,
                    showsTripCount: true,
                    onRemove: store.destinations.count > 1
                        ? { store.removeDestination(destination.id) }
                        : nil,
                    onResolve: { completion in
                        Task { await store.resolve(currentDestination(destination.id), completion: completion) }
                    }
                )
            }

            if store.destinations.count < CommuteStore.maxDestinations {
                Button {
                    store.addDestination()
                } label: {
                    Label("Add destination", systemImage: "plus.circle.fill")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var departureSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Departure", subtitle: "Driving times account for expected traffic at this time")

            Picker("Departure", selection: Binding(
                get: { store.departure },
                set: { store.departure = $0; store.save() }
            )) {
                ForEach(Departure.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var calculateButton: some View {
        Button {
            Task { await store.calculateRoutes() }
        } label: {
            HStack {
                if store.isCalculating {
                    ProgressView()
                        .tint(.white)
                }
                Text(store.isCalculating ? "Calculating…" : "Compare commutes")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!store.canCalculate || store.isCalculating)
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title3.weight(.semibold))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Bindings
    //
    // Writes are routed through `store.update(_:)` so that editing an address
    // clears the stale route and persists in one place.

    private func houseBinding(_ house: Place) -> Binding<Place> {
        Binding(
            get: { currentHouse(house.id) },
            set: { store.update($0) }
        )
    }

    private func destinationBinding(_ destination: Place) -> Binding<Place> {
        Binding(
            get: { currentDestination(destination.id) },
            set: { store.update($0) }
        )
    }

    private func currentHouse(_ id: UUID) -> Place {
        store.houses.first { $0.id == id } ?? Place(label: "House")
    }

    private func currentDestination(_ id: UUID) -> Place {
        store.destinations.first { $0.id == id } ?? Place(label: "Destination")
    }
}

#Preview {
    ContentView()
}
