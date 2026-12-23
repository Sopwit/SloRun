import Foundation

// MARK: - Data Quality & Measurement Availability (Task 15)

/// Explicit measurement provenance and completeness classification.
/// Never conflates exact recorded totals with derived values, GPS altitude estimates,
/// partial coverage, or unavailable measurements.
nonisolated enum AnalyticsMeasurementQuality: String, Codable, Equatable, Hashable, Sendable {
    /// Directly recorded authoritative measurement (e.g., accepted GPS distance, monotonic active time, run count).
    case exact
    /// Deterministically calculated from exact recorded measurements (e.g., weighted average pace, average distance/run).
    case derived
    /// Uncorrected sensor estimate or boundary-interpolated segment measurement (e.g., complete GPS altitude gain, approximate segment split).
    case approximate
    /// Partial dataset coverage (e.g., elevation or valid wall-clock elapsed time present on only a subset of runs).
    case incomplete
    /// No valid recorded data supports this measurement. Never substituted with fabricated zeros.
    case unavailable

    var title: String {
        switch self {
        case .exact: String(localized: "Recorded")
        case .derived: String(localized: "Derived")
        case .approximate: String(localized: "Approximate")
        case .incomplete: String(localized: "Partial coverage")
        case .unavailable: String(localized: "Unavailable")
        }
    }

    var systemImage: String {
        switch self {
        case .exact: "checkmark.circle"
        case .derived: "function"
        case .approximate: "waveform.path.ecg"
        case .incomplete: "circle.lefthalf.filled"
        case .unavailable: "minus.circle"
        }
    }
}

/// Wraps an optional metric value together with its explicit quality state and human-readable coverage disclosure.
nonisolated struct AnalyticsValue<Value: Equatable & Sendable>: Equatable, Sendable {
    let value: Value?
    let quality: AnalyticsMeasurementQuality
    let disclosure: String?

    var isAvailable: Bool { value != nil && quality != .unavailable }

    static func exact(_ value: Value, disclosure: String? = nil) -> Self {
        Self(value: value, quality: .exact, disclosure: disclosure)
    }

    static func derived(_ value: Value, disclosure: String? = nil) -> Self {
        Self(value: value, quality: .derived, disclosure: disclosure)
    }

    static func approximate(_ value: Value, disclosure: String? = nil) -> Self {
        Self(value: value, quality: .approximate, disclosure: disclosure)
    }

    static func incomplete(_ value: Value, disclosure: String) -> Self {
        Self(value: value, quality: .incomplete, disclosure: disclosure)
    }

    static func unavailable(disclosure: String? = nil) -> Self {
        Self(value: nil, quality: .unavailable, disclosure: disclosure)
    }
}

// MARK: - Lightweight Activity Summary & On-Demand Detail (Tasks 3, 17, 18)

/// Lightweight summary of a training plan association attached to a saved run.
nonisolated struct AssociatedPlanWorkoutSummary: Equatable, Hashable, Sendable {
    let planID: UUID
    let planTitle: String
    let planLifecycle: TrainingLifecycle
    let workoutID: UUID
    let workoutKind: TrainingWorkoutKind
    let targetMinutes: Int
    let structuredWorkoutID: UUID?
}

/// Primary semantic classification of a saved run based on real persisted metadata.
nonisolated enum AnalyticsRunCategory: String, CaseIterable, Equatable, Hashable, Sendable {
    case freeRun
    case goalBased
    case structuredWorkout
    case plannedWorkout

    var title: String {
        switch self {
        case .freeRun: String(localized: "Free Run")
        case .goalBased: String(localized: "Goal Run")
        case .structuredWorkout: String(localized: "Structured Workout")
        case .plannedWorkout: String(localized: "Planned Workout")
        }
    }
}

