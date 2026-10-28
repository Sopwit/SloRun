import Foundation
import CoreLocation
import SwiftData
import Testing
@testable import Slorun

@MainActor
final class ExperienceClock {
    let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    var seconds: Double = 0
    var instant: RunInstant { RunInstant(date: epoch.addingTimeInterval(seconds), seconds: seconds) }
}

@MainActor
final class ExperienceRun {
    let clock = ExperienceClock()
    let location = TestLocationSource()
    let model: RunSessionModel
    init(options: RunOptions = RunOptions(), store: (any RunSaving)? = nil) {
        let clock = clock
        model = RunSessionModel(location: location, store: store, clock: { clock.instant })
        model.configure(options: options)
        model.enableLocation()
        location.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.epoch))
        model.start()
        for _ in 0..<4 { model.advanceCountdown() }
    }
    func advance(_ seconds: Double) { clock.seconds = seconds; model.refresh() }
    func send(_ seconds: Double, meters: Double = 0, accuracy: Double = 5, speed: Double = -1) {
        clock.seconds = seconds
        location.send(LocationSample(latitude: 37 + meters / 111_000, longitude: -122,
            horizontalAccuracy: accuracy, speed: speed, timestamp: clock.instant.date))
    }
    func autoPause() {
        for second in 1...20 { send(Double(second)) }
    }
    func autoResume() {
        for second in 21...30 { send(Double(second)) }
        for second in 31...35 { send(Double(second), meters: Double(second - 30) * 4, speed: 4) }
    }
}

@MainActor
final class MovementMonitoringSource: RunLocationSource {
    let source = TestLocationSource()
    var modes: [Bool] = []
    var authorization: LocationAuthorization { source.authorization }
    var latestSample: LocationSample? { source.latestSample }
    var issue: LocationIssue? { source.issue }
    var onSample: ((LocationSample) -> Void)? { get { source.onSample } set { source.onSample = newValue } }
    var onInterruption: (() -> Void)? { get { source.onInterruption } set { source.onInterruption = newValue } }
    func requestAccess() { source.requestAccess() }
    func startUpdates(background: Bool) { source.startUpdates(background: background) }
    func stopUpdates() { source.stopUpdates() }
    func refreshAuthorization() { source.refreshAuthorization() }
    func setMovementMonitoring(_ enabled: Bool) { modes.append(enabled) }
}

@MainActor
struct RunGoalTests {
    @Test func openRunHasNoFabricatedProgress() {
        let run = ExperienceRun()
        run.advance(300)
        #expect(run.model.options.goal == .open)
        #expect(run.model.goalProgress == nil)
        #expect(run.model.state == .active)
    }
    @Test func distanceGoalUsesActualAcceptedDistanceAndCanBeExceeded() throws {
        let run = ExperienceRun(options: RunOptions(goal: .distance(meters: 10)))
        run.send(1)
        run.send(3, meters: 12)
        let progress = try #require(run.model.goalProgress)
        #expect(progress.actual == run.model.tracker.distanceMeters)
        #expect(progress.actual > 10)
        #expect(progress.reached)
        #expect(progress.fraction == 1)
        #expect(run.model.state == .active)
        #expect(run.model.lastCompletedSnapshot == nil)
    }
    @Test func durationGoalUsesMonotonicActiveTimeIncludingWhileGPSIsMissing() throws {
        let run = ExperienceRun(options: RunOptions(goal: .duration(seconds: 30)))
        run.advance(12.5)
        #expect(run.model.goalProgress?.actual == 12.5)
        #expect(run.model.goalProgress?.reached == false)
        run.advance(31.25)
        #expect(run.model.goalProgress?.reached == true)
        #expect(run.model.goalProgress?.actual == 31.25)
        #expect(run.model.state == .active)
    }
    @Test func invalidTargetsAreRejectedAndProgressNeverInventsValues() {
        for goal in [RunGoal.distance(meters: 0), .duration(seconds: -1), .distance(meters: .nan), .duration(seconds: .infinity)] {
            #expect(!goal.isValid)
            #expect(goal.progress(distanceMeters: 10, activeSeconds: 20) == nil)
        }
        #expect(RunGoal.distance(meters: 10).progress(distanceMeters: .nan, activeSeconds: 3) == nil)
        #expect(RunGoal(kind: "future", target: 10) == nil)
    }
    @Test func goalAndOptionsCannotChangeAfterRecordingBegins() {
        let options = RunOptions(goal: .duration(seconds: 20), autoPause: false, kilometerAlerts: false)
        let run = ExperienceRun(options: options)
        run.model.configure(options: RunOptions(goal: .distance(meters: 100), autoPause: true))
        #expect(run.model.options == options)
    }
    @Test func manualPauseExcludesPausedTimeFromGoalAndCompletion() throws {
        let run = ExperienceRun(options: RunOptions(goal: .duration(seconds: 15)))
        run.advance(10); run.model.pause()
        run.advance(25)
        #expect(run.model.goalProgress?.actual == 10)
        #expect(run.model.goalProgress?.reached == false)
        run.advance(30); run.model.resume()
        run.advance(40); run.model.pause(); run.model.requestFinish(); run.model.finish()
        let snapshot = try #require(run.model.lastCompletedSnapshot)
        #expect(snapshot.goal == .duration(seconds: 15))
        #expect(snapshot.recordedRun?.metrics.activeSeconds == 20)
        #expect(snapshot.goalProgress?.reached == true)
    }
    @Test func exactBoundaryAndOverTargetUseTruthfulActualValues() {
        let goal = RunGoal.distance(meters: 5_000)
        #expect(goal.progress(distanceMeters: 4_999.99, activeSeconds: 1)?.reached == false)
        #expect(goal.progress(distanceMeters: 5_000, activeSeconds: 1)?.reached == true)
        #expect(goal.progress(distanceMeters: 6_000, activeSeconds: 1)?.actual == 6_000)
        #expect(goal.progress(distanceMeters: 6_000, activeSeconds: 1)?.fraction == 1)
    }
}

