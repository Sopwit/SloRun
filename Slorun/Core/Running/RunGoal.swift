import Foundation

nonisolated enum RunGoal: Codable, Equatable, Sendable {
    case open
    case distance(meters: Double)
    case duration(seconds: Double)

    var kind: String {
        switch self { case .open: "open"; case .distance: "distance"; case .duration: "duration" }
    }
    var target: Double? {
        switch self { case .open: nil; case .distance(let value), .duration(let value): value }
    }
    var isValid: Bool { target.map { $0.isFinite && $0 > 0 && $0 < Double(Int.max / 2) } ?? true }
    init?(kind: String, target: Double?) {
        switch kind {
        case "open": guard target == nil else { return nil }; self = .open
        case "distance": guard let target else { return nil }; self = .distance(meters: target)
        case "duration": guard let target else { return nil }; self = .duration(seconds: target)
        default: return nil
        }
        if !isValid { return nil }
    }
    func progress(distanceMeters: Double, activeSeconds: Double) -> RunGoalProgress? {
        guard isValid, let target else { return nil }
        let actual = kind == "distance" ? distanceMeters : activeSeconds
        guard actual.isFinite, actual >= 0 else { return nil }
        return RunGoalProgress(goal: self, actual: actual, target: target)
    }
}

nonisolated struct RunGoalProgress: Equatable, Sendable {
    let goal: RunGoal
    let actual: Double
    let target: Double
    var reached: Bool { actual >= target }
    var fraction: Double { min(1, max(0, actual / target)) }
    var remaining: Double { max(0, target - actual) }

    func estimate(at date: Date, stablePace: Double?, activelyTracking: Bool) -> RunGoalEstimate? {
        guard activelyTracking, !reached, let stablePace,
              RunGoalEstimate.validPace.contains(stablePace) else { return nil }
        let seconds = goal.kind == "distance" ? remaining / 1000 * stablePace : remaining
        return RunGoalEstimate(seconds: seconds, from: date)
    }
}

nonisolated struct RunGoalEstimate: Equatable, Sendable {
    // A conservative range for extrapolating outdoor running pace (seconds per kilometer).
    static let validPace: ClosedRange<Double> = 120...1200
    let remainingSeconds: TimeInterval
    let finish: Date

    init?(seconds: TimeInterval, from date: Date) {
        guard seconds.isFinite, seconds > 0, seconds <= 12 * 3600,
              date.timeIntervalSinceReferenceDate.isFinite else { return nil }
        remainingSeconds = seconds
        finish = date.addingTimeInterval(seconds)
    }
}

nonisolated struct PlannedRunContext: Equatable, Sendable {
    let workoutID: UUID
    let title: String
}

nonisolated enum RunMode: Equatable, Sendable {
    case free, distance, duration, planned, structured

    var title: String {
        switch self {
        case .free: String(localized: "Free Run")
        case .distance: String(localized: "Distance Goal")
        case .duration: String(localized: "Duration Goal")
        case .planned: String(localized: "Planned Workout")
        case .structured: String(localized: "Structured Workout")
        }
    }
}

nonisolated struct RunOptions: Equatable, Sendable {
    var goal: RunGoal = .open
    var autoPause = false
    var kilometerAlerts = true
    var plannedWorkout: PlannedRunContext?
    var structuredWorkout: StructuredWorkout?
    var assistant: AssistantPreferences = AssistantPreferences()

    var mode: RunMode {
        if plannedWorkout != nil { return .planned }
        if structuredWorkout != nil { return .structured }
        switch goal {
        case .open: return .free
        case .distance: return .distance
        case .duration: return .duration
        }
    }

    var isValid: Bool {
        let validGoal = goal.isValid
        let validPlanned = plannedWorkout == nil || goal.kind == "duration" || structuredWorkout != nil
        let validStructured = structuredWorkout?.isValid ?? true
        return validGoal && validPlanned && validStructured
    }
}

nonisolated struct RunMilestone: Identifiable, Equatable, Sendable {
    let split: RunSplit
    let occurredAt: TimeInterval // injected monotonic time, not a UI timer
    var id: Int { split.number }
}