/// Pure value representation of a validated persisted run summary.
/// Extracted strictly from `StoredRun` summary fields and `TrainingStore` links without decoding route/split blobs.
///
/// Grouping timestamp policy:
/// Every activity is grouped into calendar days, weeks, months, and years strictly by `startedAt`
/// evaluated in the caller's `Calendar` and `TimeZone`. Runs spanning midnight remain a single undivided
/// activity attributed to the calendar day on which the run started.
nonisolated struct AnalyticsRunSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let distanceMeters: Double
    let activeSeconds: TimeInterval
    let elevationGainMeters: Double?
    let elevationIsComplete: Bool
    let fastestKilometerSeconds: Double?
    let goal: RunGoal?
    let hasGoalIssue: Bool
    let structuredWorkoutName: String?
    let associatedWorkout: AssociatedPlanWorkoutSummary?
    var authoritativeTotalDurationSeconds: TimeInterval? = nil

    var distanceKilometers: Double { distanceMeters / 1_000 }

    /// Prefers authoritative monotonic total duration (V6+) when recorded; otherwise uses valid wall-clock span.
    var validElapsedSeconds: TimeInterval? {
        if let authTotal = authoritativeTotalDurationSeconds,
           let timing = RunTiming(totalSeconds: authTotal, activeSeconds: activeSeconds) {
            return timing.totalSeconds
        }
        let span = endedAt.timeIntervalSince(startedAt)
        return RunTiming(totalSeconds: span, activeSeconds: activeSeconds)?.totalSeconds
    }

    /// Prefers authoritative monotonic paused duration (V6+) when recorded; otherwise uses wall-clock pause estimate.
    var validPausedSeconds: TimeInterval? {
        if let authTotal = authoritativeTotalDurationSeconds,
           let timing = RunTiming(totalSeconds: authTotal, activeSeconds: activeSeconds) {
            return timing.pausedSeconds
        }
        let span = endedAt.timeIntervalSince(startedAt)
        return RunTiming(totalSeconds: span, activeSeconds: activeSeconds)?.pausedSeconds
    }

    /// Individual run average pace in seconds per kilometer when both distance and active duration are positive.
    var averagePaceSecondsPerKilometer: Double? {
        guard distanceMeters > 0, activeSeconds > 0 else { return nil }
        let pace = activeSeconds / (distanceMeters / 1_000)
        return pace.isFinite && pace > 0 ? pace : nil
    }

    /// Whether the activity started on one local calendar day and finished on a subsequent local calendar day.
    func spansMidnight(in calendar: Calendar) -> Bool {
        guard endedAt > startedAt else { return false }
        return calendar.startOfDay(for: startedAt) != calendar.startOfDay(for: endedAt)
    }

    var isExplicitGoalRun: Bool {
        guard !hasGoalIssue, let goal else { return false }
        return goal != .open && goal.isValid
    }

    var goalProgress: RunGoalProgress? {
        guard !hasGoalIssue, let goal, goal != .open else { return nil }
        return goal.progress(distanceMeters: distanceMeters, activeSeconds: activeSeconds)
    }

    var isStructuredWorkout: Bool {
        guard let name = structuredWorkoutName?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !name.isEmpty
    }

    var isPlannedWorkout: Bool { associatedWorkout != nil }

    /// True only when the run had neither a structured workout, nor a plan link, nor an explicit distance/duration goal.
    var isFreeRun: Bool {
        !isStructuredWorkout && !isPlannedWorkout && !isExplicitGoalRun && !hasGoalIssue
    }

    func matches(category: AnalyticsRunCategory) -> Bool {
        switch category {
        case .freeRun: isFreeRun
        case .goalBased: isExplicitGoalRun
        case .structuredWorkout: isStructuredWorkout
        case .plannedWorkout: isPlannedWorkout
        }
    }

    var primaryDisplayTitle: String {
        if let name = structuredWorkoutName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let associated = associatedWorkout {
            return associated.workoutKind.title
        }
        if let goal, goal != .open {
            return goal.kind == "distance"
                ? String(localized: "Distance Goal Run")
                : String(localized: "Duration Goal Run")
        }
        return String(localized: "Free Run")
    }
}

/// Selective on-demand decoded payload for an individual run.
/// Cached in bounded memory by `UUID` and loaded only for qualifying Personal Record candidates,
/// Structured Workout analytics, or explicit Run Comparison.
nonisolated struct AnalyticsRunDetail: Identifiable, Equatable, Sendable {
    let id: UUID
    let route: [RunTrackPoint]?
    let splits: [RunSplit]?
    let workoutResult: StructuredWorkoutResult?
    let hasRouteIssue: Bool
    let hasSplitIssue: Bool
    let hasWorkoutResultIssue: Bool
}

// MARK: - Analytics Time Ranges & Calendar Intervals (Task 4)

