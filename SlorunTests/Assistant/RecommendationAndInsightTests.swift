import Foundation
import Testing
@testable import Slorun

@MainActor
struct RecommendationAndInsightTests {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.firstWeekday = 2
        return cal
    }()

    private func makeEntry(
        id: UUID = UUID(),
        date: Date,
        meters: Double,
        seconds: TimeInterval,
        goal: RunGoal? = nil,
        splits: [RunSplit] = [],
        isSample: Bool = false
    ) -> RunHistoryEntry {
        let run = RecordedRun(
            startedAt: date,
            endedAt: date.addingTimeInterval(seconds),
            metrics: RunMetrics(
                distanceMeters: meters,
                activeSeconds: seconds,
                currentPaceSecondsPerKilometer: nil,
                elevationGainMeters: nil,
                elevationIsComplete: false
            ),
            route: [],
            splits: splits
        )
        var snapshot = RunSessionSnapshot(recorded: run)
        snapshot.storedID = isSample ? nil : id
        snapshot.isSample = isSample
        snapshot.goal = goal
        return RunHistoryEntry(id: id, snapshot: snapshot, fastestKilometerSeconds: splits.map(\.durationSeconds).min())
    }

    private func makeActivePlan(startingOn startDate: Date) throws -> TrainingPlan {
        var config = TrainingConfiguration()
        config.experience = .beginner
        config.goal = .consistency
        config.daysPerWeek = 3
        config.weeks = 4
        config.startDate = startDate
        config.timeZoneID = "UTC"
        let startWeekday = config.calendar.component(.weekday, from: startDate)
        let second = (startWeekday % 7) + 1
        let third = ((startWeekday + 2) % 7) + 1
        config.preferredDays = [startWeekday, second, third].sorted()

        let generated = try TrainingGenerator.generate(config)
        let planID = UUID()
        let workouts = generated.map { item in
            TrainingWorkout(
                id: UUID(),
                planID: planID,
                dayOffset: item.dayOffset,
                kind: item.kind,
                targetMinutes: item.targetMinutes,
                runID: nil,
                skipped: false
            )
        }
        return TrainingPlan(
            id: planID,
            configuration: config,
            lifecycle: .active,
            createdAt: startDate,
            workouts: workouts
        )
    }

    @Test func emptyHistoryAndNoPlanProducesNoFakeRecommendations() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let results = LocalRecommendationEngine.recommendations(
            history: [],
            activePlan: nil,
            validRunIDs: [],
            defaultGoal: .open,
            format: DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US")),
            weatherNote: nil,
            dismissedIDs: [],
            now: now,
            calendar: calendar
        )
        #expect(results.isEmpty)
    }

    @Test func activeTrainingPlanTodayWorkoutPrioritizedAboveHistoryAndGoals() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let plan = try makeActivePlan(startingOn: now)
        let recent = makeEntry(
            date: now.addingTimeInterval(-86_400),
            meters: 5_000,
            seconds: 1_500,
            goal: .distance(meters: 5_000)
        )

        let results = LocalRecommendationEngine.recommendations(
            history: [recent],
            activePlan: plan,
            validRunIDs: [recent.id],
            defaultGoal: .duration(seconds: 1_800),
            format: DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US")),
            weatherNote: nil,
            dismissedIDs: [],
            now: now,
            calendar: calendar
        )

        #expect(results.first?.category == .todaysWorkout)
        #expect(results.contains { $0.category == .repeatRecentRun })
        #expect(results.contains { $0.category == .reviewLatestRun })
    }

    @Test func recommendationDismissalHidesDismissedItemDeterministically() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = makeEntry(
            date: now.addingTimeInterval(-3_600),
            meters: 4_000,
            seconds: 1_200,
            goal: .distance(meters: 4_000)
        )
        let format = DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US"))

        let initial = LocalRecommendationEngine.recommendations(
            history: [recent],
            activePlan: nil,
            validRunIDs: [recent.id],
            defaultGoal: .open,
            format: format,
            now: now,
            calendar: calendar
        )
        let dismissalStore = RecommendationDismissalStore()
        let firstID = initial.first?.id ?? ""
        #expect(!firstID.isEmpty)
        dismissalStore.dismiss(firstID)
        #expect(dismissalStore.isDismissed(firstID))

        let filtered = LocalRecommendationEngine.recommendations(
            history: [recent],
            activePlan: nil,
            validRunIDs: [recent.id],
            defaultGoal: .open,
            format: format,
            dismissedIDs: dismissalStore.dismissedIDs,
            now: now,
            calendar: calendar
        )
        #expect(!filtered.contains { $0.id == firstID })
    }

    @Test func recommendationsOperateOfflineWithoutWeather() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let format = DistanceFormat(unit: .miles, locale: Locale(identifier: "en_US"))
        let results = LocalRecommendationEngine.recommendations(
            history: [],
            activePlan: nil,
            validRunIDs: [],
            defaultGoal: .distance(meters: 5_000),
            format: format,
            weatherNote: nil,
            now: now,
            calendar: calendar
        )
        #expect(results.count == 1)
        #expect(results.first?.category == .continueGoal)
        #expect(results.first?.action == .prepareGoal(.distance(meters: 5_000)))
    }

    @Test func postRunInsightsReportFactualGoalSplitsComparableRunAndWeeklyTotal() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let splits = [
            RunSplit(number: 1, distanceMeters: 1_000, durationSeconds: 310),
            RunSplit(number: 2, distanceMeters: 1_000, durationSeconds: 295),
            RunSplit(number: 3, distanceMeters: 1_000, durationSeconds: 305)
        ]
        let current = makeEntry(
            date: now,
            meters: 3_100,
            seconds: 930,
            goal: .distance(meters: 3_000),
            splits: splits
        )
        let priorComparable = makeEntry(
            date: now.addingTimeInterval(-3 * 86_400),
            meters: 3_000,
            seconds: 960
        )

        let insights = PostRunInsightEngine.insights(
            for: current.snapshot,
            history: [current, priorComparable],
            activePlan: nil,
            validRunIDs: [current.id, priorComparable.id],
            format: DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US")),
            now: now,
            calendar: calendar
        )

        #expect(insights.contains { $0.kind == .goalOutcome })
        #expect(insights.contains { $0.kind == .splitSummary })
        #expect(insights.contains { $0.kind == .comparableRun && $0.detail.localizedCaseInsensitiveContains("faster") })
        #expect(insights.contains { $0.kind == .weeklyContribution })
    }

    @Test func postRunInsightsCommunicateInsufficientComparableHistoryExplicitly() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let current = makeEntry(date: now, meters: 5_000, seconds: 1_500)
        // Only other run is 100 days ago (outside 60-day window).
        let oldRun = makeEntry(date: now.addingTimeInterval(-100 * 86_400), meters: 5_000, seconds: 1_550)

        let insights = PostRunInsightEngine.insights(
            for: current.snapshot,
            history: [current, oldRun],
            activePlan: nil,
            validRunIDs: [current.id, oldRun.id],
            format: DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US")),
            now: now,
            calendar: calendar
        )

        #expect(insights.contains { $0.kind == .insufficientComparison })
        #expect(!insights.contains { $0.kind == .comparableRun })
    }
}
