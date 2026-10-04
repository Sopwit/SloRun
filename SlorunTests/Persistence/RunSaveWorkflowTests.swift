import Foundation
import Testing
@testable import Slorun

@MainActor
final class RetryRunSaver: RunSaving {
    enum Failure: Error { case diskUnavailable }
    let store: RunStore
    var fails = true
    var attemptedIDs: [UUID] = []
    init(store: RunStore) { self.store = store }
    func save(_ snapshot: RunSessionSnapshot, id: UUID) throws -> UUID {
        attemptedIDs.append(id)
        if fails { throw Failure.diskUnavailable }
        return try store.save(snapshot, id: id)
    }
}

@MainActor
struct RunSaveWorkflowTests {
    @Test func failedSaveKeepsCompletedRunAndRetryUsesTheSameIdentifier() throws {
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true))
        let saver = RetryRunSaver(store: store)
        let location = TestLocationSource()
        let epoch = Date(timeIntervalSince1970: 1_800_000_000)
        var now = RunInstant(date: epoch, seconds: 0)
        let model = RunSessionModel(location: location, store: saver, clock: { now })
        model.enableLocation()
        location.send(LocationSample(latitude: 37, longitude: -122, timestamp: epoch))
        model.start()
        for _ in 0..<4 { model.advanceCountdown() }
        now = RunInstant(date: epoch.addingTimeInterval(1), seconds: 1)
        location.send(LocationSample(latitude: 37, longitude: -122, timestamp: now.date))
        now = RunInstant(date: epoch.addingTimeInterval(10), seconds: 10)
        model.pause(); model.requestFinish(); model.finish()
        #expect(model.state == .completed)
        #expect(!location.updating)
        #expect(model.lastCompletedSnapshot?.recordedRun?.route.count == 1)
        #expect(model.lastCompletedSnapshot?.storedID == nil)
        #expect(store.history.isEmpty)
        if case .failed = model.saveState {} else { Issue.record("Save failure must be explicit") }
        model.reset()
        #expect(model.state == .completed)
        saver.fails = false
        model.retrySave()
        #expect(saver.attemptedIDs.count == 2)
        #expect(saver.attemptedIDs[0] == saver.attemptedIDs[1])
        let id = try #require(model.lastCompletedSnapshot?.storedID)
        #expect(try store.load(id).recordedRun?.route.count == 1)
        if case .saved(let savedID) = model.saveState { #expect(savedID == id) }
        else { Issue.record("Successful retry must acknowledge the persisted run") }
        model.retrySave()
        #expect(store.history.count == 1)
        #expect(saver.attemptedIDs.count == 2)
        model.reset()
        #expect(model.state == .preparing)
    }
}
