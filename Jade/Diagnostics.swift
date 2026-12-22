import SwiftUI
import CoreLocation

@MainActor
final class FieldLog: NSObject, ObservableObject {
    static let shared = FieldLog()
    let motion = MotionLog()
    private var active = false
    private let session = UUID().uuidString
    private let folder = URL.applicationSupportDirectory.appending(path: "FieldLog", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "Jade.jsonl") }
    private var previous: URL { folder.appending(path: "Previous.jsonl") }
    private let export = URL.temporaryDirectory.appending(path: "Jade-diagnostyka.jsonl")
    private let fm = FileManager.default
    private var lastSample = Date.distantPast
    @Published private(set) var recent = [String]()
    @Published var problem: String?
    @Published var enabled = !UserDefaults.standard.bool(forKey: "logDisabled") {
        didSet {
            UserDefaults.standard.set(!enabled, forKey: "logDisabled")
            motion.update(active: active, log: self)
            record("start", version)
        }
    }

    var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "Jade \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?")) · \(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)"
    }

    override init() {
        super.init()
        try? fm.removeItem(at: export)
        record("start", version)
    }

    func scene(_ phase: ScenePhase) {
        active = phase == .active
        motion.update(active: active, log: self)
        record("scene", String(describing: phase))
    }

    func sample(_ fix: CLLocation) -> Bool {
        guard enabled, Date().timeIntervalSince(lastSample) >= 5 else { return false }
        lastSample = Date()
        position(fix, event: "sample")
        return true
    }

    func position(_ fix: CLLocation, event: String) {
        record(event, "GPS ±\(Int(fix.horizontalAccuracy)) m", [
            "lat": fix.coordinate.latitude, "lon": fix.coordinate.longitude,
            "accuracy_m": fix.horizontalAccuracy, "altitude_m": fix.altitude,
            "speed_mps": fix.speed, "course_deg": fix.course,
            "fix_unix": fix.timestamp.timeIntervalSince1970,
            "simulated": fix.sourceInformation?.isSimulatedBySoftware ?? false
        ])
    }

    func record(_ event: String, _ detail: String, _ fields: [String: Any] = [:]) {
        guard enabled else { return }
        do {
            var directory = folder
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let now = Date()
            let entry: [String: Any] = ["time": now.ISO8601Format(), "session": session,
                                        "event": event, "detail": detail, "data": fields]
            var data = try JSONSerialization.data(withJSONObject: entry)
            data.append(10)
            if (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 >= 5_000_000 {
                if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                try fm.moveItem(at: file, to: previous)
            }
            if fm.fileExists(atPath: file.path) {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: file, options: [.atomic, .completeFileProtection])
            }
            recent = ["\(now.formatted(date: .omitted, time: .standard)) · \(event) · \(detail)"] + recent.prefix(49)
        } catch { problem = error.localizedDescription }
    }

    func snapshot() -> URL? {
        do {
            var data = Data()
            for url in [previous, file] where fm.fileExists(atPath: url.path) {
                data.append(try Data(contentsOf: url))
            }
            guard !data.isEmpty else { problem = "Dziennik jest pusty."; return nil }
            try data.write(to: export, options: [.atomic, .completeFileProtection])
            return export
        } catch { problem = error.localizedDescription; return nil }
    }

    func clear() {
        do {
            for url in [previous, file, export] where fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
            recent = []
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

struct Diagnostics: View {
    @ObservedObject var log: FieldLog
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var confirm = false
    @State private var snapshot: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(log.version)
                    Toggle("Zapisuj diagnostykę", isOn: $log.enabled)
                    Text("Dokładne pozycje GPS co ok. 5 s przy otwartej aplikacji, wybory i dane ZTM. Zapis lokalny do ok. 10 MB. Eksport zawiera historię lokalizacji.")
                    if let problem = log.problem { Text(problem).foregroundStyle(.red) }
                }
                MotionStatus(motion: log.motion)
                Section("Notatka z terenu") {
                    TextField("Co się wydarzyło?", text: $note, axis: .vertical)
                    Button("Zapisz notatkę") {
                        log.record("note", note)
                        note = ""
                        snapshot = nil
                    }.disabled(!log.enabled || note.isEmpty)
                }
                Section {
                    Button("Przygotuj eksport JSONL") { snapshot = log.snapshot() }
                    if let snapshot { ShareLink("Udostępnij kopię dziennika", item: snapshot) }
                    Button("Usuń historię", role: .destructive) { confirm = true }
                }
                if let url = Bundle.main.url(forResource: "Platforms", withExtension: "json") {
                    Section("Geometria peronów") {
                        ShareLink("Udostępnij bazę peronów OSM", item: url)
                        Link("© OpenStreetMap contributors · ODbL 1.0", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    }
                }
                Section("Ostatnie zdarzenia tej sesji") {
                    ForEach(Array(log.recent.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.body.monospacedDigit())
                    }
                }
            }
            .navigationTitle("Diagnostyka")
            .toolbar { Button("Gotowe") { dismiss() } }
            .confirmationDialog("Usunąć lokalne dane diagnostyczne?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Usuń", role: .destructive) { snapshot = nil; log.clear() }
            }
        }
    }
}

private struct MotionStatus: View {
    @ObservedObject var motion: MotionLog

    var body: some View {
        Section("Ruch i kroki") {
            LabeledContent("Aktywność", value: motion.activityText)
            LabeledContent("Krokomierz", value: motion.stepText)
            Text("Kroki liczymy od ostatniego powrotu do aplikacji. Eksport zawiera też dane ruchu z poprzednich sesji.").font(.callout)
        }
    }
}