@MainActor
struct AutoPauseTests {
    @Test func optInDeliveryAllowsStationaryEvidenceWithoutChangingNormalRecording() {
        #expect(RunLocationDeliveryPolicy.distanceFilter(recording: true, movementMonitoring: false) == 3)
        #expect(RunLocationDeliveryPolicy.distanceFilter(recording: true, movementMonitoring: true) == kCLDistanceFilterNone)
        #expect(RunLocationDeliveryPolicy.distanceFilter(recording: false, movementMonitoring: false) == kCLDistanceFilterNone)
        #expect(LocationFilter.maximumAccuracy == 30)
        #expect(LocationFilter.maximumSpeed == 12)
    }
    @Test func disabledByDefaultEvenWithSustainedStationaryFixes() {
        let run = ExperienceRun()
        for second in 1...60 { run.send(Double(second)) }
        #expect(run.model.state == .active)
        #expect(run.model.snapshot.elapsedSeconds == 60)
    }
    @Test func sessionEnablesDeliveryOnlyAtGoAndResetsAfterFinish() {
        let clock = ExperienceClock()
        let source = MovementMonitoringSource()
        let model = RunSessionModel(location: source, clock: { clock.instant })
        model.configure(options: RunOptions(autoPause: true))
        model.enableLocation()
        source.source.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.epoch))
        model.start()
        #expect(source.modes.isEmpty)
        for _ in 0..<4 { model.advanceCountdown() }
        #expect(source.modes == [true])
        model.pause(); model.requestFinish(); model.finish()
        #expect(source.modes == [true, false])
    }
    @Test func conservativeStillnessPausesAtCurrentTimeWithoutBackdating() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        for second in 1...19 { run.send(Double(second)) }
        #expect(run.model.state == .active)
        run.send(20)
        #expect(run.model.state == .paused)
        #expect(run.model.pauseReason == .automatic)
        run.advance(100)
        #expect(run.model.snapshot.elapsedSeconds == 20)
        #expect(run.location.updating)
    }
    @Test func sustainedMovementResumesWithoutCountingPausedMovementOrBridgingRoute() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        run.autoPause()
        let points = run.model.tracker.route.count
        run.autoResume()
        #expect(run.model.state == .active)
        #expect(run.model.tracker.route.count == points)
        #expect(run.model.tracker.distanceMeters == 0)
        run.send(36, meters: 24, speed: 4)
        #expect(run.model.tracker.distanceMeters == 0)
        run.send(37, meters: 28, speed: 4)
        #expect(run.model.tracker.distanceMeters > 2)
        #expect(run.model.tracker.distanceMeters < 6)
        #expect(run.model.snapshot.elapsedSeconds == 22)
        #expect(Set(run.model.tracker.route.map(\.segment)).count == 2)
        #expect(run.model.routeGeometry.segments.count == 2)
    }
    @Test func outageAndPoorOrRejectedGPSDoNotMeanStopped() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        run.send(1)
        run.advance(100)
        #expect(run.model.state == .active)
        for second in 101...140 { run.send(Double(second), accuracy: 20) } // accepted by original filter, insufficient auto evidence
        for second in 141...180 { run.send(Double(second), accuracy: 100) }
        #expect(run.model.state == .active)
        #expect(run.model.snapshot.elapsedSeconds == 180)
    }
    @Test func interruptionAndGapsResetStillnessEvidence() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        for second in 1...10 { run.send(Double(second)) }
        run.location.onInterruption?()
        run.send(30)
        for second in 31...40 { run.send(Double(second)) }
        #expect(run.model.state == .active)
    }
    @Test func agedButTrackerAcceptedFixesAreNotAutoPauseEvidence() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        for second in 100...140 {
            run.advance(Double(second))
            run.location.send(LocationSample(latitude: 37, longitude: -122,
                timestamp: run.clock.instant.date.addingTimeInterval(-10)))
        }
        #expect(!run.model.tracker.route.isEmpty)
        #expect(run.model.state == .active)
    }
    @Test func reducedPermissionBreaksStillnessEvidence() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        for second in 1...19 { run.send(Double(second)) }
        run.location.authorization = .reducedAccuracy
        run.send(20)
        run.location.authorization = .precise
        for second in 21...25 { run.send(Double(second)) }
        #expect(run.model.state == .active)
    }
    @Test func autoResumeRequiresSustainedEvidenceNotOneSpikeOrPoorGPS() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        run.autoPause()
        run.send(21, meters: 4)
        run.send(22, meters: 14) // single movement evidence is insufficient
        for second in 23...40 { run.send(Double(second), meters: 14) }
        for second in 41...55 { run.send(Double(second), meters: Double(second), accuracy: 20) }
        #expect(run.model.state == .paused)
        #expect(run.model.tracker.distanceMeters == 0)
    }
    @Test func cooldownPreventsRapidPauseResumeOscillation() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        run.autoPause(); run.autoResume()
        #expect(run.model.state == .active)
        for second in 36...54 { run.send(Double(second), meters: 20) }
        #expect(run.model.state == .active)
        run.send(55, meters: 20)
        #expect(run.model.state == .paused)
    }
    @Test func manualPauseNeverAutomaticallyResumesAndManualResumeAlwaysWorks() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        run.send(1); run.advance(2); run.model.pause()
        for second in 3...30 { run.send(Double(second), meters: Double(second) * 4, speed: 4) }
        #expect(run.model.state == .paused)
        #expect(run.model.pauseReason == .manual)
        #expect(run.model.snapshot.elapsedSeconds == 2)
        #expect(run.model.tracker.route.count == 1)
        run.advance(31); run.model.resume(); run.send(32, meters: 128)
        #expect(run.model.state == .active)
        #expect(run.model.tracker.distanceMeters == 0)
    }
    @Test func finishConfirmationCannotBeDismissedByAutoResume() {
        let run = ExperienceRun(options: RunOptions(autoPause: true))
        run.autoPause(); run.model.requestFinish()
        for second in 21...40 { run.send(Double(second), meters: Double(second - 20) * 4, speed: 4) }
        #expect(run.model.state == .finishConfirmation)
        #expect(run.model.tracker.state == .paused)
    }
}

