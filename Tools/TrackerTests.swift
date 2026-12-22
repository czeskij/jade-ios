// swiftc Jade/Nearby.swift Tools/TrackerTests.swift -o /tmp/tracker-tests && /tmp/tracker-tests
import CoreLocation

@main
struct TrackerTests {
    static func main() {
        var tracker = Tracker()
        let stops = [1, 2].map { id in
            Stop(stopId: id, stopCode: "0\(id)", stopName: "Test", type: "BUS", zoneName: "Gdańsk",
                 stopLat: 54 + Double(id - 1) * 0.0002, stopLon: 18, nonpassenger: 0, virtual: 0, depot: 0)
        }
        func sample(_ seconds: Double, _ latitude: Double, speed: Double = 0, error: Double = 3) -> Estimate? {
            let time = Date(timeIntervalSince1970: seconds)
            let fix = CLLocation(coordinate: .init(latitude: latitude, longitude: 18), altitude: 0,
                                 horizontalAccuracy: error, verticalAccuracy: -1,
                                 course: -1, speed: speed, timestamp: time)
            return tracker.update(fix, stops: stops, now: time)
        }
        precondition(sample(0, 54.0001)?.stop == nil)
        precondition(sample(5, 54)?.stop?.id == 1)
        precondition(sample(6, 54.0001, error: 15)?.stop?.id == 1)
        precondition(sample(5, 54.0002) == nil)
        precondition(sample(25, 54.0002)?.stop?.id == 2)
        precondition(sample(45, 54, speed: 10)?.motion == .riding)
        precondition(sample(65, 53.9992, speed: 1)?.motion == .walking)
        precondition(sample(70, 53.9994, speed: 1)?.title == "Zbliżasz się do przystanku")
        precondition(sample(90, 54)?.motion == .still)
        precondition(sample(110, 54, error: 50)?.stop == nil)
        precondition(sample(130, 55)?.stop == nil)
        print("Tracker checks passed")
    }
}
