import Foundation
import Observation

nonisolated enum RecommendationCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case todaysWorkout
    case upcomingWorkout
    case structuredWorkout
    case continueGoal
    case repeatRecentRun
    case verifiedPersonalRecord
    case weeklyProgress
    case compareEquivalentRuns
    case reviewLatestRun
}

nonisolated enum RecommendationContext: String, CaseIterable, Hashable, Sendable {
    case home
    case preparation
    case plan
    case completion
}

nonisolated enum RecommendationAction: Equatable, Sendable {
    case preparePlannedWorkout(planID: UUID, workoutID: UUID, title: String, targetMinutes: Int)
    case prepareStructuredWorkout(workoutID: UUID, title: String)
    case prepareGoal(RunGoal)
    case openRunDetail(runID: UUID)
    case compareRuns(baselineID: UUID, comparisonID: UUID)
    case openPlan(planID: UUID)
    case openRunPreparation

    var buttonTitle: String {
        switch self {
        case .preparePlannedWorkout, .prepareStructuredWorkout: String(localized: "Prepare Workout")
        case .prepareGoal: String(localized: "Use This Goal")
        case .openRunDetail: String(localized: "Review Run")
        case .compareRuns: String(localized: "Compare Runs")
        case .openPlan: String(localized: "View Plan")
        case .openRunPreparation: String(localized: "Open Run")
        }
    }
}

nonisolated struct RunRecommendation: Identifiable, Equatable, Sendable {
    let id: String
    let category: RecommendationCategory
    let title: String
    let message: String
    let reason: String
    let contexts: Set<RecommendationContext>
    let priority: Int
    let action: RecommendationAction?
    let dismissible: Bool
}

/// Optional weather context passed only when a fresh, opted-in weather report is already in memory.
/// Never required and never used to declare conditions "safe to run."
nonisolated struct RecommendationWeatherNote: Equatable, Sendable {
    let conditionSummary: String
}

/// In-memory session store for dismissed recommendations. Not persisted to SwiftData.
@MainActor @Observable
final class RecommendationDismissalStore {
    private(set) var dismissedIDs: Set<String> = []

    func dismiss(_ id: String) {
        dismissedIDs.insert(id)
    }

    func isDismissed(_ id: String) -> Bool {
        dismissedIDs.contains(id)
    }

    func reset() {
        dismissedIDs.removeAll()
    }
}