@MainActor
struct RunMilestoneTests {
    @Test func completedSplitsProduceExactlyOneEventAndOneNotificationEach() throws {
        let run = ExperienceRun()
        for second in 1...270 { run.send(Double(second), meters: Double(second - 1) * 8, speed: 8) }
        #expect(run.model.tracker.splits.count == 2)
        #expect(run.model.milestones.map(\.split) == run.model.tracker.splits)
        #expect(run.model.takeNextMilestoneNotification()?.id == 1)
        #expect(run.model.takeNextMilestoneNotification()?.id == 2)
        #expect(run.model.takeNextMilestoneNotification() == nil)
        run.advance(271); run.model.pause()
        run.send(280, meters: 2300)
        run.advance(301); run.model.resume()
        run.send(302, meters: 2400); run.send(303, meters: 2408)
        #expect(run.model.milestones.count == 2)
        #expect(run.model.takeNextMilestoneNotification() == nil) // a reconstructed UI cannot announce again
    }
    @Test func disabledNotificationsDoNotChangeActualSplits() {
        let run = ExperienceRun(options: RunOptions(kilometerAlerts: false))
        for second in 1...140 { run.send(Double(second), meters: Double(second - 1) * 8, speed: 8) }
        #expect(run.model.tracker.splits.count == 1)
        #expect(run.model.milestones.count == 1)
        #expect(run.model.takeNextMilestoneNotification() == nil)
        #expect(run.model.recentMilestone == nil)
    }
    @Test func visualNoticeExpiresUsingMonotonicClock() {
        let run = ExperienceRun()
        for second in 1...130 { run.send(Double(second), meters: Double(second - 1) * 8, speed: 8) }
        #expect(run.model.recentMilestone != nil)
        run.advance(140)
        #expect(run.model.recentMilestone == nil)
    }
}

