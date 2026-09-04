import MapKit
import SwiftUI

/// Wraps `MKLocalSearchCompleter` so address suggestions arrive as published state.
@MainActor
final class AddressCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var suggestions: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(query: String, region: MKCoordinateRegion?) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else {
            suggestions = []
            return
        }
        if let region {
            completer.region = region
        }
        completer.queryFragment = trimmed
    }

    func clear() {
        suggestions = []
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        suggestions = Array(completer.results.prefix(5))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        suggestions = []
    }
}

/// One address row: an editable label, a search field with live suggestions, and the matched address.
struct AddressSearchField: View {
    @Binding var place: Place
    var tint: Color
    /// Biases suggestions toward the area the other addresses are in.
    var searchRegion: MKCoordinateRegion?
    var showsTripCount: Bool = false
    var onRemove: (() -> Void)? = nil
    /// Called when the user picks a suggestion or submits free text.
    var onResolve: (MKLocalSearchCompletion?) -> Void

    @StateObject private var completer = AddressCompleter()
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 10, height: 10)
                TextField("Label", text: $place.label)
                    .font(.headline)
                    .textInputAutocapitalization(.words)
                Spacer(minLength: 0)
                if let onRemove {
                    Button(role: .destructive, action: onRemove) {
                        Image(systemName: "minus.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Remove \(place.label)")
                }
            }

            TextField("Address", text: $place.query)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($addressFocused)
                .submitLabel(.search)
                .onSubmit {
                    completer.clear()
                    onResolve(nil)
                }
                .onChange(of: place.query) { _, newValue in
                    guard addressFocused else { return }
                    completer.update(query: newValue, region: searchRegion)
                }

            if addressFocused, !completer.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(completer.suggestions, id: \.self) { suggestion in
                        Button {
                            place.query = [suggestion.title, suggestion.subtitle]
                                .filter { !$0.isEmpty }
                                .joined(separator: ", ")
                            completer.clear()
                            addressFocused = false
                            onResolve(suggestion)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.title)
                                    .font(.subheadline)
                                if !suggestion.subtitle.isEmpty {
                                    Text(suggestion.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
                .padding(.horizontal, 10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            }

            if let resolved = place.resolvedAddress {
                Label(resolved, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else if !place.query.isEmpty {
                Label("Not located yet — pick a suggestion or press search", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if showsTripCount {
                Stepper(
                    "\(place.tripsPerWeek) round trip\(place.tripsPerWeek == 1 ? "" : "s") per week",
                    value: $place.tripsPerWeek,
                    in: 0...30
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color(.separator), lineWidth: 0.5)
        )
    }
}
