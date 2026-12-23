import Foundation

/// Optional user-defined weekly running targets.
///
/// Design guardrails:
/// - Stored in canonical units (meters, seconds, integer count) so unit switching never mutates targets.
/// - Never automatically prescribed, escalated, or derived from age/weight/health assumptions.
/// - Incomplete weekly targets are presented neutrally as remaining or in-progress, never as personal failure.
/// - Distinct from per-session `RunGoal` (single run target) and `TrainingPlan` (scheduled multi-week workouts).
nonisolated struct PersonalRunningGoals: Codable, Equatable, Hashable, Sendable {
    static let distanceBoundsMeters: ClosedRange<Double> = 1_000...500_000
    static let durationBoundsSeconds: ClosedRange<TimeInterval> = 300...(50 * 3_600)
    static let runCountBounds: ClosedRange<Int> = 1...21

    var version: Int = 1
    var weeklyDistanceMeters: Double?
    var weeklyActiveDurationSeconds: TimeInterval?
    var weeklyRunCount: Int?

    init(
        version: Int = 1,
        weeklyDistanceMeters: Double? = nil,
        weeklyActiveDurationSeconds: TimeInterval? = nil,
        weeklyRunCount: Int? = nil
    ) {
        self.version = version
        self.weeklyDistanceMeters = Self.validatedDistance(weeklyDistanceMeters)
        self.weeklyActiveDurationSeconds = Self.validatedDuration(weeklyActiveDurationSeconds)
        self.weeklyRunCount = Self.validatedRunCount(weeklyRunCount)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard decodedVersion == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .version,
                in: container,
                debugDescription: "Unsupported PersonalRunningGoals version"
            )
        }
        version = 1
        let rawDist = try container.decodeIfPresent(Double.self, forKey: .weeklyDistanceMeters)
        let rawDur = try container.decodeIfPresent(TimeInterval.self, forKey: .weeklyActiveDurationSeconds)
        let rawCount = try container.decodeIfPresent(Int.self, forKey: .weeklyRunCount)
        weeklyDistanceMeters = rawDist
        weeklyActiveDurationSeconds = rawDur
        weeklyRunCount = rawCount
        guard isValid else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid personal targets"))
        }
    }

    var hasAnyTarget: Bool {
        weeklyDistanceMeters != nil || weeklyActiveDurationSeconds != nil || weeklyRunCount != nil
    }

    var activeTargetCount: Int {
        [weeklyDistanceMeters != nil, weeklyActiveDurationSeconds != nil, weeklyRunCount != nil]
            .filter { $0 }
            .count
    }

    var isValid: Bool {
        version == 1
            && (weeklyDistanceMeters.map { Self.validatedDistance($0) != nil } ?? true)
            && (weeklyActiveDurationSeconds.map { Self.validatedDuration($0) != nil } ?? true)
            && (weeklyRunCount.map { Self.validatedRunCount($0) != nil } ?? true)
    }

    mutating func clearAll() {
        weeklyDistanceMeters = nil
        weeklyActiveDurationSeconds = nil
        weeklyRunCount = nil
    }

    static func validatedDistance(_ meters: Double?) -> Double? {
        guard let meters, meters.isFinite, distanceBoundsMeters.contains(meters) else { return nil }
        return meters
    }

    static func validatedDuration(_ seconds: TimeInterval?) -> TimeInterval? {
        guard let seconds, seconds.isFinite, durationBoundsSeconds.contains(seconds) else { return nil }
        return seconds
    }

    static func validatedRunCount(_ count: Int?) -> Int? {
        guard let count, runCountBounds.contains(count) else { return nil }
        return count
    }
}

/// Progress snapshot for a single weekly target dimension.
nonisolated struct PersonalWeeklyMetricProgress<Value: Comparable & Sendable>: Equatable, Sendable {
    let actual: Value
    let target: Value
    let remaining: Value
    let fraction: Double
    let isReached: Bool
}