nonisolated enum AnalyticsTimeRangeKind: String, CaseIterable, Identifiable, Sendable {
    case week
    case month
    case year
    case allTime
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: String(localized: "Week")
        case .month: String(localized: "Month")
        case .year: String(localized: "Year")
        case .allTime: String(localized: "All Time")
        case .custom: String(localized: "Custom")
        }
    }
}

nonisolated enum AnalyticsTimeRange: Equatable, Hashable, Sendable {
    case week
    case month
    case year
    case allTime
    case custom(start: Date, end: Date)

    var kind: AnalyticsTimeRangeKind {
        switch self {
        case .week: .week
        case .month: .month
        case .year: .year
        case .allTime: .allTime
        case .custom: .custom
        }
    }
}

nonisolated enum AnalyticsBucketGranularity: String, CaseIterable, Identifiable, Sendable {
    case day
    case week
    case month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: String(localized: "Daily")
        case .week: String(localized: "Weekly")
        case .month: String(localized: "Monthly")
        }
    }

    var calendarComponent: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

/// Resolved calendar boundaries for an analytics query.
nonisolated struct AnalyticsResolvedInterval: Equatable, Sendable {
    let range: AnalyticsTimeRange
    /// Inclusive lower bound of the period (`startOfDay` in `calendar`).
    let start: Date
    /// Exclusive upper bound used to include recorded runs (`<= now` for current in-progress periods).
    let effectiveEnd: Date
    /// Exclusive full calendar period upper bound (e.g. end of current week/month/year).
    let nominalPeriodEnd: Date
    /// Inclusive display end date for human-readable range headers.
    let displayEnd: Date
    /// True when the selected period is currently in progress (`effectiveEnd < nominalPeriodEnd`).
    let isPartialPeriod: Bool
    /// Number of calendar days covered in `[start, effectiveEnd)`.
    let elapsedDayCount: Int
    /// Number of calendar days in the full `[start, nominalPeriodEnd)` period.
    let nominalDayCount: Int
    /// Count of future-dated runs (`startedAt > now`) excluded from current analytics.
    let excludedFutureRunCount: Int
    /// Validation or clamping explanation when custom dates were normalized or clamped.
    let rangeNote: String?

    var defaultGranularity: AnalyticsBucketGranularity {
        switch range {
        case .week:
            return .day
        case .month:
            return .day
        case .year:
            return .month
        case .allTime, .custom:
            if elapsedDayCount <= 35 { return .day }
            if elapsedDayCount <= 180 { return .week }
            return .month
        }
    }

    var availableGranularities: [AnalyticsBucketGranularity] {
        switch range {
        case .week:
            return [.day]
        case .month:
            return [.day, .week]
        case .year:
            return [.week, .month]
        case .allTime, .custom:
            if elapsedDayCount <= 14 { return [.day] }
            if elapsedDayCount <= 90 { return [.day, .week] }
            return [.week, .month]
        }
    }
}

/// Aggregated observation bucket (day, week, or month) for native Swift Charts and accessible text tables.
nonisolated struct AnalyticsTimeBucket: Identifiable, Equatable, Sendable {
    let start: Date
    let end: Date
    let granularity: AnalyticsBucketGranularity
    let runCount: Int
    let distanceMeters: Double
    let activeSeconds: TimeInterval
    /// Weighted average pace (`qualifyingActiveSeconds / qualifyingKilometers`) ONLY when `distanceMeters > 0` and `activeSeconds > 0`.
    /// Empty buckets keep `nil` so pace charts never connect missing observations as zero or fabricated paces.
    let weightedPaceSecondsPerKilometer: Double?
    let achievedGoalsCount: Int
    let totalGoalsCount: Int

    var id: Date { start }
    var distanceKilometers: Double { distanceMeters / 1_000 }
    var activeMinutes: Double { activeSeconds / 60 }
}

