import Foundation
import Testing
@testable import Slorun

@MainActor
struct AdvancedRunTests {
    @Test func preparationSwitchesModeWithoutRecordingAndFreezesPlannedContext() throws {
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true))
        let clock = ExperienceClock()
        let location = TestLocationSource()
        let model = RunSessionModel(location: location, store: store, clock: { clock.instant })
        #expect(model.options.mode == .free)
        #expect(model.configure(options: RunOptions(goal: .distance(meters: 500))))
        #expect(model.options.mode == .distance)
        #expect(model.configure(options: RunOptions(goal: .duration(seconds: 60))))
        #expect(model.options.mode == .duration)
        let workout = PlannedRunContext(workoutID: UUID(), title: "Easy run")
        #expect(!model.configure(options: RunOptions(goal: .open, plannedWorkout: workout)))
        let planned = RunOptions(goal: .duration(seconds: 30), plannedWorkout: workout)
        #expect(model.configure(options: planned))
        #expect(model.options.mode == .planned)
        #expect(store.history.isEmpty)
        model.start()
        #expect(model.state == .preparing)
        model.enableLocation()
        location.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.epoch))
        model.start()
        #expect(model.state == .countdown)
        #expect(!model.configure(options: RunOptions()))
        model.cancelCountdown()
        #expect(store.history.isEmpty)
        model.enableLocation()
        location.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.epoch))
        model.start()
        for _ in 0..<4 { model.advanceCountdown() }
        #expect(model.state == .active)
        clock.seconds = 35
        model.pause()
        model.requestFinish()
        model.finish()
        #expect(model.lastCompletedSnapshot?.plannedWorkout == workout)
        #expect(model.lastCompletedSnapshot?.goalProgress?.reached == true)
        let saved = try #require(store.history.first)
        #expect(store.history.count == 1)
        #expect(try store.load(saved.id).goal == planned.goal)
    }

    @Test func progressAndEstimatesRespectBoundariesAndInvalidInputs() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let goal = RunGoal.distance(meters: 1000)
        let progress = try #require(goal.progress(distanceMeters: 250, activeSeconds: 0))
        #expect(progress.fraction == 0.25)
        #expect(progress.remaining == 750)
        #expect(progress.estimate(at: now, stablePace: 360, activelyTracking: true)
                == RunGoalEstimate(seconds: 270, from: now))
        for invalid in [Double.nan, -.infinity, .infinity, 0, 119, 1201] {
            #expect(progress.estimate(at: now, stablePace: invalid, activelyTracking: true) == nil)
        }
        #expect(progress.estimate(at: now, stablePace: nil, activelyTracking: true) == nil)
        #expect(progress.estimate(at: now, stablePace: 360, activelyTracking: false) == nil)
        for distance in [1000.0, 1200] {
            let finished = try #require(goal.progress(distanceMeters: distance, activeSeconds: 0))
            #expect(finished.reached)
            #expect(finished.remaining == 0)
            #expect(finished.estimate(at: now, stablePace: 360, activelyTracking: true) == nil)
        }
        #expect(goal.progress(distanceMeters: -.infinity, activeSeconds: 0) == nil)
        #expect(goal.progress(distanceMeters: -1, activeSeconds: 0) == nil)
        #expect(RunGoal.open.progress(distanceMeters: 1, activeSeconds: 1) == nil)
        let changed = try #require(RunGoal.duration(seconds: 60).progress(distanceMeters: .nan, activeSeconds: 15))
        #expect(changed.remaining == 45)
        #expect(changed.estimate(at: now, stablePace: 360, activelyTracking: true)?.finish == now.addingTimeInterval(45))
    }

    @Test func estimatesRequireStableSamplesAndDisappearOnPoorGPSStaleFixAndPause() {
        let run = ExperienceRun(options: RunOptions(goal: .distance(meters: 1000)))
        #expect(run.model.trackingIssue == .acquiring)
        run.send(1)
        run.send(6, meters: 20)
        run.send(11, meters: 40)
        #expect(run.model.goalEstimate == nil)
        run.send(16, meters: 60)
        #expect(run.model.goalEstimate != nil)
        run.advance(32)
        #expect(run.model.trackingIssue == .stale)
        #expect(run.model.goalEstimate == nil)
        run.send(33, accuracy: 55)
        #expect(run.model.trackingIssue == .poorAccuracy)
        #expect(run.model.goalEstimate == nil)
        run.send(34, meters: 100)
        run.send(39, meters: 120)
        run.send(44, meters: 140)
        run.send(49, meters: 160)
        #expect(run.model.goalEstimate != nil)
        run.model.pause()
        #expect(run.model.goalEstimate == nil)
        run.model.resume()
        #expect(run.model.trackingIssue == .acquiring)
        #expect(run.model.goalEstimate == nil)
    }

    @Test func erraticPaceIsSuppressedEvenWithEnoughMovement() {
        let run = ExperienceRun(options: RunOptions(goal: .distance(meters: 1000)))
        run.send(1)
        run.send(6, meters: 7)
        run.send(11, meters: 14)
        run.send(16, meters: 42)
        run.send(21, meters: 70)
        #expect(run.model.tracker.metrics(at: run.clock.instant).currentPaceSecondsPerKilometer != nil)
        #expect(run.model.goalEstimate == nil)
    }

    @Test func autoResumeNoticeBelongsOnlyToTheAutomaticTransition() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        run.autoPause()
        #expect(run.model.state == .paused)
        #expect(!run.model.recentlyAutoResumed)
        run.autoResume()
        #expect(run.model.state == .active)
        #expect(run.model.recentlyAutoResumed)
        run.advance(44)
        #expect(!run.model.recentlyAutoResumed)
        run.model.pause()
        run.model.resume()
        #expect(!run.model.recentlyAutoResumed)
    }

    @Test func timingUsesMonotonicInputsAndSplitExtremaExcludeInvalidPaces() throws {
        var tracker = RunTracker()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        tracker.start(at: RunInstant(date: start, seconds: 0))
        tracker.pause(at: RunInstant(date: start.addingTimeInterval(-300), seconds: 10))
        tracker.resume(at: RunInstant(date: start, seconds: 20))
        _ = tracker.finish(at: RunInstant(date: start.addingTimeInterval(-10), seconds: 35))
        let timing = try #require(tracker.timing(at: RunInstant(date: start, seconds: 60)))
        #expect(timing.totalSeconds == 35)
        #expect(timing.activeSeconds == 25)
        #expect(timing.pausedSeconds == 10)
        #expect(RunTiming(totalSeconds: 3, activeSeconds: 4) == nil)

        let insights = RunSplitInsights(splits: [
            RunSplit(number: 1, distanceMeters: 1000, durationSeconds: 325.7),
            RunSplit(number: 2, distanceMeters: 1000, durationSeconds: 0),
            RunSplit(number: 3, distanceMeters: 1000, durationSeconds: 315.2),
            RunSplit(number: 4, distanceMeters: .nan, durationSeconds: 290)
        ])
        #expect(insights.completed == 4)
        #expect(insights.validPaces == 2)
        #expect(insights.fastest?.number == 3)
        #expect(insights.slowest?.number == 1)
    }

    @Test func preparationEstimateUsesThreeRecentComparableSavedRuns() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func entry(daysAgo: Double, meters: Double, pace: Double) -> RunHistoryEntry {
            let id = UUID()
            let start = now.addingTimeInterval(-daysAgo * 86_400)
            let duration = pace * meters / 1000
            let run = RecordedRun(startedAt: start, endedAt: start.addingTimeInterval(duration),
                                  metrics: RunMetrics(distanceMeters: meters, activeSeconds: duration,
                                                      currentPaceSecondsPerKilometer: nil,
                                                      elevationGainMeters: nil, elevationIsComplete: false),
                                  route: [], splits: [])
            var snapshot = RunSessionSnapshot(recorded: run)
            snapshot.storedID = id
            return RunHistoryEntry(id: id, snapshot: snapshot, fastestKilometerSeconds: nil)
        }
        let history = [entry(daysAgo: 1, meters: 2000, pace: 260),
                       entry(daysAgo: 2, meters: 5000, pace: 320),
                       entry(daysAgo: 3, meters: 3800, pace: 300),
                       entry(daysAgo: 4, meters: 6200, pace: 370),
                       entry(daysAgo: 80, meters: 5000, pace: 210)]
        #expect(RunStatistics.preparationEstimate(targetMeters: 5000, history: history, now: now) == 1600)
        #expect(RunStatistics.preparationEstimate(targetMeters: 5000, history: Array(history.prefix(3)), now: now) == nil)
        #expect(RunStatistics.preparationEstimate(targetMeters: .nan, history: history, now: now) == nil)
    }

    @Test func weatherStartsDisabledAndRetainsExistingDefaults() throws {
        let key = "slorun.test.weather.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let initial = RunPreferences(defaults: defaults)
        #expect(!initial.showWeather)
        #expect(initial.kilometerAlerts)
        #expect(!initial.autoPause)
        initial.showWeather = true
        #expect(RunPreferences(defaults: defaults).showWeather)
    }
}
