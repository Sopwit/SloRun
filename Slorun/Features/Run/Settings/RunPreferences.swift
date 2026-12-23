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

/// Portable, permission-free preferences snapshot used by local backup and restore.
/// Excludes system permission flags and HealthKit authorization state.
nonisolated struct PortablePreferencesSnapshot: Codable, Equatable, Sendable {
    var version: Int = 1
    var distanceUnit: DistanceUnit
    var appearance: AppAppearancePreference
    var showWeather: Bool
    var autoPause: Bool
    var kilometerAlerts: Bool
    var defaultGoal: RunGoal
    var assistant: AssistantPreferences
    var platform: PlatformIntegrationPreferences
    var personalGoals: PersonalRunningGoals

    var isValid: Bool {
        version == 1
            && defaultGoal.isValid
            && personalGoals.isValid
            && AssistantPreferences.volumeRange.contains(assistant.speechVolume)
            && (0...23).contains(platform.reminderHour)
            && (0...59).contains(platform.reminderMinute)
    }
}

@MainActor @Observable
final class RunPreferences {
    nonisolated private static let legacyAndCurrentPreferenceKeys: [String] = [
        "run.distanceUnit.v1",
        "run.showWeather.v1",
        "run.autoPause",
        "run.kilometerAlerts",
        "run.defaultGoal.v1",
        "run.assistant.v1",
        "run.platform.v1",
        "app.appearance.v1",
        "run.personalGoals.v1",
        "healthExportConfigured",
        "healthAutoExportEnabled"
    ]

    @ObservationIgnored private let defaults: UserDefaults
    /// True if `defaults` already contained established SloRun keys before `app.onboarding.v1` existed.
    let hadPreExistingPreferenceKeysOnInit: Bool

