import Foundation
import SwiftData
import Testing
@testable import Slorun

@MainActor
struct AnalyticsPlatformTests {
    private var utcMondayCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.firstWeekday = 2 // Monday
        cal.minimumDaysInFirstWeek = 4
        return cal
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9, minute: Int = 0) -> Date {
        utcMondayCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Synthesizes a straight north-bound GPS track with constant pace and exact geodesic distance steps.
    private func makeContinuousRoute(
        startDate: Date,
        stepCount: Int,
        metersPerStep: Double,
        secondsPerStep: TimeInterval,
        pauseAfterStep: Int? = nil,
        pauseDurationWallSeconds: TimeInterval = 300
    ) -> (route: [RunTrackPoint], totalMeters: Double, totalActiveSeconds: TimeInterval) {
        // 1 degree latitude ≈ 111,132.92 m near 37°N; compute exact delta using LocationSample.distance.
        let baseSample = LocationSample(
            latitude: 37.3300,
            longitude: -122.0100,
            altitude: 15,
            horizontalAccuracy: 4,
            verticalAccuracy: 3,
            speed: metersPerStep / secondsPerStep,
            course: 0,
            timestamp: startDate
        )
        let probeSample = LocationSample(
            latitude: 37.3310,
            longitude: -122.0100,
            altitude: 15,
            horizontalAccuracy: 4,
            verticalAccuracy: 3,
            speed: 3,
            course: 0,
            timestamp: startDate
        )
        let metersPerThousandthDeg = baseSample.distance(to: probeSample)
        let latDeltaPerStep = (metersPerStep / metersPerThousandthDeg) * 0.001

        var points: [RunTrackPoint] = []
        var segment = 0
        var wallOffset: TimeInterval = 0
        var activeOffset: TimeInterval = 0

        for idx in 0...stepCount {
            if let pauseStep = pauseAfterStep, idx == pauseStep + 1 {
                // Simulate a pause: segment increments and wall clock advances while activeSeconds does not.
                segment += 1
                wallOffset += pauseDurationWallSeconds
                let resumeSample = LocationSample(
                    latitude: 37.3300 + Double(idx - 1) * latDeltaPerStep,
                    longitude: -122.0100,
                    altitude: 15,
                    horizontalAccuracy: 4,
                    verticalAccuracy: 3,
                    speed: metersPerStep / secondsPerStep,
                    course: 0,
                    timestamp: startDate.addingTimeInterval(wallOffset)
                )
                points.append(RunTrackPoint(sample: resumeSample, activeSeconds: activeOffset, segment: segment))
            }

            let sample = LocationSample(
                latitude: 37.3300 + Double(idx) * latDeltaPerStep,
                longitude: -122.0100,
                altitude: 15,
                horizontalAccuracy: 4,
                verticalAccuracy: 3,
                speed: metersPerStep / secondsPerStep,
                course: 0,
                timestamp: startDate.addingTimeInterval(wallOffset)
            )
            points.append(RunTrackPoint(sample: sample, activeSeconds: activeOffset, segment: segment))
            if idx < stepCount {
                wallOffset += secondsPerStep
                activeOffset += secondsPerStep
            }
        }

        let checkpoints = PersonalRecordEngine.checkpoints(from: points)
        let actualTotal = checkpoints.last?.distanceMeters ?? 0
        return (points, actualTotal, activeOffset)
    }

    private func makeHistoryEntry(
        id: UUID = UUID(),
        startedAt: Date,
        endedAt: Date? = nil,
        distanceMeters: Double,
        activeSeconds: TimeInterval,
        elevationGain: Double? = nil,
        elevationComplete: Bool = false,
        fastest1K: Double? = nil,
        goal: RunGoal? = .open,
        goalIssue: String? = nil,
        structuredWorkoutName: String? = nil,
        workoutResult: StructuredWorkoutResult? = nil,
        route: [RunTrackPoint] = [],
        splits: [RunSplit] = [],
        isSample: Bool = false
    ) -> RunHistoryEntry {
        let run = RecordedRun(
            startedAt: startedAt,
            endedAt: endedAt ?? startedAt.addingTimeInterval(max(0, activeSeconds)),
            metrics: RunMetrics(
                distanceMeters: distanceMeters,
                activeSeconds: activeSeconds,
                currentPaceSecondsPerKilometer: nil,
                elevationGainMeters: elevationGain,
                elevationIsComplete: elevationComplete
            ),
            route: route,
            splits: splits
        )
        var snapshot = RunSessionSnapshot(recorded: run)
        snapshot.isSample = isSample
        snapshot.storedID = isSample ? nil : id
        snapshot.goal = goal
        snapshot.goalIssue = goalIssue
        snapshot.structuredWorkoutName = structuredWorkoutName ?? workoutResult?.snapshot.name
        snapshot.structuredWorkoutResult = workoutResult
        return RunHistoryEntry(id: id, snapshot: snapshot, fastestKilometerSeconds: fastest1K)
    }

    // MARK: - Task 4: Calendar Boundaries, DST, Time Zones, Leap Years & Midnight Runs

    @Test func calendarBoundariesHandleLeapYearsMonthLengthsAndMidnightRuns() {
        // Leap day: Feb 29, 2028
        let leapNow = utcDate(2028, 2, 29, hour: 18)
        // Run starts Feb 28 at 23:45 and ends Feb 29 at 00:35 (spans midnight -> belongs strictly to Feb 28)
        let midnightRun = makeHistoryEntry(
            startedAt: utcDate(2028, 2, 28, hour: 23, minute: 45),
            endedAt: utcDate(2028, 2, 29, hour: 0, minute: 35),
            distanceMeters: 8_000,
            activeSeconds: 2_800
        )
        let leapDayRun = makeHistoryEntry(
            startedAt: utcDate(2028, 2, 29, hour: 8, minute: 0),
            distanceMeters: 5_000,
            activeSeconds: 1_500
        )
        let futureRun = makeHistoryEntry(
            startedAt: utcDate(2028, 3, 1, hour: 7),
            distanceMeters: 10_000,
            activeSeconds: 3_000
        )

        let summaries = RunStatistics.summaries(from: [midnightRun, leapDayRun, futureRun])
        let monthInterval = RunStatistics.resolveInterval(
            for: .month,
            summaries: summaries,
            now: leapNow,
            calendar: utcMondayCalendar
        )
        #expect(monthInterval.nominalDayCount == 29)
        #expect(monthInterval.elapsedDayCount == 29)
        #expect(monthInterval.excludedFutureRunCount == 1)

        let periodRuns = RunStatistics.runs(in: monthInterval, from: summaries, now: leapNow)
        #expect(periodRuns.count == 2)

        let metrics = RunStatistics.coreMetrics(for: periodRuns, calendar: utcMondayCalendar)
        #expect(metrics.midnightSpanningRunCount == 1)
        #expect(metrics.activeDayCount == 2)
        #expect(metrics.totalDistanceMeters == 13_000)

        let dailyBuckets = RunStatistics.buckets(
            for: summaries,
            in: monthInterval,
            granularity: .day,
            now: leapNow,
            calendar: utcMondayCalendar
        )
        #expect(dailyBuckets.count == 29)
        #expect(dailyBuckets[27].distanceMeters == 8_000) // Feb 28 holds full midnight-spanning run
        #expect(dailyBuckets[28].distanceMeters == 5_000) // Feb 29
    }

    @Test func periodComparisonFlagsDifferentMonthLengthsAndDSTTransitionsHonestly() {
        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = TimeZone(identifier: "America/New_York")!
        nyCalendar.firstWeekday = 1 // Sunday

        // March 30, 2026 (30 elapsed days in March) compared against 28-day February 2026 (also crosses US DST on March 8!)
        let now = nyCalendar.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 14))!
        let janSeed = makeHistoryEntry(
            startedAt: nyCalendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 8))!,
            distanceMeters: 4_000,
            activeSeconds: 1_200
        )
        let febRun = makeHistoryEntry(
            startedAt: nyCalendar.date(from: DateComponents(year: 2026, month: 2, day: 20, hour: 8))!,
            distanceMeters: 6_000,
            activeSeconds: 1_800
        )
        let dstMorningRun = makeHistoryEntry(
            startedAt: nyCalendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 9))!,
            distanceMeters: 10_000,
            activeSeconds: 3_000
        )

        let summaries = RunStatistics.summaries(from: [dstMorningRun, febRun, janSeed])
        let marchInterval = RunStatistics.resolveInterval(for: .month, summaries: summaries, now: now, calendar: nyCalendar)
        let comparison = RunStatistics.comparePeriod(
            for: marchInterval,
            allSummaries: summaries,
            now: now,
            calendar: nyCalendar
        )

        if case .available(let delta) = comparison {
            #expect(delta.hasLengthDifferenceWarning)
            #expect(delta.priorDayCount == 28)
            #expect(delta.currentDayCount == 30)
            #expect(delta.distanceDeltaMeters == 4_000)
        } else {
            Issue.record("Expected available prior-month comparison with shorter-month warning.")
        }

        // Reversed custom date range normalizes cleanly without crashing or dropping runs.
        let customInterval = RunStatistics.resolveInterval(
            for: .custom(
                start: nyCalendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!,
                end: nyCalendar.date(from: DateComponents(year: 2026, month: 3, day: 7))!
            ),
            summaries: summaries,
            now: now,
            calendar: nyCalendar
        )
        #expect(customInterval.nominalDayCount == 4)
        #expect(customInterval.rangeNote != nil)
        #expect(RunStatistics.runs(in: customInterval, from: summaries, now: now).count == 1)
    }

    // MARK: - Task 5 & Task 15: Weighted Average Pace & Data Quality Honesty

    @Test func coreMetricsComputeDistanceWeightedPaceAndExposeUnavailableOrIncompleteCoverage() {
        // Run 1: 10 km in 3,000 s (300 s/km = 5:00/km), complete elevation 120 m
        let longFast = makeHistoryEntry(
            startedAt: utcDate(2026, 10, 2),
            distanceMeters: 10_000,
            activeSeconds: 3_000,
            elevationGain: 120,
            elevationComplete: true
        )
        // Run 2: 2 km in 720 s (360 s/km = 6:00/km), nil elevation, backward clock adjustment on endedAt
        let shortSlow = makeHistoryEntry(
            startedAt: utcDate(2026, 10, 4, hour: 10),
            endedAt: utcDate(2026, 10, 4, hour: 9, minute: 50), // backward wall clock!
            distanceMeters: 2_000,
            activeSeconds: 720,
            elevationGain: nil,
            elevationComplete: false
        )

        let summaries = RunStatistics.summaries(from: [longFast, shortSlow])
        let metrics = RunStatistics.coreMetrics(for: summaries, calendar: utcMondayCalendar)

        // Weighted average pace MUST be (3000 + 720) / 12 = 310 s/km, NEVER unweighted (300 + 360) / 2 = 330 s/km!
        let pace = metrics.weightedAveragePaceSecondsPerKilometer.value ?? 0
        #expect(abs(pace - 310.0) < 1e-6)
        #expect(metrics.weightedAveragePaceSecondsPerKilometer.quality == .derived)

        // Elapsed duration marks incomplete coverage because 1 of 2 runs had backward wall clock.
        #expect(metrics.validElapsedRunCount == 1)
        #expect(metrics.totalElapsedSeconds.quality == .incomplete)
        #expect(metrics.totalElapsedSeconds.value == 3_000)

        // Elevation reports incomplete coverage (1 complete, 1 missing).
        #expect(metrics.elevationGainMeters.value == 120)
        #expect(metrics.elevationGainMeters.quality == .incomplete)
        #expect(metrics.completeElevationRunCount == 1)
        #expect(metrics.missingElevationRunCount == 1)

        // Empty dataset never substitutes 0 for average distance, average pace, longest run, or elevation.
        let emptyMetrics = RunStatistics.coreMetrics(for: [], calendar: utcMondayCalendar)
        #expect(emptyMetrics.totalDistanceMeters == 0)
        #expect(emptyMetrics.averageDistanceMetersPerRun.value == nil)
        #expect(emptyMetrics.averageDistanceMetersPerRun.quality == .unavailable)
        #expect(emptyMetrics.weightedAveragePaceSecondsPerKilometer.value == nil)
        #expect(emptyMetrics.longestRunMeters.value == nil)
        #expect(emptyMetrics.elevationGainMeters.value == nil)
    }

    // MARK: - Task 6: Personal Record Eligibility, Rolling Track, Non-Extrapolation & Deletion Invalidation

    @Test func personalRecordsDistinguishRollingTrackSplitApproximateAndUnsupportedEfforts() throws {
        // 1. Continuous GPS track covering ~5,200 m (52 steps * 100 m = 5,200 m, 28 s per 100 m -> 280 s/km = 4:40/km)
        let trackData = makeContinuousRoute(
            startDate: utcDate(2026, 11, 1),
            stepCount: 52,
            metersPerStep: 100,
            secondsPerStep: 28
        )
        let continuous5K = makeHistoryEntry(
            startedAt: utcDate(2026, 11, 1),
            distanceMeters: trackData.totalMeters,
            activeSeconds: trackData.totalActiveSeconds,
            elevationGain: 85,
            elevationComplete: true,
            fastest1K: 280,
            route: trackData.route
        )

        // 2. Longer 12 km run WITHOUT route points and ONLY average pace (250 s/km) — MUST NOT be extrapolated to win 10K or 5K!
        let unverified12K = makeHistoryEntry(
            startedAt: utcDate(2026, 11, 2),
            distanceMeters: 12_000,
            activeSeconds: 3_000, // 250 s/km average, faster than continuous5K, but NO route or splits!
            elevationGain: 300,
            elevationComplete: false // Incomplete GPS elevation -> MUST NOT win verified elevation PR!
        )

        // 3. 10K run with 10 contiguous 1,000 m splits (290 s each = 2,900 s) but NO continuous GPS route -> Approximate ONLY!
        let tenSplits = (1...10).map { RunSplit(number: $0, distanceMeters: 1_000, durationSeconds: 290) }
        let splitOnly10K = makeHistoryEntry(
            startedAt: utcDate(2026, 11, 3),
            endedAt: utcDate(2026, 11, 3).addingTimeInterval(3_400), // includes 500s pause!
            distanceMeters: 10_200,
            activeSeconds: 2_960,
            fastest1K: 290,
            splits: tenSplits
        )

        let summaries = RunStatistics.summaries(from: [continuous5K, unverified12K, splitOnly10K])
        let details: [UUID: AnalyticsRunDetail] = [
            continuous5K.id: AnalyticsRunDetail(
                id: continuous5K.id,
                route: trackData.route,
                splits: [],
                workoutResult: nil,
                hasRouteIssue: false,
                hasSplitIssue: false,
                hasWorkoutResultIssue: false
            ),
            splitOnly10K.id: AnalyticsRunDetail(
                id: splitOnly10K.id,
                route: [],
                splits: tenSplits,
                workoutResult: nil,
                hasRouteIssue: false,
                hasSplitIssue: false,
                hasWorkoutResultIssue: false
            )
        ]

        let report = RunStatistics.personalRecords(summaries: summaries, details: details)

        // 1 Mile & 5K verified from continuous5K's rolling GPS track (NOT extrapolated from unverified12K!).
        let milePR = try #require(report.evaluation(for: .fastest1Mile)?.verifiedRecord)
        #expect(milePR.runID == continuous5K.id)
        #expect(milePR.basis == .rollingTrackEffort)
        #expect(abs(milePR.value - (1_609.344 / 100.0 * 28.0)) < 3.0)

        let fiveKPR = try #require(report.evaluation(for: .best5K)?.verifiedRecord)
        #expect(fiveKPR.runID == continuous5K.id)
        #expect(fiveKPR.basis == .rollingTrackEffort)
        #expect(abs(fiveKPR.value - 1_400.0) < 5.0)

        // 10K MUST NOT have a verified PR (neither unverified12K nor paused splitOnly10K has continuous GPS track),
        // and splitOnly10K surfaces strictly as an explicitly labeled approximate alternative!
        let tenKEval = try #require(report.evaluation(for: .best10K))
        #expect(tenKEval.verifiedRecord == nil)
        #expect(tenKEval.approximateAlternative?.runID == splitOnly10K.id)
        #expect(tenKEval.approximateAlternative?.activeDurationSeconds == 2_900)

        // Half marathon & Marathon report noQualifyingActivity cleanly.
        if case .noQualifyingActivity = try #require(report.evaluation(for: .bestHalfMarathon)).availability {
            // Expected
        } else {
            Issue.record("Expected Half Marathon to report no qualifying activity.")
        }

        // Highest Elevation Gain verified strictly on continuous5K (85 m complete), excluding unverified12K's 300 m incomplete estimate!
        let elevPR = try #require(report.evaluation(for: .highestElevationGain)?.verifiedRecord)
        #expect(elevPR.runID == continuous5K.id)
        #expect(elevPR.value == 85)

        // Longest distance is whole-activity 12,000 m from unverified12K.
        let longestPR = try #require(report.evaluation(for: .longestDistance)?.verifiedRecord)
        #expect(longestPR.runID == unverified12K.id)
        #expect(longestPR.value == 12_000)
    }

    @Test func pausedMultiSegmentTrackIsExcludedFromVerifiedPersonalBestsAndDeletionInvalidatesRecords() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)
        let coordinator = AnalyticsCoordinator(maxDetailEntries: 16, maxSnapshotEntries: 4)

        // Run A: paused mid-5K for 10 minutes (multi-segment track -> active time is fast, but NOT continuous!)
        let pausedTrack = makeContinuousRoute(
            startDate: utcDate(2026, 11, 5),
            stepCount: 51,
            metersPerStep: 100,
            secondsPerStep: 25,
            pauseAfterStep: 25,
            pauseDurationWallSeconds: 600
        )
        let pausedID = UUID()
        let pausedRun = RecordedRun(
            startedAt: utcDate(2026, 11, 5),
            endedAt: utcDate(2026, 11, 5).addingTimeInterval(pausedTrack.totalActiveSeconds + 600),
            metrics: RunMetrics(
                distanceMeters: pausedTrack.totalMeters,
                activeSeconds: pausedTrack.totalActiveSeconds,
                currentPaceSecondsPerKilometer: nil,
                elevationGainMeters: nil,
                elevationIsComplete: false
            ),
            route: pausedTrack.route,
            splits: [RunSplit(number: 1, distanceMeters: 1_000, durationSeconds: 250)]
        )
        var pausedSnap = RunSessionSnapshot(recorded: pausedRun)
        pausedSnap.goal = .open
        _ = try store.save(pausedSnap, id: pausedID)

        // Verify multi-segment paused 5K is classified as approximate, NOT verified!
        let details1 = AnalyticsCoordinator.loadDetailsOffMainActor(
            container: store.modelContainer,
            requests: [AnalyticsDetailLoadRequest(runID: pausedID, needRouteAndSplits: true, needWorkoutResult: false)]
        )
        let summaries1 = RunStatistics.summaries(from: store.history)
        let pr1 = RunStatistics.personalRecords(summaries: summaries1, details: details1)
        #expect(pr1.evaluation(for: .best5K)?.verifiedRecord == nil)
        #expect(pr1.evaluation(for: .best5K)?.approximateAlternative?.runID == pausedID)
        #expect(pr1.evaluation(for: .fastest1K)?.verifiedRecord?.runID == pausedID)

        // Save Run B (shorter 3 km run with 300s 1K split), then DELETE Run A -> records immediately recalculate to Run B!
        let runBID = UUID()
        let runB = RecordedRun(
            startedAt: utcDate(2026, 11, 6),
            endedAt: utcDate(2026, 11, 6).addingTimeInterval(900),
            metrics: RunMetrics(
                distanceMeters: 3_000,
                activeSeconds: 900,
                currentPaceSecondsPerKilometer: nil,
                elevationGainMeters: nil,
                elevationIsComplete: false
            ),
            route: [],
            splits: [RunSplit(number: 1, distanceMeters: 1_000, durationSeconds: 300)]
        )
        var snapB = RunSessionSnapshot(recorded: runB)
        snapB.goal = .open
        _ = try store.save(snapB, id: runBID)

        coordinator.refresh(store: store, range: .allTime, now: utcDate(2026, 11, 7), calendar: utcMondayCalendar)
        let revBeforeDelete = store.dataRevision

        try store.delete(pausedID)
        #expect(store.dataRevision > revBeforeDelete)

        coordinator.refresh(store: store, range: .allTime, now: utcDate(2026, 11, 7), calendar: utcMondayCalendar)
        #expect(coordinator.cachedDetail(for: pausedID) == nil)
        let postDeletePR = try #require(coordinator.currentSnapshot?.personalRecords)
        #expect(postDeletePR.evaluation(for: .longestDistance)?.verifiedRecord?.runID == runBID)
        #expect(postDeletePR.evaluation(for: .longestDistance)?.verifiedRecord?.value == 3_000)
        #expect(postDeletePR.evaluation(for: .fastest1K)?.verifiedRecord?.runID == runBID)
        #expect(postDeletePR.evaluation(for: .fastest1K)?.verifiedRecord?.value == 300)
        #expect(postDeletePR.evaluation(for: .best5K)?.approximateAlternative == nil)
    }

    // MARK: - Task 9 & Task 10: Activity Calendar, History Filtering & Sorting

    @Test func activityCalendarAlignsWeekdayHeadersAndAggregatesMultiRunDays() {
        let day1RunA = makeHistoryEntry(startedAt: utcDate(2026, 12, 10, hour: 7), distanceMeters: 4_000, activeSeconds: 1_200)
        let day1RunB = makeHistoryEntry(startedAt: utcDate(2026, 12, 10, hour: 18), distanceMeters: 6_500, activeSeconds: 1_950)
        let todayRun = makeHistoryEntry(startedAt: utcDate(2026, 12, 23, hour: 8), distanceMeters: 5_000, activeSeconds: 1_500)

        let summaries = RunStatistics.summaries(from: [day1RunA, day1RunB, todayRun])
        let month = RunStatistics.calendarMonth(
            containing: utcDate(2026, 12, 15),
            summaries: summaries,
            now: utcDate(2026, 12, 23, hour: 12),
            calendar: utcMondayCalendar
        )

        #expect(month.cells.count.isMultiple(of: 7))
        #expect(month.activeDaysCount == 2)
        #expect(month.totalRunsCount == 3)
        #expect(month.totalDistanceMeters == 15_500)
        #expect(month.maxDailyDistanceMeters == 10_500)

        let dec10 = month.cells.first { $0.isCurrentMonth && $0.dayNumber == 10 }
        #expect(dec10?.runCount == 2)
        #expect(dec10?.totalDistanceMeters == 10_500)

        let dec23 = month.cells.first { $0.isCurrentMonth && $0.dayNumber == 23 }
        #expect(dec23?.isToday == true)
    }

    @Test func historyFilteringSortingMetadataSearchAndReset() {
        let freeShort = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 1),
            distanceMeters: 3_000,
            activeSeconds: 1_050, // 350 s/km
            goal: .open
        )
        let goalAchieved = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 10),
            distanceMeters: 5_200,
            activeSeconds: 1_456, // 280 s/km (fastest!)
            goal: .distance(meters: 5_000)
        )
        let goalIncomplete = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 12),
            distanceMeters: 8_000,
            activeSeconds: 2_560, // 320 s/km
            goal: .distance(meters: 10_000)
        )
        let structuredLong = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 18),
            distanceMeters: 12_000,
            activeSeconds: 3_600, // 300 s/km
            goal: .open,
            structuredWorkoutName: "Threshold Tempo 3x2km"
        )
        let zeroDistanceInvalidPace = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 20),
            distanceMeters: 0,
            activeSeconds: 300,
            goal: nil // Legacy nil goal
        )

        let all = [freeShort, goalAchieved, goalIncomplete, structuredLong, zeroDistanceInvalidPace]
        let now = utcDate(2026, 12, 23)

        // Sort by fastest valid average pace: 280 -> 300 -> 320 -> 350 -> nil-pace last!
        var paceQuery = RunHistoryFilterQuery(sortOrder: .fastestAveragePace)
        let byPace = RunStatistics.filterHistory(all, query: paceQuery, now: now, calendar: utcMondayCalendar)
        #expect(byPace.map(\.id) == [
            goalAchieved.id,
            structuredLong.id,
            goalIncomplete.id,
            freeShort.id,
            zeroDistanceInvalidPace.id
        ])

        // Filter by category = .structuredWorkout & metadata search
        var searchQuery = RunHistoryFilterQuery(category: .structuredWorkout, metadataSearchText: "threshold 3x2km")
        let foundStructured = RunStatistics.filterHistory(all, query: searchQuery, now: now, calendar: utcMondayCalendar)
        #expect(foundStructured.map(\.id) == [structuredLong.id])

        // Filter by goalOutcome = .achieved & distance 5K–10K
        let goalFilter = RunHistoryFilterQuery(distanceFilter: .fiveToTenK, goalOutcome: .achieved)
        let matchedGoals = RunStatistics.filterHistory(all, query: goalFilter, now: now, calendar: utcMondayCalendar)
        #expect(matchedGoals.map(\.id) == [goalAchieved.id])

        // Reset restores default state
        paceQuery.reset()
        searchQuery.reset()
        #expect(paceQuery.isDefault)
        #expect(searchQuery.isDefault)
    }

    // MARK: - Task 11, 12, 13 & 14: Comparison, Structured Workouts, Goal Denominators & Adherence

    @Test func goalCompletionDenominatorExcludesFreeRunsAndLegacyRecords() {
        let entries = [
            makeHistoryEntry(startedAt: utcDate(2026, 12, 1), distanceMeters: 5_000, activeSeconds: 1_500, goal: .open),
            makeHistoryEntry(startedAt: utcDate(2026, 12, 2), distanceMeters: 4_000, activeSeconds: 1_200, goal: nil), // legacy
            makeHistoryEntry(startedAt: utcDate(2026, 12, 3), distanceMeters: 3_000, activeSeconds: 900, goal: nil, goalIssue: "Corrupt"),
            makeHistoryEntry(startedAt: utcDate(2026, 12, 4), distanceMeters: 5_100, activeSeconds: 1_500, goal: .distance(meters: 5_000)), // achieved
            makeHistoryEntry(startedAt: utcDate(2026, 12, 5), distanceMeters: 4_000, activeSeconds: 1_500, goal: .duration(seconds: 1_800))  // incomplete
        ]
        let summaries = RunStatistics.summaries(from: entries)
        let report = RunStatistics.goalAnalytics(summaries: summaries)

        #expect(report.explicitGoalSessionsCount == 2)
        #expect(report.achievedCount == 1)
        #expect(report.incompleteCount == 1)
        #expect(report.openFreeRunCount == 1)
        #expect(report.legacyNoGoalCount == 1)
        #expect(report.unavailableGoalCount == 1)
        #expect(report.completionRate == 0.5)
    }

    @Test func structuredWorkoutAnalyticsNeverCountsSkippedBlocksAsCompletedAndGroupsRepeatedSnapshots() throws {
        let epoch = utcDate(2026, 12, 1)
        let workout = StructuredWorkout(
            name: "2x1km Track",
            category: .intervals,
            blocks: [
                .segment(WorkoutSegment(role: .warmUp, target: .duration(seconds: 300))),
                .repeatGroup(WorkoutRepeatGroup(
                    repetitions: 2,
                    segments: [
                        WorkoutSegment(
                            role: .work,
                            target: .distance(meters: 1_000),
                            targetPace: TargetPaceRange(fasterSecondsPerKilometer: 230, slowerSecondsPerKilometer: 260)
                        ),
                        WorkoutSegment(role: .recovery, target: .duration(seconds: 90))
                    ]
                ))
            ],
            createdAt: epoch,
            updatedAt: epoch
        )
        let snap1 = try #require(workout.makeSnapshot(capturedAt: epoch))

        // Session 1: all 5 steps completed, exact measurements, in target pace range (245 s/km)
        let res1 = StructuredWorkoutResult(
            snapshot: snap1,
            status: .completed,
            segmentResults: [
                SegmentExecutionResult(stepIndex: 0, segmentID: snap1.steps[0].segmentID, role: .warmUp, label: nil, repetitionIndex: nil, repetitionCount: nil, target: snap1.steps[0].target, targetPace: nil, outcome: .completed, activeDurationSeconds: 300, recordedDistanceMeters: 900, isMeasurementApproximate: false),
                SegmentExecutionResult(stepIndex: 1, segmentID: snap1.steps[1].segmentID, role: .work, label: nil, repetitionIndex: 1, repetitionCount: 2, target: snap1.steps[1].target, targetPace: snap1.steps[1].targetPace, outcome: .completed, activeDurationSeconds: 245, recordedDistanceMeters: 1_000, isMeasurementApproximate: false),
                SegmentExecutionResult(stepIndex: 2, segmentID: snap1.steps[2].segmentID, role: .recovery, label: nil, repetitionIndex: 1, repetitionCount: 2, target: snap1.steps[2].target, targetPace: nil, outcome: .completed, activeDurationSeconds: 90, recordedDistanceMeters: 250, isMeasurementApproximate: false),
                SegmentExecutionResult(stepIndex: 3, segmentID: snap1.steps[3].segmentID, role: .work, label: nil, repetitionIndex: 2, repetitionCount: 2, target: snap1.steps[3].target, targetPace: snap1.steps[3].targetPace, outcome: .completed, activeDurationSeconds: 245, recordedDistanceMeters: 1_000, isMeasurementApproximate: false),
                SegmentExecutionResult(stepIndex: 4, segmentID: snap1.steps[4].segmentID, role: .recovery, label: nil, repetitionIndex: 2, repetitionCount: 2, target: snap1.steps[4].target, targetPace: nil, outcome: .completed, activeDurationSeconds: 90, recordedDistanceMeters: 250, isMeasurementApproximate: false)
            ]
        )

        // Session 2: 2nd work interval SKIPPED -> status .completedWithSkips, 1 skipped segment, only 1 of 2 repetitions completed!
        let snap2 = try #require(workout.makeSnapshot(capturedAt: epoch.addingTimeInterval(7 * 86_400)))
        let res2 = StructuredWorkoutResult(
            snapshot: snap2,
            status: .completedWithSkips,
            segmentResults: [
                SegmentExecutionResult(stepIndex: 0, segmentID: snap2.steps[0].segmentID, role: .warmUp, label: nil, repetitionIndex: nil, repetitionCount: nil, target: snap2.steps[0].target, targetPace: nil, outcome: .completed, activeDurationSeconds: 300, recordedDistanceMeters: 900, isMeasurementApproximate: false),
                SegmentExecutionResult(stepIndex: 1, segmentID: snap2.steps[1].segmentID, role: .work, label: nil, repetitionIndex: 1, repetitionCount: 2, target: snap2.steps[1].target, targetPace: snap2.steps[1].targetPace, outcome: .completed, activeDurationSeconds: 240, recordedDistanceMeters: 1_000, isMeasurementApproximate: true),
                SegmentExecutionResult(stepIndex: 2, segmentID: snap2.steps[2].segmentID, role: .recovery, label: nil, repetitionIndex: 1, repetitionCount: 2, target: snap2.steps[2].target, targetPace: nil, outcome: .completed, activeDurationSeconds: 90, recordedDistanceMeters: 250, isMeasurementApproximate: false),
                SegmentExecutionResult(stepIndex: 3, segmentID: snap2.steps[3].segmentID, role: .work, label: nil, repetitionIndex: 2, repetitionCount: 2, target: snap2.steps[3].target, targetPace: snap2.steps[3].targetPace, outcome: .skipped, activeDurationSeconds: 20, recordedDistanceMeters: 80, isMeasurementApproximate: false),
                SegmentExecutionResult(stepIndex: 4, segmentID: snap2.steps[4].segmentID, role: .recovery, label: nil, repetitionIndex: 2, repetitionCount: 2, target: snap2.steps[4].target, targetPace: nil, outcome: .completed, activeDurationSeconds: 90, recordedDistanceMeters: 250, isMeasurementApproximate: false)
            ]
        )

        let e1 = makeHistoryEntry(startedAt: epoch, distanceMeters: 3_400, activeSeconds: 970, workoutResult: res1)
        let e2 = makeHistoryEntry(startedAt: epoch.addingTimeInterval(7 * 86_400), distanceMeters: 2_480, activeSeconds: 740, workoutResult: res2)
        let summaries = RunStatistics.summaries(from: [e2, e1])
        let details: [UUID: AnalyticsRunDetail] = [
            e1.id: AnalyticsRunDetail(id: e1.id, route: nil, splits: nil, workoutResult: res1, hasRouteIssue: false, hasSplitIssue: false, hasWorkoutResultIssue: false),
            e2.id: AnalyticsRunDetail(id: e2.id, route: nil, splits: nil, workoutResult: res2, hasRouteIssue: false, hasSplitIssue: false, hasWorkoutResultIssue: false)
        ]

        let report = RunStatistics.structuredWorkoutAnalytics(summaries: summaries, details: details)
        #expect(report.totalStructuredRuns == 2)
        #expect(report.completedWorkoutsCount == 1)
        #expect(report.completedWithSkipsCount == 1)
        #expect(report.completedSegmentsCount == 9)
        #expect(report.skippedSegmentsCount == 1)
        #expect(report.plannedRepetitionsCount == 4)
        #expect(report.completedRepetitionsCount == 3) // Rep 2 of Session 2 had a skipped segment -> NOT completed!
        #expect(report.targetPaceSummary.inRangeCount == 2)
        #expect(report.targetPaceSummary.unmeasuredOrApproximateCount == 2) // 1 approximate + 1 skipped
        #expect(report.repeatedGroups.count == 1)
        #expect(report.repeatedGroups.first?.executions.count == 2)

        // Compare Session 1 vs Session 2: skipped step 3 must NOT produce a pace delta!
        let comparison = RunStatistics.compareRuns(
            baselineSummary: summaries[1],
            baselineDetail: details[e1.id],
            comparisonSummary: summaries[0],
            comparisonDetail: details[e2.id]
        )
        #expect(comparison.segmentComparisons.count == 5)
        #expect(comparison.segmentComparisons[3].paceDeltaSecondsPerKilometer == nil)
    }

    @Test func trainingAdherenceExcludesRestAndFutureDaysAndUpdatesOnRunDeletion() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)

        let planStart = utcDate(2026, 12, 7) // Monday
        let config = TrainingConfiguration(
            experience: .beginner,
            goal: .consistency,
            daysPerWeek: 3,
            weeks: 4,
            preferredDays: [2, 4, 6], // Mon, Wed, Fri
            startDate: planStart,
            timeZoneID: "UTC"
        )
        #expect(config.validationIssue == nil)

        let planID = try store.training.create(config, activate: true)
        let plan = try #require(store.training.plans.first { $0.id == planID })
        let nonRest = plan.workouts.filter { $0.kind != .rest }.sorted { $0.dayOffset < $1.dayOffset }
        #expect(nonRest.count == 12) // 3 days/week * 4 weeks; 16 rest days excluded

        // Link Workout 0 (Mon Dec 7), Skip Workout 1 (Wed Dec 9), leave Workout 2 (Fri Dec 11) missed, evaluate on Sat Dec 12
        let runID = UUID()
        let savedRun = RecordedRun(
            startedAt: planStart,
            endedAt: planStart.addingTimeInterval(1_200),
            metrics: RunMetrics(distanceMeters: 4_000, activeSeconds: 1_200, currentPaceSecondsPerKilometer: nil, elevationGainMeters: nil, elevationIsComplete: false),
            route: [],
            splits: []
        )
        var snap = RunSessionSnapshot(recorded: savedRun)
        snap.goal = .duration(seconds: 900)
        _ = try store.save(snap, id: runID)

        try store.training.associate(workoutID: nonRest[0].id, runID: runID)
        try store.training.setSkipped(nonRest[1].id, true)

        let evalNow = utcDate(2026, 12, 12, hour: 12) // Saturday of Week 1 -> 9 future workouts in Weeks 2-4
        let summaries1 = RunStatistics.summaries(from: store.history, plans: store.training.plans)
        let adherence1 = try #require(RunStatistics.trainingAdherence(
            plans: store.training.plans,
            summaries: summaries1,
            validRunIDs: store.training.validRunIDs,
            now: evalNow
        ).activePlanReport)

        #expect(adherence1.totalScheduledWorkouts == 12)
        #expect(adherence1.restDaysCount == 16)
        #expect(adherence1.completedWorkouts == 1)
        #expect(adherence1.skippedWorkouts == 1)
        #expect(adherence1.pastUncompletedWorkouts == 1) // Only Fri Dec 11; future 9 workouts are NOT missed!
        #expect(adherence1.upcomingWorkouts == 9)

        // Delete the linked run -> completedWorkouts drops to 0 and Mon Dec 7 becomes pastUncompleted!
        try store.delete(runID)
        let summaries2 = RunStatistics.summaries(from: store.history, plans: store.training.plans)
        let adherence2 = try #require(RunStatistics.trainingAdherence(
            plans: store.training.plans,
            summaries: summaries2,
            validRunIDs: store.training.validRunIDs,
            now: evalNow
        ).activePlanReport)
        #expect(adherence2.completedWorkouts == 0)
        #expect(adherence2.pastUncompletedWorkouts == 2)
    }

    @Test func runComparisonAssessesComparabilityAndSuppressesIncompleteElevationDelta() {
        let shortRun = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 1),
            distanceMeters: 800,
            activeSeconds: 240,
            elevationGain: 20,
            elevationComplete: true
        )
        let fiveKCompleteElev = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 5),
            distanceMeters: 5_000,
            activeSeconds: 1_500,
            elevationGain: 60,
            elevationComplete: true
        )
        let fiveKPartialElev = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 10),
            distanceMeters: 5_200,
            activeSeconds: 1_508,
            elevationGain: 40,
            elevationComplete: false
        )

        let summaries = RunStatistics.summaries(from: [shortRun, fiveKCompleteElev, fiveKPartialElev])
        let byID = Dictionary(uniqueKeysWithValues: summaries.map { ($0.id, $0) })

        // < 1 km vs 5 km -> notDirectlyComparable
        let incompatible = RunStatistics.compareRuns(
            baselineSummary: byID[shortRun.id]!,
            baselineDetail: nil,
            comparisonSummary: byID[fiveKCompleteElev.id]!,
            comparisonDetail: nil
        )
        if case .notDirectlyComparable = incompatible.comparability {
            // Expected
        } else {
            Issue.record("Expected <1km vs 5km comparison to be notDirectlyComparable.")
        }

        // 5.0 km vs 5.2 km -> directlyComparable, but elevation delta omitted because Run B has partial elevation!
        let comparable = RunStatistics.compareRuns(
            baselineSummary: byID[fiveKCompleteElev.id]!,
            baselineDetail: nil,
            comparisonSummary: byID[fiveKPartialElev.id]!,
            comparisonDetail: nil
        )
        #expect(comparable.comparability == .directlyComparable)
        #expect((comparable.averagePaceDeltaSecondsPerKilometer ?? 0) < 0) // 290 s/km vs 300 s/km -> negative delta (faster)
        if case .notComparable = comparable.elevationComparison {
            // Expected
        } else {
            Issue.record("Expected incomplete elevation to suppress numeric delta.")
        }
    }

    @Test func recommendationEngineSurfacesVerifiedPersonalRecordAndComparableRunInsights() {
        let now = utcDate(2026, 12, 23, hour: 12)
        let older5K = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 15, hour: 9),
            distanceMeters: 5_000,
            activeSeconds: 1_600,
            fastest1K: 310
        )
        let newerPR5K = makeHistoryEntry(
            startedAt: utcDate(2026, 12, 22, hour: 9),
            distanceMeters: 5_200,
            activeSeconds: 1_480,
            fastest1K: 275
        )

        let recs = LocalRecommendationEngine.recommendations(
            history: [newerPR5K, older5K],
            activePlan: nil,
            validRunIDs: [newerPR5K.id, older5K.id],
            defaultGoal: .open,
            format: DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US")),
            now: now,
            calendar: utcMondayCalendar
        )

        #expect(recs.contains { $0.category == .verifiedPersonalRecord })
        #expect(recs.contains {
            $0.category == .compareEquivalentRuns
                && $0.action == .compareRuns(baselineID: older5K.id, comparisonID: newerPR5K.id)
        })
    }

    @Test func analyticsCoordinatorPreservesSnapshotAcrossNoOpRefreshAndSelectivelyRequestsDetails() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)

        // Short 600 m free run should NOT generate any StoredRunContent blob load request!
        let shortID = UUID()
        let shortRun = RecordedRun(
            startedAt: utcDate(2026, 12, 10),
            endedAt: utcDate(2026, 12, 10).addingTimeInterval(200),
            metrics: RunMetrics(distanceMeters: 600, activeSeconds: 200, currentPaceSecondsPerKilometer: nil, elevationGainMeters: nil, elevationIsComplete: false),
            route: [],
            splits: []
        )
        var shortSnap = RunSessionSnapshot(recorded: shortRun)
        shortSnap.goal = .open
        _ = try store.save(shortSnap, id: shortID)

        let summaries = RunStatistics.summaries(from: store.history)
        let pending = AnalyticsCoordinator.pendingDetailRequests(for: summaries, cached: [:], limit: 32)
        #expect(pending.isEmpty)

        let coordinator = AnalyticsCoordinator(maxDetailEntries: 8, maxSnapshotEntries: 4)
        let rev1 = store.dataRevision
        coordinator.refresh(store: store, range: .week, now: utcDate(2026, 12, 12), calendar: utcMondayCalendar)
        #expect(coordinator.cachedSnapshotCount == 1)

        // Calling store.refresh() when no database rows changed keeps dataRevision stable -> cache preserved!
        store.refresh()
        #expect(store.dataRevision == rev1)
        coordinator.refresh(store: store, range: .week, now: utcDate(2026, 12, 12), calendar: utcMondayCalendar)
        #expect(coordinator.cachedSnapshotCount == 1)
    }

    @Test func personalRecordTieBreakingIsDeterministicByDateThenUUID() throws {
        let idEarly = UUID(uuidString: "00000000-0000-4000-8000-000000000099")!
        let idLateA = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let idLateB = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!

        // Identical 270.0s 1K split and 5,000m distance: earlier date MUST win over smaller UUID on a later date.
        let earlierHolder = makeHistoryEntry(
            id: idEarly,
            startedAt: utcDate(2026, 10, 1, hour: 8),
            distanceMeters: 5_000,
            activeSeconds: 1_450,
            fastest1K: 270
        )
        let laterTie = makeHistoryEntry(
            id: idLateA,
            startedAt: utcDate(2026, 10, 5, hour: 8),
            distanceMeters: 5_000,
            activeSeconds: 1_450,
            fastest1K: 270
        )
        let summaries1 = RunStatistics.summaries(from: [laterTie, earlierHolder])
        let pr1 = RunStatistics.personalRecords(summaries: summaries1, details: [:])
        #expect(pr1.evaluation(for: .fastest1K)?.verifiedRecord?.runID == idEarly)
        #expect(pr1.evaluation(for: .longestDistance)?.verifiedRecord?.runID == idEarly)

        // Identical timestamp AND identical value: lexicographically smaller UUID wins deterministically.
        let sameTimeA = makeHistoryEntry(
            id: idLateA,
            startedAt: utcDate(2026, 10, 5, hour: 8),
            distanceMeters: 6_000,
            activeSeconds: 1_800
        )
        let sameTimeB = makeHistoryEntry(
            id: idLateB,
            startedAt: utcDate(2026, 10, 5, hour: 8),
            distanceMeters: 6_000,
            activeSeconds: 1_800
        )
        let summaries2 = RunStatistics.summaries(from: [sameTimeB, sameTimeA])
        let pr2 = RunStatistics.personalRecords(summaries: summaries2, details: [:])
        #expect(pr2.evaluation(for: .longestDistance)?.verifiedRecord?.runID == idLateA)
    }

    @Test func timeZoneShiftChangesLocalDayAssignmentDeterministically() {
        // 2026-12-22 23:30 UTC == 2026-12-23 08:30 Asia/Tokyo (+09:00) == 2026-12-22 15:30 America/Los_Angeles (-08:00)
        let instant = utcDate(2026, 12, 22, hour: 23, minute: 30)
        let run = makeHistoryEntry(startedAt: instant, distanceMeters: 5_000, activeSeconds: 1_500)
        let summaries = RunStatistics.summaries(from: [run])

        var tokyoCal = Calendar(identifier: .gregorian)
        tokyoCal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        tokyoCal.firstWeekday = 2

        var laCal = Calendar(identifier: .gregorian)
        laCal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        laCal.firstWeekday = 1

        let now = instant.addingTimeInterval(3_600)
        let tokyoMonth = RunStatistics.calendarMonth(containing: instant, summaries: summaries, now: now, calendar: tokyoCal)
        let laMonth = RunStatistics.calendarMonth(containing: instant, summaries: summaries, now: now, calendar: laCal)

        let tokyoActiveDay = tokyoMonth.cells.first { $0.isCurrentMonth && $0.hasActivity }?.dayNumber
        let laActiveDay = laMonth.cells.first { $0.isCurrentMonth && $0.hasActivity }?.dayNumber
        #expect(tokyoActiveDay == 23)
        #expect(laActiveDay == 22)
    }

    @Test func trainingAdherenceDistinguishesStructuredExecutionAndPreventsDoubleCounting() throws {
        let planStart = utcDate(2026, 12, 7)
        let config = TrainingConfiguration(
            experience: .beginner,
            goal: .consistency,
            daysPerWeek: 2,
            weeks: 4,
            preferredDays: [2, 5],
            startDate: planStart,
            timeZoneID: "UTC"
        )
        let generated = try TrainingGenerator.generate(config)
        let planID = UUID()
        let sharedRunID = UUID()
        let structID = UUID()

        // Construct synthetic duplicate runID across two workouts to verify defensive deduplication in analytics.
        var assignedFirst = false
        var assignedSecond = false
        let workouts = generated.map { item -> TrainingWorkout in
            if item.kind != .rest && !assignedFirst {
                assignedFirst = true
                return TrainingWorkout(
                    id: UUID(), planID: planID, dayOffset: item.dayOffset,
                    kind: item.kind, targetMinutes: item.targetMinutes,
                    runID: sharedRunID, skipped: false, structuredWorkoutID: structID
                )
            } else if item.kind != .rest && !assignedSecond {
                assignedSecond = true
                return TrainingWorkout(
                    id: UUID(), planID: planID, dayOffset: item.dayOffset,
                    kind: item.kind, targetMinutes: item.targetMinutes,
                    runID: sharedRunID, skipped: false, structuredWorkoutID: nil
                )
            }
            return TrainingWorkout(
                id: UUID(), planID: planID, dayOffset: item.dayOffset,
                kind: item.kind, targetMinutes: item.targetMinutes,
                runID: nil, skipped: false
            )
        }
        let plan = TrainingPlan(id: planID, configuration: config, lifecycle: .active, createdAt: planStart, workouts: workouts)

        // Linked run was recorded as an ordinary free run despite structuredWorkoutID attachment -> flagged as linkedWithoutFullStructuredCompletion!
        let freeEntry = makeHistoryEntry(id: sharedRunID, startedAt: planStart, distanceMeters: 3_000, activeSeconds: 900)
        let summaries = RunStatistics.summaries(from: [freeEntry], plans: [plan])

        let report = try #require(RunStatistics.trainingAdherence(
            plans: [plan],
            summaries: summaries,
            details: [:],
            validRunIDs: [sharedRunID],
            now: utcDate(2026, 12, 12)
        ).activePlanReport)

        // Must count sharedRunID ONLY ONCE, never twice!
        #expect(report.completedWorkouts == 1)
        #expect(report.fullyCompletedStructuredCount == 0)
        #expect(report.linkedWithSkipsOrPartialStructuredCount == 1)
    }

    @Test func legacyV4MigratedRecordsIntegrateWithAnalyticsWithoutDataLoss() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("slorun-d001-v4-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("legacy.store")

        let legacyRunID = UUID()
        let runDate = utcDate(2026, 11, 20)

        do {
            let v4Schema = Schema(versionedSchema: RunSchemaV4.self)
            let v4Config = ModelConfiguration("SlorunRuns", schema: v4Schema, url: storeURL, cloudKitDatabase: .none)
            let v4Container = try ModelContainer(for: v4Schema, configurations: [v4Config])
            let v4Context = ModelContext(v4Container)
            let splits = [RunSplit(number: 1, distanceMeters: 1_000, durationSeconds: 295)]
            let content = RunSchemaV4.StoredRunContent(
                routeData: try RunPayloadCodec.encodeRoute([]),
                splitData: try RunPayloadCodec.encodeSplits(splits)
            )
            let recorded = RecordedRun(
                startedAt: runDate,
                endedAt: runDate.addingTimeInterval(900),
                metrics: RunMetrics(
                    distanceMeters: 3_000,
                    activeSeconds: 900,
                    currentPaceSecondsPerKilometer: nil,
                    elevationGainMeters: nil,
                    elevationIsComplete: false
                ),
                route: [],
                splits: splits
            )
            // Legacy V4 run with nil goalKindRaw and no V5 structuredWorkoutName
            v4Context.insert(RunSchemaV4.StoredRun(id: legacyRunID, run: recorded, content: content))
            try v4Context.save()
        }

        let migratedContainer = try RunStore.makeContainer(url: storeURL)
        let store = RunStore(container: migratedContainer)
        let summaries = RunStatistics.summaries(from: store.history, plans: store.training.plans)
        #expect(summaries.count == 1)
        #expect(summaries.first?.isFreeRun == true)
        #expect(summaries.first?.isStructuredWorkout == false)

        let goals = RunStatistics.goalAnalytics(summaries: summaries)
        #expect(goals.legacyNoGoalCount == 1)
        #expect(goals.explicitGoalSessionsCount == 0)

        let prs = RunStatistics.personalRecords(summaries: summaries, details: [:])
        #expect(prs.evaluation(for: .fastest1K)?.verifiedRecord?.value == 295)
        #expect(prs.evaluation(for: .longestDistance)?.verifiedRecord?.value == 3_000)
    }
}
