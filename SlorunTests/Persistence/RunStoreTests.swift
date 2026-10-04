import Foundation
import SwiftData
import Testing
@testable import Slorun

@MainActor
struct RunStoreTests {
    let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    func container() throws -> ModelContainer { try RunStore.makeContainer(inMemory: true) }
    func run(at date: Date? = nil, meters: Double = 2_150, elevation: Double? = 12.5, points: Int = 8) -> RecordedRun {
        let start = date ?? epoch
        let activeSeconds = max(700.125, Double(points) + 10.125)
        return RecordedRun(startedAt: start, endedAt: start.addingTimeInterval(activeSeconds + 30.125),
            metrics: RunMetrics(distanceMeters: meters, activeSeconds: activeSeconds,
                                currentPaceSecondsPerKilometer: nil, elevationGainMeters: elevation, elevationIsComplete: false),
            route: (0..<points).map { index in
                RunTrackPoint(sample: LocationSample(latitude: 37 + Double(index) / 100_000, longitude: -122,
                                                       altitude: Double(index), horizontalAccuracy: 6, verticalAccuracy: 3,
                                                       speed: 2, course: 30, timestamp: start.addingTimeInterval(Double(index) + 0.125)),
                              activeSeconds: Double(index), segment: index < points / 2 ? 1 : 5)
            },
            splits: [RunSplit(number: 1, distanceMeters: 1000, durationSeconds: 321.25),
                     RunSplit(number: 2, distanceMeters: 1000, durationSeconds: 330.75)])
    }

    @Test func saveLoadPreservesOriginalMetricsDatesSplitsAndSegmentedRoute() throws {
        let container = try container()
        let store = RunStore(container: container)
        let original = run()
        let id = UUID()
        let saved = try store.save(RunSessionSnapshot(recorded: original), id: id)
        #expect(saved == id)
        #expect(store.history.count == 1)
        #expect(store.history[0].snapshot.recordedRun?.route.isEmpty == true)
        #expect(store.history[0].snapshot.recordedRun?.splits.isEmpty == true)
        // A fresh context/store proves the load does not depend on the active tracker or snapshot.
        let reload = RunStore(container: container)
        let snapshot = try reload.load(id)
        let restored = try #require(snapshot.recordedRun)
        #expect(snapshot.storedID == id)
        #expect(!snapshot.isSample)
        #expect(restored.startedAt == original.startedAt)
        #expect(restored.endedAt == original.endedAt)
        #expect(restored.metrics.distanceMeters == original.metrics.distanceMeters)
        #expect(restored.metrics.activeSeconds == original.metrics.activeSeconds)
        #expect(restored.metrics.elevationGainMeters == 12.5)
        #expect(!restored.metrics.elevationIsComplete)
        #expect(restored.metrics.averagePaceSecondsPerKilometer == original.metrics.averagePaceSecondsPerKilometer)
        #expect(restored.splits == original.splits)
        #expect(restored.route == original.route)
        #expect(RunRouteGeometry(points: restored.route).segments.map(\.sourceID) == [1, 5])
        #expect(snapshot.splits.map(\.id) == [1, 2])
    }

