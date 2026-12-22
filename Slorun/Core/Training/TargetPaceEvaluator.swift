import Foundation

nonisolated enum TargetPaceStatus: String, Codable, Equatable, Hashable, Sendable {
    case inRange
    case fasterThanTarget
    case slowerThanTarget
    case insufficientData

    var title: String {
        switch self {
        case .inRange: String(localized: "Within target pace")
        case .fasterThanTarget: String(localized: "Faster than target range")
        case .slowerThanTarget: String(localized: "Slower than target range")
        case .insufficientData: String(localized: "Waiting for valid pace")
        }
    }

    var systemImage: String {
        switch self {
        case .inRange: "checkmark.circle.fill"
        case .fasterThanTarget: "arrow.up.circle.fill"
        case .slowerThanTarget: "arrow.down.circle.fill"
        case .insufficientData: "ellipsis.circle"
        }
    }
}

/// Evaluates current pace against an optional user-configured TargetPaceRange with
/// boundary hysteresis, temporal stabilization, and announcement cooldowns.
/// Never fabricates pace during GPS loss or pauses, and never prescribes faster paces.
nonisolated struct TargetPaceEvaluator: Sendable {
    let stabilizationSeconds: TimeInterval
    let hysteresisSecondsPerKilometer: Double
    let announcementCooldownSeconds: TimeInterval

    private(set) var currentStatus: TargetPaceStatus = .insufficientData
    private var pendingStatus: TargetPaceStatus?
    private var pendingSince: TimeInterval?
    private var pendingSampleCount: Int = 0
    private var lastAnnouncedStatus: TargetPaceStatus?
    private var lastAnnouncementAt: TimeInterval?

    init(
        stabilizationSeconds: TimeInterval = 5.0,
        hysteresisSecondsPerKilometer: Double = 5.0,
        announcementCooldownSeconds: TimeInterval = 30.0
    ) {
        self.stabilizationSeconds = max(0, stabilizationSeconds)
        self.hysteresisSecondsPerKilometer = max(0, hysteresisSecondsPerKilometer)
        self.announcementCooldownSeconds = max(0, announcementCooldownSeconds)
    }

    /// Raw instantaneous classification without hysteresis.
    /// Remember: smaller seconds/km = faster speed; larger seconds/km = slower speed.
    static func classify(
        paceSecondsPerKilometer: Double?,
        target: TargetPaceRange
    ) -> TargetPaceStatus {
        guard target.isValid,
              let pace = paceSecondsPerKilometer,
              pace.isFinite,
              pace > 0 else {
            return .insufficientData
        }
        if pace < target.fasterSecondsPerKilometer {
            return .fasterThanTarget
        }
        if pace > target.slowerSecondsPerKilometer {
            return .slowerThanTarget
        }
        return .inRange
    }

    mutating func reset() {
        currentStatus = .insufficientData
        pendingStatus = nil
        pendingSince = nil
        pendingSampleCount = 0
        lastAnnouncedStatus = nil
        lastAnnouncementAt = nil
    }

    /// Evaluates the latest authoritative pace sample.
    /// Returns a `TargetPaceStatus` only when an announcement should be emitted (stabilized & off cooldown).
    mutating func evaluate(
        paceSecondsPerKilometer: Double?,
        target: TargetPaceRange?,
        at monotonicSeconds: TimeInterval,
        isPaused: Bool,
        hasGPSIssue: Bool
    ) -> TargetPaceStatus? {
        guard let target, target.isValid, !isPaused, !hasGPSIssue,
              let pace = paceSecondsPerKilometer, pace.isFinite, pace > 0 else {
            currentStatus = .insufficientData
            pendingStatus = nil
            pendingSince = nil
            pendingSampleCount = 0
            return nil
        }

        let classified = classifyWithHysteresis(pace: pace, target: target)
        currentStatus = classified

        if pendingStatus != classified {
            pendingStatus = classified
            pendingSince = monotonicSeconds
            pendingSampleCount = 1
            return nil
        }

        pendingSampleCount += 1
        guard let since = pendingSince,
              monotonicSeconds - since >= stabilizationSeconds,
              pendingSampleCount >= 2 else {
            return nil
        }

        // Only announce when returning to inRange after a previous out-of-range announcement,
        // or when out of range and cooldown allows.
        switch classified {
        case .insufficientData:
            return nil
        case .inRange:
            guard lastAnnouncedStatus == .fasterThanTarget || lastAnnouncedStatus == .slowerThanTarget else {
                return nil
            }
            guard canAnnounce(at: monotonicSeconds) else { return nil }
            lastAnnouncedStatus = .inRange
            lastAnnouncementAt = monotonicSeconds
            return .inRange
        case .fasterThanTarget, .slowerThanTarget:
            guard canAnnounce(at: monotonicSeconds) else { return nil }
            lastAnnouncedStatus = classified
            lastAnnouncementAt = monotonicSeconds
            return classified
        }
    }

    private func classifyWithHysteresis(pace: Double, target: TargetPaceRange) -> TargetPaceStatus {
        let h = hysteresisSecondsPerKilometer
        switch currentStatus {
        case .fasterThanTarget:
            // Must slow down past fasterBound + hysteresis to re-enter inRange.
            if pace < target.fasterSecondsPerKilometer + h { return .fasterThanTarget }
            if pace > target.slowerSecondsPerKilometer { return .slowerThanTarget }
            return .inRange
        case .slowerThanTarget:
            // Must speed up past slowerBound - hysteresis to re-enter inRange.
            if pace > target.slowerSecondsPerKilometer - h { return .slowerThanTarget }
            if pace < target.fasterSecondsPerKilometer { return .fasterThanTarget }
            return .inRange
        case .inRange, .insufficientData:
            return Self.classify(paceSecondsPerKilometer: pace, target: target)
        }
    }

    private func canAnnounce(at monotonicSeconds: TimeInterval) -> Bool {
        guard let lastAnnouncementAt else { return true }
        return monotonicSeconds - lastAnnouncementAt >= announcementCooldownSeconds
    }
}
