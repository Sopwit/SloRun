import Foundation
import SwiftData
import Testing
@testable import Slorun

@MainActor struct RunRecoveryTests {
    func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("checkpoint-\(UUID()).plist") }
    func checkpoint(id: UUID = UUID(), phase: RunCheckpoint.Phase = .active) throws -> RunCheckpoint {
        try RunCheckpoint(sessionID: id, phase: phase, run: RunStoreTests().run(), goal: .distance(meters: 5000))
    }
    func start(_ checkpoints: RunCheckpointStore, store: (any RunSaving)? = nil, autoPause: Bool = false) -> (RunSessionModel, TestLocationSource, ExperienceClock) {
        let clock = ExperienceClock(), source = TestLocationSource()
        let model = RunSessionModel(location: source, store: store, checkpoints: checkpoints, clock: { clock.instant })
        model.configure(options: RunOptions(goal: .duration(seconds: 600), autoPause: autoPause))
        model.enableLocation(); source.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.instant.date))
        model.start(); for _ in 0..<4 { model.advanceCountdown() }
        return (model, source, clock)
    }
    @Test func checkpointRoundTripPreservesIdentityAcceptedRouteSegmentsSplitsAndGoal() throws {
        let value = try checkpoint(), restored = try RunCheckpoint.decode(value.encode())
        #expect(restored.sessionID == value.sessionID && restored.phase == .active)
        #expect(restored.activeSeconds == value.activeSeconds && restored.distanceMeters == value.distanceMeters)
        #expect(restored.startedAt == value.startedAt && restored.capturedAt == value.capturedAt)
        #expect(restored.goal == .distance(meters: 5000))
        #expect(try RunPayloadCodec.decodeRoute(restored.routeData) == RunStoreTests().run().route)
        #expect(try RunPayloadCodec.decodeSplits(restored.splitData) == RunStoreTests().run().splits)
    }
    @Test func trackerCaptureIsReadOnlyAndUsesCurrentClockDomain() throws {
        let clock = ExperienceClock(); var tracker = RunTracker(); tracker.start(at: clock.instant)
        clock.seconds = 20
        let capture = try #require(tracker.checkpoint(at: clock.instant))
        #expect(capture.metrics.activeSeconds == 20)
        #expect(tracker.state == .running && tracker.completedRun == nil)
        tracker.pause(at: clock.instant); clock.seconds = 200
        #expect(tracker.checkpoint(at: clock.instant)?.metrics.activeSeconds == 20)
    }
    @Test func activeTerminationRetainsOnlyCapturedTimeAndDoesNotResumeGPS() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let writer = RunCheckpointStore(url: url), (model, source, clock) = start(writer)
        clock.seconds = 15; source.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.instant.date))
        #expect(writer.pending?.activeSeconds == 15)
        let reopened = RunCheckpointStore(url: url), coldSource = TestLocationSource()
        let cold = RunSessionModel(location: coldSource, checkpoints: reopened,
            clock: { RunInstant(date: clock.epoch.addingTimeInterval(86400), seconds: 0) })
        #expect(cold.state == .preparing && !coldSource.updating && coldSource.requestCount == 0)
        #expect(reopened.pending?.activeSeconds == 15 && reopened.pending?.phase == .active)
        #expect(model.tracker.state == .running) // capture did not mutate original live engine
    }
    @Test func manualPauseResumeCapturePreservesTimeAndRouteGaps() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let checkpoints = RunCheckpointStore(url: url), (model, source, clock) = start(checkpoints)
        clock.seconds = 1; source.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.instant.date))
        clock.seconds = 20; model.pause()
        #expect(checkpoints.pending?.phase == .pausedManual && checkpoints.pending?.activeSeconds == 20)
        clock.seconds = 100; source.send(LocationSample(latitude: 37.005, longitude: -122, timestamp: clock.instant.date))
        model.background()
        #expect(checkpoints.pending?.activeSeconds == 20)
        model.resume(); clock.seconds = 101
        source.send(LocationSample(latitude: 37.005, longitude: -122, timestamp: clock.instant.date)); model.background()
        let value = try #require(checkpoints.pending), route = try RunPayloadCodec.decodeRoute(value.routeData)
        #expect(value.activeSeconds == 21 && route.count == 2)
        #expect(route[0].segment != route[1].segment)
        #expect(value.distanceMeters == 0) // no paused movement bridge
    }
    @Test func automaticPauseIsCapturedWithoutInventingManualEvents() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let checkpoints = RunCheckpointStore(url: url), (model, source, clock) = start(checkpoints, autoPause: true)
        for second in 1...20 {
            clock.seconds = Double(second)
            source.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.instant.date))
        }
        #expect(model.state == .paused && checkpoints.pending?.phase == .pausedAutomatic)
        #expect(checkpoints.pending?.activeSeconds == 20)
    }
    @Test func rejectedFixesNeverReachCheckpointAndFrequencyIsBounded() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let checkpoints = RunCheckpointStore(url: url), (model, source, clock) = start(checkpoints)
        clock.seconds = 1; source.send(LocationSample(latitude: 37, longitude: -122, timestamp: clock.instant.date))
        #expect(checkpoints.pending?.activeSeconds == 0) // initial GO capture, no write per fix
        clock.seconds = 15; source.send(LocationSample(latitude: 37, longitude: -122, horizontalAccuracy: 90, timestamp: clock.instant.date))
        model.refresh()
        let route = try RunPayloadCodec.decodeRoute(#require(checkpoints.pending).routeData)
        #expect(route.count == 1 && route[0].sample.horizontalAccuracy == 5)
        #expect(!checkpoints.shouldWrite(at: 16))
        #expect(checkpoints.shouldWrite(at: 30))
    }
    @Test func unresolvedCheckpointBlocksStartAndCannotBeOverwrittenByAnotherSession() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let checkpoints = RunCheckpointStore(url: url), original = try checkpoint()
        try checkpoints.write(original, at: 0)
        let (model, _, _) = start(checkpoints)
        #expect(model.state == .preparing)
        #expect(throws: RunCheckpoint.Invalid.self) { try checkpoints.write(try checkpoint(), at: 20) }
        #expect(checkpoints.pending?.sessionID == original.sessionID)
        try checkpoints.clearAfterSave(sessionID: UUID())
        #expect(checkpoints.pending != nil)
    }
    @Test func corruptAndUnsupportedCheckpointsRemainAvailableForExplicitDiscard() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        var future = try checkpoint(); future.version = 2
        for data in [Data([0,1]), try PropertyListEncoder().encode(future)] {
            try data.write(to: url)
            let store = RunCheckpointStore(url: url)
            #expect(store.pending == nil && store.issue != nil && store.blocksNewRun)
            #expect(try Data(contentsOf: url) == data)
            try store.discard(); #expect(!store.blocksNewRun)
        }
    }
    @Test func malformedMetricsAndOversizedCheckpointsAreRejected() throws {
        let invalid = RecordedRun(startedAt: .now, endedAt: .now,
            metrics: RunMetrics(distanceMeters: .nan, activeSeconds: 20, currentPaceSecondsPerKilometer: nil, elevationGainMeters: nil, elevationIsComplete: false), route: [], splits: [])
        #expect(throws: RunCheckpoint.Invalid.self) { try RunCheckpoint(sessionID: UUID(), phase: .active, run: invalid, goal: .open) }
        #expect(throws: RunCheckpoint.Invalid.self) { try RunCheckpoint.decode(Data(repeating: 0, count: RunCheckpoint.maximumBytes + 1)) }
    }
    @Test func longRouteIsBoundedWithExplicitTruncationAndOriginalTotals() throws {
        let run = RunStoreTests().run(points: RunCheckpoint.maximumPoints + 100)
        let value = try RunCheckpoint(sessionID: UUID(), phase: .pausedManual, run: run, goal: .open)
        #expect(value.routeTruncated && !value.splitsTruncated)
        #expect(try RunPayloadCodec.decodeRoute(value.routeData).count == RunCheckpoint.maximumPoints)
        #expect(value.distanceMeters == run.metrics.distanceMeters && value.activeSeconds == run.metrics.activeSeconds)
        #expect(try value.encode().count <= RunCheckpoint.maximumBytes)
    }
    @Test func writeFailureDoesNotLoseCompletedHistoryOrAcknowledgeCheckpoint() throws {
        let url = file().appendingPathComponent("missing/entry.plist")
        let store = RunCheckpointStore(url: url)
        #expect(throws: (any Error).self) { try store.write(try checkpoint(), at: 0) }
        #expect(store.pending == nil && store.issue != nil)
        #expect(!store.shouldWrite(at: 1))
    }
    @Test func normalSaveUsesCheckpointIdentityClearsItAndRemainsIdempotent() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true)), checkpoints = RunCheckpointStore(url: url)
        let (model, _, clock) = start(checkpoints, store: store)
        let identity = try #require(checkpoints.pending?.sessionID)
        clock.seconds = 10; model.pause(); model.requestFinish()
        #expect(checkpoints.pending?.phase == .finishConfirmation)
        model.finish()
        #expect(model.snapshot.storedID == identity && checkpoints.pending == nil)
        model.retrySave(); model.finish()
        #expect(store.history.count == 1)
        #expect(!RunCheckpointStore(url: url).blocksNewRun)
    }
    @Test func repeatedReviewAndDiscardCannotSaveOrExportAnInterruptedRun() async throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let (store, adapter, health, _) = try HealthExportTests().setup()
        await health.configure()
        let checkpoints = RunCheckpointStore(url: url)
        try checkpoints.write(try checkpoint(), at: 0)
        for _ in 0..<3 { checkpoints.reload(); #expect(checkpoints.pending != nil) }
        #expect(store.history.isEmpty && adapter.requests.isEmpty)
        try checkpoints.discard(); try checkpoints.discard()
        #expect(store.history.isEmpty && adapter.requests.isEmpty && adapter.workouts.isEmpty)
    }
    @Test func saveFailureKeepsUnconfirmedFinishedCheckpoint() throws {
        let url = file(); defer { try? FileManager.default.removeItem(at: url) }
        let checkpoints = RunCheckpointStore(url: url), (model, _, clock) = start(checkpoints)
        clock.seconds = 10; model.pause(); model.requestFinish(); model.finish()
        #expect(checkpoints.pending?.phase == .finishedPendingSave)
        #expect(model.snapshot.storedID == nil)
        #expect(checkpoints.pending?.activeSeconds == 10)
    }
}
