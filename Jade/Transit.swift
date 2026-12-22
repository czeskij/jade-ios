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
        log.record("choice", stop.name, ["id": stop.id, "options": choices.map(\.id), "previous": selected?.id ?? -1])
        finish("Gdańsk · Wybrany ręcznie", selection: stop)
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

    @Published var choices = [Nearby]()
    @Published private var previews = [Int: [Departure]]()

    func preview(_ id: Int) async {
        while !Task.isCancelled {
            let board = try? await ZTM.board(id)
            guard !Task.isCancelled, choices.contains(where: { $0.id == id }) else { return }
            previews[id] = board?.upcoming ?? []
            try? await Task.sleep(for: .seconds(30))
        }
    }

    func direction(_ id: Int) -> String {
        guard let trips = previews[id] else { return "Pobieram kierunek…" }
        guard let first = trips.first else { return "Brak danych o kierunku" }
        return "Linia \(first.routeShortName) → \(first.headsign)"
    }

    func details(_ id: Int) -> String? {
        guard let first = previews[id]?.first, let name = next(first, from: id) else { return nil }
        return "Następny: \(name)"
    }

    func next(_ trip: Departure, from stopID: Int? = nil) -> String? {
        guard let id = stopID ?? selected?.id, let path = routes[trip.key],
              let i = path.firstIndex(of: id), i == path.lastIndex(of: id), i+1 < path.count else { return nil }
        return names[path[i+1]]
    }

    @Published var reading = false
    @Published var searching = false

    override init() {
        super.init()
        gps.delegate = self
        gps.desiredAccuracy = kCLLocationAccuracyBest
        voice.delegate = self
    }

    func locate() {
        stopReading()
        choices = []
        previews = [:]
        searching = true
        selected = nil
        trips = []
        status = "Szukam przystanku…"
        log.record("locate", "Uprawnienia \(gps.authorizationStatus.rawValue), precyzja \(gps.accuracyAuthorization.rawValue)")
        switch gps.authorizationStatus {
        case .notDetermined: gps.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: gps.requestLocation()
        default: finish("Brak dostępu do lokalizacji. Możesz go włączyć w Ustawieniach.")
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if searching && manager.authorizationStatus != .notDetermined { locate() }
    }

    func finish(_ message: String, selection: Stop? = nil) {
        stopReading()
        choices = []
        previews = [:]
        searching = false
        if selected?.id != selection?.id { trips = []; self.message = "Pobieram odjazdy…" }
        selected = selection
        log.record("result", message + " " + (selection?.name ?? ""), ["id": selection?.id ?? -1])
        status = message
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard searching else { return }
        if let fix = locations.last { log.position(fix, event: "decisionFix") }
        guard let fix = locations.last, (0...60).contains(fix.horizontalAccuracy),
              abs(fix.timestamp.timeIntervalSinceNow) < 60 else {
            finish("GPS jest za mało dokładny. Spróbuj ponownie.")
            return
        }
        let matches = Nearby.candidates(for: fix, among: stops)
        let nearby = stops.map { ($0, fix.distance(from: $0.point)) }.sorted { $0.1 < $1.1 }
        let distances: [[String: Any]] = nearby.prefix(10).map { stop, distance in
            ["id": stop.id, "name": stop.name, "distance_m": distance, "lat": stop.stopLat, "lon": stop.stopLon]
        }
        log.record("candidates", matches.map { $0.stop.name }.joined(separator: ", "),
                   ["options": matches.map(\.id), "nearest": distances])
        guard let first = matches.first else {
            finish("W promieniu 150 m nie ma przystanku z bazy Gdańska.")
            return
        }
        if matches.count == 1 {
            finish(first.proximity, selection: first.stop)
        } else {
            finish("W którą stronę jedziesz?")
            choices = matches
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        log.record("gpsError", error.localizedDescription)
        if searching { finish("Nie udało się ustalić lokalizacji. Spróbuj ponownie.") }
    }

    func stopReading() {
        voice.stopSpeaking(at: .immediate)
        reading = false
    }

    func read() {
        if reading { stopReading(); return }
        var words = "\(status). "
        for choice in choices {
            words += "\(choice.stop.name). \(direction(choice.id)). \(details(choice.id) ?? ""). "
        }
        if let selected {
            words += "\(selected.name). \(message). "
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
