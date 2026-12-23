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
        signalTimeout?.cancel()
        signalTimeout = nil
        manual = true
        gps.stopUpdatingLocation()
        distanceText = ""
        display(stop, "Wybrany ręcznie")
    }

    @Published private(set) var options: [Stop] = []
    @Published private var boards: [Int: [Departure]] = [:]
    @Published private var failures = Set<Int>()
    private var workers = [Int: Task<Void, Never>]()
    private var started = ProcessInfo.processInfo.systemUptime
    private var measured = Set<String>()
    @Published private(set) var previousID: Int?
    private var signalTimeout: Task<Void, Never>?

    var trips: [Departure] { selected.flatMap { boards[$0.id] } ?? [] }
    var message: String { selected.map { notice($0.id) } ?? "" }
    func departures(_ id: Int) -> [Departure] { boards[id] ?? [] }

    func notice(_ id: Int) -> String {
        if failures.contains(id) { return "Brak aktualnych danych ZTM. Ponawiam za chwilę." }
        guard let rows = boards[id] else { return "Pobieram odjazdy…" }
        return rows.isEmpty ? "Brak najbliższych odjazdów w ZTM." : ""
    }

    func visible(_ event: String, id: Int) {
        guard active, measured.insert(event).inserted else { return }
        let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        log.record(event, "\(ms) ms", ["elapsed_ms": ms, "stop": id, "confirmed": selected != nil])
    }

    private func watch(_ stops: [Stop]) {
        let ids = Set(stops.map(\.id))
        for id in Set(workers.keys).subtracting(ids) {
            workers.removeValue(forKey: id)?.cancel()
            boards[id] = nil
            failures.remove(id)
        }
        for id in ids where workers[id] == nil {
            workers[id] = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        let board = try await ZTM.board(id)
                        guard !Task.isCancelled else { return }
                        self?.failures.remove(id)
                        self?.boards[id] = board.upcoming
                    } catch {
                        guard !Task.isCancelled else { return }
                        self?.boards[id] = nil
                        self?.failures.insert(id)
                    }
                    try? await Task.sleep(for: .seconds(20))
                }
            }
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
        guard active != value else { return }
        active = value
        signalTimeout?.cancel()
        signalTimeout = nil
        if active {
            started = ProcessInfo.processInfo.systemUptime
            measured.removeAll()
            if manual, let selected { watch([selected]) }
        } else { watch([]) }
        if !active {
            gps.stopUpdatingLocation()
            stopReading()
        } else if !manual && !stops.isEmpty {
            locate()
        }
    }

    func locate() {
        manual = false
        previousID = nil
        signalTimeout?.cancel()
        signalTimeout = nil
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

    private func display(_ stop: Stop?, _ title: String, nearby: [Stop] = []) {
        let visible = stop == nil ? nearby : []
        if selected?.id != stop?.id || visible.map(\.id) != options.map(\.id) {
            stopReading()
            selected = stop
            options = visible
        }
        if status != title { status = title }
        if active {
            var targets = nearby
            if let stop {
                targets = [stop] + nearby.filter { $0.id != stop.id && $0.stopName == stop.stopName }.prefix(2)
            }
            watch(targets)
        }
    }

    private func show(_ result: Estimate) {
        distanceText = result.distance.map { "ok.\u{00a0}\(max(1, Int($0.rounded())))\u{00a0}m" } ?? ""
        if let id = result.stop?.id {
            previousID = id
        } else if !result.candidates.contains(where: { $0.id == previousID }) || result.motion == .riding {
            previousID = nil
        }
        display(result.stop, result.title, nearby: result.candidates)
        if let expires = result.expires, signalTimeout == nil {
            signalTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, expires.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                self?.display(nil, "Czekam na sygnał GPS…")
                self?.signalTimeout = nil
            }
        } else if result.expires == nil {
            signalTimeout?.cancel()
            signalTimeout = nil
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active, !manual, let fix = locations.last else { return }
        let sampled = log.sample(fix)
        guard let result = tracker.update(fix, stops: stops, now: Date(), movement: log.motion.movement) else { return }
        if sampled || selected?.id != result.stop?.id || status != result.title {
            log.record("result", result.title + " " + (result.stop?.name ?? ""),
                       ["id": result.stop?.id ?? -1, "options": result.departureStops.map(\.id), "distance_m": result.distance ?? -1,
                        "platform_way": Platform.all[result.stop?.id ?? -1]?.way ?? -1, "margin_m": result.margin ?? -1, "motion": result.motion.rawValue,
                        "fix_unix": fix.timestamp.timeIntervalSince1970])
        }
        show(result)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        log.record("gpsError", error.localizedDescription)
        if active && !manual {
            show(tracker.lostSignal(at: Date()))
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
        for option in options {
            if option.id == previousID { words += "Ostatnio rozpoznany przystanek. " }
            words += "\(option.name). \(notice(option.id)) "
            for trip in departures(option.id).prefix(2) {
                words += "Linia \(trip.routeShortName). Kierunek \(trip.headsign). \(trip.remaining(Date(), spoken: true)). "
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
