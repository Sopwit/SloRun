import Foundation
import Observation

@MainActor @Observable
final class RunPreferences {
    @ObservationIgnored private let defaults: UserDefaults
    var distanceUnit: DistanceUnit { didSet { defaults.set(distanceUnit.rawValue, forKey: "run.distanceUnit.v1") } }
    var showWeather: Bool { didSet { defaults.set(showWeather, forKey: "run.showWeather.v1") } }
    var autoPause: Bool { didSet { defaults.set(autoPause, forKey: "run.autoPause") } }
    var kilometerAlerts: Bool { didSet { defaults.set(kilometerAlerts, forKey: "run.kilometerAlerts") } }
    var defaultGoal: RunGoal {
        didSet {
            if defaultGoal.isValid, let data = try? JSONEncoder().encode(defaultGoal) {
                defaults.set(data, forKey: "run.defaultGoal.v1")
            }
        }
    }
    var assistant: AssistantPreferences {
        didSet {
            if let data = try? JSONEncoder().encode(assistant) {
                defaults.set(data, forKey: "run.assistant.v1")
            }
        }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        distanceUnit = DistanceUnit(rawValue: defaults.string(forKey: "run.distanceUnit.v1") ?? "") ?? .kilometers
        showWeather = defaults.bool(forKey: "run.showWeather.v1")
        autoPause = defaults.bool(forKey: "run.autoPause")
        kilometerAlerts = defaults.object(forKey: "run.kilometerAlerts") as? Bool ?? true
        let goal = defaults.data(forKey: "run.defaultGoal.v1").flatMap { try? JSONDecoder().decode(RunGoal.self, from: $0) }
        if let goal, goal.isValid { defaultGoal = goal } else { defaultGoal = .open }
        let storedAssistant = defaults.data(forKey: "run.assistant.v1").flatMap {
            try? JSONDecoder().decode(AssistantPreferences.self, from: $0)
        }
        assistant = storedAssistant ?? AssistantPreferences()
    }
}
