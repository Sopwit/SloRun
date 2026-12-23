import Foundation

struct DistanceSample: Identifiable, Equatable {
    let date: Date
    let kilometers: Double
    var id: Date { date }
}

enum ProgressPeriod: CaseIterable {
    case week, month
    var title: String { self == .week ? String(localized: "Week") : String(localized: "Month") }
}

struct RunPeriodSummary {
    let start: Date
    let end: Date
    let runs: [RunHistoryEntry]
    let distances: [DistanceSample]
    let comparisonDistance: Double?
    var totalDistance: Double { runs.reduce(0) { $0 + $1.snapshot.distanceKilometers } }
}

/// Centralized deterministic running analytics and summary statistics namespace.
/// Pure calculations operate strictly on real saved-run value types without SwiftUI or SwiftData coupling.
enum RunStatistics {

    // MARK: - Preserved Compatibility Entry Points

    static func period(_ period: ProgressPeriod, history: [RunHistoryEntry], now: Date = .now,
                       calendar: Calendar = .current) -> RunPeriodSummary {
        let component: Calendar.Component = period == .week ? .weekOfYear : .month
        guard let interval = calendar.dateInterval(of: component, for: now) else {
            return RunPeriodSummary(start: now, end: now, runs: [], distances: [], comparisonDistance: nil)
        }
        let real = history.filter { !$0.snapshot.isSample && $0.snapshot.storedID != nil && $0.snapshot.date <= now }
        let runs = real.filter { $0.snapshot.date >= interval.start && $0.snapshot.date < interval.end }
        let buckets = Dictionary(grouping: runs, by: { calendar.startOfDay(for: $0.snapshot.date) })
            .mapValues { $0.reduce(0) { $0 + $1.snapshot.distanceKilometers } }
        var distances: [DistanceSample] = []
        var day = interval.start
        let today = calendar.startOfDay(for: now)
        while day <= today, day < interval.end {
            distances.append(DistanceSample(date: day, kilometers: buckets[day] ?? 0))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        var comparison: Double?
        let offset = period == .week ? -7 : -1
        let offsetComponent: Calendar.Component = period == .week ? .day : .month
        if let previousDate = calendar.date(byAdding: offsetComponent, value: offset, to: interval.start),
           let prior = calendar.dateInterval(of: component, for: previousDate),
           let earliest = real.map(\.snapshot.date).min(), earliest <= prior.start {
            let elapsedDays = calendar.dateComponents([.day], from: interval.start, to: today).day ?? 0
            if let matchedDay = calendar.date(byAdding: .day, value: elapsedDays, to: prior.start) {
                let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: now)
                let matchedNow = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                              second: time.second ?? 0, of: matchedDay) ?? matchedDay
                let cutoff = min(prior.end, matchedNow)
                let priorRuns = real.filter { $0.snapshot.date >= prior.start && $0.snapshot.date < cutoff }
                if !priorRuns.isEmpty, !runs.isEmpty {
                    comparison = priorRuns.reduce(0) { $0 + $1.snapshot.distanceKilometers }
                }
            }
        }
        return RunPeriodSummary(start: interval.start, end: now, runs: runs, distances: distances, comparisonDistance: comparison)
    }

    static func preparationEstimate(targetMeters: Double, history: [RunHistoryEntry], now: Date) -> TimeInterval? {
        guard targetMeters.isFinite, targetMeters >= 1000 else { return nil }
        let paces = history.prefix(30).lazy.compactMap { entry -> Double? in
            let snapshot = entry.snapshot
            guard !snapshot.isSample, snapshot.storedID != nil, let run = snapshot.recordedRun,
                  (0...60 * 86_400).contains(now.timeIntervalSince(run.startedAt)),
                  (max(1000, targetMeters * 0.67)...(targetMeters * 1.5)).contains(run.metrics.distanceMeters),
                  let pace = run.metrics.averagePaceSecondsPerKilometer,
                  RunGoalEstimate.validPace.contains(pace) else { return nil }
            return pace
        }.prefix(3).sorted()
        guard paces.count == 3 else { return nil }
        return RunGoalEstimate(seconds: paces[1] * targetMeters / 1000, from: now)?.remainingSeconds
    }

    static func longestRun(_ history: [RunHistoryEntry]) -> Double? {
        history.filter { !$0.snapshot.isSample && $0.snapshot.storedID != nil }
            .map(\.snapshot.distanceKilometers).filter { $0 > 0 }.max()
    }

    static func fastestKilometer(_ history: [RunHistoryEntry]) -> Double? {
        history.filter { !$0.snapshot.isSample && $0.snapshot.storedID != nil }
            .compactMap(\.fastestKilometerSeconds).filter { $0 > 0 }.min()
    }

    // MARK: - SLR-D-001 Lightweight Summary Extraction

    static func summaries(
        from history: [RunHistoryEntry],
        plans: [TrainingPlan] = []
    ) -> [AnalyticsRunSummary] {
        var associationMap: [UUID: AssociatedPlanWorkoutSummary] = [:]
        for plan in plans where plan.lifecycle != .draft {
            for workout in plan.workouts where workout.kind != .rest {
                guard let runID = workout.runID else { continue }
                let summary = AssociatedPlanWorkoutSummary(
                    planID: plan.id,
                    planTitle: plan.title,
                    planLifecycle: plan.lifecycle,
                    workoutID: workout.id,
                    workoutKind: workout.kind,
                    targetMinutes: workout.targetMinutes,
                    structuredWorkoutID: workout.structuredWorkoutID
                )
                if let existing = associationMap[runID] {
                    if plan.lifecycle == .active && existing.planLifecycle != .active {
                        associationMap[runID] = summary
                    }
                } else {
                    associationMap[runID] = summary
                }
            }
        }

        return history.compactMap { entry -> AnalyticsRunSummary? in
            let snap = entry.snapshot
            guard !snap.isSample, snap.storedID != nil else { return nil }
            let startedAt = snap.recordedRun?.startedAt ?? snap.date
            let endedAt = snap.recordedRun?.endedAt ?? snap.date.addingTimeInterval(Double(max(0, snap.elapsedSeconds)))
            let distanceMeters = snap.recordedRun?.metrics.distanceMeters ?? (snap.distanceKilometers * 1_000)
            let activeSeconds = snap.recordedRun?.metrics.activeSeconds ?? Double(snap.elapsedSeconds)
            guard startedAt.timeIntervalSinceReferenceDate.isFinite,
                  endedAt.timeIntervalSinceReferenceDate.isFinite,
                  distanceMeters.isFinite, distanceMeters >= 0,
                  activeSeconds.isFinite, activeSeconds >= 0 else { return nil }

            return AnalyticsRunSummary(
                id: entry.id,
                startedAt: startedAt,
                endedAt: endedAt,
                distanceMeters: distanceMeters,
                activeSeconds: activeSeconds,
                elevationGainMeters: snap.recordedRun?.metrics.elevationGainMeters ?? snap.elevationGainMeters,
                elevationIsComplete: snap.recordedRun?.metrics.elevationIsComplete ?? snap.elevationIsComplete,
                fastestKilometerSeconds: entry.fastestKilometerSeconds,
                goal: snap.goal,
                hasGoalIssue: snap.goalIssue != nil,
                structuredWorkoutName: snap.structuredWorkoutName,
                associatedWorkout: associationMap[entry.id],
                authoritativeTotalDurationSeconds: snap.timing?.totalSeconds
            )
        }
        .sorted {
            $0.startedAt == $1.startedAt ? $0.id.uuidString < $1.id.uuidString : $0.startedAt > $1.startedAt
        }
    }

    // MARK: - Time Range Resolution & Activity Filtering (Task 4)

    nonisolated static func resolveInterval(
        for range: AnalyticsTimeRange,
        summaries: [AnalyticsRunSummary],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> AnalyticsResolvedInterval {
        let futureCount = summaries.filter { $0.startedAt > now }.count
        let eligible = summaries.filter { $0.startedAt <= now }
        let todayStart = calendar.startOfDay(for: now)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? now

        switch range {
        case .week, .month, .year:
            let component: Calendar.Component = switch range {
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            default: .weekOfYear
            }
            let interval = calendar.dateInterval(of: component, for: now)
                ?? DateInterval(start: todayStart, end: tomorrowStart)
            let effectiveEnd = min(now, interval.end)
            let isPartial = effectiveEnd < interval.end
            let elapsedDays = max(1, (calendar.dateComponents([.day], from: interval.start, to: min(tomorrowStart, interval.end)).day ?? 0))
            let nominalDays = max(1, (calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 1))
            let displayEnd = isPartial ? now : (calendar.date(byAdding: .second, value: -1, to: interval.end) ?? interval.end)
            return AnalyticsResolvedInterval(
                range: range,
                start: interval.start,
                effectiveEnd: effectiveEnd,
                nominalPeriodEnd: interval.end,
                displayEnd: displayEnd,
                isPartialPeriod: isPartial,
                elapsedDayCount: elapsedDays,
                nominalDayCount: nominalDays,
                excludedFutureRunCount: futureCount,
                rangeNote: nil
            )

        case .allTime:
            let earliestStart = eligible.map(\.startedAt).min().map { calendar.startOfDay(for: $0) } ?? todayStart
            let elapsedDays = max(1, (calendar.dateComponents([.day], from: earliestStart, to: tomorrowStart).day ?? 1))
            return AnalyticsResolvedInterval(
                range: .allTime,
                start: earliestStart,
                effectiveEnd: now,
                nominalPeriodEnd: tomorrowStart,
                displayEnd: now,
                isPartialPeriod: false,
                elapsedDayCount: elapsedDays,
                nominalDayCount: elapsedDays,
                excludedFutureRunCount: futureCount,
                rangeNote: nil
            )

        case .custom(let rawStart, let rawEnd):
            var note: String? = nil
            let orderedStart: Date
            let orderedEnd: Date
            if rawStart <= rawEnd {
                orderedStart = rawStart
                orderedEnd = rawEnd
            } else {
                orderedStart = rawEnd
                orderedEnd = rawStart
                note = String(localized: "Start and end dates were normalized to chronological order.")
            }

            let startDay = calendar.startOfDay(for: orderedStart)
            let endDay = calendar.startOfDay(for: orderedEnd)
            let nominalEnd = calendar.date(byAdding: .day, value: 1, to: endDay) ?? orderedEnd
            let nominalDays = max(1, (calendar.dateComponents([.day], from: startDay, to: nominalEnd).day ?? 1))

            if startDay > todayStart {
                return AnalyticsResolvedInterval(
                    range: .custom(start: orderedStart, end: orderedEnd),
                    start: startDay,
                    effectiveEnd: startDay,
                    nominalPeriodEnd: nominalEnd,
                    displayEnd: endDay,
                    isPartialPeriod: true,
                    elapsedDayCount: 0,
                    nominalDayCount: nominalDays,
                    excludedFutureRunCount: futureCount,
                    rangeNote: String(localized: "Selected custom dates are in the future.")
                )
            }

            let clampedToNow = nominalEnd > tomorrowStart
            if clampedToNow && note == nil {
                note = String(localized: "Future dates after today are excluded from recorded totals.")
            }
            let effectiveEnd = nominalEnd > now ? now : nominalEnd
            let effectiveEndDayCeiling = min(nominalEnd, tomorrowStart)
            let elapsedDays = max(1, (calendar.dateComponents([.day], from: startDay, to: effectiveEndDayCeiling).day ?? 1))
            let displayEnd = clampedToNow ? todayStart : endDay

            return AnalyticsResolvedInterval(
                range: .custom(start: orderedStart, end: orderedEnd),
                start: startDay,
                effectiveEnd: effectiveEnd,
                nominalPeriodEnd: nominalEnd,
                displayEnd: displayEnd,
                isPartialPeriod: nominalEnd > now,
                elapsedDayCount: elapsedDays,
                nominalDayCount: nominalDays,
                excludedFutureRunCount: futureCount,
                rangeNote: note
            )
        }
    }

    /// Selects summaries belonging to `interval` using `startedAt` as the authoritative grouping timestamp.
    nonisolated static func runs(
        in interval: AnalyticsResolvedInterval,
        from summaries: [AnalyticsRunSummary],
        now: Date = .now
    ) -> [AnalyticsRunSummary] {
        guard interval.elapsedDayCount > 0 else { return [] }
        return summaries.filter { run in
            guard run.startedAt <= now, run.startedAt >= interval.start else { return false }
            if interval.isPartialPeriod {
                return run.startedAt <= interval.effectiveEnd && run.startedAt < interval.nominalPeriodEnd
            } else {
                return run.startedAt < interval.nominalPeriodEnd
            }
        }
    }

    // MARK: - Core Performance Metrics (Task 5)

    nonisolated static func coreMetrics(
        for periodRuns: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail] = [:],
        calendar: Calendar = .current
    ) -> AnalyticsCoreMetrics {
        let count = periodRuns.count
        guard count > 0 else {
            return AnalyticsCoreMetrics(
                runCount: 0,
                activeDayCount: 0,
                midnightSpanningRunCount: 0,
                totalDistanceMeters: 0,
                totalActiveSeconds: 0,
                totalElapsedSeconds: .exact(0),
                validElapsedRunCount: 0,
                averageDistanceMetersPerRun: .unavailable(disclosure: String(localized: "No saved runs in this period.")),
                weightedAveragePaceSecondsPerKilometer: .unavailable(disclosure: String(localized: "Requires at least one run with positive distance and active duration.")),
                paceCoveredRunCount: 0,
                longestRunMeters: .unavailable(disclosure: String(localized: "No saved runs in this period.")),
                longestRunID: nil,
                elevationGainMeters: .unavailable(disclosure: String(localized: "No saved runs in this period.")),
                completeElevationRunCount: 0,
                incompleteElevationRunCount: 0,
                missingElevationRunCount: 0,
                achievedGoalsCount: 0,
                goalSessionsCount: 0,
                unavailableGoalsCount: 0,
                completedStructuredWorkoutsCount: 0,
                skippedSegmentStructuredWorkoutsCount: 0,
                partialStructuredWorkoutsCount: 0,
                structuredWorkoutSessionsCount: 0
            )
        }

        var activeDays = Set<Date>()
        var midnightCount = 0
        var totalDistance: Double = 0
        var totalActive: TimeInterval = 0

        var elapsedSum: TimeInterval = 0
        var validElapsedRuns = 0

        var paceDistanceSum: Double = 0
        var paceActiveSum: TimeInterval = 0
        var paceCoveredRuns = 0

        var longestMeters: Double = 0
        var longestID: UUID? = nil

        var elevationSum: Double = 0
        var completeElevCount = 0
        var incompleteElevCount = 0
        var missingElevCount = 0

        var achievedGoals = 0
        var goalSessions = 0
        var unavailableGoals = 0

        var structuredSessions = 0
        var structuredCompleted = 0
        var structuredWithSkips = 0
        var structuredPartial = 0

        for run in periodRuns {
            activeDays.insert(calendar.startOfDay(for: run.startedAt))
            if run.spansMidnight(in: calendar) {
                midnightCount += 1
            }

            totalDistance += run.distanceMeters
            totalActive += run.activeSeconds

            if let elapsed = run.validElapsedSeconds {
                elapsedSum += elapsed
                validElapsedRuns += 1
            }

            if run.distanceMeters > 0 && run.activeSeconds > 0 {
                paceDistanceSum += run.distanceMeters
                paceActiveSum += run.activeSeconds
                paceCoveredRuns += 1
            }

            if run.distanceMeters > 0 {
                if longestID == nil || run.distanceMeters > longestMeters + 1e-6 {
                    longestMeters = run.distanceMeters
                    longestID = run.id
                }
            }

            if let elev = run.elevationGainMeters, elev.isFinite, elev >= 0 {
                elevationSum += elev
                if run.elevationIsComplete {
                    completeElevCount += 1
                } else {
                    incompleteElevCount += 1
                }
            } else {
                missingElevCount += 1
            }

            if run.hasGoalIssue {
                unavailableGoals += 1
            } else if let progress = run.goalProgress {
                goalSessions += 1
                if progress.reached { achievedGoals += 1 }
            }

            let detail = details[run.id]
            if run.isStructuredWorkout || detail?.workoutResult != nil {
                structuredSessions += 1
                if let status = detail?.workoutResult?.status {
                    switch status {
                    case .completed: structuredCompleted += 1
                    case .completedWithSkips: structuredWithSkips += 1
                    case .partial, .notStarted: structuredPartial += 1
                    }
                }
            }
        }

        // Elapsed duration value & quality
        let elapsedValue: AnalyticsValue<TimeInterval>
        if validElapsedRuns == count {
            elapsedValue = .derived(
                elapsedSum,
                disclosure: String(localized: "Wall-clock duration from start to finish across all \(count) runs.")
            )
        } else if validElapsedRuns > 0 {
            elapsedValue = .incomplete(
                elapsedSum,
                disclosure: String(localized: "Valid wall-clock span available for \(validElapsedRuns) of \(count) runs.")
            )
        } else {
            elapsedValue = .unavailable(
                disclosure: String(localized: "Valid start-to-finish clock timestamps unavailable.")
            )
        }

        // Average distance per run
        let avgDistValue: AnalyticsValue<Double> = .derived(totalDistance / Double(count))

        // Weighted average pace: strictly total qualifying active seconds / total qualifying kilometers
        let weightedPaceValue: AnalyticsValue<Double>
        if paceDistanceSum > 0 && paceActiveSum > 0 {
            let pace = paceActiveSum / (paceDistanceSum / 1_000)
            if pace.isFinite && pace > 0 {
                if paceCoveredRuns == count {
                    weightedPaceValue = .derived(
                        pace,
                        disclosure: String(localized: "Distance-weighted average pace (total active time ÷ total distance).")
                    )
                } else {
                    weightedPaceValue = .incomplete(
                        pace,
                        disclosure: String(localized: "Weighted average pace across \(paceCoveredRuns) of \(count) runs with positive distance.")
                    )
                }
            } else {
                weightedPaceValue = .unavailable(disclosure: String(localized: "Pace unavailable."))
            }
        } else {
            weightedPaceValue = .unavailable(
                disclosure: String(localized: "Requires positive recorded distance and active time.")
            )
        }

        // Longest run
        let longestValue: AnalyticsValue<Double> = longestID != nil
            ? .exact(longestMeters)
            : .unavailable(disclosure: String(localized: "No run with positive distance in this period."))

        // Elevation gain with completeness disclosure (never substitutes 0 when unmeasured)
        let measuredElevCount = completeElevCount + incompleteElevCount
        let elevationValue: AnalyticsValue<Double>
        if measuredElevCount == 0 {
            elevationValue = .unavailable(
                disclosure: String(localized: "Reliable GPS elevation data was unavailable for runs in this period.")
            )
        } else if completeElevCount == count {
            elevationValue = .approximate(
                elevationSum,
                disclosure: String(localized: "GPS altitude estimate with complete coverage across all \(count) \(count == 1 ? "run" : "runs").")
            )
        } else {
            elevationValue = .incomplete(
                elevationSum,
                disclosure: String(localized: "GPS altitude recorded on \(measuredElevCount) of \(count) runs (\(completeElevCount) complete, \(incompleteElevCount) partial).")
            )
        }

        return AnalyticsCoreMetrics(
            runCount: count,
            activeDayCount: activeDays.count,
            midnightSpanningRunCount: midnightCount,
            totalDistanceMeters: totalDistance,
            totalActiveSeconds: totalActive,
            totalElapsedSeconds: elapsedValue,
            validElapsedRunCount: validElapsedRuns,
            averageDistanceMetersPerRun: avgDistValue,
            weightedAveragePaceSecondsPerKilometer: weightedPaceValue,
            paceCoveredRunCount: paceCoveredRuns,
            longestRunMeters: longestValue,
            longestRunID: longestID,
            elevationGainMeters: elevationValue,
            completeElevationRunCount: completeElevCount,
            incompleteElevationRunCount: incompleteElevCount,
            missingElevationRunCount: missingElevCount,
            achievedGoalsCount: achievedGoals,
            goalSessionsCount: goalSessions,
            unavailableGoalsCount: unavailableGoals,
            completedStructuredWorkoutsCount: structuredCompleted,
            skippedSegmentStructuredWorkoutsCount: structuredWithSkips,
            partialStructuredWorkoutsCount: structuredPartial,
            structuredWorkoutSessionsCount: structuredSessions
        )
    }

    // MARK: - Honest Prior-Period Comparison (Task 4)

    nonisolated static func comparePeriod(
        for interval: AnalyticsResolvedInterval,
        allSummaries: [AnalyticsRunSummary],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> AnalyticsPeriodComparison {
        if case .allTime = interval.range {
            return .notApplicable(reason: String(localized: "All-time view covers your entire saved running history."))
        }
        guard interval.elapsedDayCount > 0 else {
            return .unavailable(reason: String(localized: "No elapsed days in the selected date range."))
        }

        let eligible = allSummaries.filter { $0.startedAt <= now }
        guard let earliestRunDate = eligible.map(\.startedAt).min() else {
            return .unavailable(reason: String(localized: "Save runs across consecutive periods to compare progress."))
        }

        let priorStart: Date
        let priorNominalEnd: Date
        let priorEffectiveCutoff: Date
        var windowDescription: String
        var hasLengthWarning = false

        let todayStart = calendar.startOfDay(for: now)
        let timeOfDay = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: now)

        switch interval.range {
        case .week:
            guard let prevWeekRef = calendar.date(byAdding: .weekOfYear, value: -1, to: interval.start),
                  let priorWeek = calendar.dateInterval(of: .weekOfYear, for: prevWeekRef) else {
                return .unavailable(reason: String(localized: "Could not resolve prior calendar week."))
            }
            priorStart = priorWeek.start
            priorNominalEnd = priorWeek.end
            if interval.isPartialPeriod {
                let elapsedDays = max(0, calendar.dateComponents([.day], from: interval.start, to: todayStart).day ?? 0)
                let matchedDay = calendar.date(byAdding: .day, value: elapsedDays, to: priorStart) ?? priorStart
                let matchedInstant = calendar.date(
                    bySettingHour: timeOfDay.hour ?? 0,
                    minute: timeOfDay.minute ?? 0,
                    second: timeOfDay.second ?? 0,
                    of: matchedDay
                ) ?? matchedDay
                priorEffectiveCutoff = min(priorNominalEnd, matchedInstant)
                windowDescription = String(localized: "vs equivalent \(interval.elapsedDayCount)-day elapsed window last week")
            } else {
                priorEffectiveCutoff = priorNominalEnd
                windowDescription = String(localized: "vs previous 7-day week")
            }

        case .month:
            guard let prevMonthRef = calendar.date(byAdding: .month, value: -1, to: interval.start),
                  let priorMonth = calendar.dateInterval(of: .month, for: prevMonthRef) else {
                return .unavailable(reason: String(localized: "Could not resolve prior calendar month."))
            }
            priorStart = priorMonth.start
            priorNominalEnd = priorMonth.end
            let priorFullDays = max(1, calendar.dateComponents([.day], from: priorStart, to: priorNominalEnd).day ?? 1)
            if interval.isPartialPeriod {
                let elapsedDays = max(0, calendar.dateComponents([.day], from: interval.start, to: todayStart).day ?? 0)
                let matchedDay = calendar.date(byAdding: .day, value: elapsedDays, to: priorStart) ?? priorNominalEnd
                let matchedInstant = calendar.date(
                    bySettingHour: timeOfDay.hour ?? 0,
                    minute: timeOfDay.minute ?? 0,
                    second: timeOfDay.second ?? 0,
                    of: matchedDay
                ) ?? matchedDay
                if matchedInstant >= priorNominalEnd && interval.elapsedDayCount > priorFullDays {
                    priorEffectiveCutoff = priorNominalEnd
                    hasLengthWarning = true
                    windowDescription = String(localized: "vs full \(priorFullDays)-day prior month (shorter than current \(interval.elapsedDayCount)-day window)")
                } else {
                    priorEffectiveCutoff = min(priorNominalEnd, matchedInstant)
                    windowDescription = String(localized: "vs equivalent \(interval.elapsedDayCount)-day elapsed window last month")
                }
            } else {
                priorEffectiveCutoff = priorNominalEnd
                hasLengthWarning = priorFullDays != interval.nominalDayCount
                windowDescription = hasLengthWarning
                    ? String(localized: "vs prior month (\(priorFullDays) days vs \(interval.nominalDayCount) days)")
                    : String(localized: "vs prior month")
            }

        case .year:
            guard let prevYearRef = calendar.date(byAdding: .year, value: -1, to: interval.start),
                  let priorYear = calendar.dateInterval(of: .year, for: prevYearRef) else {
                return .unavailable(reason: String(localized: "Could not resolve prior calendar year."))
            }
            priorStart = priorYear.start
            priorNominalEnd = priorYear.end
            let priorFullDays = max(1, calendar.dateComponents([.day], from: priorStart, to: priorNominalEnd).day ?? 365)
            if interval.isPartialPeriod {
                let elapsedDays = max(0, calendar.dateComponents([.day], from: interval.start, to: todayStart).day ?? 0)
                let matchedDay = calendar.date(byAdding: .day, value: elapsedDays, to: priorStart) ?? priorNominalEnd
                let matchedInstant = calendar.date(
                    bySettingHour: timeOfDay.hour ?? 0,
                    minute: timeOfDay.minute ?? 0,
                    second: timeOfDay.second ?? 0,
                    of: matchedDay
                ) ?? matchedDay
                if matchedInstant >= priorNominalEnd && interval.elapsedDayCount > priorFullDays {
                    priorEffectiveCutoff = priorNominalEnd
                    hasLengthWarning = true
                    windowDescription = String(localized: "vs full \(priorFullDays)-day prior year (leap-year length difference)")
                } else {
                    priorEffectiveCutoff = min(priorNominalEnd, matchedInstant)
                    windowDescription = String(localized: "vs equivalent \(interval.elapsedDayCount)-day year-to-date window last year")
                }
            } else {
                priorEffectiveCutoff = priorNominalEnd
                hasLengthWarning = priorFullDays != interval.nominalDayCount
                windowDescription = hasLengthWarning
                    ? String(localized: "vs prior year (\(priorFullDays) days vs \(interval.nominalDayCount) days)")
                    : String(localized: "vs prior year")
            }

        case .custom:
            let spanDays = interval.elapsedDayCount
            guard let customPriorStart = calendar.date(byAdding: .day, value: -spanDays, to: interval.start) else {
                return .unavailable(reason: String(localized: "Could not resolve preceding date range."))
            }
            priorStart = customPriorStart
            priorNominalEnd = interval.start
            priorEffectiveCutoff = interval.start
            windowDescription = String(localized: "vs preceding \(spanDays)-day window")

        case .allTime:
            return .notApplicable(reason: String(localized: "All-time view covers your entire saved running history."))
        }

        guard earliestRunDate <= priorStart else {
            return .unavailable(
                reason: String(localized: "More saved history reaching the start of the prior period is needed for an accurate comparison.")
            )
        }

        let currentRuns = runs(in: interval, from: eligible, now: now)
        let priorRuns = eligible.filter { $0.startedAt >= priorStart && $0.startedAt < priorEffectiveCutoff }

        guard !currentRuns.isEmpty || !priorRuns.isEmpty else {
            return .unavailable(reason: String(localized: "No recorded runs in either the current or prior window."))
        }

        let currentMetrics = coreMetrics(for: currentRuns, calendar: calendar)
        let priorMetrics = coreMetrics(for: priorRuns, calendar: calendar)
        let priorComparedDays = max(1, min(
            interval.elapsedDayCount,
            calendar.dateComponents([.day], from: priorStart, to: priorNominalEnd).day ?? interval.elapsedDayCount
        ))

        return .available(
            AnalyticsPeriodComparison.ComparisonDelta(
                priorStart: priorStart,
                priorEnd: priorEffectiveCutoff,
                priorDayCount: priorComparedDays,
                currentDayCount: interval.elapsedDayCount,
                priorRunCount: priorMetrics.runCount,
                currentRunCount: currentMetrics.runCount,
                priorDistanceMeters: priorMetrics.totalDistanceMeters,
                currentDistanceMeters: currentMetrics.totalDistanceMeters,
                priorActiveSeconds: priorMetrics.totalActiveSeconds,
                currentActiveSeconds: currentMetrics.totalActiveSeconds,
                priorWeightedPaceSecondsPerKilometer: priorMetrics.weightedAveragePaceSecondsPerKilometer.value,
                currentWeightedPaceSecondsPerKilometer: currentMetrics.weightedAveragePaceSecondsPerKilometer.value,
                windowDescription: windowDescription,
                hasLengthDifferenceWarning: hasLengthWarning
            )
        )
    }

    // MARK: - Chart Time-Series Bucketing (Task 8)

    nonisolated static func buckets(
        for summaries: [AnalyticsRunSummary],
        in interval: AnalyticsResolvedInterval,
        granularity: AnalyticsBucketGranularity,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [AnalyticsTimeBucket] {
        guard interval.elapsedDayCount > 0 else { return [] }
        let periodRuns = runs(in: interval, from: summaries, now: now)

        let alignedStart: Date
        switch granularity {
        case .day:
            alignedStart = calendar.startOfDay(for: interval.start)
        case .week:
            alignedStart = calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start
                ?? calendar.startOfDay(for: interval.start)
        case .month:
            alignedStart = calendar.dateInterval(of: .month, for: interval.start)?.start
                ?? calendar.startOfDay(for: interval.start)
        }

        let todayStart = calendar.startOfDay(for: now)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? now
        let ceiling = interval.isPartialPeriod ? min(interval.nominalPeriodEnd, tomorrowStart) : interval.nominalPeriodEnd

        var result: [AnalyticsTimeBucket] = []
        var cursor = alignedStart
        var safetyCounter = 0

        while cursor < ceiling && safetyCounter < 2_500 {
            safetyCounter += 1
            guard let next = calendar.date(byAdding: granularity.calendarComponent, value: 1, to: cursor),
                  next > cursor else { break }

            let bucketRuns = periodRuns.filter { $0.startedAt >= cursor && $0.startedAt < next }
            var dist: Double = 0
            var active: TimeInterval = 0
            var paceDist: Double = 0
            var paceSec: TimeInterval = 0
            var achievedGoals = 0
            var totalGoals = 0

            for run in bucketRuns {
                dist += run.distanceMeters
                active += run.activeSeconds
                if run.distanceMeters > 0 && run.activeSeconds > 0 {
                    paceDist += run.distanceMeters
                    paceSec += run.activeSeconds
                }
                if let progress = run.goalProgress {
                    totalGoals += 1
                    if progress.reached { achievedGoals += 1 }
                }
            }

            let weightedPace: Double?
            if paceDist > 0 && paceSec > 0 {
                let p = paceSec / (paceDist / 1_000)
                weightedPace = (p.isFinite && p > 0) ? p : nil
            } else {
                weightedPace = nil
            }

            result.append(AnalyticsTimeBucket(
                start: cursor,
                end: min(next, ceiling),
                granularity: granularity,
                runCount: bucketRuns.count,
                distanceMeters: dist,
                activeSeconds: active,
                weightedPaceSecondsPerKilometer: weightedPace,
                achievedGoalsCount: achievedGoals,
                totalGoalsCount: totalGoals
            ))
            cursor = next
        }

        return result
    }

    // MARK: - Activity Calendar Grouping (Task 9)

    nonisolated static func calendarMonth(
        containing referenceDate: Date,
        summaries: [AnalyticsRunSummary],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> AnalyticsCalendarMonth {
        let todayStart = calendar.startOfDay(for: now)
        let monthInterval = calendar.dateInterval(of: .month, for: referenceDate)
            ?? DateInterval(start: todayStart, duration: 86_400)
        let monthStart = monthInterval.start
        let monthEnd = monthInterval.end

        // Rotate standalone weekday symbols to match `calendar.firstWeekday` (1 = Sunday ... 7 = Saturday).
        let rawSymbols = calendar.shortStandaloneWeekdaySymbols
        let firstIdx = max(0, min(6, calendar.firstWeekday - 1))
        let rotatedSymbols: [String]
        if rawSymbols.count == 7 {
            rotatedSymbols = Array(rawSymbols[firstIdx...]) + Array(rawSymbols[..<firstIdx])
        } else {
            rotatedSymbols = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        }

        let eligibleRuns = summaries.filter { $0.startedAt <= now }
        let groupedByDay = Dictionary(grouping: eligibleRuns) { calendar.startOfDay(for: $0.startedAt) }

        let startWeekday = calendar.component(.weekday, from: monthStart)
        let leadingDays = (startWeekday - calendar.firstWeekday + 7) % 7
        let gridStart = calendar.date(byAdding: .day, value: -leadingDays, to: monthStart) ?? monthStart

        var cells: [AnalyticsCalendarDay] = []
        var cursor = gridStart
        var safety = 0

        while (cursor < monthEnd || !cells.count.isMultiple(of: 7)) && safety < 56 {
            safety += 1
            let isInMonth = cursor >= monthStart && cursor < monthEnd
            let dayNum = calendar.component(.day, from: cursor)
            let dayRuns = (groupedByDay[cursor] ?? []).sorted {
                $0.startedAt == $1.startedAt ? $0.id.uuidString < $1.id.uuidString : $0.startedAt > $1.startedAt
            }
            cells.append(AnalyticsCalendarDay(
                date: cursor,
                dayNumber: dayNum,
                isCurrentMonth: isInMonth,
                isToday: cursor == todayStart,
                isFuture: cursor > todayStart,
                runs: dayRuns
            ))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }

        let monthCells = cells.filter(\.isCurrentMonth)
        let activeDays = monthCells.filter(\.hasActivity).count
        let totalRuns = monthCells.reduce(0) { $0 + $1.runCount }
        let totalDistance = monthCells.reduce(0) { $0 + $1.totalDistanceMeters }
        let totalActive = monthCells.reduce(0) { $0 + $1.totalActiveSeconds }
        let maxDaily = monthCells.map(\.totalDistanceMeters).max() ?? 0

        return AnalyticsCalendarMonth(
            monthStart: monthStart,
            monthEnd: monthEnd,
            weekdaySymbols: rotatedSymbols,
            cells: cells,
            activeDaysCount: activeDays,
            totalRunsCount: totalRuns,
            totalDistanceMeters: totalDistance,
            totalActiveSeconds: totalActive,
            maxDailyDistanceMeters: maxDaily
        )
    }

    // MARK: - Run History Filtering & Sorting (Task 10)

    static func filterHistory(
        _ history: [RunHistoryEntry],
        query: RunHistoryFilterQuery,
        plans: [TrainingPlan] = [],
        format: DistanceFormat = DistanceFormat(),
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [RunHistoryEntry] {
        let summaryList = summaries(from: history, plans: plans)
        let summaryByID = Dictionary(uniqueKeysWithValues: summaryList.map { ($0.id, $0) })

        let dateWindow: (start: Date, end: Date)?
        switch query.dateFilter {
        case .allDates:
            dateWindow = nil
        case .thisWeek:
            if let iv = calendar.dateInterval(of: .weekOfYear, for: now) {
                dateWindow = (iv.start, iv.end)
            } else {
                dateWindow = nil
            }
        case .thisMonth:
            if let iv = calendar.dateInterval(of: .month, for: now) {
                dateWindow = (iv.start, iv.end)
            } else {
                dateWindow = nil
            }
        case .thisYear:
            if let iv = calendar.dateInterval(of: .year, for: now) {
                dateWindow = (iv.start, iv.end)
            } else {
                dateWindow = nil
            }
        case .custom(let rawStart, let rawEnd):
            let s = calendar.startOfDay(for: min(rawStart, rawEnd))
            let eDay = calendar.startOfDay(for: max(rawStart, rawEnd))
            let e = calendar.date(byAdding: .day, value: 1, to: eDay) ?? max(rawStart, rawEnd)
            dateWindow = (s, e)
        }

        let trimmedSearch = query.metadataSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchTokens = trimmedSearch.isEmpty
            ? []
            : trimmedSearch
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: format.locale)
                .split(whereSeparator: \.isWhitespace)
                .map(String.init)

        let filtered = history.filter { entry in
            guard let summary = summaryByID[entry.id] else { return false }

            // 1. Date range filter (grouped by startedAt)
            if let window = dateWindow {
                guard summary.startedAt >= window.start && summary.startedAt < window.end else { return false }
            }

            // 2. Run category filter
            if let category = query.category {
                guard summary.matches(category: category) else { return false }
            }

            // 3. Distance range filter
            switch query.distanceFilter {
            case .any:
                break
            case .under5K:
                guard summary.distanceMeters < 5_000 else { return false }
            case .fiveToTenK:
                guard summary.distanceMeters >= 5_000 && summary.distanceMeters <= 10_000 else { return false }
            case .tenKToHalfMarathon:
                guard summary.distanceMeters > 10_000 && summary.distanceMeters <= 21_097.5 else { return false }
            case .overHalfMarathon:
                guard summary.distanceMeters > 21_097.5 else { return false }
            case .custom:
                if let minM = query.customMinDistanceMeters, minM.isFinite, minM >= 0 {
                    guard summary.distanceMeters + 1e-6 >= minM else { return false }
                }
                if let maxM = query.customMaxDistanceMeters, maxM.isFinite, maxM >= 0 {
                    guard summary.distanceMeters - 1e-6 <= maxM else { return false }
                }
            }

            // 4. Goal outcome filter
            switch query.goalOutcome {
            case .any:
                break
            case .achieved:
                guard summary.goalProgress?.reached == true else { return false }
            case .incomplete:
                guard let progress = summary.goalProgress, !progress.reached else { return false }
            case .noExplicitGoal:
                guard !summary.hasGoalIssue && !summary.isExplicitGoalRun else { return false }
            case .unavailable:
                guard summary.hasGoalIssue else { return false }
            }

            // 5. Meaningful metadata search (workout name, plan title, workout kind, run category, formatted date)
            if !searchTokens.isEmpty {
                var metadataFields: [String] = [
                    summary.primaryDisplayTitle,
                    summary.startedAt.formatted(date: .abbreviated, time: .omitted),
                    summary.startedAt.formatted(.dateTime.month(.wide).day().year())
                ]
                if let workoutName = summary.structuredWorkoutName {
                    metadataFields.append(workoutName)
                    metadataFields.append(String(localized: "Structured Workout"))
                }
                if let associated = summary.associatedWorkout {
                    metadataFields.append(associated.planTitle)
                    metadataFields.append(associated.workoutKind.title)
                    metadataFields.append(String(localized: "Planned Workout"))
                }
                if let goal = summary.goal {
                    metadataFields.append(format.goalTitle(goal))
                }
                if summary.isFreeRun {
                    metadataFields.append(String(localized: "Free Run"))
                }

                let normalizedHaystack = metadataFields
                    .joined(separator: " ")
                    .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: format.locale)

                guard searchTokens.allSatisfy({ normalizedHaystack.contains($0) }) else { return false }
            }

            return true
        }

        // 6. Deterministic sorting
        return filtered.sorted { lhs, rhs in
            guard let sL = summaryByID[lhs.id], let sR = summaryByID[rhs.id] else {
                return lhs.id.uuidString < rhs.id.uuidString
            }
            switch query.sortOrder {
            case .mostRecent:
                if sL.startedAt != sR.startedAt { return sL.startedAt > sR.startedAt }
                return sL.id.uuidString < sR.id.uuidString

            case .longestDistance:
                if abs(sL.distanceMeters - sR.distanceMeters) > 1e-6 {
                    return sL.distanceMeters > sR.distanceMeters
                }
                if sL.startedAt != sR.startedAt { return sL.startedAt > sR.startedAt }
                return sL.id.uuidString < sR.id.uuidString

            case .fastestAveragePace:
                // Smaller seconds/km = faster running pace. Invalid/nil paces sort last (never treated as 0:00/km).
                switch (sL.averagePaceSecondsPerKilometer, sR.averagePaceSecondsPerKilometer) {
                case (.some(let pL), .some(let pR)):
                    if abs(pL - pR) > 1e-6 { return pL < pR }
                    if sL.startedAt != sR.startedAt { return sL.startedAt > sR.startedAt }
                    return sL.id.uuidString < sR.id.uuidString
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    if sL.startedAt != sR.startedAt { return sL.startedAt > sR.startedAt }
                    return sL.id.uuidString < sR.id.uuidString
                }
            }
        }
    }

    // MARK: - Facades to Sub-Engines

    nonisolated static func personalRecords(
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail]
    ) -> PersonalRecordReport {
        PersonalRecordEngine.evaluateAll(summaries: summaries, details: details)
    }

    nonisolated static func goalAnalytics(
        summaries: [AnalyticsRunSummary]
    ) -> GoalAnalyticsReport {
        WorkoutAndTrainingAnalyticsEngine.analyzeGoals(summaries: summaries)
    }

    nonisolated static func structuredWorkoutAnalytics(
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail]
    ) -> StructuredWorkoutAnalyticsReport {
        WorkoutAndTrainingAnalyticsEngine.analyzeStructuredWorkouts(summaries: summaries, details: details)
    }

    nonisolated static func trainingAdherence(
        plans: [TrainingPlan],
        summaries: [AnalyticsRunSummary],
        details: [UUID: AnalyticsRunDetail] = [:],
        validRunIDs: Set<UUID>,
        now: Date = .now
    ) -> TrainingAdherenceOverview {
        WorkoutAndTrainingAnalyticsEngine.analyzeTrainingAdherence(
            plans: plans,
            summaries: summaries,
            details: details,
            validRunIDs: validRunIDs,
            now: now
        )
    }

    nonisolated static func compareRuns(
        baselineSummary: AnalyticsRunSummary,
        baselineDetail: AnalyticsRunDetail?,
        comparisonSummary: AnalyticsRunSummary,
        comparisonDetail: AnalyticsRunDetail?
    ) -> RunComparisonReport {
        WorkoutAndTrainingAnalyticsEngine.compareRuns(
            baselineSummary: baselineSummary,
            baselineDetail: baselineDetail,
            comparisonSummary: comparisonSummary,
            comparisonDetail: comparisonDetail
        )
    }
}