@MainActor
struct RunPreferenceAndGoalPersistenceTests {
    @Test func preferencesPersistLocallyWithAutoPauseOffByDefault() {
        let name = "RunPreferences.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = RunPreferences(defaults: defaults)
        #expect(!settings.autoPause)
        #expect(settings.defaultGoal == .open)
        settings.autoPause = true; settings.kilometerAlerts = false; settings.defaultGoal = .duration(seconds: 1800)
        let reopened = RunPreferences(defaults: defaults)
        #expect(reopened.autoPause)
        #expect(!reopened.kilometerAlerts)
        #expect(reopened.defaultGoal == .duration(seconds: 1800))
    }
    @Test func malformedPreferenceGoalFallsBackSafely() {
        let name = "RunPreferences.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("broken".utf8), forKey: "run.defaultGoal.v1")
        #expect(RunPreferences(defaults: defaults).defaultGoal == .open)
    }
    @Test(arguments: [RunGoal.open, .distance(meters: 1234.5), .duration(seconds: 600.125)])
    func goalMetadataPersistsAndResultUsesOriginalMetrics(goal: RunGoal) throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)
        var snapshot = RunSessionSnapshot(recorded: RunStoreTests().run())
        snapshot.goal = goal
        let id = try store.save(snapshot, id: UUID())
        let reopened = RunStore(container: container)
        let loaded = try reopened.load(id)
        #expect(loaded.goal == goal)
        #expect(loaded.goalProgress == snapshot.goalProgress)
        #expect(reopened.history.first?.snapshot.goal == goal)
    }
    @Test func v2DiskMigrationPreservesHealthAndRunWithoutInventingGoal() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("phase7-v2-\(UUID()).store")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let id = UUID(), healthID = UUID()
        let run = RunStoreTests().run()
        do {
            let schema = Schema(versionedSchema: RunSchemaV2.self)
            let configuration = ModelConfiguration("SlorunRuns", schema: schema, url: url, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            let content = RunSchemaV2.StoredRunContent(routeData: try RunPayloadCodec.encodeRoute(run.route),
                                                      splitData: try RunPayloadCodec.encodeSplits(run.splits))
            let row = RunSchemaV2.StoredRun(id: id, run: run, content: content)
            row.healthStateRaw = "exported"; row.healthWorkoutID = healthID
            context.insert(row); try context.save()
        }
        let migrated = RunStore(container: try RunStore.makeContainer(url: url))
        let loaded = try migrated.load(id)
        #expect(loaded.goal == nil)
        #expect(loaded.goalIssue == nil)
        #expect(loaded.recordedRun?.route == run.route)
        #expect(loaded.recordedRun?.splits == run.splits)
        #expect(loaded.recordedRun?.metrics.activeSeconds == run.metrics.activeSeconds)
        #expect(try migrated.healthRecord(id).0 == .exported)
        #expect(try migrated.healthRecord(id).1 == healthID)
    }
    @Test func goalAndAutoPauseDoNotReplaceHealthExportMetrics() async throws {
        let run = ExperienceRun(options: RunOptions(goal: .duration(seconds: 10), autoPause: true))
        run.autoPause()
        run.advance(40); run.model.requestFinish(); run.model.finish()
        let snapshot = try #require(run.model.lastCompletedSnapshot)
        let (store, adapter, health, _) = try HealthExportTests().setup()
        let id = try store.save(snapshot, id: UUID())
        await health.configure()
        await health.export(id, store: store)
        let exported = try #require(adapter.requests.first)
        #expect(exported.run.startedAt == snapshot.recordedRun?.startedAt)
        #expect(exported.run.endedAt == snapshot.recordedRun?.endedAt)
        #expect(exported.run.metrics.activeSeconds == 20)
        #expect(exported.run.metrics.distanceMeters == snapshot.recordedRun?.metrics.distanceMeters)
        #expect(exported.run.route == snapshot.recordedRun?.route)
        #expect(try store.load(id).goal == .duration(seconds: 10))
        #expect(try store.healthRecord(id).0 == .exported)
    }
    @Test func unsupportedStoredGoalDoesNotHideOrFalsifyRun() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let run = RunStoreTests().run()
        let row = StoredRun(id: UUID(), run: run, content: StoredRunContent(
            routeData: try RunPayloadCodec.encodeRoute(run.route), splitData: try RunPayloadCodec.encodeSplits(run.splits)))
        row.goalKindRaw = "future"
        row.goalTarget = 10
        context.insert(row); try context.save()
        let loaded = try RunStore(container: container).load(row.id)
        #expect(loaded.goal == nil)
        #expect(loaded.goalIssue != nil)
        #expect(loaded.recordedRun?.metrics.distanceMeters == run.metrics.distanceMeters)
    }
}
