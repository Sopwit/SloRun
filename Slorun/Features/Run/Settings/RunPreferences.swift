import Foundation
import Observation

/// Backward-compatible user preferences for Live Activities, Widgets, and Local Training Reminders.
nonisolated struct PlatformIntegrationPreferences: Codable, Equatable, Sendable {
    var liveActivitiesEnabled: Bool = true
    var redactLiveActivityOnLockScreen: Bool = false
    var widgetPrivacyMode: WidgetPrivacyMode = .standard
    /// Opt-in only; never enabled automatically on first launch.
    var trainingRemindersEnabled: Bool = false
    var reminderHour: Int = 8
    var reminderMinute: Int = 0
    /// Optional per-workout reminder opt-outs within an active plan.
    var mutedWorkoutReminderIDs: Set<UUID> = []

    init(
        liveActivitiesEnabled: Bool = true,
        redactLiveActivityOnLockScreen: Bool = false,
        widgetPrivacyMode: WidgetPrivacyMode = .standard,
        trainingRemindersEnabled: Bool = false,
        reminderHour: Int = 8,
        reminderMinute: Int = 0,
        mutedWorkoutReminderIDs: Set<UUID> = []
    ) {
        self.liveActivitiesEnabled = liveActivitiesEnabled
        self.redactLiveActivityOnLockScreen = redactLiveActivityOnLockScreen
        self.widgetPrivacyMode = widgetPrivacyMode
        self.trainingRemindersEnabled = trainingRemindersEnabled
        self.reminderHour = min(23, max(0, reminderHour))
        self.reminderMinute = min(59, max(0, reminderMinute))
        self.mutedWorkoutReminderIDs = mutedWorkoutReminderIDs
    }

    var clampedHour: Int { min(23, max(0, reminderHour)) }
    var clampedMinute: Int { min(59, max(0, reminderMinute)) }

    func isWorkoutReminderMuted(_ workoutID: UUID) -> Bool {
        mutedWorkoutReminderIDs.contains(workoutID)
    }

    mutating func setWorkoutReminderMuted(_ muted: Bool, for workoutID: UUID) {
        if muted {
            mutedWorkoutReminderIDs.insert(workoutID)
        } else {
            mutedWorkoutReminderIDs.remove(workoutID)
        }
    }
}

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
    var platform: PlatformIntegrationPreferences {
        didSet {
            var normalized = platform
            normalized.reminderHour = platform.clampedHour
            normalized.reminderMinute = platform.clampedMinute
            if let data = try? JSONEncoder().encode(normalized) {
                defaults.set(data, forKey: "run.platform.v1")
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
        let storedPlatform = defaults.data(forKey: "run.platform.v1").flatMap {
            try? JSONDecoder().decode(PlatformIntegrationPreferences.self, from: $0)
        }
        if var storedPlatform {
            storedPlatform.reminderHour = storedPlatform.clampedHour
            storedPlatform.reminderMinute = storedPlatform.clampedMinute
            platform = storedPlatform
        } else {
            platform = PlatformIntegrationPreferences()
        }
    }
}
