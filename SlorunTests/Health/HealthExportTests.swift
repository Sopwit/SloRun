import Foundation
import HealthKit
import SwiftData
import Testing
@testable import Slorun

@MainActor
final class TestHealthExporter: HealthExporting {
    enum Failure: Error { case simulated }
    var availability: HealthAvailability = .ready
    var authorizationFails = false
    var authorizationRequests = 0
    var workoutFails = false
    var routeFails = false
    var ambiguousWorkout = false
    var ambiguousRoute = false
    var workouts: [String: UUID] = [:]
    var routes: [String: [LocationSample]] = [:]
    var requests: [HealthRunExport] = []
    var onWorkout: (() throws -> Void)?
    func requestAuthorization() async throws {
        authorizationRequests += 1
        if authorizationFails { throw Failure.simulated }
    }
    func ensureWorkout(_ request: HealthRunExport) async throws -> UUID {
        try onWorkout?()
        requests.append(request)
        if workoutFails { throw Failure.simulated }
        let id = workouts[request.identity] ?? UUID()
        workouts[request.identity] = id
        if ambiguousWorkout { ambiguousWorkout = false; throw Failure.simulated }
        return id
    }
    func ensureRoute(_ points: [LocationSample], identity: String, workoutID: UUID) async throws {
        if routeFails { throw Failure.simulated }
        routes[identity] = points
        if ambiguousRoute { ambiguousRoute = false; throw Failure.simulated }
    }
}

