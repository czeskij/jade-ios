import CoreLocation

struct Stop: Decodable, Identifiable {
    let stopId: Int
    let stopCode, stopName, type, zoneName: String
    let stopLat, stopLon: Double
    let nonpassenger, virtual, depot: Int
    var id: Int { stopId }
    var name: String { "\(stopName) \(stopCode)" }
    var icon: String { type == "TRAM" ? "tram.fill" : "bus.fill" }
    var point: CLLocation { CLLocation(latitude: stopLat, longitude: stopLon) }
    var available: Bool { zoneName == "Gdańsk" && nonpassenger + virtual + depot == 0 }
}


enum Motion: String {
    case still = "Postój", walking = "Pieszo", riding = "W ruchu pojazdem", unknown = "Ustalam ruch"
}

struct Estimate {
    let stop: Stop?
    let title: String
    let motion: Motion
    var distance: Double? = nil
    var margin: Double? = nil
}

struct Tracker {
    private var history = [CLLocation]()
    private var current: Int?
    private var lastClear: Date?
    private var pending: (id: Int, since: Date)?

    mutating func update(_ fix: CLLocation, stops: [Stop], now: Date) -> Estimate? {
        guard abs(now.timeIntervalSince(fix.timestamp)) <= 10,
              history.last.map({ $0.timestamp < fix.timestamp }) ?? true else { return nil }
        if let last = history.last, fix.timestamp.timeIntervalSince(last.timestamp) > 15 { self = Tracker() }
        let waiting = Estimate(stop: nil, title: "Ustalam Twoją pozycję…", motion: .unknown)
        guard (0...35).contains(fix.horizontalAccuracy) else {
            if let last = history.last, fix.timestamp.timeIntervalSince(last.timestamp) < 6 { return nil }
            self = Tracker()
            return waiting
        }
        let age: (CLLocation) -> Double = { fix.timestamp.timeIntervalSince($0.timestamp) }
        history.removeAll { age($0) > 15 }
        history.append(fix)
        let speeds = history.filter { age($0) <= 6 && $0.speed >= 0 }.map(\.speed).sorted()
        let speed = speeds.isEmpty ? -1 : speeds[speeds.count / 2]
        let motion: Motion = speed < 0 ? .unknown : speed >= 3.5 ? .riding : speed >= 0.55 ? .walking : .still
        // Smooth short GPS jumps. Older points carry less weight while moving.
        let nearby = stops.compactMap { stop -> (stop: Stop, distance: Double, score: Double)? in
            guard abs(stop.stopLat - fix.coordinate.latitude) < 0.002,
                  abs(stop.stopLon - fix.coordinate.longitude) < 0.003 else { return nil }
            let point = stop.point
            let distance = fix.distance(from: point)
            guard distance <= 150 else { return nil }
            var sum = 0.0, weights = 0.0
            for sample in history {
                let weight = exp(-age(sample) / (motion == .still ? 6 : 2.5)) / max(3, sample.horizontalAccuracy)
                sum += weight * sample.distance(from: point)
                weights += weight
            }
            return (stop, distance, sum / weights)
        }.sorted { $0.score < $1.score }
        guard let best = nearby.first else {
            current = nil
            pending = nil
            return Estimate(stop: nil, title: "Brak przystanku w promieniu 150 m", motion: motion)
        }
        let gap = nearby.dropFirst().first.map { $0.score - best.score } ?? 300
        let clear = gap > max(3, fix.horizontalAccuracy * 1.4) && fix.horizontalAccuracy <= 20
        let decisive = clear && gap >= max(7, 2 * fix.horizontalAccuracy)
        if clear {
            if pending?.id != best.stop.id { pending = (best.stop.id, fix.timestamp) }
            let confirmed = pending.map { fix.timestamp.timeIntervalSince($0.since) >= 2 } ?? false
            if decisive || current == best.stop.id || confirmed {
                current = best.stop.id
                lastClear = fix.timestamp
            }
        } else { pending = nil }
        guard let chosen = nearby.first(where: { $0.stop.id == current }),
              let lastClear, fix.timestamp.timeIntervalSince(lastClear) <= 5,
              chosen.distance <= best.distance + 6 else {
            current = nil
            let contenders = nearby.filter { $0.score - best.score <= max(3, fix.horizontalAccuracy * 1.4) }
            let sameName = contenders.allSatisfy { $0.stop.stopName == best.stop.stopName }
            let title = sameName ? "W pobliżu: \(best.stop.stopName). Ustalam kierunek…" : "Ustalam dokładny przystanek…"
            return Estimate(stop: nil, title: title, motion: motion, margin: gap)
        }
        let certain = clear && best.stop.id == chosen.stop.id
        let point = chosen.stop.point
        // Course is useful for approach, not for inferring the vehicle's direction.
        let north = point.coordinate.latitude - fix.coordinate.latitude
        let east = (point.coordinate.longitude - fix.coordinate.longitude) * cos(fix.coordinate.latitude * .pi / 180)
        let toward = fix.course < 0 || cos(atan2(east, north) - fix.course * .pi / 180) > 0
        let approaching = toward && history.contains { age($0) >= 3 && $0.distance(from: point) > chosen.distance + max(5, fix.horizontalAccuracy) }
        let title: String
        if !certain {
            title = "Prawdopodobny przystanek"
        } else if motion != .riding && chosen.distance + fix.horizontalAccuracy <= 20 {
            title = "Jesteś na przystanku"
        } else if approaching && motion == .walking {
            title = "Zbliżasz się do przystanku"
        } else {
            title = "Najbliższy przystanek"
        }
        return Estimate(stop: chosen.stop, title: title, motion: motion, distance: chosen.distance, margin: gap)
    }
}
