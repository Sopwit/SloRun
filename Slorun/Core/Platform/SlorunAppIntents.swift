import AppIntents
import Foundation

/// App Intents distance unit parameter aligned with SloRun's local `DistanceUnit`.
nonisolated enum IntentDistanceUnit: String, AppEnum, Sendable {
    case kilometers
    case miles

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "Distance Unit"
    }

    static var caseDisplayRepresentations: [IntentDistanceUnit: DisplayRepresentation] {
        [
            .kilometers: "Kilometers",
            .miles: "Miles"
        ]
    }

    var metersPerUnit: Double {
        self == .kilometers ? 1_000.0 : 1_609.344
    }
}

nonisolated enum SlorunIntentError: Error, CustomLocalizedStringResourceConvertible, Equatable, Sendable {
    case invalidDistanceRange
    case invalidDurationRange

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .invalidDistanceRange:
            "Choose a distance between 0.5 km (0.31 mi) and 100 km (62.1 mi)."
        case .invalidDurationRange:
            "Choose a duration between 1 and 720 minutes."
        }
    }
}

// MARK: - Native App Intents (Foreground Safe Navigation Only)

struct OpenRunPreparationIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Run Preparation" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun to Run Preparation using your saved preferences without starting GPS recording.")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingNavigationQueue.shared.enqueue(.runPreparation(preset: nil))
        return .result()
    }
}

struct PrepareFreeRunIntent: AppIntent {
    static var title: LocalizedStringResource { "Prepare Free Run" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun to Run Preparation preconfigured for an open-ended Free Run. GPS readiness and tapping Start Run are still required.")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingNavigationQueue.shared.enqueue(.runPreparation(preset: .freeRun))
        return .result()
    }
}

struct PrepareDistanceGoalRunIntent: AppIntent {
    static var title: LocalizedStringResource { "Prepare Distance Goal Run" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun to Run Preparation preconfigured with a validated distance goal.")
    }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Distance", default: 5.0)
    var distance: Double

    @Parameter(title: "Unit", default: .kilometers)
    var unit: IntentDistanceUnit

    static var parameterSummary: some ParameterSummary {
        Summary("Prepare a \(\.$distance) \(\.$unit) run")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let meters = distance * unit.metersPerUnit
        let preset = SlorunPreparationPreset.distanceGoal(meters: meters)
        guard distance.isFinite, preset.isValid else {
            throw SlorunIntentError.invalidDistanceRange
        }
        PendingNavigationQueue.shared.enqueue(.runPreparation(preset: preset))
        return .result()
    }
}

struct PrepareDurationGoalRunIntent: AppIntent {
    static var title: LocalizedStringResource { "Prepare Duration Goal Run" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun to Run Preparation preconfigured with a validated duration goal in minutes.")
    }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Minutes", default: 30)
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Prepare a \(\.$minutes) minute run")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let seconds = TimeInterval(minutes) * 60.0
        let preset = SlorunPreparationPreset.durationGoal(seconds: seconds)
        guard preset.isValid else {
            throw SlorunIntentError.invalidDurationRange
        }
        PendingNavigationQueue.shared.enqueue(.runPreparation(preset: preset))
        return .result()
    }
}

struct PrepareNextScheduledWorkoutIntent: AppIntent {
    static var title: LocalizedStringResource { "Prepare Next Scheduled Workout" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun to Run Preparation with the next upcoming workout from your active training plan.")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingNavigationQueue.shared.enqueue(.runPreparation(preset: .nextScheduledWorkout))
        return .result()
    }
}

struct OpenProgressIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Running Progress" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun to your local Progress analytics and personal records.")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingNavigationQueue.shared.enqueue(.progress)
        return .result()
    }
}

struct OpenTrainingPlanIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Training Plan" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun to your Training Plan and local Workout Library.")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingNavigationQueue.shared.enqueue(.trainingPlan(planID: nil))
        return .result()
    }
}

struct ViewLatestActivityIntent: AppIntent {
    static var title: LocalizedStringResource { "View Latest Saved Run" }
    static var description: IntentDescription {
        IntentDescription("Opens SloRun directly to the details of your most recently saved run.")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingNavigationQueue.shared.enqueue(.viewLatestSavedActivity)
        return .result()
    }
}

// MARK: - App Shortcuts Provider

struct SlorunShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PrepareFreeRunIntent(),
            phrases: [
                "Prepare a free run in \(.applicationName)",
                "Prepare a run in \(.applicationName)"
            ],
            shortTitle: "Prepare Free Run",
            systemImageName: "figure.run"
        )
        AppShortcut(
            intent: PrepareNextScheduledWorkoutIntent(),
            phrases: [
                "Prepare my next workout in \(.applicationName)",
                "Open today's run in \(.applicationName)"
            ],
            shortTitle: "Next Workout",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: OpenProgressIntent(),
            phrases: [
                "Show my running progress in \(.applicationName)",
                "Open progress in \(.applicationName)"
            ],
            shortTitle: "Running Progress",
            systemImageName: "chart.line.uptrend.xyaxis"
        )
        AppShortcut(
            intent: ViewLatestActivityIntent(),
            phrases: [
                "Show my latest run in \(.applicationName)",
                "Review last run in \(.applicationName)"
            ],
            shortTitle: "Latest Run",
            systemImageName: "clock.arrow.circlepath"
        )
    }
}
