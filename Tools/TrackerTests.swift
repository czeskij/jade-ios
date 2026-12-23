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
        let time = Date(timeIntervalSince1970: 200)
        var signals = Movement()
        signals.classify(["stationary"], confidence: 2, at: time)
        precondition(signals.resolve(speed: 1.1, now: time) == .still)
        signals.count(10, at: time)
        signals.count(14, at: time.addingTimeInterval(3))
        precondition(signals.resolve(speed: 0, now: time.addingTimeInterval(4)) == .walking)
        precondition(signals.resolve(speed: 0, now: time.addingTimeInterval(20)) == .still)
        signals.classify(["stationary", "automotive"], confidence: 2, at: time)
        precondition(signals.resolve(speed: 0, now: time) == .riding)

        let square = Platform(way: 0, points: [[54,18], [54,18.001], [54.001,18.001], [54.001,18], [54,18]])
        precondition(square.distance(CLLocation(latitude: 54.0005, longitude: 18.0005)) == 0)
        precondition((10...12).contains(square.distance(CLLocation(latitude: 53.9999, longitude: 18.0005))))
        precondition(Platform.all[2224]?.way == 841701275)
        precondition(Platform.all[2223]?.way == 841701274)
        precondition(sample(200, 54)?.stop?.id == 1)
        precondition(sample(205, 54.00018)?.stop?.id == 1)
        precondition(sample(225, 54, speed: 1)?.stop?.id == 1)
        precondition(sample(230, 54.00019, speed: 1)?.title.hasPrefix("Oddalasz") == true)
        precondition(sample(235, 54.0002, speed: 1)?.stop?.id == 2)
        tracker = Tracker()
        let split = sample(300, 54.0001)
        precondition(split?.stop == nil && split?.departureStops.map(\.id) == [1, 2])
        precondition(sample(305, 54)?.stop?.id == 1)
        precondition(sample(311, 54, error: 60)?.departureStops.contains { $0.id == 1 } == true)
        precondition(sample(331, 54, error: 60)?.departureStops.isEmpty == true)
        precondition(sample(350, 54, speed: 8)?.motion == .riding)
        precondition(sample(358, 54, speed: 0)?.motion == .riding)
        precondition(sample(366, 54, speed: 0)?.motion == .riding)
        precondition(sample(374, 54, speed: 1.4)?.motion == .walking)
        print("Tracker checks passed")
    }
}