@MainActor
struct HealthExportTests {
    func setup() throws -> (RunStore, TestHealthExporter, HealthExportController, UserDefaults) {
        let adapter = TestHealthExporter()
        let defaults = UserDefaults(suiteName: "SlorunHealthTests.\(UUID())")!
        let health = HealthExportController(adapter: adapter, defaults: defaults)
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true), health: health)
        return (store, adapter, health, defaults)
    }
    func save(_ store: RunStore) throws -> UUID {
        try store.save(RunSessionSnapshot(recorded: RunStoreTests().run()), id: UUID())
    }

    @Test func unavailableNeverRequestsAuthorizationAndKeepsLocalSave() async throws {
        let (store, adapter, health, _) = try setup()
        adapter.availability = .unavailable
        await health.configure()
        let id = try save(store)
        await health.export(id, store: store, automatic: true)
        #expect(adapter.authorizationRequests == 0)
        #expect(adapter.requests.isEmpty)
        #expect(try store.load(id).storedID == id)
        #expect(health.configurationMessage != nil)
    }
    @Test func notConfiguredDoesNotWriteOrPrompt() async throws {
        let (store, adapter, health, _) = try setup()
        let id = try save(store)
        await health.export(id, store: store, automatic: true)
        await health.export(id, store: store)
        #expect(adapter.requests.isEmpty)
        #expect(adapter.authorizationRequests == 0)
        #expect(try store.healthRecord(id).0 == .notConfigured)
    }
    @Test func connectingNeverBulkExportsExistingHistory() async throws {
        let (store, adapter, health, _) = try setup()
        let id = try save(store)
        await health.configure()
        #expect(adapter.authorizationRequests == 1)
        #expect(adapter.requests.isEmpty)
        #expect(try store.healthRecord(id).0 == .notConfigured)
        // Existing runs require a separate intentional action.
        await health.export(id, store: store)
        #expect(try store.healthRecord(id).0 == .exported)
    }
    @Test func authorizationFailureDoesNotEnableAutomaticExports() async throws {
        let (_, adapter, health, _) = try setup()
        adapter.authorizationFails = true
        await health.configure()
        #expect(!health.exportsNewRuns)
        #expect(health.configurationMessage != nil)
    }
    @Test func declinedWriteAccessIsNotReportedAsGranted() async throws {
        let (store, adapter, health, _) = try setup()
        adapter.availability = .denied
        await health.configure()
        let id = try save(store)
        await health.export(id, store: store)
        #expect(health.availability == .denied)
        #expect(try store.healthRecord(id).0 == .failed)
        #expect(adapter.requests.isEmpty)
    }
    @Test func successUsesFrozenDatesDurationDistanceAndOrderedSegments() async throws {
        let (store, adapter, health, _) = try setup()
        let id = try save(store)
        let original = try #require(store.load(id).recordedRun)
        adapter.onWorkout = { () throws in
            #expect(try store.load(id).storedID == id)
            #expect(try store.healthRecord(id).0 == .pending)
        }
        await health.configure()
        await health.export(id, store: store, automatic: true)
        let request = try #require(adapter.requests.first)
        #expect(request.id == id)
        #expect(request.run.startedAt == original.startedAt)
        #expect(request.run.endedAt == original.endedAt)
        #expect(request.run.metrics.activeSeconds == original.metrics.activeSeconds)
        #expect(request.run.metrics.distanceMeters == original.metrics.distanceMeters)
        #expect(request.segments.count == 2)
        #expect(request.segments.flatMap { $0 } == original.route.map(\.sample))
        #expect(adapter.routes.count == 2)
        #expect(try store.healthRecord(id).0 == .exported)
    }
    @Test func failedWorkoutRetryAndAlreadyExportedAreIdempotent() async throws {
        let (store, adapter, health, _) = try setup()
        let id = try save(store)
        await health.configure()
        adapter.workoutFails = true
        await health.export(id, store: store)
        #expect(try store.healthRecord(id).0 == .failed)
        #expect(store.history.count == 1)
        adapter.workoutFails = false
        await health.export(id, store: store)
        let count = adapter.requests.count
        await health.export(id, store: store)
        #expect(adapter.requests.count == count)
        #expect(adapter.workouts.count == 1)
        #expect(try store.healthRecord(id).0 == .exported)
    }
    @Test func ambiguousWorkoutSaveReconcilesOnRetry() async throws {
        let (store, adapter, health, _) = try setup()
        let id = try save(store)
        await health.configure()
        adapter.ambiguousWorkout = true
        await health.export(id, store: store)
        let actualID = adapter.workouts.values.first
        #expect(try store.healthRecord(id).0 == .failed)
        await health.export(id, store: store)
        #expect(adapter.workouts.count == 1)
        #expect(try store.healthRecord(id).1 == actualID)
    }
    @Test func partialRouteFailurePersistsWorkoutAndRetryDoesNotDuplicate() async throws {
        let (store, adapter, health, _) = try setup()
        let id = try save(store)
        await health.configure()
        adapter.ambiguousRoute = true
        await health.export(id, store: store)
        let checkpoint = try #require(store.healthRecord(id).1)
        #expect(try store.healthRecord(id).0 == .failed)
        #expect(adapter.routes.count == 1)
        await health.export(id, store: store)
        #expect(try store.healthRecord(id).1 == checkpoint)
        #expect(adapter.workouts.count == 1)
        #expect(adapter.routes.count == 2)
        #expect(try store.healthRecord(id).0 == .exported)
    }
    @Test func emptyRouteExportsWorkoutWithoutInventingCoordinates() async throws {
        let (store, adapter, health, _) = try setup()
        let id = try store.save(RunSessionSnapshot(recorded: RunStoreTests().run(points: 0)), id: UUID())
        await health.configure()
        await health.export(id, store: store)
        #expect(adapter.routes.isEmpty)
        #expect(try store.healthRecord(id).0 == .exported)
    }
    @Test func rejectedAndPausedPointsNeverReachExport() async throws {
        let (store, adapter, health, _) = try setup()
        let epoch = Date(timeIntervalSince1970: 1_800_000_000)
        func instant(_ t: Double) -> RunInstant { RunInstant(date: epoch.addingTimeInterval(t), seconds: t) }
        func point(_ t: Double, accuracy: Double = 5) -> LocationSample {
            LocationSample(latitude: 37 + t / 1_000_000, longitude: -122,
                           horizontalAccuracy: accuracy, timestamp: epoch.addingTimeInterval(t))
        }
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        let acceptedFirst = tracker.receive(point(1), at: instant(1))
        #expect(acceptedFirst)
        let rejected = tracker.receive(point(2, accuracy: 100), at: instant(2))
        #expect(!rejected)
        tracker.pause(at: instant(3))
        let paused = tracker.receive(point(4), at: instant(4))
        #expect(!paused)
        tracker.resume(at: instant(5))
        let resumed = tracker.receive(point(6), at: instant(6))
        #expect(resumed)
        let finished = tracker.finish(at: instant(7))
        let run = try #require(finished)
        let id = try store.save(RunSessionSnapshot(recorded: run), id: UUID())
        await health.configure()
        await health.export(id, store: store)
        #expect(adapter.requests.first?.segments.flatMap { $0 }.map(\.timestamp) == [point(1).timestamp, point(6).timestamp])
        #expect(adapter.routes.count == 2)
    }
    @Test func failedPendingAndExportedStatesSurviveDiskReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("health-state-\(UUID()).store")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let workout = UUID()
        var ids: [UUID] = []
        do {
            let store = RunStore(container: try RunStore.makeContainer(url: url))
            for state in [HealthExportState.pending, .failed, .exported] {
                let id = try save(store); ids.append(id)
                try store.setHealth(id, state: state, workoutID: workout)
            }
        }
        let reopened = RunStore(container: try RunStore.makeContainer(url: url))
        for (id, state) in zip(ids, [HealthExportState.pending, .failed, .exported]) {
            #expect(try reopened.healthRecord(id).0 == state)
            #expect(try reopened.healthRecord(id).1 == workout)
        }
    }
    @Test func restartAfterPartialFailureCanRetryWithoutAnotherWorkout() async throws {
        let (store, adapter, health, defaults) = try setup()
        let id = try save(store)
        await health.configure()
        adapter.routeFails = true
        await health.export(id, store: store)
        let checkpoint = try #require(store.healthRecord(id).1)
        let restarted = HealthExportController(adapter: adapter, defaults: defaults)
        #expect(restarted.exportsNewRuns)
        adapter.routeFails = false
        await restarted.export(id, store: store)
        #expect(try store.healthRecord(id).0 == .exported)
        #expect(try store.healthRecord(id).1 == checkpoint)
        #expect(adapter.workouts.count == 1)
    }
    @Test func unavailableAfterConfigurationFailsWithoutLosingRun() async throws {
        let (store, adapter, health, _) = try setup()
        await health.configure()
        adapter.availability = .unavailable
        let id = try save(store)
        await health.export(id, store: store, automatic: true)
        #expect(try store.healthRecord(id).0 == .failed)
        #expect(try store.load(id).storedID == id)
        #expect(adapter.requests.isEmpty)
    }
    @Test func adapterConstructsTruthfulWorkoutWithoutHealthStore() {
        let request = HealthRunExport(id: UUID(), run: RunStoreTests().run())
        let workout = HealthKitAdapter.makeWorkout(request)
        #expect(workout.workoutActivityType == .running)
        #expect(workout.startDate == request.run.startedAt)
        #expect(workout.endDate == request.run.endedAt)
        #expect(workout.duration == request.run.metrics.activeSeconds)
        #expect(workout.totalDistance?.doubleValue(for: .meter()) == request.run.metrics.distanceMeters)
        #expect(workout.metadata?[HKMetadataKeySyncIdentifier] as? String == request.identity)
        #expect(workout.metadata?[HKMetadataKeySyncVersion] as? Int == 1)
        #expect(workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == false)
    }
    @Test func migrationPreservesV1DiskHistoryAndDoesNotExport() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v1-migration-\(UUID()).store")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let id = UUID()
        let run = RunStoreTests().run()
        do {
            let schema = Schema(versionedSchema: RunSchemaV1.self)
            let config = ModelConfiguration("SlorunRuns", schema: schema, url: url, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(container)
            let content = RunSchemaV1.StoredRunContent(routeData: try RunPayloadCodec.encodeRoute(run.route),
                                                      splitData: try RunPayloadCodec.encodeSplits(run.splits))
            context.insert(RunSchemaV1.StoredRun(id: id, run: run, content: content))
            try context.save()
        }
        let store = RunStore(container: try RunStore.makeContainer(url: url))
        let loaded = try store.load(id)
        #expect(loaded.recordedRun?.route == run.route)
        #expect(loaded.recordedRun?.splits == run.splits)
        #expect(loaded.recordedRun?.metrics.activeSeconds == run.metrics.activeSeconds)
        #expect(try store.healthRecord(id).0 == .notConfigured)
        #expect(try store.healthRecord(id).1 == nil)
    }
}
