// swiftc Jade/Nearby.swift Tools/Replay.swift -o /tmp/replay
// /tmp/replay Jade-diagnostyka.jsonl stopsingdansk.json
import CoreLocation

@main
struct Replay {
    struct Catalog: Decodable { let stops: [Stop] }
    static func main() throws {
        let args = CommandLine.arguments
        precondition(args.count == 3, "Expected log and stopsingdansk.json")
        let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let stops = try JSONDecoder().decode(Catalog.self, from: data).stops.filter(\.available)
        precondition(!stops.isEmpty)
        var tracker = Tracker()
        var counts = [String: Int]()
        var last: Stop?
        var total = 0, skipped = 0, identified = 0, verified = 0, choices = 0
        for line in try String(contentsOfFile: args[1], encoding: .utf8).split(separator: "\n") {
            let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let d = row["data"] as! [String: Any]
            let time = row["time"] as! String
            if row["event"] as? String == "start" || row["detail"] as? String == "background" {
                tracker = Tracker()
                last = nil
            }
            if row["event"] as? String == "choice", let id = d["id"] as? Int {
                choices += 1
                if last?.id == id { verified += 1 }
                print(time, "manual", id, "prediction", last?.id ?? -1)
            }
            guard row["event"] as? String == "sample" else { continue }
            let now = ISO8601DateFormatter().date(from: time)!
            let fix = CLLocation(coordinate: .init(latitude: d["lat"] as! Double, longitude: d["lon"] as! Double),
                                 altitude: 0, horizontalAccuracy: d["accuracy_m"] as! Double, verticalAccuracy: -1,
                                 course: d["course_deg"] as! Double, speed: d["speed_mps"] as! Double,
                                 timestamp: Date(timeIntervalSince1970: d["fix_unix"] as! Double))
            total += 1
            guard let result = tracker.update(fix, stops: stops, now: now) else {
                skipped += 1
                continue
            }
            counts[result.title, default: 0] += 1
            if result.stop != nil { identified += 1 }
            if result.stop?.id != last?.id { print(time, result.stop?.name ?? "?", result.title) }
            last = result.stop
        }
        print("samples", total, "assigned", identified, "skipped", skipped, "choices matched", verified, "/", choices, counts)
    }
}
