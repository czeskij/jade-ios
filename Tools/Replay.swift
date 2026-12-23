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
        var movement = Movement()
        precondition(!Platform.all.isEmpty)
        var counts = [String: Int]()
        var last: Stop?
        var available = 0, total = 0, skipped = 0, identified = 0, verified = 0, choices = 0
        for line in try String(contentsOfFile: args[1], encoding: .utf8).split(separator: "\n") {
            let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let d = row["data"] as! [String: Any]
            let time = row["time"] as! String
            if row["event"] as? String == "start" || row["detail"] as? String == "background" {
                tracker = Tracker()
                movement = Movement()
                last = nil
            }
            if row["event"] as? String == "choice", let id = d["id"] as? Int {
                choices += 1
                if last?.id == id { verified += 1 }
                print(time, "manual", id, "prediction", last?.id ?? -1)
            }
            let now = ISO8601DateFormatter().date(from: time)!
            switch row["event"] as? String {
            case "motionStart": movement = Movement()
            case "activity":
                movement.classify(d["types"] as! [String], confidence: d["confidence"] as! Int, at: now)
            case "pedometer":
                movement.count(d["steps"] as! Int, at: Date(timeIntervalSince1970: d["end_unix"] as! Double))
            default: break
            }
            guard row["event"] as? String == "sample" else { continue }
            let fix = CLLocation(coordinate: .init(latitude: d["lat"] as! Double, longitude: d["lon"] as! Double),
                                 altitude: 0, horizontalAccuracy: d["accuracy_m"] as! Double, verticalAccuracy: -1,
                                 course: d["course_deg"] as! Double, speed: d["speed_mps"] as! Double,
                                 timestamp: Date(timeIntervalSince1970: d["fix_unix"] as! Double))
            total += 1
            guard let result = tracker.update(fix, stops: stops, now: now, movement: movement) else {
                skipped += 1
                continue
            }
            counts[result.title, default: 0] += 1
            if result.stop != nil { identified += 1 }
            if !result.departureStops.isEmpty { available += 1 }
            print(time, result.stop?.name ?? "?", result.title, result.motion.rawValue, result.departureStops.map(\.id))
            last = result.stop
        }
        print("samples", total, "withStops", available, "assigned", identified, "skipped", skipped, "choices matched", verified, "/", choices, counts)
    }
}
