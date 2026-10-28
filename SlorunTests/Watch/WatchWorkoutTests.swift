import Foundation
import Testing
@testable import Slorun

/// Deterministic test-only sensor/workout source. Never compiled into the Watch app.
@MainActor
final class FakeWatchWorkoutBackend: WatchWorkoutBackend {
    enum Failure: Error { case denied }
    var onEvent: ((WatchBackendEvent) -> Void)?
    var onSnapshotRequest: (() -> Void)?
    var available = true
    var grantsWrite = true
    var failsAuthorization = false
    var failsStart = false
    var authorizeCount = 0
    var startIDs: [UUID] = []
    var pauses = 0
    var resumes = 0
    var finishes = 0
    var reconnects = 0
    var seconds: TimeInterval = 0
    var sent: [WatchWorkoutSnapshot] = []
    var recovered: WatchBackendEvent?
    let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    func authorize() async throws -> Bool {
        authorizeCount += 1
        if failsAuthorization { throw Failure.denied }
        return grantsWrite
    }
    func recover() async {
        if let recovered { onEvent?(recovered) }
        onEvent?(.recoveryFinished)
    }
    func start(id: UUID) async throws {
        startIDs.append(id)
        if failsStart { throw Failure.denied }
        onEvent?(.running(epoch))
    }
    func pause() { pauses += 1; onEvent?(.paused) }
    func resume() { resumes += 1; onEvent?(.running(epoch)) }
    func finish() { finishes += 1; onEvent?(.saving) }
    func reconnect() { reconnects += 1 }
    func elapsed(at date: Date) -> TimeInterval { seconds }
    func send(_ snapshot: WatchWorkoutSnapshot) async { sent.append(snapshot) }
}

