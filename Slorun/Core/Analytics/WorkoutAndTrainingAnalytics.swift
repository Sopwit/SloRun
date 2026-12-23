import Foundation

// MARK: - Goal Analytics (Task 13)

nonisolated enum GoalSessionOutcome: String, Codable, Equatable, Sendable {
    case achieved
    case incomplete
    case unavailable
}

nonisolated struct GoalSessionRecord: Identifiable, Equatable, Sendable {
    let runID: UUID
    let date: Date
    let goal: RunGoal?
    let outcome: GoalSessionOutcome
    let progressFraction: Double?
    let distanceMeters: Double
    let activeSeconds: TimeInterval

    var id: UUID { runID }
}

/// Factual goal completion analytics.
///
/// Denominator Policy:
/// `completionRate` uses `explicitGoalSessionsCount` (`achievedCount + incompleteCount`) as its denominator.
/// Open-ended Free Runs (`.open`), legacy runs with no recorded goal (`nil`), and runs with unreadable goal payloads
/// are explicitly excluded from the completion percentage denominator.
nonisolated struct GoalAnalyticsReport: Equatable, Sendable {
    let explicitGoalSessionsCount: Int
    let achievedCount: Int
    let incompleteCount: Int
    let openFreeRunCount: Int
    let legacyNoGoalCount: Int
    let unavailableGoalCount: Int

    let distanceGoalSessionsCount: Int
    let distanceGoalAchievedCount: Int
    let distanceGoalTotalMeters: Double

    let durationGoalSessionsCount: Int
    let durationGoalAchievedCount: Int
    let durationGoalTotalActiveSeconds: TimeInterval

    let history: [GoalSessionRecord]

    /// Percentage in `0...1` over `explicitGoalSessionsCount`, or `nil` when no explicit goal runs exist.
    var completionRate: Double? {
        guard explicitGoalSessionsCount > 0 else { return nil }
        return Double(achievedCount) / Double(explicitGoalSessionsCount)
    }
}

// MARK: - Structured Workout Analytics (Task 12)

nonisolated struct WorkoutRoleExecutionSummary: Identifiable, Equatable, Sendable {
    let role: WorkoutSegmentRole
    let totalSegments: Int
    let completedSegments: Int
    let skippedSegments: Int
    let partialSegments: Int
    let notStartedSegments: Int
    let approximateSegments: Int
    let measuredActiveSeconds: TimeInterval
    let measuredDistanceMeters: Double
    /// Weighted average pace (`paceCoveredSeconds / (paceCoveredMeters / 1000)`) across measured segments with both positive distance and duration.
    let weightedPaceSecondsPerKilometer: Double?

    var id: WorkoutSegmentRole { role }
}

nonisolated struct TargetPaceExecutionSummary: Equatable, Sendable {
    let segmentsWithTargetPace: Int
    let inRangeCount: Int
    let fasterThanTargetCount: Int
    let slowerThanTargetCount: Int
    let unmeasuredOrApproximateCount: Int
}

nonisolated struct RepeatedWorkoutExecutionPoint: Identifiable, Equatable, Sendable {
    let runID: UUID
    let date: Date
    let status: StructuredWorkoutCompletionStatus
    let completedSegments: Int
    let totalSegments: Int
    let skippedSegments: Int
    let workActiveSeconds: TimeInterval
    let workDistanceMeters: Double
    let workWeightedPaceSecondsPerKilometer: Double?
    let hasApproximateMeasurements: Bool

    var id: UUID { runID }
}

/// Groups executions whose immutable `StructuredWorkoutSnapshot` shares the exact same step roles and targets,
/// enabling honest historical comparison even after library edits or deletions.
nonisolated struct RepeatedWorkoutGroup: Identifiable, Equatable, Sendable {
    let signature: String
    let displayName: String
    let category: StructuredWorkoutCategory
    let stepCount: Int
    let executions: [RepeatedWorkoutExecutionPoint]

    var id: String { signature }
}

nonisolated struct StructuredWorkoutAnalyticsReport: Equatable, Sendable {
    let totalStructuredRuns: Int
    let completedWorkoutsCount: Int
    let completedWithSkipsCount: Int
    let partialWorkoutsCount: Int
    let notStartedWorkoutsCount: Int
    let unreadablePayloadCount: Int

    let totalSegmentsCount: Int
    let completedSegmentsCount: Int
    let skippedSegmentsCount: Int
    let partialSegmentsCount: Int
    let notStartedSegmentsCount: Int
    let approximateSegmentsCount: Int

    let plannedRepetitionsCount: Int
    let completedRepetitionsCount: Int

    let targetPaceSummary: TargetPaceExecutionSummary
    let roleSummaries: [WorkoutRoleExecutionSummary]
    let repeatedGroups: [RepeatedWorkoutGroup]
}