/// Honest comparison against an equivalent prior calendar window.
nonisolated enum AnalyticsPeriodComparison: Equatable, Sendable {
    case available(ComparisonDelta)
    case unavailable(reason: String)
    case notApplicable(reason: String)

    struct ComparisonDelta: Equatable, Sendable {
        let priorStart: Date
        let priorEnd: Date
        let priorDayCount: Int
        let currentDayCount: Int
        let priorRunCount: Int
        let currentRunCount: Int
        let priorDistanceMeters: Double
        let currentDistanceMeters: Double
        let priorActiveSeconds: TimeInterval
        let currentActiveSeconds: TimeInterval
        let priorWeightedPaceSecondsPerKilometer: Double?
        let currentWeightedPaceSecondsPerKilometer: Double?
        let windowDescription: String
        let hasLengthDifferenceWarning: Bool

        var distanceDeltaMeters: Double { currentDistanceMeters - priorDistanceMeters }
        var activeSecondsDelta: TimeInterval { currentActiveSeconds - priorActiveSeconds }
        var runCountDelta: Int { currentRunCount - priorRunCount }
        /// Negative delta means faster average pace (fewer seconds per kilometer).
        var paceDeltaSecondsPerKilometer: Double? {
            guard let current = currentWeightedPaceSecondsPerKilometer,
                  let prior = priorWeightedPaceSecondsPerKilometer else { return nil }
            return current - prior
        }
    }
}

// MARK: - Core Performance Metrics (Task 5)

/// Documented aggregate performance metrics for a resolved analytics period.
///
/// Metric Definitions:
/// - `totalDistanceMeters`: Exact sum of `distanceMeters` across valid saved runs in period (`0` when empty).
/// - `totalActiveSeconds`: Exact sum of monotonic `activeSeconds` across valid saved runs in period (`0` when empty).
/// - `totalElapsedSeconds`: Sum of valid wall-clock spans (`endedAt - startedAt >= activeSeconds`). Marks `.incomplete` if any run had an invalid clock span, or `.unavailable` if none are valid.
/// - `averageDistanceMetersPerRun`: `totalDistanceMeters / runCount` when `runCount > 0`; `.unavailable` when `runCount == 0`.
/// - `weightedAveragePaceSecondsPerKilometer`: Weighted pace `sum(activeSeconds) / (sum(distanceMeters) / 1000)` over runs with positive distance and active duration. Never computed as an unweighted mean of individual run paces.
/// - `longestRunMeters`: Maximum single-run `distanceMeters` (`> 0`) in period; `.unavailable` when no positive-distance run exists.
/// - `elevationGainMeters`: Sum of recorded GPS altitude gains across runs where `elevationGainMeters != nil`, accompanied by explicit complete/partial/missing run coverage counts. Never substitutes `0` when altitude was unmeasured.
/// - `achievedGoalsCount` / `goalSessionsCount`: Count of explicit non-open distance/duration goal runs that reached target vs total explicit goal runs.
/// - `completedStructuredWorkoutsCount` / `structuredWorkoutSessionsCount`: Verified `status == .completed` structured workouts vs total structured workout sessions in period.
nonisolated struct AnalyticsCoreMetrics: Equatable, Sendable {
    let runCount: Int
    let activeDayCount: Int
    let midnightSpanningRunCount: Int
    let totalDistanceMeters: Double
    let totalActiveSeconds: TimeInterval
    let totalElapsedSeconds: AnalyticsValue<TimeInterval>
    let validElapsedRunCount: Int
    let averageDistanceMetersPerRun: AnalyticsValue<Double>
    let weightedAveragePaceSecondsPerKilometer: AnalyticsValue<Double>
    let paceCoveredRunCount: Int
    let longestRunMeters: AnalyticsValue<Double>
    let longestRunID: UUID?
    let elevationGainMeters: AnalyticsValue<Double>
    let completeElevationRunCount: Int
    let incompleteElevationRunCount: Int
    let missingElevationRunCount: Int
    let achievedGoalsCount: Int
    let goalSessionsCount: Int
    let unavailableGoalsCount: Int
    let completedStructuredWorkoutsCount: Int
    let skippedSegmentStructuredWorkoutsCount: Int
    let partialStructuredWorkoutsCount: Int
    let structuredWorkoutSessionsCount: Int
}

// MARK: - Activity Calendar Models (Task 9)

