import CoreLocation
import AVFoundation
import Combine

@MainActor
final class Guide: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate, @preconcurrency AVSpeechSynthesizerDelegate {
    private let log = FieldLog.shared
    private let gps = CLLocationManager()
    private let voice = AVSpeechSynthesizer()
    @Published var stops = [Stop]()
    @Published var selected: Stop?
    @Published var status = "Pobieram przystanki…"
    @Published var message = ""
    @Published var trips = [Departure]()
    @Published var routes = [String: [Int]]()
    private var names = [Int: String]()

    @Published var loading = false
    func load() async {
        guard !loading, stops.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            let all = try await ZTM.stops()
            names = Dictionary(all.map { ($0.id, $0.stopName) }, uniquingKeysWith: { first, _ in first })
            stops = all.filter(\.available).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            log.record("stops", "\(stops.count) przystanków")
            if stops.isEmpty {
                status = "Brak przystanków w bazie ZTM."
            } else {
                locate()
            }
        } catch { status = "Nie udało się pobrać przystanków ZTM." }
    }

    func choose(_ stop: Stop) {
        log.record("choice", stop.name, ["id": stop.id, "previous": selected?.id ?? -1])
        manual = true
        gps.stopUpdatingLocation()
        distanceText = ""
        display(stop, "Wybrany ręcznie")
    }

    func monitor(_ id: Int) async {
        while !Task.isCancelled {
            do {
                let board = try await ZTM.board(id)
                guard !Task.isCancelled, selected?.id == id else { return }
                trips = board.upcoming
                message = trips.isEmpty ? "Brak najbliższych odjazdów w ZTM." : ""
            } catch {
                guard !Task.isCancelled else { return }
                trips = []
                message = "Brak aktualnych danych ZTM. Ponawiam za chwilę."
            }
            try? await Task.sleep(for: .seconds(20))
        }
    }

    @Published var lines: LineIndex?
    var lineNames: [String] {
        guard let selected else { return [] }
        return (lines ?? LineIndex()).names(at: selected.id, upcoming: trips.map(\.routeShortName))
    }

    var lineSummary: String {
        let names = lineNames
        guard !names.isEmpty else { return "" }
        return (lines == nil ? "Wkrótce: " : "Linie: ") + names.joined(separator: ", ")
    }

    private func onward(_ trip: Departure) -> ArraySlice<Int>? {
        guard let id = selected?.id, let path = routes[trip.key],
              let i = path.firstIndex(of: id), i == path.lastIndex(of: id) else { return nil }
        return path.dropFirst(i + 1)
    }

    func next(_ trip: Departure) -> String? {
        onward(trip)?.first.flatMap { names[$0] }
    }

    @Published var reading = false
    @Published var manual = false
    @Published var distanceText = ""
    private var tracker = Tracker()
    private var active = false

    override init() {
        super.init()
        gps.delegate = self
        gps.desiredAccuracy = kCLLocationAccuracyBest
        gps.pausesLocationUpdatesAutomatically = false
        voice.delegate = self
    }

    func setActive(_ value: Bool) {
        active = value
        if !active {
            gps.stopUpdatingLocation()
            stopReading()
        } else if !manual && !stops.isEmpty {
            locate()
        }
    }

    func locate() {
        manual = false
        tracker = Tracker()
        distanceText = ""
        display(nil, "Ustalam Twoją pozycję…")
        guard active else { return }
        log.record("locate", "Uprawnienia \(gps.authorizationStatus.rawValue), precyzja \(gps.accuracyAuthorization.rawValue)")
        switch gps.authorizationStatus {
        case .notDetermined: gps.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            if gps.accuracyAuthorization == .reducedAccuracy {
                status = "Włącz dokładną lokalizację w Ustawieniach."
            } else { gps.startUpdatingLocation() }
        default: status = "Brak dostępu do lokalizacji. Możesz go włączyć w Ustawieniach."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if active && !manual && !stops.isEmpty { locate() }
    }

    private func display(_ stop: Stop?, _ title: String) {
        if selected?.id != stop?.id {
            stopReading()
            trips = []
            message = "Pobieram odjazdy…"
            selected = stop
        }
        if status != title { status = title }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active, !manual, let fix = locations.last else { return }
        let sampled = log.sample(fix)
        guard let result = tracker.update(fix, stops: stops, now: Date(), movement: log.motion.movement) else { return }
        if sampled || selected?.id != result.stop?.id || status != result.title {
            log.record("result", result.title + " " + (result.stop?.name ?? ""),
                       ["id": result.stop?.id ?? -1, "distance_m": result.distance ?? -1,
                        "platform_way": Platform.all[result.stop?.id ?? -1]?.way ?? -1, "margin_m": result.margin ?? -1, "motion": result.motion.rawValue,
                        "fix_unix": fix.timestamp.timeIntervalSince1970])
        }
        distanceText = result.distance.map { "ok.\u{00a0}\(max(1, Int($0.rounded())))\u{00a0}m" } ?? ""
        display(result.stop, result.title)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        log.record("gpsError", error.localizedDescription)
        if active && !manual {
            distanceText = ""
            display(nil, "Czekam na sygnał GPS…")
        }
    }

    func stopReading() {
        voice.stopSpeaking(at: .immediate)
        reading = false
    }

    func read() {
        if reading { stopReading(); return }
        var words = "\(status). "
        if let selected {
            words += "\(distanceText). \(selected.name). "
            if !lineSummary.isEmpty { words += lineSummary + ". " }
            words += message + " "
            for trip in trips.prefix(3) {
                words += "Linia \(trip.routeShortName). Kierunek \(trip.headsign). "
                if let name = next(trip) { words += "Następny przystanek \(name). " }
                words += (trip.live ? "Prognoza " : "Według rozkładu ") + trip.remaining(Date(), spoken: true) + ". "
            }
        }
        log.record("speech", words)
        let speech = AVSpeechUtterance(string: words)
        speech.voice = AVSpeechSynthesisVoice(language: "pl-PL")
        speech.rate = 0.45
        reading = true
        voice.speak(speech)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        reading = false
    }
}
