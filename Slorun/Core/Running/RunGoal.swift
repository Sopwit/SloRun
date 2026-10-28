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
}

nonisolated struct RunOptions: Equatable, Sendable {
    var goal: RunGoal = .open
    var autoPause = false
    var kilometerAlerts = true
}

nonisolated struct RunMilestone: Identifiable, Equatable, Sendable {
    let split: RunSplit
    let occurredAt: TimeInterval // injected monotonic time, not a UI timer
    var id: Int { split.number }
}
