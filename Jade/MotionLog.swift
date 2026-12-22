import CoreMotion
import Combine

@MainActor
final class MotionLog: ObservableObject {
    private(set) var movement = Movement()
    private let activity = CMMotionActivityManager()
    private let pedometer = CMPedometer()
    private var run: UUID?
    @Published private(set) var activityText = "Wstrzymano"
    @Published private(set) var stepText = "Wstrzymano"

    func update(active: Bool, log: FieldLog) {
        movement = Movement()
        if run != nil {
            activity.stopActivityUpdates()
            pedometer.stopUpdates()
            run = nil
        }
        guard active else {
            activityText = "Wstrzymano"
            stepText = "Wstrzymano"
            return
        }
        let token = UUID()
        run = token
        let start = Date()
        let canClassify = CMMotionActivityManager.isActivityAvailable()
        let canCount = CMPedometer.isStepCountingAvailable()
        let denied = [CMAuthorizationStatus.denied, .restricted]
        let allowActivity = canClassify && !denied.contains(CMMotionActivityManager.authorizationStatus())
        let allowSteps = canCount && !denied.contains(CMPedometer.authorizationStatus())
        activityText = allowActivity ? "Czekam na pomiar" : canClassify ? "Brak zgody" : "Niedostępna"
        stepText = allowSteps ? "Czekam na pomiar" : canCount ? "Brak zgody" : "Niedostępny"
        log.record("motionStart", "Aktywność: \(activityText), krokomierz: \(stepText)",
                   ["run": token.uuidString, "start_unix": start.timeIntervalSince1970,
                    "activity": allowActivity, "steps": allowSteps])
        if allowActivity {
            activity.startActivityUpdates(to: .main) { [weak self, weak log] value in
                Task { @MainActor in
                    guard let self, self.run == token, let log, let value else { return }
                    let flags = [(value.stationary, "stationary", "Postój"), (value.walking, "walking", "Chód"),
                                 (value.running, "running", "Bieg"), (value.cycling, "cycling", "Rower"),
                                 (value.automotive, "automotive", "Pojazd"), (value.unknown, "unknown", "Nieznana")]
                        .filter { $0.0 }
                    let confidence: String
                    switch value.confidence {
                    case .high: confidence = "wysoka"
                    case .medium: confidence = "średnia"
                    case .low: confidence = "niska"
                    @unknown default: confidence = "nieznana"
                    }
                    let label = flags.isEmpty ? "Nieznana" : flags.map { $0.2 }.joined(separator: ", ")
                    self.movement.classify(flags.map { $0.1 }, confidence: value.confidence.rawValue, at: Date())
                    self.activityText = "\(label) · pewność \(confidence)"
                    log.record("activity", self.activityText, ["run": token.uuidString,
                        "start_unix": value.startDate.timeIntervalSince1970,
                        "types": flags.map { $0.1 }, "confidence": value.confidence.rawValue])
                }
            }
        }
        if allowSteps {
            pedometer.startUpdates(from: start) { [weak self, weak log] value, error in
                Task { @MainActor in
                    guard let self, self.run == token, let log else { return }
                    guard let value else {
                        self.stepText = error?.localizedDescription ?? "Brak pomiaru"
                        log.record("pedometerError", self.stepText)
                        return
                    }
                    var fields: [String: Any] = ["run": token.uuidString,
                        "start_unix": value.startDate.timeIntervalSince1970,
                        "end_unix": value.endDate.timeIntervalSince1970, "steps": value.numberOfSteps]
                    fields["distance_m"] = value.distance
                    fields["cadence_steps_s"] = value.currentCadence
                    fields["pace_s_m"] = value.currentPace
                    fields["floors_up"] = value.floorsAscended
                    fields["floors_down"] = value.floorsDescended
                    self.movement.count(value.numberOfSteps.intValue, at: value.endDate)
                    self.stepText = "Kroki: \(value.numberOfSteps)" + (value.distance.map { " · \($0.intValue) m" } ?? "")
                    log.record("pedometer", self.stepText, fields)
                }
            }
        }
    }
}
