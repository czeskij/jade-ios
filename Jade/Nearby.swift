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
    var candidates: [Stop] = []
    var expires: Date?
    var departureStops: [Stop] { stop.map { [$0] } ?? candidates }
}

struct Movement {
    private var activity: Motion?
    private var reported = Date.distantPast
    private var steps = [(date: Date, count: Int)]()

    mutating func classify(_ types: [String], confidence: Int, at time: Date) {
        reported = time
        activity = nil
        guard confidence >= 1 else { return }
        if types.contains("automotive") || types.contains("cycling") { activity = .riding }
        else if types.contains("walking") || types.contains("running") { activity = .walking }
        else if types.contains("stationary") { activity = .still }
    }

    mutating func count(_ total: Int, at time: Date) {
        if let last = steps.last, last.count > total || last.date > time { steps.removeAll() }
        steps.removeAll { time.timeIntervalSince($0.date) > 12 }
        steps.append((time, total))
    }

    func resolve(speed: Double, now: Date) -> Motion {
        let recent = now.timeIntervalSince(reported) < 15 ? activity : nil
        if recent == .riding || speed >= 5 { return .riding }
        if let last = steps.last, now.timeIntervalSince(last.date) <= 6,
           let prior = steps.first(where: { now.timeIntervalSince($0.date) <= 10 }),
           last.count - prior.count >= 2 { return .walking }
        if let recent { return recent }
        return speed < 0 ? .unknown : speed >= 3.5 ? .riding : speed >= 0.55 ? .walking : .still
    }
}

// © OpenStreetMap contributors (ODbL). See Tools/platforms.py for matching rules.
struct Platform: Decodable {
    let way: Int
    let points: [[Double]]
    static let all: [Int: Platform] = {
        #if os(iOS)
        guard let url = Bundle.main.url(forResource: "Platforms", withExtension: "json") else { return [:] }
        #else
        let url = URL(fileURLWithPath: "Jade/Platforms.json")
        #endif
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([Int: Platform].self, from: data)) ?? [:]
    }()

    // Project into metres around the fix. Closed outlines include the platform interior.
    func distance(_ fix: CLLocation) -> Double {
        let origin = fix.coordinate
        let scale = 111320 * cos(origin.latitude * .pi / 180)
        var minimum = Double.infinity
        var inside = false
        for (a, b) in zip(points, points.dropFirst()) {
            let x = (a[1] - origin.longitude) * scale, y = (a[0] - origin.latitude) * 111300
            let dx = (b[1] - a[1]) * scale, dy = (b[0] - a[0]) * 111300
            let t = min(1, max(0, -(x * dx + y * dy) / max(0.000001, dx * dx + dy * dy)))
            minimum = min(minimum, hypot(x + t * dx, y + t * dy))
            if (y > 0) != (y + dy > 0), x - y * dx / dy > 0 { inside.toggle() }
        }
        return inside && points.first == points.last ? 0 : minimum
    }
}

struct Tracker {
    private var rideUntil = Date.distantPast
    private var fallback: [Stop] = []
    private var fallbackTime = Date.distantPast
    private var crossing: (id: Int, since: Date)?
    private var visited: Int?
    private var closest: Double?
    private var history = [CLLocation]()
    private var current: Int?
    private var lastClear: Date?
    private var pending: (id: Int, since: Date)?

    mutating func update(_ fix: CLLocation, stops: [Stop], now: Date, movement: Movement = Movement()) -> Estimate? {
        guard abs(now.timeIntervalSince(fix.timestamp)) <= 10,
              history.last.map({ $0.timestamp < fix.timestamp }) ?? true else { return nil }
        if !(0...35).contains(fix.horizontalAccuracy) {
            return lostSignal(at: now)
        }
        if let last = history.last, fix.timestamp.timeIntervalSince(last.timestamp) > 15 { self = Tracker() }
        var result = estimate(fix, stops: stops, now: now, movement: movement)
        if let stop = result.stop, !fallback.contains(where: { $0.id == stop.id }) {
            fallback = [stop] + fallback.prefix(5)
        }
        result.candidates = fallback
        fallbackTime = now
        return result
    }

    func lostSignal(at now: Date) -> Estimate {
        let recent = now.timeIntervalSince(fallbackTime) <= 25 ? fallback : []
        return Estimate(stop: nil, title: recent.isEmpty ? "Czekam na sygnał GPS…" : "Słaby GPS · ostatnia lokalizacja",
                        motion: .unknown, candidates: recent, expires: recent.isEmpty ? nil : fallbackTime.addingTimeInterval(25))
    }