@MainActor
struct WatchWorkoutTests {
    func ready() async -> (WatchWorkoutModel, FakeWatchWorkoutBackend) {
        let backend = FakeWatchWorkoutBackend()
        let model = WatchWorkoutModel(backend: backend)
        await model.recover()
        await model.configure()
        return (model, backend)
    }
    func active() async -> (WatchWorkoutModel, FakeWatchWorkoutBackend) {
        let (model, backend) = await ready()
        model.beginCountdown()
        for _ in 0..<3 { await model.advanceCountdown() }
        return (model, backend)
    }
    func perform(_ action: WorkoutAction, model: WatchWorkoutModel) throws {
        model.perform(try #require(model.command(action)))
    }
    @Test func launchAndRecoveryNeverPromptOrStart() async {
        let backend = FakeWatchWorkoutBackend()
        let model = WatchWorkoutModel(backend: backend)
        #expect(model.phase == .recovering)
        model.beginCountdown()
        await model.recover()
        #expect(model.phase == .ready)
        #expect(backend.authorizeCount == 0)
        #expect(backend.startIDs.isEmpty)
    }
    @Test func permissionFailureBlocksCountdown() async {
        let backend = FakeWatchWorkoutBackend()
        backend.failsAuthorization = true
        let model = WatchWorkoutModel(backend: backend)
        await model.recover(); await model.configure()
        model.beginCountdown()
        #expect(model.phase == .ready)
        #expect(model.permissionFailed)
        #expect(!model.permissionRequested)
        #expect(backend.startIDs.isEmpty)
    }
    @Test func deniedWorkoutWritesAreNotTreatedAsAuthorization() async {
        let backend = FakeWatchWorkoutBackend()
        backend.grantsWrite = false
        let model = WatchWorkoutModel(backend: backend)
        await model.recover(); await model.configure(); model.beginCountdown()
        #expect(model.phase == .ready)
        #expect(model.permissionFailed)
    }
    @Test func unavailableHealthDoesNotPrompt() async {
        let backend = FakeWatchWorkoutBackend()
        backend.available = false
        let model = WatchWorkoutModel(backend: backend)
        await model.recover(); await model.configure(); model.beginCountdown()
        #expect(!model.available)
        #expect(backend.authorizeCount == 0)
        #expect(model.phase == .ready)
    }
    @Test func countdownCancelNeverCreatesSession() async {
        let (model, backend) = await ready()
        model.beginCountdown(); await model.advanceCountdown()
        #expect(model.countdown == 2)
        model.cancelCountdown()
        await model.advanceCountdown()
        #expect(model.phase == .ready)
        #expect(model.sessionID == nil)
        #expect(backend.startIDs.isEmpty)
    }
    @Test func countdownCreatesOnlyOneStableWatchOwnedSession() async throws {
        let (model, backend) = await ready()
        model.beginCountdown()
        let id = try #require(model.sessionID)
        model.beginCountdown()
        for _ in 0..<5 { await model.advanceCountdown() }
        #expect(model.phase == .active)
        #expect(backend.startIDs == [id])
        #expect(model.startedAt == backend.epoch)
    }
    @Test func startFailureIsExplicitAndDoesNotRetryAutomatically() async {
        let (model, backend) = await ready()
        backend.failsStart = true
        model.beginCountdown()
        for _ in 0..<5 { await model.advanceCountdown() }
        #expect(model.phase == .failed)
        #expect(backend.startIDs.count == 1)
        #expect(model.healthWorkoutID == nil)
    }
    @Test func pauseResumeFinishConfirmationAndCompletion() async throws {
        let (model, backend) = await active()
        model.requestFinish() // Cannot finish while active without pausing.
        #expect(model.phase == .active)
        try perform(.pause, model: model)
        #expect(model.phase == .paused)
        model.requestFinish(); model.cancelFinish()
        #expect(model.phase == .paused)
        try perform(.resume, model: model)
        #expect(model.phase == .active)
        try perform(.pause, model: model)
        model.requestFinish()
        try perform(.finish, model: model)
        #expect(model.phase == .saving)
        #expect(model.healthWorkoutID == nil)
        let saved = UUID()
        backend.seconds = 121.25
        backend.onEvent?(.saved(saved))
        #expect(model.phase == .completed)
        #expect(model.healthWorkoutID == saved)
        #expect(model.elapsed == 121.25)
        #expect(backend.finishes == 1)
    }
    @Test func duplicateAndDelayedCommandsCannotToggleOrFinishTwice() async throws {
        let (model, backend) = await active()
        let pause = try #require(model.command(.pause))
        model.perform(pause); model.perform(pause)
        #expect(backend.pauses == 1)
        try perform(.resume, model: model)
        model.perform(pause) // Delayed pause from an earlier active state.
        #expect(backend.pauses == 1)
        try perform(.pause, model: model)
        model.requestFinish()
        let finish = try #require(model.command(.finish))
        model.perform(finish); model.perform(finish)
        #expect(backend.finishes == 1)
    }
    @Test func wrongOwnerSessionAndRevisionAreRejected() async throws {
        let (model, backend) = await active()
        let id = try #require(model.sessionID)
        let invalid = [
            WorkoutCommand(id: UUID(), sessionID: id, owner: .phone, expectedRevision: model.revision, action: .pause),
            WorkoutCommand(id: UUID(), sessionID: UUID(), owner: .watch, expectedRevision: model.revision, action: .pause),
            WorkoutCommand(id: UUID(), sessionID: id, owner: .watch, expectedRevision: 0, action: .pause)
        ]
        for command in invalid { model.perform(command) }
        #expect(backend.pauses == 0)
        #expect(model.phase == .active)
    }
    @Test func heartRateUnavailableUntilRealUpdateThenBecomesStale() async {
        let (model, backend) = await active()
        let now = backend.epoch
        #expect(model.freshHeartRate(at: now) == nil)
        backend.onEvent?(.heartRate(142, now))
        #expect(model.freshHeartRate(at: now.addingTimeInterval(15)) == 142)
        #expect(model.freshHeartRate(at: now.addingTimeInterval(15.001)) == nil)
        #expect(model.freshHeartRate(at: now.addingTimeInterval(-3)) == nil)
    }
    @Test func invalidAndOutOfOrderHeartRateNeverReplacesLatest() async throws {
        let (model, backend) = await active()
        let now = backend.epoch
        backend.onEvent?(.heartRate(145, now))
        backend.onEvent?(.heartRate(130, now.addingTimeInterval(-1)))
        backend.onEvent?(.heartRate(.nan, now.addingTimeInterval(1)))
        backend.onEvent?(.heartRate(0, now.addingTimeInterval(2)))
        #expect(model.freshHeartRate(at: now) == 145)
        try perform(.pause, model: model)
        #expect(model.freshHeartRate(at: now) == nil)
        backend.onEvent?(.heartRate(150, now.addingTimeInterval(1)))
        try perform(.resume, model: model)
        #expect(model.freshHeartRate(at: now) == nil)
    }
    @Test func elapsedReadsBackendRatherThanAccumulatingUITicks() async {
        let (model, backend) = await active()
        backend.seconds = 38.125
        for _ in 0..<100 { model.refresh(at: backend.epoch) }
        #expect(model.elapsed == 38.125)
        backend.seconds = 120.75
        model.refresh(at: backend.epoch.addingTimeInterval(500))
        #expect(model.elapsed == 120.75)
    }
    @Test func disconnectAndReconnectDoNotAffectWatchAuthority() async throws {
        let (model, backend) = await active()
        let id = model.sessionID
        backend.onEvent?(.connection(true))
        #expect(model.phoneConnected)
        backend.onEvent?(.connection(false))
        #expect(!model.phoneConnected)
        #expect(model.phase == .active)
        model.reconnect()
        #expect(backend.reconnects == 1)
        #expect(backend.startIDs == [id!])
        #expect(model.sessionID == id)
    }
    @Test func recoveryPreservesIdentityRevisionAndDoesNotStartAgain() async {
        let backend = FakeWatchWorkoutBackend()
        let id = UUID()
        backend.recovered = .recovered(id, .paused, backend.epoch, 50)
        let model = WatchWorkoutModel(backend: backend)
        await model.recover(); await model.recover()
        #expect(model.sessionID == id)
        #expect(model.phase == .paused)
        #expect(model.revision > 50)
        #expect(backend.startIDs.isEmpty)
    }
    @Test func recoveredPendingSaveWaitsForConfirmationAndNeverFinishesAgain() async {
        let backend = FakeWatchWorkoutBackend()
        backend.recovered = .recovered(UUID(), .saving, backend.epoch, 100)
        let model = WatchWorkoutModel(backend: backend)
        await model.recover()
        #expect(model.phase == .saving)
        #expect(model.healthWorkoutID == nil)
        #expect(backend.finishes == 0)
        #expect(backend.startIDs.isEmpty)
        let saved = UUID()
        backend.onEvent?(.saved(saved))
        backend.onEvent?(.saved(UUID())) // Repeated completion must not replace the receipt.
        #expect(model.phase == .completed)
        #expect(model.healthWorkoutID == saved)
        #expect(backend.finishes == 0)
    }
    @Test func permissionReviewFailureClearsEarlierWriteReadiness() async {
        let (model, backend) = await ready()
        #expect(model.permissionRequested)
        backend.failsAuthorization = true
        await model.configure()
        #expect(!model.permissionRequested)
        model.beginCountdown()
        #expect(model.phase == .ready)
    }
    @Test func saveFailureCannotMasqueradeAsSavedOrRepeatFinish() async throws {
        let (model, backend) = await active()
        try perform(.pause, model: model); model.requestFinish(); try perform(.finish, model: model)
        backend.onEvent?(.failed)
        #expect(model.phase == .failed)
        #expect(model.healthWorkoutID == nil)
        try perform(.finish, model: model)
        #expect(backend.finishes == 1)
    }
    @Test func watchCompletionHasNoPathIntoPhoneSaveOrExport() async throws {
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true))
        let (model, backend) = await active()
        try perform(.pause, model: model); model.requestFinish(); try perform(.finish, model: model)
        backend.onEvent?(.saved(UUID()))
        #expect(model.phase == .completed)
        #expect(store.history.isEmpty)
        #expect(store.health.exporting.isEmpty)
    }
}