// MARK: - Training Adherence Analytics (Task 14)

nonisolated enum LinkedWorkoutExecutionState: String, Equatable, Sendable {
    /// Linked to a valid saved run that had no structured workout requirement.
    case linkedStandardRun
    /// Linked to a saved run whose structured workout completed all segments (`status == .completed`).
    case completedStructuredWorkout
    /// Linked to a saved run whose structured workout had skipped segments (`status == .completedWithSkips`).
    case completedStructuredWithSkips
    /// Linked to a saved run whose structured workout was partially completed or not started, or ran as a free run despite a structured attachment.
    case linkedWithoutFullStructuredCompletion
}

nonisolated struct WeeklyAdherenceSummary: Identifiable, Equatable, Sendable {
    let weekNumber: Int
    let scheduledCount: Int
    let completedCount: Int
    let skippedCount: Int
    let pastUncompletedCount: Int
    let upcomingCount: Int

    var id: Int { weekNumber }
}

nonisolated struct PlanAdherenceReport: Identifiable, Equatable, Sendable {
    let planID: UUID
    let planTitle: String
    let lifecycle: TrainingLifecycle
    let isEnded: Bool
    let currentWeek: Int
    let totalWeeks: Int
    /// Total scheduled non-rest running workouts across the plan (rest days are never counted).
    let totalScheduledWorkouts: Int
    let restDaysCount: Int
    /// Distinct linked workouts pointing to surviving saved runs (1-to-1 deduplicated).
    let completedWorkouts: Int
    let skippedWorkouts: Int
    /// Past scheduled non-rest days (`workoutDate < today`) that are neither completed nor skipped. Future and today's workouts are never counted here.
    let pastUncompletedWorkouts: Int
    /// Today's uncompleted + future scheduled non-rest workouts (`workoutDate >= today`).
    let upcomingWorkouts: Int
    /// Subset of `completedWorkouts` where a structured workout completed all segments without skips.
    let fullyCompletedStructuredCount: Int
    let linkedWithSkipsOrPartialStructuredCount: Int
    let weeklyBreakdown: [WeeklyAdherenceSummary]

    var id: UUID { planID }

    /// Completion fraction over `totalScheduledWorkouts` (`0...1`), excluding rest days.
    var overallCompletionFraction: Double {
        guard totalScheduledWorkouts > 0 else { return 0 }
        return Double(completedWorkouts) / Double(totalScheduledWorkouts)
    }

    /// Adherence fraction over elapsed scheduled workouts (`completed + skipped + pastUncompleted`), excluding future workouts.
    var elapsedCompletionFraction: Double? {
        let elapsedDenominator = completedWorkouts + skippedWorkouts + pastUncompletedWorkouts
        guard elapsedDenominator > 0 else { return nil }
        return Double(completedWorkouts) / Double(elapsedDenominator)
    }
}

nonisolated struct TrainingAdherenceOverview: Equatable, Sendable {
    let activePlanReport: PlanAdherenceReport?
    let otherPlanReports: [PlanAdherenceReport]
}

// MARK: - Run Comparison Engine (Task 11)

nonisolated enum RunComparabilityLevel: Equatable, Sendable {
    case directlyComparable
    case partiallyComparable(reasons: [String])
    case notDirectlyComparable(reasons: [String])

    var title: String {
        switch self {
        case .directlyComparable: String(localized: "Directly Comparable")
        case .partiallyComparable: String(localized: "Comparable with Caveats")
        case .notDirectlyComparable: String(localized: "Not Directly Comparable")
        }
    }

    var reasons: [String] {
        switch self {
        case .directlyComparable: []
        case .partiallyComparable(let reasons), .notDirectlyComparable(let reasons): reasons
        }
    }
}

nonisolated struct SplitComparisonItem: Identifiable, Equatable, Sendable {
    let splitNumber: Int
    let baselineDurationSeconds: TimeInterval?
    let comparisonDurationSeconds: TimeInterval?
    let baselinePaceSecondsPerKilometer: Double?
    let comparisonPaceSecondsPerKilometer: Double?

    var id: Int { splitNumber }

    /// Negative means `comparison` was faster (fewer seconds) on this 1,000 m split.
    var durationDeltaSeconds: TimeInterval? {
        guard let base = baselineDurationSeconds, let comp = comparisonDurationSeconds else { return nil }
        return comp - base
    }
}

