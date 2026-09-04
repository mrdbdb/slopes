import SwiftUI

/// Side-by-side commute table: one row per destination, one column per house.
struct ComparisonView: View {
    @ObservedObject var store: CommuteStore
    @Binding var focusedHouse: UUID?

    private let labelWidth: CGFloat = 96

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow
            Divider()

            ForEach(store.destinations) { destination in
                if destination.isResolved {
                    row(for: destination)
                    Divider()
                }
            }

            totalsRow

            if let best = store.bestHouse, let verdict = verdictText(for: best) {
                Label(verdict, systemImage: "trophy.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                    .padding(.top, 4)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text("Destination")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)

            ForEach(Array(store.houses.enumerated()), id: \.element.id) { index, house in
                Button {
                    focusedHouse = focusedHouse == house.id ? nil : house.id
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Palette.house(at: index))
                            .frame(width: 8, height: 8)
                        Text(house.label)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(
                        focusedHouse == house.id
                            ? Palette.house(at: index).opacity(0.15)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Show only this house's routes on the map")
            }
        }
    }

    private func row(for destination: Place) -> some View {
        let winner = store.winner(for: destination)

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(destination.label)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text("\(destination.tripsPerWeek)x/wk")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: labelWidth, alignment: .leading)

            ForEach(Array(store.houses.enumerated()), id: \.element.id) { index, house in
                cell(
                    commute: store.commute(house: house, destination: destination),
                    isWinner: winner == house.id,
                    tint: Palette.house(at: index)
                )
            }
        }
    }

    private func cell(commute: Commute?, isWinner: Bool, tint: Color) -> some View {
        VStack(spacing: 2) {
            if let commute {
                Text(commute.timeText)
                    .font(.title3.weight(isWinner ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isWinner ? tint : .primary)
                Text(commute.distanceText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("—")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            isWinner ? tint.opacity(0.12) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8)
        )
    }

    private var totalsRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Per week")
                    .font(.subheadline.weight(.semibold))
                Text("round trips")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: labelWidth, alignment: .leading)

            ForEach(Array(store.houses.enumerated()), id: \.element.id) { index, house in
                let isBest = store.bestHouse?.id == house.id
                VStack(spacing: 2) {
                    if let seconds = store.weeklySeconds(for: house) {
                        Text(Self.hoursText(seconds))
                            .font(.headline.weight(isBest ? .bold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(isBest ? Palette.house(at: index) : .primary)
                    } else {
                        Text("—")
                            .font(.headline)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// "House A saves 2h 10m of driving a week" once both houses have full route sets.
    private func verdictText(for best: Place) -> String? {
        guard let bestSeconds = store.weeklySeconds(for: best) else { return nil }
        let others = store.houses
            .filter { $0.id != best.id }
            .compactMap { store.weeklySeconds(for: $0) }
        guard let worst = others.max() else { return nil }
        let saved = worst - bestSeconds
        guard saved >= 60 else { return nil }
        return "\(best.label) saves \(Self.hoursText(saved)) of driving a week"
    }

    private static func hoursText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}