    private mutating func estimate(_ fix: CLLocation, stops: [Stop], now: Date, movement: Movement) -> Estimate {
        let age: (CLLocation) -> Double = { fix.timestamp.timeIntervalSince($0.timestamp) }
        history.removeAll { age($0) > 15 }
        history.append(fix)
        let speeds = history.filter { age($0) <= 6 && $0.speed >= 0 }.map(\.speed).sorted()
        let speed = speeds.isEmpty ? -1 : speeds[speeds.count / 2]
        let detected = movement.resolve(speed: speed, now: now)
        // Keep the ride through short vehicle stops. Walking ends the hold.
        if detected == .riding { rideUntil = now.addingTimeInterval(35) }
        if detected == .walking { rideUntil = .distantPast }
        let motion: Motion = now < rideUntil ? .riding : detected
        // Smooth short GPS jumps. Older points carry less weight while moving.
        let nearby = stops.compactMap { stop -> (stop: Stop, distance: Double, score: Double)? in
            guard abs(stop.stopLat - fix.coordinate.latitude) < 0.002,
                  abs(stop.stopLon - fix.coordinate.longitude) < 0.003 else { return nil }
            let point = stop.point
            let platform = Platform.all[stop.id]
            func metres(_ sample: CLLocation) -> Double {
                platform?.distance(sample) ?? sample.distance(from: point)
            }
            let distance = metres(fix)
            guard distance <= 150 else { return nil }
            var sum = 0.0, weights = 0.0
            for sample in history {
                let weight = exp(-age(sample) / (motion == .still ? 6 : 2.5)) / max(3, sample.horizontalAccuracy)
                sum += weight * metres(sample)
                weights += weight
            }
            return (stop, distance, sum / weights)
        }.sorted { $0.score < $1.score }
        fallback = []
        guard let best = nearby.first else {
            current = nil
            visited = nil
            closest = nil
            pending = nil
            crossing = nil
            return Estimate(stop: nil, title: "Brak przystanku w promieniu 150 m", motion: motion)
        }
        // Keep the displayed order stable even if GPS alternates across the road.
        let radius = max(15, fix.horizontalAccuracy * 1.4)
        fallback = nearby.filter {
            $0.stop.stopName == best.stop.stopName || $0.score <= best.score + radius
        }.prefix(6).map(\.stop).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let gap = nearby.dropFirst().first.map { $0.score - best.score } ?? 300
        let clear = gap > max(3, fix.horizontalAccuracy * 1.4) && fix.horizontalAccuracy <= 20
        // Confirm a crossing only after remaining beside the other platform.
        if let visited, visited != best.stop.id, best.distance <= 5, clear {
            if crossing?.id != best.stop.id { crossing = (best.stop.id, fix.timestamp) }
        } else { crossing = nil }
        let crossed = crossing.map { fix.timestamp.timeIntervalSince($0.since) >= 3 } ?? false
        // A stopped person cannot switch platforms because of a single GPS jump.
        if motion == .still, let id = current, let locked = nearby.first(where: { $0.stop.id == id }),
           locked.distance <= 22, let lastClear, fix.timestamp.timeIntervalSince(lastClear) <= 25,
           id != best.stop.id {
            pending = nil
            return Estimate(stop: locked.stop, title: "Prawdopodobny przystanek", motion: motion,
                            distance: locked.distance, margin: -gap)
        }
        // Keep a departure separate from arriving at the neighbouring platform.
        if let previous = nearby.first(where: { $0.stop.id == visited }),
           let closest, motion == .walking, previous.distance > closest + max(6, fix.horizontalAccuracy * 1.5),
           !crossed, best.stop.stopName == previous.stop.stopName,
           !history.contains(where: { sample in
               guard age(sample) >= 3, age(sample) <= 9 else { return false }
               let old = Platform.all[previous.stop.id]?.distance(sample) ?? sample.distance(from: previous.stop.point)
               return old > previous.distance + max(4, fix.horizontalAccuracy)
           }) {
            pending = nil
            current = nil
            return Estimate(stop: nil, title: "Oddalasz się od przystanku " + previous.stop.stopName,
                            motion: motion, distance: previous.distance, margin: gap)
        }
        if motion == .riding || !nearby.contains(where: {
            $0.stop.id == visited && $0.stop.stopName == best.stop.stopName
        }) {
            visited = nil
            closest = nil
        }
        let onMappedPlatform = current == nil && visited == nil && Platform.all[best.stop.id] != nil
            && best.distance <= 2 && fix.horizontalAccuracy <= 5
        let decisive = clear && (onMappedPlatform || gap >= max(7, 2 * fix.horizontalAccuracy))
        if clear {
            if pending?.id != best.stop.id { pending = (best.stop.id, fix.timestamp) }
            let confirmed = pending.map { fix.timestamp.timeIntervalSince($0.since) >= 2 } ?? false
            if crossed || decisive || current == best.stop.id || confirmed {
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
            let title = motion == .riding ? "W pobliżu trasy" : sameName ? "Ustalam kierunek…" : "Przystanki w pobliżu"
            return Estimate(stop: nil, title: title, motion: motion, distance: best.distance, margin: gap)
        }
        let certain = clear && best.stop.id == chosen.stop.id
        let point = chosen.stop.point
        // Course is useful for approach, not for inferring the vehicle's direction.
        let north = point.coordinate.latitude - fix.coordinate.latitude
        let east = (point.coordinate.longitude - fix.coordinate.longitude) * cos(fix.coordinate.latitude * .pi / 180)
        let toward = fix.course < 0 || cos(atan2(east, north) - fix.course * .pi / 180) > 0
        let approaching = toward && history.contains {
            let oldDistance = Platform.all[chosen.stop.id]?.distance($0) ?? $0.distance(from: point)
            return age($0) >= 3 && oldDistance > chosen.distance + max(5, fix.horizontalAccuracy)
        }
        let title: String
        if !certain {
            title = "Prawdopodobny przystanek"
        } else if motion != .riding && chosen.distance + fix.horizontalAccuracy <= 20 {
            if visited != chosen.stop.id {
                visited = chosen.stop.id
                closest = chosen.distance
            }
            closest = min(closest ?? chosen.distance, chosen.distance)
            title = "Jesteś na przystanku"
        } else if approaching && motion == .walking {
            title = "Zbliżasz się do przystanku"
        } else {
            title = "Najbliższy przystanek"
        }
        return Estimate(stop: chosen.stop, title: title, motion: motion, distance: chosen.distance, margin: gap)
    }
}
