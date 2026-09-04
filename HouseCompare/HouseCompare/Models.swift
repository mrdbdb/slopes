import CoreLocation
import Foundation
import MapKit

/// A `CLLocationCoordinate2D` that can be persisted.
struct GeoPoint: Codable, Hashable {
    var latitude: Double
    var longitude: Double

    init(_ coordinate: CLLocationCoordinate2D) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Either a house under consideration or a place you commute to.
struct Place: Codable, Hashable, Identifiable {
    var id = UUID()
    /// What you call it: "Elm St", "Work", "Mum's".
    var label: String
    /// Exactly what was typed into the search field.
    var query: String = ""
    /// The address Apple Maps matched, shown back as confirmation.
    var resolvedAddress: String?
    /// The exact `query` text that produced `point`, so edits can invalidate the pin.
    var resolvedQuery: String?
    var point: GeoPoint?
    /// Round trips per week, used to weight the totals. Destinations only.
    var tripsPerWeek: Int = 5

    var isResolved: Bool { point != nil }

    var mapItem: MKMapItem? {
        guard let point else { return nil }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: point.coordinate))
        item.name = label
        return item
    }

    /// Clears the pin whenever the typed address stops matching what was geocoded.
    mutating func invalidateIfQueryChanged() {
        guard query != resolvedQuery else { return }
        point = nil
        resolvedAddress = nil
        resolvedQuery = nil
    }
}

/// Identifies one house-to-destination pair.
struct CommuteKey: Hashable {
    var house: UUID
    var destination: UUID
}

/// One computed driving route. Not persisted — recomputed on demand.
struct Commute {
    var travelTime: TimeInterval
    var distance: CLLocationDistance
    var polyline: MKPolyline

    var minutes: Int { max(1, Int((travelTime / 60).rounded())) }

    var timeText: String {
        let total = minutes
        return total >= 60 ? "\(total / 60)h \(total % 60)m" : "\(total)m"
    }

    var distanceText: String {
        let formatter = MKDistanceFormatter()
        formatter.unitStyle = .abbreviated
        return formatter.string(fromDistance: distance)
    }
}

/// When to leave, which is what makes the driving ETA traffic-aware.
enum Departure: String, Codable, CaseIterable, Identifiable {
    case now
    case morningRush
    case eveningRush

    var id: String { rawValue }

    var title: String {
        switch self {
        case .now: return "Leave now"
        case .morningRush: return "Weekday 8 AM"
        case .eveningRush: return "Weekday 5:30 PM"
        }
    }

    /// The next occurrence of this departure slot, used as `MKDirections.Request.departureDate`.
    func date(from reference: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .now:
            return reference
        case .morningRush:
            return Self.nextWeekday(hour: 8, minute: 0, from: reference, calendar: calendar)
        case .eveningRush:
            return Self.nextWeekday(hour: 17, minute: 30, from: reference, calendar: calendar)
        }
    }

    private static func nextWeekday(hour: Int, minute: Int, from reference: Date, calendar: Calendar) -> Date {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        var candidate = calendar.nextDate(
            after: reference,
            matching: components,
            matchingPolicy: .nextTime
        ) ?? reference
        while calendar.isDateInWeekend(candidate) {
            candidate = calendar.nextDate(
                after: candidate,
                matching: components,
                matchingPolicy: .nextTime
            ) ?? candidate
        }
        return candidate
    }
}