    @Test func newestFirstStableIdentifiersAndIdempotentSave() throws {
        let store = RunStore(container: try container())
        let old = UUID(), new = UUID(), middle = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: run(at: epoch.addingTimeInterval(-200))), id: old)
        let latest = RunSessionSnapshot(recorded: run(at: epoch))
        _ = try store.save(latest, id: new)
        _ = try store.save(RunSessionSnapshot(recorded: run(at: epoch.addingTimeInterval(-100))), id: middle)
        _ = try store.save(latest, id: new)
        #expect(store.history.map(\.id) == [new, middle, old])
        #expect(try store.load(new).storedID == new)
    }

    @Test func missingElevationAndEmptyRouteRemainUnavailable() throws {
        let store = RunStore(container: try container())
        let id = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: run(elevation: nil, points: 0)), id: id)
        let snapshot = try store.load(id)
        #expect(snapshot.elevationGainMeters == nil)
        #expect(snapshot.recordedRun?.route.isEmpty == true)
        #expect(snapshot.routeIssue == nil)
        #expect(RunStatistics.period(.week, history: [], now: epoch).totalDistance == 0)
    }

    @Test func deleteCascadesContentAndPersistsAcrossContexts() throws {
        let container = try container()
        let store = RunStore(container: container)
        let id = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: run()), id: id)
        let inspection = ModelContext(container)
        #expect(try inspection.fetchCount(FetchDescriptor<StoredRunContent>()) == 1)
        try store.delete(id)
        let reloaded = RunStore(container: container)
        #expect(reloaded.history.isEmpty)
        let fresh = ModelContext(container)
        #expect(try fresh.fetchCount(FetchDescriptor<StoredRun>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<StoredRunContent>()) == 0)
        #expect(throws: RunStore.StoreError.self) { try reloaded.load(id) }
    }

    @Test func corruptRouteDoesNotLoseSummaryOrValidSplits() throws {
        let container = try container()
        let store = RunStore(container: container)
        let id = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: run()), id: id)
        let edit = ModelContext(container)
        let row = try #require(edit.fetch(FetchDescriptor<StoredRun>()).first)
        row.content?.routeData = Data("corrupted route".utf8)
        try edit.save()
        let reloaded = RunStore(container: container)
        #expect(reloaded.history.count == 1)
        let snapshot = try reloaded.load(id)
        #expect(snapshot.distanceKilometers == 2.15)
        #expect(snapshot.elapsedSeconds == 700)
        #expect(snapshot.splits.count == 2)
        #expect(snapshot.recordedRun?.route.isEmpty == true)
        #expect(snapshot.routeIssue != nil)
        #expect(snapshot.splitIssue == nil)
    }

    @Test func corruptSplitsOrMissingContentDoNotCrashHistory() throws {
        let container = try container()
        let store = RunStore(container: container)
        let id = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: run()), id: id)
        let edit = ModelContext(container)
        let row = try #require(edit.fetch(FetchDescriptor<StoredRun>()).first)
        row.content?.splitData = Data([0, 1, 2])
        try edit.save()
        var snapshot = try RunStore(container: container).load(id)
        #expect(snapshot.splitIssue != nil)
        #expect(snapshot.recordedRun?.route.count == 8)
        if let content = row.content { edit.delete(content) }
        row.content = nil
        try edit.save()
        snapshot = try RunStore(container: container).load(id)
        #expect(snapshot.routeIssue != nil)
        #expect(snapshot.splitIssue != nil)
        #expect(snapshot.distanceKilometers == 2.15)
    }

    @Test func malformedCoordinatesAndUnsupportedPayloadVersionAreRejected() throws {
        let bad = RunTrackPoint(sample: LocationSample(latitude: .nan, longitude: 0, timestamp: epoch), activeSeconds: 0, segment: 1)
        #expect(throws: RunPayloadCodec.InvalidData.self) { try RunPayloadCodec.encodeRoute([bad]) }
        let encoder = PropertyListEncoder()
        let future = try encoder.encode(RunPayloadCodec.Route(version: 2, points: []))
        #expect(throws: RunPayloadCodec.InvalidData.self) { try RunPayloadCodec.decodeRoute(future) }
        let duplicateSplits = [RunSplit(number: 1, distanceMeters: 1000, durationSeconds: 300),
                               RunSplit(number: 1, distanceMeters: 1000, durationSeconds: 300)]
        #expect(throws: RunPayloadCodec.InvalidData.self) { try RunPayloadCodec.encodeSplits(duplicateSplits) }
    }

    @Test func samplesInvalidSummariesAndCorruptSummariesAreNotUserHistory() throws {
        let container = try container()
        let store = RunStore(container: container)
        #expect(throws: RunStore.StoreError.self) { try store.save(RunDemoData.sample, id: UUID()) }
        #expect(throws: RunStore.StoreError.self) { try store.save(RunSessionSnapshot(recorded: run(meters: .nan)), id: UUID()) }
        #expect(store.history.isEmpty)
        let id = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: run()), id: id)
        let edit = ModelContext(container)
        let row = try #require(edit.fetch(FetchDescriptor<StoredRun>()).first)
        row.activeSeconds = -1
        try edit.save()
        let reload = RunStore(container: container)
        #expect(reload.history.isEmpty)
        #expect(reload.invalidSummaryCount == 1)
        #expect(throws: RunStore.StoreError.self) { try reload.load(id) }
    }

    @Test func tenThousandPointPayloadAndStoreRoundTripAreLossless() throws {
        let original = run(points: 10_000)
        let data = try RunPayloadCodec.encodeRoute(original.route)
        #expect(try RunPayloadCodec.decodeRoute(data) == original.route)
        let container = try container()
        let store = RunStore(container: container)
        let id = UUID()
        _ = try store.save(RunSessionSnapshot(recorded: original), id: id)
        let decoded = try RunStore(container: container).load(id)
        #expect(decoded.recordedRun?.route == original.route)
        #expect(decoded.recordedRun?.splits == original.splits)
        #expect(RunRouteGeometry(points: decoded.recordedRun!.route).segments.count == 2)
    }

    @Test func hundredsOfSummariesDoNotRequireDecodableRoutePayloads() throws {
        let container = try container()
        let edit = ModelContext(container)
        edit.autosaveEnabled = false
        for index in 0..<200 {
            let content = StoredRunContent(routeData: Data([255]), splitData: Data([255]))
            edit.insert(StoredRun(id: UUID(), run: run(at: epoch.addingTimeInterval(Double(index)), points: 0), content: content))
        }
        try edit.save()
        let store = RunStore(container: container)
        #expect(store.history.count == 200)
        #expect(store.historyError == nil)
        #expect(store.history.allSatisfy { $0.snapshot.recordedRun?.route.isEmpty == true })
        #expect(RunStatistics.longestRun(store.history) == 2.15)
        #expect(RunStatistics.fastestKilometer(store.history) == 321.25)
    }

    @Test func unavailableAltitudeRetainsUnavailableMeaning() throws {
        let point = RunTrackPoint(sample: LocationSample(latitude: 37, longitude: -122, altitude: .nan,
                                                         verticalAccuracy: .nan, speed: .nan, course: .nan, timestamp: epoch),
                                  activeSeconds: 0, segment: 1)
        let decoded = try RunPayloadCodec.decodeRoute(RunPayloadCodec.encodeRoute([point]))
        #expect(decoded[0].sample.altitude.isNaN)
        #expect(decoded[0].sample.verticalAccuracy == -1)
        #expect(decoded[0].sample.latitude == 37)
    }
}