@MainActor
final class PhoneAdmission { var allowed = false }

@MainActor
struct WorkoutMirrorTests {
    let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    func snapshot(id: UUID = UUID(), revision: UInt64 = 1, phase: WatchWorkoutPhase = .active) -> WatchWorkoutSnapshot {
        WatchWorkoutSnapshot(sessionID: id, revision: revision, phase: phase, generatedAt: epoch,
                             elapsed: 120.5, heartRate: 140, heartRateDate: epoch)
    }
    @Test func repeatedMirroringCallbackKeepsIdentityAndLatestState() {
        var state = WorkoutMirrorState()
        let token = UUID(), run = snapshot()
        state.attach(token); state.receive(run, connection: token)
        state.attach(token)
        #expect(state.snapshot == run)
        #expect(!state.awaitingIdentity)
        #expect(state.blocksPhoneStart)
    }
    @Test func duplicateDelayedAndWrongSessionPacketsAreIgnored() {
        var state = WorkoutMirrorState()
        let token = UUID(), id = UUID()
        state.attach(token)
        state.receive(snapshot(id: id, revision: 4, phase: .paused), connection: token)
        state.receive(snapshot(id: id, revision: 3), connection: token)
        state.receive(snapshot(id: id, revision: 4), connection: token)
        state.receive(snapshot(revision: 99), connection: token)
        #expect(state.snapshot?.phase == .paused)
        #expect(state.snapshot?.revision == 4)
    }
    @Test func reconnectRejectsOldConnectionAndAcceptsNewAuthoritativeRevision() {
        var state = WorkoutMirrorState()
        let first = UUID(), second = UUID(), id = UUID()
        state.attach(first); state.receive(snapshot(id: id), connection: first)
        state.disconnect(first)
        #expect(state.disconnected)
        #expect(state.blocksPhoneStart)
        state.attach(second)
        #expect(state.awaitingIdentity)
        state.receive(snapshot(id: id, revision: 2), connection: first)
        state.disconnect(first)
        #expect(state.connection == second)
        state.receive(snapshot(id: id, revision: 3), connection: second)
        #expect(state.snapshot?.revision == 3)
        #expect(!state.disconnected)
    }
    @Test func disconnectBeforeHandshakeRequiresExplicitAcknowledgment() {
        var state = WorkoutMirrorState()
        let token = UUID()
        state.attach(token); state.disconnect(token)
        #expect(state.blocksPhoneStart)
        state.acknowledgeDisconnectedWorkout()
        #expect(!state.blocksPhoneStart)
    }
    @Test func activeConnectionCannotBeClearedByAcknowledgment() {
        var state = WorkoutMirrorState()
        state.attach(UUID())
        state.acknowledgeDisconnectedWorkout()
        #expect(state.blocksPhoneStart)
    }
    @Test func completedReceiptRequiresHealthUUIDAndDoesNotRegress() {
        var state = WorkoutMirrorState()
        let token = UUID(), id = UUID()
        state.attach(token)
        var complete = snapshot(id: id, revision: 4, phase: .completed)
        state.receive(complete, connection: token)
        #expect(state.snapshot == nil)
        complete.healthWorkoutID = UUID()
        state.receive(complete, connection: token)
        #expect(!state.blocksPhoneStart)
        state.receive(snapshot(id: id, revision: 5), connection: token)
        #expect(state.snapshot?.phase == .completed)
    }
    @Test func wireRoundTripVersionSizeAndOwnerValidation() throws {
        let run = snapshot()
        let encoded = try WorkoutWireMessage.snapshot(run).encoded()
        if case .snapshot(let decoded) = try WorkoutWireMessage.decode(encoded) { #expect(decoded == run) }
        else { Issue.record("Expected snapshot") }
        var invalid = run
        invalid.owner = .phone
        #expect(throws: (any Error).self) { try WorkoutWireMessage.decode(WorkoutWireMessage.snapshot(invalid).encoded()) }
        invalid = run; invalid.protocolVersion = 2
        #expect(throws: (any Error).self) { try WorkoutWireMessage.decode(WorkoutWireMessage.snapshot(invalid).encoded()) }
        #expect(throws: (any Error).self) { try WorkoutWireMessage.decode(Data(repeating: 0, count: 16_385)) }
    }
    @Test func phoneHeartRateExpiresIndependentlyOfConnection() {
        let run = snapshot()
        #expect(run.freshHeartRate(at: epoch) == 140)
        #expect(run.freshHeartRate(at: epoch.addingTimeInterval(16)) == nil)
    }
    @Test func phoneAdmissionGuardChecksCountdownAndFinalGo() {
        let location = TestLocationSource()
        let admission = PhoneAdmission()
        let now = RunInstant(date: epoch, seconds: 0)
        let model = RunSessionModel(location: location, canStart: { admission.allowed }, clock: { now })
        model.enableLocation()
        location.send(LocationSample(latitude: 37, longitude: -122, timestamp: epoch))
        model.start()
        #expect(model.state == .preparing)
        admission.allowed = true; model.start()
        #expect(model.state == .countdown)
        admission.allowed = false
        for _ in 0..<4 { model.advanceCountdown() }
        #expect(model.state == .preparing)
        #expect(model.tracker.state == .preparing)
    }
}
