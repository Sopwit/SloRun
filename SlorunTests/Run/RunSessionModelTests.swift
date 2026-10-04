import Foundation
import Observation
import Testing
@testable import Slorun

@MainActor @Observable
final class TestLocationSource: RunLocationSource {
    var authorization: LocationAuthorization = .precise
    var latestSample: LocationSample?
    var issue: LocationIssue?
    var onSample: ((LocationSample) -> Void)?
    var onInterruption: (() -> Void)?
    var requestCount = 0
    var updating = false
    var background = false
    func requestAccess() { requestCount += 1 }
    func startUpdates(background: Bool) { updating = true; self.background = background }
    func stopUpdates() { updating = false; background = false; latestSample = nil }
    func refreshAuthorization() {}
    func send(_ sample: LocationSample) { latestSample = sample; onSample?(sample) }
}

@MainActor
struct RunSessionModelTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    func readyModel() -> (RunSessionModel, TestLocationSource) {
        let location = TestLocationSource()
        let model = RunSessionModel(location: location, clock: { RunInstant(date: Self.now, seconds: 0) })
        model.enableLocation()
        location.send(LocationSample(latitude: 0, longitude: 0, timestamp: Self.now))
        return (model, location)
    }

    @Test func completeFlowAndResetKeepsRealSnapshot() {
        let (model, location) = readyModel()
        #expect(model.state == .preparing)
        #expect(model.readiness == .ready)
        model.start()
        #expect(model.state == .countdown)
        for step in [RunSessionModel.CountdownStep.two, .one, .go] {
            model.advanceCountdown()
            #expect(model.countdownStep == step)
            #expect(model.state == .countdown)
            #expect(model.tracker.state == .preparing)
        }
        model.advanceCountdown()
        #expect(model.state == .active)
        #expect(location.background)
        #expect(model.snapshot.distanceKilometers == 0)
        #expect(model.snapshot.currentPace == "—")
        #expect(model.snapshot.heartRate == nil)
        #expect(model.tracker.route.isEmpty)
        model.pause()
        #expect(model.state == .paused)
        model.resume()
        #expect(model.state == .active)
        model.pause()
        model.requestFinish()
        #expect(model.state == .finishConfirmation)
        model.continueRun()
        #expect(model.state == .paused)
        model.requestFinish()
        model.finish()
        #expect(model.state == .completed)
        #expect(!location.updating)
        #expect(!model.snapshot.isSample)
        #expect(model.snapshot.recordedRun != nil)
        model.reset()
        #expect(model.state == .preparing)
        #expect(model.lastCompletedSnapshot != nil)
        #expect(model.readiness != .ready)
    }

    @Test func cancelledCountdownStopsLocationAndCannotStartSession() {
        let (model, location) = readyModel()
        model.start()
        model.advanceCountdown()
        model.cancelCountdown()
        #expect(model.state == .preparing)
        #expect(!location.updating)
        #expect(model.tracker.state == .preparing)
        model.advanceCountdown()
        model.start()
        #expect(model.state == .preparing)
    }

    @Test func authorizationAndReadinessGateStartWithoutLaunchPrompt() {
        let location = TestLocationSource()
        location.authorization = .notDetermined
        let model = RunSessionModel(location: location, clock: { RunInstant(date: Self.now, seconds: 0) })
        #expect(location.requestCount == 0)
        #expect(!location.updating)
        #expect(model.readiness == .permissionRequired)
        model.start()
        #expect(model.state == .preparing)
        model.enableLocation()
        #expect(location.requestCount == 1)
        location.authorization = .denied
        #expect(model.readiness == .denied)
        location.authorization = .restricted
        #expect(model.readiness == .restricted)
        location.authorization = .reducedAccuracy
        #expect(model.readiness == .reducedAccuracy)
        location.authorization = .precise
        #expect(model.readiness == .acquiring)
        location.send(LocationSample(latitude: 0, longitude: 0, horizontalAccuracy: 80, timestamp: Self.now))
        #expect(model.readiness == .poorAccuracy)
        location.send(LocationSample(latitude: 0, longitude: 0, timestamp: Self.now.addingTimeInterval(-20)))
        #expect(model.readiness == .acquiring)
        location.send(LocationSample(latitude: 0, longitude: 0, timestamp: Self.now))
        #expect(model.readiness == .ready)
        location.issue = .temporarilyUnavailable
        #expect(model.readiness == .unavailable)
    }

    @Test func permissionLossDuringCountdownCancelsBeforeRecording() {
        let (model, location) = readyModel()
        model.start()
        location.authorization = .denied
        for _ in 0..<4 { model.advanceCountdown() }
        #expect(model.state == .preparing)
        #expect(model.tracker.state == .preparing)
        #expect(!location.updating)
    }

    @Test func locationLossDoesNotEndActiveRunAndPreparationExitStopsGPS() {
        let (model, location) = readyModel()
        model.start()
        for _ in 0..<4 { model.advanceCountdown() }
        location.authorization = .denied
        location.onInterruption?()
        #expect(model.state == .active)
        #expect(model.tracker.state == .running)
        #expect(model.trackingMessage != nil)
        #expect(model.snapshot.currentPace == "—")
        let (preparation, source) = readyModel()
        preparation.leavePreparation()
        #expect(!source.updating)
        #expect(preparation.readiness != .ready)
    }

    @Test func invalidActionsDoNotSkipStates() {
        let (model, _) = readyModel()
        model.pause(); model.resume(); model.requestFinish(); model.finish()
        #expect(model.state == .preparing)
        model.start()
        model.finish(); model.reset(); model.pause()
        #expect(model.state == .countdown)
        for _ in 0..<4 { model.advanceCountdown() }
        model.finish(); model.reset(); model.cancelCountdown()
        #expect(model.state == .active)
    }

    @Test func readinessExpiresAndRefreshDoesNotFabricateMetrics() {
        let location = TestLocationSource()
        var now = RunInstant(date: Self.now, seconds: 0)
        let model = RunSessionModel(location: location, clock: { now })
        model.enableLocation()
        location.send(LocationSample(latitude: 0, longitude: 0, timestamp: now.date))
        #expect(model.readiness == .ready)
        now = RunInstant(date: Self.now.addingTimeInterval(16), seconds: 16)
        model.refresh()
        #expect(model.readiness == .acquiring)
        model.start()
        #expect(model.state == .preparing)
        #expect(model.snapshot.distanceKilometers == 0)
        #expect(model.snapshot.currentPace == "—")
    }

    @Test func sampleMetricsAgreeWithSplits() {
        let sample = RunDemoData.sample
        #expect(sample.splits.reduce(0) { $0 + $1.durationSeconds } == sample.elapsedSeconds)
        #expect(abs(sample.splits.reduce(0) { $0 + $1.distanceKilometers } - sample.distanceKilometers) < 0.0001)
        #expect(sample.averagePace == "5:25")
        #expect(sample.elapsedTime == "18:31")
        #expect(RunSessionSnapshot.clock(3601) == "1:00:01")
    }
}
