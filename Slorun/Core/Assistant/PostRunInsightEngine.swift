import Foundation

nonisolated struct PostRunInsight: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case goalOutcome
        case structuredWorkout
        case splitSummary
        case comparableRun
        case weeklyContribution
        case plannedWorkout
        case insufficientComparison
    }

    let id: String
    let kind: Kind
    let title: String
    let detail: String
}

/// Generates strictly factual post-run insights from verified recorded run data and local history.
/// Never fabricates comparisons, ratings, health claims, or AI-generated explanations.
enum PostRunInsightEngine {
    static func insights(
        for snapshot: RunSessionSnapshot,
        history: [RunHistoryEntry],
        activePlan: TrainingPlan?,
        validRunIDs: Set<UUID>,
        format: DistanceFormat,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [PostRunInsight] {
        guard !snapshot.isSample else { return [] }
        var items: [PostRunInsight] = []

        let meters = snapshot.recordedRun?.metrics.distanceMeters ?? (snapshot.distanceKilometers * 1000)
        let activeSeconds = snapshot.recordedRun?.metrics.activeSeconds ?? Double(snapshot.elapsedSeconds)

        // 1. Goal outcome.
        if let goal = snapshot.goal, goal != .open, let progress = snapshot.goalProgress {
            if progress.reached {
                let excess = max(0, progress.actual - progress.target)
                let detail: String
                if excess > 0.5 {
                    switch goal {
                    case .distance:
                        detail = String(localized: "Exceeded your \(format.distance(meters: progress.target)) target by \(format.distance(meters: excess)).")
                    case .duration:
                        detail = String(localized: "Exceeded your \(DistanceFormat.clock(progress.target)) target by \(DistanceFormat.clock(excess)).")
                    case .open:
                        detail = String(localized: "Target reached.")
                    }
                } else {
                    detail = String(localized: "Completed your \(format.goalTitle(goal)) target.")
                }
                items.append(PostRunInsight(
                    id: "goal-outcome",
                    kind: .goalOutcome,
                    title: String(localized: "Goal Reached"),
                    detail: detail
                ))
            } else {
                let remainingText: String
                switch goal {
                case .distance: remainingText = format.distance(meters: progress.remaining)
                case .duration: remainingText = DistanceFormat.clock(progress.remaining.rounded(.up))
                case .open: remainingText = ""
                }
                items.append(PostRunInsight(
                    id: "goal-outcome",
                    kind: .goalOutcome,
                    title: String(localized: "Goal Progress"),
                    detail: String(localized: "\(Int((progress.fraction * 100).rounded(.down)))% completed · \(remainingText) short of target.")
                ))
            }
        }

        // 1b. Structured workout execution summary.
        if let workoutResult = snapshot.structuredWorkoutResult {
            let total = workoutResult.segmentResults.count
            var detail = String(localized: "\(workoutResult.snapshot.name): \(workoutResult.completedSegmentCount) of \(total) segments completed.")
            if workoutResult.skippedSegmentCount > 0 {
                detail += " " + String(localized: "\(workoutResult.skippedSegmentCount) skipped.")
            }
            items.append(PostRunInsight(
                id: "structured-workout",
                kind: .structuredWorkout,
                title: workoutResult.status.title,
                detail: detail
            ))
        }

        // 2. Planned workout association.
        if let planned = snapshot.plannedWorkout {
            let isLinked: Bool
            if let storedID = snapshot.storedID,
               let activePlan,
               activePlan.workouts.contains(where: { $0.id == planned.workoutID && $0.runID == storedID }),
               validRunIDs.contains(storedID) {
                isLinked = true
            } else {
                isLinked = false
            }
            items.append(PostRunInsight(
                id: "planned-workout",
                kind: .plannedWorkout,
                title: String(localized: "Planned Workout"),
                detail: isLinked
                    ? String(localized: "Linked to \(planned.title) in your training plan.")
                    : String(localized: "Recorded for \(planned.title). Confirm the association to mark it linked.")
            ))
        }

        // 3. Completed kilometer splits.
        if let splitInsights = snapshot.splitInsights, splitInsights.completed > 0 {
            var detail = String(localized: "\(splitInsights.completed) completed kilometer \(splitInsights.completed == 1 ? "split" : "splits").")
            if let fastest = splitInsights.fastest {
                detail += " " + String(localized: "Fastest split: \(format.pace(secondsPerKilometer: fastest.paceSecondsPerKilometer)) \(format.unit.paceSymbol).")
            }
            items.append(PostRunInsight(
                id: "split-summary",
                kind: .splitSummary,
                title: String(localized: "Splits Recorded"),
                detail: detail
            ))
        }

        // 4. Comparable recent run comparison (strictly within 60 days and 80%–125% distance, both >= 1 km).
        let otherRealRuns = history.filter { entry in
            !entry.snapshot.isSample
                && entry.snapshot.storedID != nil
                && entry.id != snapshot.storedID
        }

        let currentPace = snapshot.recordedRun?.metrics.averagePaceSecondsPerKilometer
            ?? (meters > 0 && activeSeconds > 0 ? activeSeconds / (meters / 1000) : nil)

        if meters >= 1_000, let currentPace, currentPace.isFinite, currentPace > 0 {
            let comparable = otherRealRuns.first { entry in
                let age = snapshot.date.timeIntervalSince(entry.snapshot.date)
                guard age >= 0, age <= 60 * 86_400 else { return false }
                let otherMeters = entry.snapshot.recordedRun?.metrics.distanceMeters ?? (entry.snapshot.distanceKilometers * 1000)
                guard otherMeters >= 1_000,
                      (meters * 0.80...meters * 1.25).contains(otherMeters) else { return false }
                let otherPace = entry.snapshot.recordedRun?.metrics.averagePaceSecondsPerKilometer
                    ?? (otherMeters > 0 && entry.snapshot.elapsedSeconds > 0
                        ? Double(entry.snapshot.elapsedSeconds) / (otherMeters / 1000) : nil)
                return otherPace.map { $0.isFinite && $0 > 0 } ?? false
            }

            if let comparable {
                let otherMeters = comparable.snapshot.recordedRun?.metrics.distanceMeters ?? (comparable.snapshot.distanceKilometers * 1000)
                let otherSeconds = comparable.snapshot.recordedRun?.metrics.activeSeconds ?? Double(comparable.snapshot.elapsedSeconds)
                let otherPace = comparable.snapshot.recordedRun?.metrics.averagePaceSecondsPerKilometer
                    ?? (otherSeconds / (otherMeters / 1000))
                let convertedDelta = (currentPace - otherPace) * format.unit.meters / 1000
                let absDelta = Int(abs(convertedDelta).rounded())
                let dateText = comparable.snapshot.date.formatted(date: .abbreviated, time: .omitted)

                let comparisonText: String
                if absDelta < 2 {
                    comparisonText = String(localized: "Average pace matched your \(format.distance(meters: otherMeters)) run on \(dateText).")
                } else if convertedDelta < 0 {
                    comparisonText = String(localized: "Average pace was \(absDelta)s/\(format.unit.symbol) faster than your \(format.distance(meters: otherMeters)) run on \(dateText).")
                } else {
                    comparisonText = String(localized: "Average pace was \(absDelta)s/\(format.unit.symbol) slower than your \(format.distance(meters: otherMeters)) run on \(dateText).")
                }

                items.append(PostRunInsight(
                    id: "comparable-run-\(comparable.id.uuidString)",
                    kind: .comparableRun,
                    title: String(localized: "Recent Comparison"),
                    detail: comparisonText
                ))
            } else {
                items.append(PostRunInsight(
                    id: "insufficient-comparison",
                    kind: .insufficientComparison,
                    title: String(localized: "Recent Comparison"),
                    detail: String(localized: "Not enough comparable runs within the past 60 days to compare pace.")
                ))
            }
        } else if !otherRealRuns.isEmpty {
            items.append(PostRunInsight(
                id: "insufficient-comparison",
                kind: .insufficientComparison,
                title: String(localized: "Recent Comparison"),
                detail: String(localized: "Runs under 1 km or without valid pace are excluded from recent pace comparisons.")
            ))
        }

        // 5. Weekly distance contribution.
        let weekSummary = RunStatistics.period(.week, history: history, now: now, calendar: calendar)
        let alreadyIncluded = snapshot.storedID.map { id in weekSummary.runs.contains { $0.id == id } } ?? false
        let totalWeekMeters = (weekSummary.totalDistance * 1000) + (alreadyIncluded ? 0 : max(0, meters))
        let totalWeekRuns = weekSummary.runs.count + (alreadyIncluded ? 0 : 1)
        if totalWeekMeters > 0 {
            let runWord = totalWeekRuns == 1 ? String(localized: "run") : String(localized: "runs")
            items.append(PostRunInsight(
                id: "weekly-contribution",
                kind: .weeklyContribution,
                title: String(localized: "Weekly Distance"),
                detail: String(localized: "Adds \(format.distance(meters: meters)) toward \(format.distance(meters: totalWeekMeters)) across \(totalWeekRuns) \(runWord) this week.")
            ))
        }

        return items
    }
}
