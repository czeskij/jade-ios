import CoreLocation

struct Nearby: Identifiable {
    let stop: Stop
    let distance: Double
    var id: Int { stop.id }
    var proximity: String { "Około \(Int(distance.rounded())) m stąd" }

    static func candidates(for fix: CLLocation, among stops: [Stop]) -> [Nearby] {
        let nearby = stops.map { Nearby(stop: $0, distance: fix.distance(from: $0.point)) }
            .filter { $0.distance <= 150 }
            .sorted { $0.distance < $1.distance }
        guard let first = nearby.first else { return [] }
        // Moving by the GPS error radius can change each distance by that radius.
        return nearby.filter { $0.distance - first.distance <= 2 * fix.horizontalAccuracy }
    }
}