nonisolated struct WorkoutSegmentComparisonItem: Identifiable, Equatable, Sendable {
    let stepIndex: Int
    let title: String
    let role: WorkoutSegmentRole
    let target: WorkoutTarget
    let baselineOutcome: WorkoutSegmentOutcome
    let comparisonOutcome: WorkoutSegmentOutcome
    let baselineActiveSeconds: TimeInterval?
    let comparisonActiveSeconds: TimeInterval?
    let baselineDistanceMeters: Double?
    let comparisonDistanceMeters: Double?
    let baselinePaceSecondsPerKilometer: Double?
    let comparisonPaceSecondsPerKilometer: Double?
    let hasApproximateMeasurement: Bool

    var id: Int { stepIndex }

    var bothCompleted: Bool {
        baselineOutcome == .completed && comparisonOutcome == .completed
    }

    /// Negative means `comparison` ran faster pace on this completed segment.
    /// Returns `nil` if either segment was skipped, partial, not started, or lacked positive distance/time.
    var paceDeltaSecondsPerKilometer: Double? {
        guard bothCompleted,
              let base = baselinePaceSecondsPerKilometer,
              let comp = comparisonPaceSecondsPerKilometer else { return nil }
        return comp - base
    }
}

nonisolated enum ElevationComparisonOutcome: Equatable, Sendable {
    case comparable(baselineMeters: Double, comparisonMeters: Double, deltaMeters: Double)
    case notComparable(reason: String)
}

nonisolated struct RunComparisonReport: Equatable, Sendable {
    let baselineSummary: AnalyticsRunSummary
    let comparisonSummary: AnalyticsRunSummary
    let comparability: RunComparabilityLevel

    /// `comparison.distanceMeters - baseline.distanceMeters`
    let distanceDeltaMeters: Double
    /// `comparison.activeSeconds - baseline.activeSeconds`
    let activeDurationDeltaSeconds: TimeInterval
    /// `comparison.pace - baseline.pace` (negative = faster average pace in comparison run).
    let averagePaceDeltaSecondsPerKilometer: Double?

    let elevationComparison: ElevationComparisonOutcome
    let splitComparisons: [SplitComparisonItem]
    let splitComparisonNote: String?

    let segmentComparisons: [WorkoutSegmentComparisonItem]
    let workoutComparisonNote: String?

    let neutralFitnessDisclaimer: String
}

// MARK: - Pure Engines for Goals, Structured Workouts, Adherence & Comparison