/// Deterministic, offline-capable local recommendation engine based strictly on verified local app data.
/// Never uses external AI/LLM services, never infers readiness/injury/fitness scores,
/// and never fabricates recommendations when history is empty.
enum LocalRecommendationEngine {
    static func recommendations(
        history: [RunHistoryEntry],
        activePlan: TrainingPlan?,
        validRunIDs: Set<UUID>,
        defaultGoal: RunGoal,
        format: DistanceFormat,
        structuredWorkouts: [StructuredWorkout] = [],
        weatherNote: RecommendationWeatherNote? = nil,
        dismissedIDs: Set<String> = [],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [RunRecommendation] {
        var results: [RunRecommendation] = []
        let realRuns = history.filter { !$0.snapshot.isSample && $0.snapshot.storedID != nil }

        var hasWorkoutToday = false

        // 1. Active training plan: Today's scheduled workout (Priority 100) or Upcoming workout (Priority 85).
        if let plan = activePlan, plan.lifecycle == .active, !plan.isEnded(now: now) {
            if let todayWorkout = plan.workouts.first(where: {
                $0.status(configuration: plan.configuration, validRunIDs: validRunIDs, now: now) == .today
            }) {
                hasWorkoutToday = true
                let linkedStructured = todayWorkout.structuredWorkoutID.flatMap { id in
                    structuredWorkouts.first(where: { $0.id == id })
                        ?? StructuredWorkoutTemplates.all.first(where: { $0.id == id })
                }
                let workoutTitle = linkedStructured?.name ?? todayWorkout.kind.title
                var message = linkedStructured != nil
                    ? String(localized: "\(workoutTitle) · \(linkedStructured!.summary.stepCount) structured segments.")
                    : String(localized: "\(todayWorkout.kind.title) · \(todayWorkout.targetMinutes) min suggested duration.")
                if let note = weatherNote?.conditionSummary, !note.isEmpty {
                    message += " " + String(localized: "Last checked weather: \(note).")
                }
                results.append(RunRecommendation(
                    id: "today-workout-\(todayWorkout.id.uuidString)",
                    category: .todaysWorkout,
                    title: String(localized: "Today's Scheduled Workout"),
                    message: message,
                    reason: String(localized: "Scheduled for today in your active \(plan.title) plan."),
                    contexts: [.home, .preparation, .plan],
                    priority: 100,
                    action: .preparePlannedWorkout(
                        planID: plan.id,
                        workoutID: todayWorkout.id,
                        title: workoutTitle,
                        targetMinutes: todayWorkout.targetMinutes
                    ),
                    dismissible: true
                ))
            } else if let upcoming = plan.workouts.first(where: { workout in
                workout.status(configuration: plan.configuration, validRunIDs: validRunIDs, now: now) == .upcoming
            }) {
                let workoutDate = plan.configuration.date(dayOffset: upcoming.dayOffset)
                let daysAhead = plan.configuration.calendar.dateComponents(
                    [.day],
                    from: plan.configuration.calendar.startOfDay(for: now),
                    to: workoutDate
                ).day ?? 0
                if (1...7).contains(daysAhead) {
                    let dateText = workoutDate.formatted(plan.configuration.scheduleDateFormat)
                    results.append(RunRecommendation(
                        id: "upcoming-workout-\(upcoming.id.uuidString)",
                        category: .upcomingWorkout,
                        title: String(localized: "Upcoming Planned Workout"),
                        message: String(localized: "\(upcoming.kind.title) (\(upcoming.targetMinutes) min) on \(dateText)."),
                        reason: String(localized: "Next unlinked session in your active \(plan.title) plan."),
                        contexts: [.home, .plan],
                        priority: 85,
                        action: .openPlan(planID: plan.id),
                        dismissible: true
                    ))
                }
            }
        }

        // 1b. Previously created custom structured workout (Priority 75) when no workout is scheduled today.
        if !hasWorkoutToday,
           let customWorkout = structuredWorkouts.first(where: { !$0.isTemplate && $0.isValid }) {
            let summary = customWorkout.summary
            results.append(RunRecommendation(
                id: "structured-workout-\(customWorkout.id.uuidString)",
                category: .structuredWorkout,
                title: String(localized: "Saved Custom Workout"),
                message: String(localized: "\(customWorkout.name) · \(summary.stepCount) \(summary.stepCount == 1 ? "segment" : "segments")."),
                reason: String(localized: "Created in your local workout library."),
                contexts: [.home, .preparation, .plan],
                priority: 75,
                action: .prepareStructuredWorkout(workoutID: customWorkout.id, title: customWorkout.name),
                dismissible: true
            ))
        }

        // 2. Continue an existing running goal from user preferences (Priority 70).
        if defaultGoal != .open, defaultGoal.isValid, !hasWorkoutToday {
            results.append(RunRecommendation(
                id: "continue-goal-\(defaultGoal.kind)-\(Int(defaultGoal.target ?? 0))",
                category: .continueGoal,
                title: String(localized: "Continue Your Saved Goal"),
                message: format.goalTitle(defaultGoal),
                reason: String(localized: "Matches the default running goal selected in Running Settings."),
                contexts: [.home, .preparation],
                priority: 70,
                action: .prepareGoal(defaultGoal),
                dismissible: true
            ))
        }

        // 3. Repeat a recent run configuration within the last 14 days (Priority 60).
        if let recent = realRuns.first(where: { entry in
            let age = now.timeIntervalSince(entry.snapshot.date)
            return age >= 0 && age <= 14 * 86_400
        }) {
            let candidateGoal: RunGoal?
            let reasonText: String
            if let recordedGoal = recent.snapshot.goal, recordedGoal != .open, recordedGoal.isValid, recordedGoal != defaultGoal {
                candidateGoal = recordedGoal
                reasonText = String(localized: "Used on your saved run from \(recent.snapshot.date.formatted(date: .abbreviated, time: .omitted)).")
            } else if recent.snapshot.distanceKilometers >= 1.0 {
                let roundedHalfKm = (recent.snapshot.distanceKilometers * 2).rounded() * 500
                let distGoal = RunGoal.distance(meters: max(1_000, roundedHalfKm))
                if distGoal != defaultGoal {
                    candidateGoal = distGoal
                    reasonText = String(localized: "Based on your \(format.distance(meters: recent.snapshot.distanceKilometers * 1000)) run on \(recent.snapshot.date.formatted(date: .abbreviated, time: .omitted)).")
                } else {
                    candidateGoal = nil
                    reasonText = ""
                }
            } else {
                candidateGoal = nil
                reasonText = ""
            }

            if let candidateGoal {
                results.append(RunRecommendation(
                    id: "repeat-recent-\(recent.id.uuidString)",
                    category: .repeatRecentRun,
                    title: String(localized: "Repeat Recent Run"),
                    message: format.goalTitle(candidateGoal),
                    reason: reasonText,
                    contexts: [.home, .preparation],
                    priority: 60,
                    action: .prepareGoal(candidateGoal),
                    dismissible: true
                ))
            }
        }

        // 3b. Newly achieved verified personal record (Priority 58) — requires at least 2 saved runs so first-ever run is not over-reported.
        let analyticsSummaries = RunStatistics.summaries(from: realRuns, plans: activePlan.map { [$0] } ?? [])
            .filter { $0.startedAt <= now }
        if analyticsSummaries.count >= 2,
           let latestSummary = analyticsSummaries.first,
           (0...7 * 86_400).contains(now.timeIntervalSince(latestSummary.startedAt)) {
            let prReport = RunStatistics.personalRecords(summaries: analyticsSummaries, details: [:])
            let heldRecords = prReport.verifiedRecords(heldBy: latestSummary.id)
            if let primaryPR = heldRecords.first {
                let prValueText: String = switch primaryPR.kind {
                case .longestDistance:
                    format.distance(meters: primaryPR.value)
                case .highestElevationGain:
                    "\(primaryPR.value.formatted(.number.precision(.fractionLength(0)))) m"
                default:
                    DistanceFormat.clock(primaryPR.value.rounded())
                }
                let extraCount = heldRecords.count - 1
                let extraSuffix = extraCount > 0
                    ? String(localized: " (+\(extraCount) more verified \(extraCount == 1 ? "record" : "records"))")
                    : ""
                let priorCount = analyticsSummaries.count - 1
                results.append(RunRecommendation(
                    id: "verified-pr-\(latestSummary.id.uuidString)-\(primaryPR.kind.rawValue)",
                    category: .verifiedPersonalRecord,
                    title: String(localized: "Verified Personal Record"),
                    message: String(localized: "\(primaryPR.kind.title): \(prValueText)\(extraSuffix) on \(latestSummary.startedAt.formatted(date: .abbreviated, time: .omitted))."),
                    reason: String(localized: "Verified from local recorded data across \(priorCount + 1) saved runs."),
                    contexts: [.home, .completion],
                    priority: 58,
                    action: .openRunDetail(runID: latestSummary.id),
                    dismissible: true
                ))
            }
        }

        // 4. Current weekly progress summary (Priority 50) — only when real saved runs exist this week.
        let weekSummary = RunStatistics.period(.week, history: realRuns, now: now, calendar: calendar)
        if !weekSummary.runs.isEmpty {
            let runWord = weekSummary.runs.count == 1 ? String(localized: "run") : String(localized: "runs")
            let totalText = format.distance(meters: weekSummary.totalDistance * 1000)
            results.append(RunRecommendation(
                id: "weekly-progress-\(weekSummary.runs.count)-\(Int(weekSummary.totalDistance * 100))",
                category: .weeklyProgress,
                title: String(localized: "Weekly Progress"),
                message: String(localized: "\(totalText) across \(weekSummary.runs.count) saved \(runWord) this week."),
                reason: String(localized: "Calculated from your local saved runs for the current calendar week."),
                contexts: [.home, .completion],
                priority: 50,
                action: nil,
                dismissible: true
            ))
        }

        // 4b. Compare equivalent recent workouts or runs (Priority 45) — factual side-by-side comparison without fitness claims.
        if analyticsSummaries.count >= 2,
           let latestSummary = analyticsSummaries.first,
           (0...14 * 86_400).contains(now.timeIntervalSince(latestSummary.startedAt)),
           latestSummary.distanceMeters >= 1_000,
           latestSummary.averagePaceSecondsPerKilometer != nil {
            let priorComparable = analyticsSummaries.dropFirst().first { candidate in
                let gap = latestSummary.startedAt.timeIntervalSince(candidate.startedAt)
                guard gap >= 0, gap <= 60 * 86_400,
                      candidate.distanceMeters >= 1_000,
                      candidate.averagePaceSecondsPerKilometer != nil else { return false }
                if let latestWorkout = latestSummary.structuredWorkoutName,
                   let priorWorkout = candidate.structuredWorkoutName {
                    return latestWorkout == priorWorkout
                }
                guard latestSummary.isStructuredWorkout == candidate.isStructuredWorkout else { return false }
                return (latestSummary.distanceMeters * 0.80...latestSummary.distanceMeters * 1.25).contains(candidate.distanceMeters)
            }

            if let priorComparable {
                let isMatchingWorkout = latestSummary.isStructuredWorkout
                    && latestSummary.structuredWorkoutName == priorComparable.structuredWorkoutName
                let title = isMatchingWorkout
                    ? String(localized: "Compare Repeated Workouts")
                    : String(localized: "Compare Equivalent Runs")
                let priorDate = priorComparable.startedAt.formatted(date: .abbreviated, time: .omitted)
                let message = isMatchingWorkout
                    ? String(localized: "Compare two saved sessions of \(latestSummary.primaryDisplayTitle) (latest vs \(priorDate)).")
                    : String(localized: "Compare your \(format.distance(meters: latestSummary.distanceMeters)) run with your \(format.distance(meters: priorComparable.distanceMeters)) run on \(priorDate).")
                results.append(RunRecommendation(
                    id: "compare-runs-\(priorComparable.id.uuidString)-\(latestSummary.id.uuidString)",
                    category: .compareEquivalentRuns,
                    title: title,
                    message: message,
                    reason: String(localized: "Selected from saved runs with comparable distance and structure within 60 days."),
                    contexts: [.home, .completion],
                    priority: 45,
                    action: .compareRuns(baselineID: priorComparable.id, comparisonID: latestSummary.id),
                    dismissible: true
                ))
            }
        }

        // 5. Review latest saved run (Priority 40) — only when real history exists.
        if let latest = realRuns.first {
            let reviewTitle = latest.snapshot.structuredWorkoutName != nil
                ? String(localized: "Review Latest Workout")
                : String(localized: "Review Latest Run")
            let workoutPrefix = latest.snapshot.structuredWorkoutName.map { "\($0) · " } ?? ""
            results.append(RunRecommendation(
                id: "review-latest-\(latest.id.uuidString)",
                category: .reviewLatestRun,
                title: reviewTitle,
                message: String(localized: "\(workoutPrefix)\(format.distance(meters: latest.snapshot.distanceKilometers * 1000)) · \(latest.snapshot.elapsedTime) on \(latest.snapshot.date.formatted(date: .abbreviated, time: .omitted))."),
                reason: String(localized: "Your most recently saved run in local history."),
                contexts: [.home],
                priority: 40,
                action: .openRunDetail(runID: latest.id),
                dismissible: true
            ))
        }

        return results
            .filter { !dismissedIDs.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return lhs.id < rhs.id
            }
    }

    static func recommendations(
        for context: RecommendationContext,
        limit: Int = 2,
        history: [RunHistoryEntry],
        activePlan: TrainingPlan?,
        validRunIDs: Set<UUID>,
        defaultGoal: RunGoal,
        format: DistanceFormat,
        structuredWorkouts: [StructuredWorkout] = [],
        weatherNote: RecommendationWeatherNote? = nil,
        dismissedIDs: Set<String> = [],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [RunRecommendation] {
        let all = recommendations(
            history: history,
            activePlan: activePlan,
            validRunIDs: validRunIDs,
            defaultGoal: defaultGoal,
            format: format,
            structuredWorkouts: structuredWorkouts,
            weatherNote: weatherNote,
            dismissedIDs: dismissedIDs,
            now: now,
            calendar: calendar
        )
        return Array(all.filter { $0.contexts.contains(context) }.prefix(max(0, limit)))
    }
}