    var distanceUnit: DistanceUnit {
        didSet { defaults.set(distanceUnit.rawValue, forKey: "run.distanceUnit.v1") }
    }
    var appearance: AppAppearancePreference {
        didSet { defaults.set(appearance.rawValue, forKey: "app.appearance.v1") }
    }
    var showWeather: Bool {
        didSet { defaults.set(showWeather, forKey: "run.showWeather.v1") }
    }
    var autoPause: Bool {
        didSet { defaults.set(autoPause, forKey: "run.autoPause") }
    }
    var kilometerAlerts: Bool {
        didSet { defaults.set(kilometerAlerts, forKey: "run.kilometerAlerts") }
    }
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
    var personalGoals: PersonalRunningGoals {
        didSet {
            let normalized = PersonalRunningGoals(
                weeklyDistanceMeters: personalGoals.weeklyDistanceMeters,
                weeklyActiveDurationSeconds: personalGoals.weeklyActiveDurationSeconds,
                weeklyRunCount: personalGoals.weeklyRunCount
            )
            if let data = try? JSONEncoder().encode(normalized) {
                defaults.set(data, forKey: "run.personalGoals.v1")
            }
        }
    }
    var onboarding: OnboardingRecord {
        didSet {
            if let data = try? JSONEncoder().encode(onboarding) {
                defaults.set(data, forKey: "app.onboarding.v1")
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let hasOnboardingRecord = defaults.data(forKey: "app.onboarding.v1") != nil
        self.hadPreExistingPreferenceKeysOnInit = !hasOnboardingRecord && Self.legacyAndCurrentPreferenceKeys.contains {
            defaults.object(forKey: $0) != nil
        }

        distanceUnit = DistanceUnit(rawValue: defaults.string(forKey: "run.distanceUnit.v1") ?? "") ?? .kilometers
        appearance = AppAppearancePreference(rawValue: defaults.string(forKey: "app.appearance.v1") ?? "") ?? .system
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

        let storedPersonalGoals = defaults.data(forKey: "run.personalGoals.v1").flatMap {
            try? JSONDecoder().decode(PersonalRunningGoals.self, from: $0)
        }
        personalGoals = storedPersonalGoals ?? PersonalRunningGoals()

        let storedOnboarding = defaults.data(forKey: "app.onboarding.v1").flatMap {
            try? JSONDecoder().decode(OnboardingRecord.self, from: $0)
        }
        onboarding = storedOnboarding ?? OnboardingRecord()
    }

    // MARK: - Onboarding Transitions

    func updateOnboardingProgress(stepIndex: Int) {
        guard !onboarding.isFinished else { return }
        var updated = onboarding
        updated.lastStepIndex = min(OnboardingRecord.totalStepCount - 1, max(0, stepIndex))
        onboarding = updated
    }

    func completeOnboarding(skipped: Bool, now: Date = .now) {
        onboarding = OnboardingRecord(
            outcome: skipped ? .skipped : .completed,
            lastStepIndex: OnboardingRecord.totalStepCount - 1,
            updatedAt: now
        )
    }

    func satisfyOnboardingForExistingInstallation(now: Date = .now) {
        guard !onboarding.isFinished else { return }
        onboarding = OnboardingRecord(
            outcome: .upgradedExistingInstallation,
            lastStepIndex: OnboardingRecord.totalStepCount - 1,
            updatedAt: now
        )
    }

    // MARK: - Portable Snapshot & Safe Reset

    func portableSnapshot() -> PortablePreferencesSnapshot {
        // Never export trainingRemindersEnabled as automatically authorized on another device,
        // or keep user's opt-in preference while requiring system notification permission check on reconcile.
        PortablePreferencesSnapshot(
            distanceUnit: distanceUnit,
            appearance: appearance,
            showWeather: showWeather,
            autoPause: autoPause,
            kilometerAlerts: kilometerAlerts,
            defaultGoal: defaultGoal.isValid ? defaultGoal : .open,
            assistant: assistant,
            platform: platform,
            personalGoals: personalGoals
        )
    }

    func applyPortableSnapshot(_ snapshot: PortablePreferencesSnapshot) {
        guard snapshot.isValid else { return }
        distanceUnit = snapshot.distanceUnit
        appearance = snapshot.appearance
        showWeather = snapshot.showWeather
        autoPause = snapshot.autoPause
        kilometerAlerts = snapshot.kilometerAlerts
        defaultGoal = snapshot.defaultGoal.isValid ? snapshot.defaultGoal : .open
        var normalizedAssistant = snapshot.assistant
        normalizedAssistant.speechVolume = Double(snapshot.assistant.clampedVolume)
        assistant = normalizedAssistant

        var normalizedPlatform = snapshot.platform
        normalizedPlatform.reminderHour = snapshot.platform.clampedHour
        normalizedPlatform.reminderMinute = snapshot.platform.clampedMinute
        platform = normalizedPlatform

        personalGoals = PersonalRunningGoals(
            weeklyDistanceMeters: snapshot.personalGoals.weeklyDistanceMeters,
            weeklyActiveDurationSeconds: snapshot.personalGoals.weeklyActiveDurationSeconds,
            weeklyRunCount: snapshot.personalGoals.weeklyRunCount
        )
    }

    /// Resets user preferences to defaults without deleting saved runs, training plans, or local profile.
    func resetToDefaults(preservingOnboarding: Bool = true, now: Date = .now) {
        distanceUnit = .kilometers
        appearance = .system
        showWeather = false
        autoPause = false
        kilometerAlerts = true
        defaultGoal = .open
        assistant = AssistantPreferences()
        platform = PlatformIntegrationPreferences()
        personalGoals = PersonalRunningGoals()
        if !preservingOnboarding {
            onboarding = OnboardingRecord()
        } else if !onboarding.isFinished {
            onboarding = OnboardingRecord(
                outcome: .completed,
                lastStepIndex: OnboardingRecord.totalStepCount - 1,
                updatedAt: now
            )
        }
    }
}
