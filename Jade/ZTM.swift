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

struct Departure: Decodable {
    let routeId, tripId: Int
    let routeShortName, headsign, status: String
    let estimatedTime, theoreticalTime: Date
    var live: Bool { status == "REALTIME" }
    var expected: Date { live ? estimatedTime : theoreticalTime }
    var key: String { "\(routeId)-\(tripId)" }
    func remaining(_ now: Date, spoken: Bool = false) -> String {
        let n = Int(ceil(expected.timeIntervalSince(now) / 60))
        if n <= 0 { return "teraz" }
        if !spoken { return "za \(n) min" }
        let unit = n == 1 ? "minutę" : (2...4).contains(n % 10) && !(12...14).contains(n % 100) ? "minuty" : "minut"
        return "za \(n) \(unit)"
    }
}

enum ZTM {
    struct Stations: Decodable { let stops: [Stop] }
    struct Board: Decodable {
        let lastUpdate: Date
        let departures: [Departure]
        var upcoming: [Departure] {
            departures.filter {
                ["REALTIME", "SCHEDULED"].contains($0.status) && $0.expected.timeIntervalSinceNow > -15
            }.sorted { $0.expected < $1.expected }
        }
    }
    struct Segment: Decodable {
        let routeId, tripId, stopId, stopSequence: Int
        let passenger: Bool?
    }
    struct Routes: Decodable { let stopsInTrip: [Segment] }
    static let base = "https://ckan.multimediagdansk.pl/dataset/c24aa637-3619-4dc2-a171-a23eec8f2172/resource/"
    static let zone = TimeZone(identifier: "Europe/Warsaw")!

    static func fetch<T: Decodable>(_ url: String) async throws -> T {
        let started = Date()
        do {
            let (data, response) = try await URLSession.shared.data(from: URL(string: url)!)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw NSError(domain: "HTTP", code: code) }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let result = try decoder.decode(T.self, from: data)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            await FieldLog.shared.record("http", "\(url.split(separator: "/").last ?? "") · \(elapsed) ms", ["bytes": data.count])
            return result
        } catch {
            await FieldLog.shared.record("networkError", "\(url) · \(error)")
            throw error
        }
    }

    static func stops() async throws -> [Stop] {
        let result: Stations = try await fetch(base + "d3e96eb6-25ad-4d6c-8651-b1eb39155945/download/stopsingdansk.json")
        return result.stops
    }

    static func board(_ id: Int) async throws -> Board {
        let result: Board = try await fetch("https://ckan2.multimediagdansk.pl/departures?stopId=\(id)")
        let rows: [[String: Any]] = result.departures.map {
            ["line": $0.routeShortName, "route": $0.key, "direction": $0.headsign,
             "status": $0.status, "planned": $0.theoreticalTime.ISO8601Format(),
             "estimated": $0.estimatedTime.ISO8601Format()]
        }
        await FieldLog.shared.record("board", "Słupek \(id) · \(rows.count) odjazdów",
                                     ["stop": id, "updated": result.lastUpdate.ISO8601Format(), "trips": rows])
        guard abs(result.lastUpdate.timeIntervalSinceNow) < 180 else { throw URLError(.badServerResponse) }
        return result
    }

    static func day() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    static func routes(for day: String) async throws -> [String: [Int]] {
        let file = URL.cachesDirectory.appending(path: "routes-\(day).json")
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: [Int]].self, from: data) { return saved }
        let days: [String: Routes] = try await fetch(base + "3115d29d-b763-4af5-93f6-763b835967d6/download/stopsintrip.json")
        guard let today = days[day] else { throw URLError(.resourceUnavailable) }
        let grouped = Dictionary(grouping: today.stopsInTrip.filter { $0.passenger != false }) {
            "\($0.routeId)-\($0.tripId)"
        }
        let routes = grouped.mapValues { $0.sorted { $0.stopSequence < $1.stopSequence }.map(\.stopId) }
        try? JSONEncoder().encode(routes).write(to: file, options: .atomic)
        return routes
    }
}