nonisolated struct AnalyticsCalendarDay: Identifiable, Equatable, Sendable {
    let date: Date
    let dayNumber: Int
    let isCurrentMonth: Bool
    let isToday: Bool
    let isFuture: Bool
    let runs: [AnalyticsRunSummary]

    var id: Date { date }
    var runCount: Int { runs.count }
    var totalDistanceMeters: Double { runs.reduce(0) { $0 + $1.distanceMeters } }
    var totalActiveSeconds: TimeInterval { runs.reduce(0) { $0 + $1.activeSeconds } }
    var hasActivity: Bool { !runs.isEmpty }
    var hasStructuredWorkout: Bool { runs.contains(where: \.isStructuredWorkout) }
}

nonisolated struct AnalyticsCalendarMonth: Equatable, Sendable {
    let monthStart: Date
    let monthEnd: Date
    let weekdaySymbols: [String]
    /// Ordered grid cells (leading padding days from previous month + all month days + trailing days to complete final week row).
    let cells: [AnalyticsCalendarDay]
    let activeDaysCount: Int
    let totalRunsCount: Int
    let totalDistanceMeters: Double
    let totalActiveSeconds: TimeInterval
    let maxDailyDistanceMeters: Double
}

// MARK: - History Filtering & Sorting Models (Task 10)

nonisolated enum RunHistoryDateFilter: Equatable, Hashable, Sendable {
    case allDates
    case thisWeek
    case thisMonth
    case thisYear
    case custom(start: Date, end: Date)

    var title: String {
        switch self {
        case .allDates: String(localized: "All Dates")
        case .thisWeek: String(localized: "This Week")
        case .thisMonth: String(localized: "This Month")
        case .thisYear: String(localized: "This Year")
        case .custom: String(localized: "Custom Dates")
        }
    }
}

nonisolated enum RunHistoryDistanceFilter: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case any
    case under5K
    case fiveToTenK
    case tenKToHalfMarathon
    case overHalfMarathon
    case custom

    var id: String { rawValue }

    func title(using format: DistanceFormat) -> String {
        switch self {
        case .any:
            String(localized: "Any Distance")
        case .under5K:
            String(localized: "Under \(format.distance(meters: 5_000))")
        case .fiveToTenK:
            String(localized: "\(format.number(meters: 5_000))–\(format.distance(meters: 10_000))")
        case .tenKToHalfMarathon:
            String(localized: "\(format.number(meters: 10_000))–\(format.distance(meters: 21_097.5))")
        case .overHalfMarathon:
            String(localized: "Over \(format.distance(meters: 21_097.5))")
        case .custom:
            String(localized: "Custom Range")
        }
    }
}

nonisolated enum RunHistoryGoalOutcomeFilter: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case any
    case achieved
    case incomplete
    case noExplicitGoal
    case unavailable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: String(localized: "Any Goal Outcome")
        case .achieved: String(localized: "Goal Reached")
        case .incomplete: String(localized: "Goal Not Reached")
        case .noExplicitGoal: String(localized: "Open / No Goal")
        case .unavailable: String(localized: "Goal Data Unavailable")
        }
    }
}

nonisolated enum RunHistorySortOrder: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case mostRecent
    case longestDistance
    case fastestAveragePace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mostRecent: String(localized: "Most Recent")
        case .longestDistance: String(localized: "Longest Distance")
        case .fastestAveragePace: String(localized: "Fastest Valid Pace")
        }
    }
}

nonisolated struct RunHistoryFilterQuery: Equatable, Sendable {
    var dateFilter: RunHistoryDateFilter = .allDates
    var category: AnalyticsRunCategory? = nil
    var distanceFilter: RunHistoryDistanceFilter = .any
    /// Optional custom minimum distance in meters when `distanceFilter == .custom`.
    var customMinDistanceMeters: Double? = nil
    /// Optional custom maximum distance in meters when `distanceFilter == .custom`.
    var customMaxDistanceMeters: Double? = nil
    var goalOutcome: RunHistoryGoalOutcomeFilter = .any
    var sortOrder: RunHistorySortOrder = .mostRecent
    /// Searches strictly against meaningful persisted metadata (workout name, plan/workout kind, category, formatted date).
    var metadataSearchText: String = ""

    var hasActiveFilters: Bool {
        dateFilter != .allDates
            || category != nil
            || distanceFilter != .any
            || goalOutcome != .any
            || !metadataSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isDefault: Bool {
        !hasActiveFilters && sortOrder == .mostRecent
    }

    mutating func reset() {
        self = RunHistoryFilterQuery()
    }
}