nonisolated enum WorkoutAndTrainingAnalyticsEngine {

    // MARK: Task 13 — Goal Analytics

    static func analyzeGoals(summaries: [AnalyticsRunSummary]) -> GoalAnalyticsReport {
        var achieved = 0
        var incomplete = 0
        var openCount = 0
        var legacyNoGoal = 0
        var unavailable = 0

        var distSessions = 0
        var distAchieved = 0
        var distTotalMeters: Double = 0

        var durSessions = 0
        var durAchieved = 0
        var durTotalSeconds: TimeInterval = 0

        var records: [GoalSessionRecord] = []

        for run in summaries {
            if run.hasGoalIssue {
                unavailable += 1
                records.append(GoalSessionRecord(
                    runID: run.id,
                    date: run.startedAt,
                    goal: nil,
                    outcome: .unavailable,
                    progressFraction: nil,
                    distanceMeters: run.distanceMeters,
                    activeSeconds: run.activeSeconds
                ))
                continue
            }

            guard let goal = run.goal else {
                legacyNoGoal += 1
                continue
            }

            if goal == .open {
                openCount += 1
                continue
            }

            guard let progress = run.goalProgress else {
                unavailable += 1
                continue
            }

            let isReached = progress.reached
            if isReached { achieved += 1 } else { incomplete += 1 }

            switch goal {
            case .distance:
                distSessions += 1
                if isReached { distAchieved += 1 }
                distTotalMeters += run.distanceMeters
            case .duration:
                durSessions += 1
                if isReached { durAchieved += 1 }
                durTotalSeconds += run.activeSeconds
            case .open:
                break
            }

            records.append(GoalSessionRecord(
                runID: run.id,
                date: run.startedAt,
                goal: goal,
                outcome: isReached ? .achieved : .incomplete,
                progressFraction: progress.fraction,
                distanceMeters: run.distanceMeters,
                activeSeconds: run.activeSeconds
            ))
        }

        let sortedRecords = records.sorted {
            $0.date == $1.date ? $0.runID.uuidString < $1.runID.uuidString : $0.date > $1.date
        }

        return GoalAnalyticsReport(
            explicitGoalSessionsCount: achieved + incomplete,
            achievedCount: achieved,
            incompleteCount: incomplete,
            openFreeRunCount: openCount,
            legacyNoGoalCount: legacyNoGoal,
            unavailableGoalCount: unavailable,
            distanceGoalSessionsCount: distSessions,
            distanceGoalAchievedCount: distAchieved,
            distanceGoalTotalMeters: distTotalMeters,
            durationGoalSessionsCount: durSessions,
            durationGoalAchievedCount: durAchieved,
            durationGoalTotalActiveSeconds: durTotalSeconds,
            history: sortedRecords
        )
    }

    // MARK: Task 12 — Structured Workout Analytics

    static func workoutSignature(for snapshot: StructuredWorkoutSnapshot) -> String {
        let stepTokens = snapshot.steps.map { step -> String in
            let targetKey: String = switch step.target {
            case .duration(let sec): "dur:\(Int((sec * 10).rounded()))"
            case .distance(let meters): "dist:\(Int((meters * 10).rounded()))"
            case .manual: "manual"
            }
            let repKey = step.repetitionCount.map { "r\($0)" } ?? "s"
            return "\(step.role.rawValue)-\(targetKey)-\(repKey)"
        }
        return stepTokens.joined(separator: "|")
    }

    static func analyzeStructuredWorkouts(
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail]
    ) -> StructuredWorkoutAnalyticsReport {
        var totalRuns = 0
        var completedWorkouts = 0
        var completedWithSkips = 0
        var partialWorkouts = 0
        var notStartedWorkouts = 0
        var unreadablePayloads = 0

        var totalSegs = 0
        var completedSegs = 0
        var skippedSegs = 0
        var partialSegs = 0
        var notStartedSegs = 0
        var approxSegs = 0

        var plannedReps = 0
        var completedReps = 0

        var targetPaceTotal = 0
        var paceInRange = 0
        var paceFaster = 0
        var paceSlower = 0
        var paceUnmeasuredOrApprox = 0

        struct RoleAccumulator {
            var total = 0
            var completed = 0
            var skipped = 0
            var partial = 0
            var notStarted = 0
            var approximate = 0
            var activeSeconds: TimeInterval = 0
            var distanceMeters: Double = 0
            var paceCoveredSeconds: TimeInterval = 0
            var paceCoveredMeters: Double = 0
        }

        var roleMap: [WorkoutSegmentRole: RoleAccumulator] = [:]
        var groupedExecutions: [String: (name: String, category: StructuredWorkoutCategory, stepCount: Int, points: [RepeatedWorkoutExecutionPoint])] = [:]

        for run in summaries {
            let detail = details[run.id]
            let hasWorkout = run.isStructuredWorkout || detail?.workoutResult != nil || (detail?.hasWorkoutResultIssue == true)
            guard hasWorkout else { continue }
            totalRuns += 1

            if detail?.hasWorkoutResultIssue == true {
                unreadablePayloads += 1
                continue
            }
            guard let result = detail?.workoutResult, result.isValid else {
                if run.isStructuredWorkout { unreadablePayloads += 1 }
                continue
            }

            switch result.status {
            case .completed: completedWorkouts += 1
            case .completedWithSkips: completedWithSkips += 1
            case .partial: partialWorkouts += 1
            case .notStarted: notStartedWorkouts += 1
            }

            // Track repetition group completion per (repeatGroupID, repetitionIndex).
            var repOutcomeMap: [String: [WorkoutSegmentOutcome]] = [:]

            var workActive: TimeInterval = 0
            var workDist: Double = 0
            var workPaceSec: TimeInterval = 0
            var workPaceDist: Double = 0
            var runHasApprox = false

            for (idx, seg) in result.segmentResults.enumerated() {
                totalSegs += 1
                var acc = roleMap[seg.role] ?? RoleAccumulator()
                acc.total += 1

                switch seg.outcome {
                case .completed:
                    completedSegs += 1
                    acc.completed += 1
                case .skipped:
                    skippedSegs += 1
                    acc.skipped += 1
                case .partial:
                    partialSegs += 1
                    acc.partial += 1
                case .notStarted:
                    notStartedSegs += 1
                    acc.notStarted += 1
                }

                if seg.isMeasurementApproximate {
                    approxSegs += 1
                    acc.approximate += 1
                    runHasApprox = true
                }

                if seg.outcome != .notStarted {
                    if let dur = seg.activeDurationSeconds, dur.isFinite, dur > 0 {
                        acc.activeSeconds += dur
                        if seg.role == .work && seg.outcome == .completed { workActive += dur }
                    }
                    if let dist = seg.recordedDistanceMeters, dist.isFinite, dist > 0 {
                        acc.distanceMeters += dist
                        if seg.role == .work && seg.outcome == .completed { workDist += dist }
                    }
                    // Weighted pace strictly uses completed/measured segments with BOTH positive duration and distance.
                    if seg.outcome == .completed,
                       let dur = seg.activeDurationSeconds, let dist = seg.recordedDistanceMeters,
                       dur.isFinite, dist.isFinite, dur > 0, dist > 0 {
                        acc.paceCoveredSeconds += dur
                        acc.paceCoveredMeters += dist
                        if seg.role == .work {
                            workPaceSec += dur
                            workPaceDist += dist
                        }
                    }
                }

                if let targetRange = seg.targetPace {
                    targetPaceTotal += 1
                    if seg.outcome == .completed, !seg.isMeasurementApproximate,
                       let avgPace = seg.averagePaceSecondsPerKilometer {
                        switch TargetPaceEvaluator.classify(paceSecondsPerKilometer: avgPace, target: targetRange) {
                        case .inRange: paceInRange += 1
                        case .fasterThanTarget: paceFaster += 1
                        case .slowerThanTarget: paceSlower += 1
                        case .insufficientData: paceUnmeasuredOrApprox += 1
                        }
                    } else {
                        paceUnmeasuredOrApprox += 1
                    }
                }

                if idx < result.snapshot.steps.count {
                    let step = result.snapshot.steps[idx]
                    if let groupID = step.repeatGroupID, let repIdx = step.repetitionIndex {
                        let key = "\(groupID.uuidString)#\(repIdx)"
                        repOutcomeMap[key, default: []].append(seg.outcome)
                    }
                }

                roleMap[seg.role] = acc
            }

            plannedReps += repOutcomeMap.count
            completedReps += repOutcomeMap.values.filter { outcomes in
                !outcomes.isEmpty && outcomes.allSatisfy { $0 == .completed }
            }.count

            let sig = workoutSignature(for: result.snapshot)
            let workWeightedPace: Double? = (workPaceDist > 0 && workPaceSec > 0)
                ? (workPaceSec / (workPaceDist / 1_000))
                : nil

            let point = RepeatedWorkoutExecutionPoint(
                runID: run.id,
                date: run.startedAt,
                status: result.status,
                completedSegments: result.completedSegmentCount,
                totalSegments: result.segmentResults.count,
                skippedSegments: result.skippedSegmentCount,
                workActiveSeconds: workActive,
                workDistanceMeters: workDist,
                workWeightedPaceSecondsPerKilometer: workWeightedPace,
                hasApproximateMeasurements: runHasApprox
            )
            var group = groupedExecutions[sig] ?? (
                name: result.snapshot.name,
                category: result.snapshot.category,
                stepCount: result.snapshot.steps.count,
                points: []
            )
            group.points.append(point)
            groupedExecutions[sig] = group
        }

        let roleSummaries = WorkoutSegmentRole.allCases.compactMap { role -> WorkoutRoleExecutionSummary? in
            guard let acc = roleMap[role], acc.total > 0 else { return nil }
            let weightedPace: Double? = (acc.paceCoveredMeters > 0 && acc.paceCoveredSeconds > 0)
                ? (acc.paceCoveredSeconds / (acc.paceCoveredMeters / 1_000))
                : nil
            return WorkoutRoleExecutionSummary(
                role: role,
                totalSegments: acc.total,
                completedSegments: acc.completed,
                skippedSegments: acc.skipped,
                partialSegments: acc.partial,
                notStartedSegments: acc.notStarted,
                approximateSegments: acc.approximate,
                measuredActiveSeconds: acc.activeSeconds,
                measuredDistanceMeters: acc.distanceMeters,
                weightedPaceSecondsPerKilometer: weightedPace
            )
        }

        let repeatedGroups = groupedExecutions
            .compactMap { key, value -> RepeatedWorkoutGroup? in
                guard value.points.count >= 2 else { return nil }
                let ordered = value.points.sorted {
                    $0.date == $1.date ? $0.runID.uuidString < $1.runID.uuidString : $0.date < $1.date
                }
                return RepeatedWorkoutGroup(
                    signature: key,
                    displayName: value.name,
                    category: value.category,
                    stepCount: value.stepCount,
                    executions: ordered
                )
            }
            .sorted { lhs, rhs in
                if lhs.executions.count != rhs.executions.count {
                    return lhs.executions.count > rhs.executions.count
                }
                return lhs.displayName < rhs.displayName
            }

        return StructuredWorkoutAnalyticsReport(
            totalStructuredRuns: totalRuns,
            completedWorkoutsCount: completedWorkouts,
            completedWithSkipsCount: completedWithSkips,
            partialWorkoutsCount: partialWorkouts,
            notStartedWorkoutsCount: notStartedWorkouts,
            unreadablePayloadCount: unreadablePayloads,
            totalSegmentsCount: totalSegs,
            completedSegmentsCount: completedSegs,
            skippedSegmentsCount: skippedSegs,
            partialSegmentsCount: partialSegs,
            notStartedSegmentsCount: notStartedSegs,
            approximateSegmentsCount: approxSegs,
            plannedRepetitionsCount: plannedReps,
            completedRepetitionsCount: completedReps,
            targetPaceSummary: TargetPaceExecutionSummary(
                segmentsWithTargetPace: targetPaceTotal,
                inRangeCount: paceInRange,
                fasterThanTargetCount: paceFaster,
                slowerThanTargetCount: paceSlower,
                unmeasuredOrApproximateCount: paceUnmeasuredOrApprox
            ),
            roleSummaries: roleSummaries,
            repeatedGroups: repeatedGroups
        )
    }

    // MARK: Task 14 — Training Adherence Analytics

    static func analyzeTrainingAdherence(
        plans: [TrainingPlan],
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail],
        validRunIDs: Set<UUID>,
        now: Date
    ) -> TrainingAdherenceOverview {
        let summaryByID = Dictionary(uniqueKeysWithValues: summaries.map { ($0.id, $0) })
        var globallyCountedRunIDs: Set<UUID> = []

        // Process active plan first so any hypothetical cross-plan duplicate never double-counts against active adherence.
        let orderedPlans = plans
            .filter { $0.lifecycle != .draft }
            .sorted { lhs, rhs in
                if (lhs.lifecycle == .active) != (rhs.lifecycle == .active) {
                    return lhs.lifecycle == .active
                }
                return lhs.createdAt > rhs.createdAt
            }

        var reports: [PlanAdherenceReport] = []
        for plan in orderedPlans {
            var totalScheduled = 0
            var restCount = 0
            var completed = 0
            var skipped = 0
            var pastUncompleted = 0
            var upcoming = 0
            var fullStructured = 0
            var partialOrSkippedStructured = 0

            var weeklyMap: [Int: (scheduled: Int, completed: Int, skipped: Int, missed: Int, upcoming: Int)] = [:]

            for workout in plan.workouts.sorted(by: { $0.dayOffset < $1.dayOffset }) {
                let weekNum = workout.dayOffset / 7 + 1
                if workout.kind == .rest {
                    restCount += 1
                    continue
                }
                totalScheduled += 1
                var weekAcc = weeklyMap[weekNum] ?? (0, 0, 0, 0, 0)
                weekAcc.scheduled += 1

                // Defensive deduplication: never count the same saved run twice across workouts/plans.
                let effectiveValidIDs: Set<UUID>
                if let rid = workout.runID, globallyCountedRunIDs.contains(rid) {
                    effectiveValidIDs = validRunIDs.subtracting([rid])
                } else {
                    effectiveValidIDs = validRunIDs
                }

                let status = workout.status(configuration: plan.configuration, validRunIDs: effectiveValidIDs, now: now)
                switch status {
                case .completed:
                    completed += 1
                    weekAcc.completed += 1
                    if let rid = workout.runID {
                        globallyCountedRunIDs.insert(rid)
                        if let detail = details[rid], let result = detail.workoutResult {
                            if result.status == .completed {
                                fullStructured += 1
                            } else {
                                partialOrSkippedStructured += 1
                            }
                        } else if workout.structuredWorkoutID != nil,
                                  let summary = summaryByID[rid],
                                  !summary.isStructuredWorkout {
                            // Scheduled workout had an attached structured definition, but the linked run was recorded without it.
                            partialOrSkippedStructured += 1
                        }
                    }
                case .skipped:
                    skipped += 1
                    weekAcc.skipped += 1
                case .missed:
                    pastUncompleted += 1
                    weekAcc.missed += 1
                case .today, .upcoming:
                    upcoming += 1
                    weekAcc.upcoming += 1
                case .rest:
                    break
                }

                weeklyMap[weekNum] = weekAcc
            }

            let weeklyBreakdown = (1...plan.configuration.weeks).map { week in
                let acc = weeklyMap[week] ?? (0, 0, 0, 0, 0)
                return WeeklyAdherenceSummary(
                    weekNumber: week,
                    scheduledCount: acc.scheduled,
                    completedCount: acc.completed,
                    skippedCount: acc.skipped,
                    pastUncompletedCount: acc.missed,
                    upcomingCount: acc.upcoming
                )
            }

            reports.append(PlanAdherenceReport(
                planID: plan.id,
                planTitle: plan.title,
                lifecycle: plan.lifecycle,
                isEnded: plan.isEnded(now: now),
                currentWeek: plan.week(now: now),
                totalWeeks: plan.configuration.weeks,
                totalScheduledWorkouts: totalScheduled,
                restDaysCount: restCount,
                completedWorkouts: completed,
                skippedWorkouts: skipped,
                pastUncompletedWorkouts: pastUncompleted,
                upcomingWorkouts: upcoming,
                fullyCompletedStructuredCount: fullStructured,
                linkedWithSkipsOrPartialStructuredCount: partialOrSkippedStructured,
                weeklyBreakdown: weeklyBreakdown
            ))
        }

        let activeReport = reports.first { $0.lifecycle == .active }
        let others = reports.filter { $0.id != activeReport?.id }
        return TrainingAdherenceOverview(activePlanReport: activeReport, otherPlanReports: others)
    }

    // MARK: Task 11 — Run Comparison Engine

    static func compareRuns(
        baselineSummary: AnalyticsRunSummary,
        baselineDetail: AnalyticsRunDetail?,
        comparisonSummary: AnalyticsRunSummary,
        comparisonDetail: AnalyticsRunDetail?
    ) -> RunComparisonReport {
        var notComparableReasons: [String] = []
        var caveatReasons: [String] = []

        if baselineSummary.distanceMeters < 1_000 || comparisonSummary.distanceMeters < 1_000 {
            notComparableReasons.append(String(localized: "At least one run is shorter than 1.00 km, making pace comparison unreliable."))
        }
        if baselineSummary.averagePaceSecondsPerKilometer == nil || comparisonSummary.averagePaceSecondsPerKilometer == nil {
            notComparableReasons.append(String(localized: "One or both runs lack valid positive distance and active duration for average pace."))
        }

        let minDist = min(baselineSummary.distanceMeters, comparisonSummary.distanceMeters)
        let maxDist = max(baselineSummary.distanceMeters, comparisonSummary.distanceMeters)
        if minDist > 0 {
            let ratio = maxDist / minDist
            if ratio > 2.0 {
                notComparableReasons.append(String(localized: "Run distances differ by more than 2×; pacing across very different distances is not directly comparable."))
            } else if ratio > 1.25 {
                caveatReasons.append(String(localized: "Distances differ by more than 25%, which naturally affects average pace."))
            }
        }

        if baselineSummary.isStructuredWorkout != comparisonSummary.isStructuredWorkout {
            caveatReasons.append(String(localized: "Comparing a structured workout against a non-structured run."))
        } else if let baseRes = baselineDetail?.workoutResult, let compRes = comparisonDetail?.workoutResult {
            if workoutSignature(for: baseRes.snapshot) != workoutSignature(for: compRes.snapshot) {
                caveatReasons.append(String(localized: "These structured workouts have different segment definitions or targets."))
            }
            if baseRes.status != .completed || compRes.status != .completed {
                caveatReasons.append(String(localized: "One or both structured workouts include skipped or incomplete segments."))
            }
        }

        let comparability: RunComparabilityLevel
        if !notComparableReasons.isEmpty {
            comparability = .notDirectlyComparable(reasons: notComparableReasons + caveatReasons)
        } else if !caveatReasons.isEmpty {
            comparability = .partiallyComparable(reasons: caveatReasons)
        } else {
            comparability = .directlyComparable
        }

        let paceDelta: Double?
        if let bPace = baselineSummary.averagePaceSecondsPerKilometer,
           let cPace = comparisonSummary.averagePaceSecondsPerKilometer {
            paceDelta = cPace - bPace
        } else {
            paceDelta = nil
        }

        // Elevation comparison requires BOTH runs to have complete GPS altitude estimates.
        let elevationComparison: ElevationComparisonOutcome
        if let bElev = baselineSummary.elevationGainMeters, baselineSummary.elevationIsComplete,
           let cElev = comparisonSummary.elevationGainMeters, comparisonSummary.elevationIsComplete {
            elevationComparison = .comparable(
                baselineMeters: bElev,
                comparisonMeters: cElev,
                deltaMeters: cElev - bElev
            )
        } else if baselineSummary.elevationGainMeters != nil || comparisonSummary.elevationGainMeters != nil {
            elevationComparison = .notComparable(
                reason: String(localized: "Direct elevation delta omitted because one or both runs have incomplete or unavailable GPS altitude data.")
            )
        } else {
            elevationComparison = .notComparable(
                reason: String(localized: "GPS elevation data is unavailable for both runs.")
            )
        }

        // Split comparisons (1,000 m splits strictly separated from workout segments).
        var splitItems: [SplitComparisonItem] = []
        var splitNote: String? = nil
        if baselineDetail?.hasSplitIssue == true || comparisonDetail?.hasSplitIssue == true {
            splitNote = String(localized: "Split comparison unavailable because stored split data could not be read for one or both runs.")
        } else {
            let bSplits = (baselineDetail?.splits ?? []).filter { abs($0.distanceMeters - 1_000) < 0.001 }
            let cSplits = (comparisonDetail?.splits ?? []).filter { abs($0.distanceMeters - 1_000) < 0.001 }
            let bMap = Dictionary(uniqueKeysWithValues: bSplits.map { ($0.number, $0) })
            let cMap = Dictionary(uniqueKeysWithValues: cSplits.map { ($0.number, $0) })
            let maxSplit = max(bMap.keys.max() ?? 0, cMap.keys.max() ?? 0)
            if maxSplit > 0 {
                for num in 1...maxSplit {
                    let b = bMap[num]
                    let c = cMap[num]
                    splitItems.append(SplitComparisonItem(
                        splitNumber: num,
                        baselineDurationSeconds: b?.durationSeconds,
                        comparisonDurationSeconds: c?.durationSeconds,
                        baselinePaceSecondsPerKilometer: b?.paceSecondsPerKilometer,
                        comparisonPaceSecondsPerKilometer: c?.paceSecondsPerKilometer
                    ))
                }
                if bSplits.count != cSplits.count {
                    splitNote = String(localized: "Runs have different completed kilometer split counts (\(bSplits.count) vs \(cSplits.count)).")
                }
            } else {
                splitNote = String(localized: "Neither run contains completed 1 km splits.")
            }
        }

        // Structured workout segment comparisons (only when both have valid results with matching step structure).
        var segmentItems: [WorkoutSegmentComparisonItem] = []
        var workoutNote: String? = nil
        if baselineDetail?.hasWorkoutResultIssue == true || comparisonDetail?.hasWorkoutResultIssue == true {
            workoutNote = String(localized: "Structured workout details could not be read for one or both runs.")
        } else if let bRes = baselineDetail?.workoutResult, let cRes = comparisonDetail?.workoutResult {
            if workoutSignature(for: bRes.snapshot) == workoutSignature(for: cRes.snapshot),
               bRes.segmentResults.count == cRes.segmentResults.count {
                for idx in 0..<bRes.segmentResults.count {
                    let bSeg = bRes.segmentResults[idx]
                    let cSeg = cRes.segmentResults[idx]
                    segmentItems.append(WorkoutSegmentComparisonItem(
                        stepIndex: idx,
                        title: cSeg.displayTitle,
                        role: cSeg.role,
                        target: cSeg.target,
                        baselineOutcome: bSeg.outcome,
                        comparisonOutcome: cSeg.outcome,
                        baselineActiveSeconds: bSeg.activeDurationSeconds,
                        comparisonActiveSeconds: cSeg.activeDurationSeconds,
                        baselineDistanceMeters: bSeg.recordedDistanceMeters,
                        comparisonDistanceMeters: cSeg.recordedDistanceMeters,
                        baselinePaceSecondsPerKilometer: bSeg.averagePaceSecondsPerKilometer,
                        comparisonPaceSecondsPerKilometer: cSeg.averagePaceSecondsPerKilometer,
                        hasApproximateMeasurement: bSeg.isMeasurementApproximate || cSeg.isMeasurementApproximate
                    ))
                }
            } else {
                workoutNote = String(localized: "Segment-by-segment comparison requires two executions of the same workout structure (identical segment roles and targets).")
            }
        } else if baselineSummary.isStructuredWorkout || comparisonSummary.isStructuredWorkout {
            workoutNote = String(localized: "Only one of the selected activities is a structured workout.")
        }

        return RunComparisonReport(
            baselineSummary: baselineSummary,
            comparisonSummary: comparisonSummary,
            comparability: comparability,
            distanceDeltaMeters: comparisonSummary.distanceMeters - baselineSummary.distanceMeters,
            activeDurationDeltaSeconds: comparisonSummary.activeSeconds - baselineSummary.activeSeconds,
            averagePaceDeltaSecondsPerKilometer: paceDelta,
            elevationComparison: elevationComparison,
            splitComparisons: splitItems,
            splitComparisonNote: splitNote,
            segmentComparisons: segmentItems,
            workoutComparisonNote: workoutNote,
            neutralFitnessDisclaimer: String(localized: "Differences reflect recorded measurements between these two sessions only and do not establish a verified change in physiological fitness.")
        )
    }
}