/// Deterministic current-week personal goal progress calculated from actual saved `RunStatistics`.
nonisolated struct PersonalWeeklyGoalProgressReport: Equatable, Sendable {
    let weekStart: Date
    let weekEnd: Date
    let displayEnd: Date
    let isPartialWeek: Bool
    let recordedRunCount: Int
    let recordedDistanceMeters: Double
    let recordedActiveSeconds: TimeInterval
    let distanceProgress: PersonalWeeklyMetricProgress<Double>?
    let durationProgress: PersonalWeeklyMetricProgress<TimeInterval>?
    let runCountProgress: PersonalWeeklyMetricProgress<Int>?

    var hasConfiguredTargets: Bool {
        distanceProgress != nil || durationProgress != nil || runCountProgress != nil
    }

    var reachedTargetsCount: Int {
        [
            distanceProgress?.isReached == true,
            durationProgress?.isReached == true,
            runCountProgress?.isReached == true
        ].filter { $0 }.count
    }

    var configuredTargetsCount: Int {
        [
            distanceProgress != nil,
            durationProgress != nil,
            runCountProgress != nil
        ].filter { $0 }.count
    }
}

/// Evaluates weekly personal running goals using authoritative `RunStatistics` and calendar week semantics.
nonisolated enum PersonalGoalEvaluator {
    @MainActor static func evaluateCurrentWeek(
        goals: PersonalRunningGoals,
        history: [RunHistoryEntry],
        plans: [TrainingPlan] = [],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> PersonalWeeklyGoalProgressReport {
        let summaries = RunStatistics.summaries(from: history, plans: plans)
        return evaluateCurrentWeek(
            goals: goals,
            summaries: summaries,
            now: now,
            calendar: calendar
        )
    }

    static func evaluateCurrentWeek(
        goals: PersonalRunningGoals,
        summaries: [AnalyticsRunSummary],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> PersonalWeeklyGoalProgressReport {
        let interval = RunStatistics.resolveInterval(
            for: .week,
            summaries: summaries,
            now: now,
            calendar: calendar
        )
        let weekRuns = RunStatistics.runs(in: interval, from: summaries, now: now)
        let totalDistance = weekRuns.reduce(0.0) { $0 + max(0, $1.distanceMeters) }
        let totalActive = weekRuns.reduce(0.0) { $0 + max(0, $1.activeSeconds) }
        let count = weekRuns.count

        let distProgress: PersonalWeeklyMetricProgress<Double>? = PersonalRunningGoals
            .validatedDistance(goals.weeklyDistanceMeters)
            .map { target in
                let remaining = max(0, target - totalDistance)
                let fraction = min(1.0, max(0.0, totalDistance / target))
                return PersonalWeeklyMetricProgress(
                    actual: totalDistance,
                    target: target,
                    remaining: remaining,
                    fraction: fraction,
                    isReached: totalDistance + 1e-6 >= target
                )
            }

        let durProgress: PersonalWeeklyMetricProgress<TimeInterval>? = PersonalRunningGoals
            .validatedDuration(goals.weeklyActiveDurationSeconds)
            .map { target in
                let remaining = max(0, target - totalActive)
                let fraction = min(1.0, max(0.0, totalActive / target))
                return PersonalWeeklyMetricProgress(
                    actual: totalActive,
                    target: target,
                    remaining: remaining,
                    fraction: fraction,
                    isReached: totalActive + 1e-6 >= target
                )
            }

        let countProgress: PersonalWeeklyMetricProgress<Int>? = PersonalRunningGoals
            .validatedRunCount(goals.weeklyRunCount)
            .map { target in
                let remaining = max(0, target - count)
                let fraction = min(1.0, max(0.0, Double(count) / Double(target)))
                return PersonalWeeklyMetricProgress(
                    actual: count,
                    target: target,
                    remaining: remaining,
                    fraction: fraction,
                    isReached: count >= target
                )
            }

        return PersonalWeeklyGoalProgressReport(
            weekStart: interval.start,
            weekEnd: interval.nominalPeriodEnd,
            displayEnd: interval.displayEnd,
            isPartialWeek: interval.isPartialPeriod,
            recordedRunCount: count,
            recordedDistanceMeters: totalDistance,
            recordedActiveSeconds: totalActive,
            distanceProgress: distProgress,
            durationProgress: durProgress,
            runCountProgress: countProgress
        )
    }
}
