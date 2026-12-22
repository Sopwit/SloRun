import Foundation
import HealthKit
import WatchKit

/// App-owned session service; the SwiftUI hierarchy never owns HealthKit resources.
@MainActor
final class WatchWorkoutService: NSObject, WatchWorkoutBackend {
    var onEvent: ((WatchBackendEvent) -> Void)?
    var onSnapshotRequest: (() -> Void)?
    private let health = HKHealthStore()
    private let heartType = HKQuantityType(.heartRate)
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var id: UUID?
    private var finishing = false
    private var receipt: WatchWorkoutSnapshot?
    private let defaults: UserDefaults
    private var generation = UUID()
    private var sendInProgress = false
    private var queuedSnapshot: WatchWorkoutSnapshot?
    private var mirroring = false
    private var startingMirroring = false
    private var initialized = false
    private var finalDuration: TimeInterval?
    private var lastPersistedAt: Date = .distantPast
    private(set) var hasUnidentifiedSession = false
    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "watchWorkoutReceipt") {
            receipt = try? JSONDecoder().decode(WatchWorkoutSnapshot.self, from: data)
        }
        super.init()
    }
    func authorize() async throws -> Bool {
        guard available else { return false }
        try await health.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [heartType])
        // Read HR authorization is intentionally opaque. Empty readings remain unavailable.
        return health.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }
    func recover() async {
        guard session == nil else { return }
        guard available else { onEvent?(.recoveryFinished); return }
        do {
            let recovered = try await health.recoverActiveWorkoutSession()
            if let recovered {
                let live = recovered.associatedWorkoutBuilder()
                // An existing primary must never be replaced by a newly-created recording.
                guard let recoveredID = (live.metadata["SlorunSessionID"] as? String).flatMap(UUID.init(uuidString:)) ?? receipt?.sessionID else {
                    session = recovered; builder = live
                    recovered.delegate = self
                    hasUnidentifiedSession = true
                    onEvent?(.failed)
                    return
                }
                id = recoveredID
                initialized = true
                attach(recovered, builder: live)
                let phase: WatchWorkoutPhase
                switch recovered.state {
                case .running: phase = .active
                case .paused: phase = .paused
                default: phase = .saving
                }
                onEvent?(.recovered(recoveredID, phase, recovered.startDate, receipt?.revision ?? 0))
                if recovered.state == .stopped || recovered.state == .ended {
                    // A finish may already have crossed the commit boundary. Reconcile only.
                    finishing = true
                    if receipt != nil { await reconcileReceipt() } else { onEvent?(.failed) }
                    recovered.end()
                } else {
                    Task { await self.startMirroring(recovered) }
                }
            } else { await reconcileReceipt() }
        } catch {
            // Recovery uncertainty must block an automatic fresh recording.
            onEvent?(.failed)
        }
    }
    private func reconcileReceipt() async {
        guard let receipt, receipt.isValid else { onEvent?(.recoveryFinished); return }
        id = receipt.sessionID
        onEvent?(.recovered(receipt.sessionID, .saving, receipt.startedAt, receipt.revision))
        if let saved = receipt.healthWorkoutID { finalDuration = receipt.elapsed; onEvent?(.saved(saved)); return }
        do {
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(withMetadataKey: "SlorunSessionID", allowedValues: [receipt.sessionID.uuidString]),
                HKQuery.predicateForObjects(from: HKSource.default())
            ])
            let saved: HKWorkout? = try await withCheckedThrowingContinuation { continuation in
                health.execute(HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate,
                    limit: 1, sortDescriptors: nil) { _, samples, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: samples?.first as? HKWorkout) }
                })
            }
            if let saved { finalDuration = saved.duration; onEvent?(.saved(saved.uuid)) }
            else { onEvent?(.failed) }
        } catch { onEvent?(.failed) }
        // Never call finishWorkout again after a process restart with an uncertain result.
    }
    func start(id: UUID) async throws {
        if let previous = session, previous.state == .stopped, finishing, finalDuration != nil {
            previous.end() // The previous Health workout is already committed; never reuse its builder.
            session = nil
        }
        guard session == nil || session?.state == .ended else { throw ServiceError.alreadyRunning }
        guard health.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
            throw ServiceError.permission
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        // GPS/indoor-vs-outdoor parity is deferred. Do not claim outdoor coordinates.
        configuration.locationType = .unknown
        let primary = try HKWorkoutSession(healthStore: health, configuration: configuration)
        let live = primary.associatedWorkoutBuilder()
        let source = HKLiveWorkoutDataSource(healthStore: health, workoutConfiguration: configuration)
        for type in source.typesToCollect where type != heartType { source.disableCollection(for: type) }
        source.enableCollection(for: heartType, predicate: nil)
        live.dataSource = source
        live.shouldCollectWorkoutEvents = true
        self.id = id
        generation = UUID()
        queuedSnapshot = nil; sendInProgress = false; startingMirroring = false; mirroring = false
        onEvent?(.connection(false))
        finishing = false
        initialized = false
        finalDuration = nil
        attach(primary, builder: live)
        let date = Date()
        // Durable identity before activity starts, including the pre-metadata crash boundary.
        persist(WatchWorkoutSnapshot(sessionID: id, revision: 1, phase: .starting,
            generatedAt: date, startedAt: date, elapsed: 0))
        primary.startActivity(with: date)
        do {
            try await live.beginCollection(at: date)
            try await live.addMetadata(["SlorunSessionID": id.uuidString,
                HKMetadataKeySyncIdentifier: "slorun.watch.\(id.uuidString)", HKMetadataKeySyncVersion: 1])
            initialized = true
            WKInterfaceDevice.current().play(.start)
            onEvent?(.running(primary.startDate ?? date))
            Task { await self.startMirroring(primary) }
        } catch {
            primary.end()
            live.discardWorkout()
            finishing = true
            throw error
        }
    }
    private func attach(_ session: HKWorkoutSession, builder: HKLiveWorkoutBuilder) {
        self.session = session; self.builder = builder
        session.delegate = self; builder.delegate = self
    }
    private func startMirroring(_ primary: HKWorkoutSession) async {
        guard session === primary, !startingMirroring, primary.state != .ended else { return }
        let activeGeneration = generation
        startingMirroring = true
        defer { if generation == activeGeneration { startingMirroring = false } }
        do {
            try await primary.startMirroringToCompanionDevice()
            guard session === primary else { return }
            mirroring = true
            onSnapshotRequest?()
        } catch {
            guard session === primary, generation == activeGeneration else { return }
            mirroring = false; onEvent?(.connection(false))
        } // Watch recording remains authoritative and continues offline.
    }
    func reconnect() {
        guard let session else { return }
        Task { await startMirroring(session) }
    }
    func clearUnidentifiedSession() {
        guard hasUnidentifiedSession, let session else { return }
        session.end()
        self.session = nil
        builder = nil
        hasUnidentifiedSession = false
        finishing = false
    }
    func pause() {
        if session?.state == .running { session?.pause() }
        else if session?.state == .paused { onEvent?(.paused) }
    }
    func resume() {
        if session?.state == .paused { session?.resume() }
        else if let session, session.state == .running { onEvent?(.running(session.startDate ?? Date())) }
    }
    func finish() {
        guard !finishing, session?.state == .paused || session?.state == .running else { return }
        session?.stopActivity(with: Date())
    }
    func elapsed(at date: Date) -> TimeInterval {
        if let finalDuration { return finalDuration }
        guard let builder else { return receipt?.elapsed ?? 0 }
        return builder.elapsedTime(at: date)
    }
    func send(_ snapshot: WatchWorkoutSnapshot) async {
        guard snapshot.isValid, snapshot.sessionID == id else { return }
        if let receipt, receipt.sessionID == snapshot.sessionID {
            guard snapshot.revision > receipt.revision else { return }
            if receipt.phase == .completed && snapshot.phase != .completed { return }
        }
        // Only write to UserDefaults on meaningful state changes or every 30s; HR values are redacted anyway.
        let stateChanged = receipt == nil
            || receipt?.sessionID != snapshot.sessionID
            || receipt?.phase != snapshot.phase
            || receipt?.startedAt != snapshot.startedAt
            || receipt?.healthWorkoutID != snapshot.healthWorkoutID
        if stateChanged || snapshot.generatedAt.timeIntervalSince(lastPersistedAt) >= 30 {
            persist(snapshot)
            lastPersistedAt = snapshot.generatedAt
        }
        guard mirroring, let session, session.state != .ended else { return }
        // Coalesce callbacks while transport awaits; one tiny snapshot instead of an unbounded queue.
        queuedSnapshot = snapshot
        guard !sendInProgress else { return }
        let activeGeneration = generation
        sendInProgress = true
        defer { if generation == activeGeneration { sendInProgress = false } }
        while let next = queuedSnapshot {
            guard generation == activeGeneration, self.session === session, next.sessionID == id else { break }
            queuedSnapshot = nil
            do { try await session.sendToRemoteWorkoutSession(data: WorkoutWireMessage.snapshot(next).encoded()) }
            catch {
                if generation == activeGeneration { mirroring = false; onEvent?(.connection(false)) }
                break
            } // Transport success is not an acknowledgment of presentation/history save.
        }
    }
    private func persist(_ snapshot: WatchWorkoutSnapshot) {
        // Recovery needs identity, revision and outcome, not a cached heart-rate history.
        var redacted = snapshot
        redacted.heartRate = nil; redacted.heartRateDate = nil
        receipt = redacted
        if let data = try? JSONEncoder().encode(redacted) { defaults.set(data, forKey: "watchWorkoutReceipt") }
    }
    private func complete(_ primary: HKWorkoutSession, at date: Date) async {
        guard session === primary, !finishing, let builder else { return }
        finishing = true
        onEvent?(.saving)
        if var saving = receipt {
            saving.phase = .saving; saving.revision += 1; saving.generatedAt = Date()
            saving.elapsed = builder.elapsedTime(at: date)
            persist(saving)
        }
        do {
            try await builder.endCollection(at: date)
            guard let workout = try await builder.finishWorkout() else { throw ServiceError.save }
            finalDuration = workout.duration
            onEvent?(.saved(workout.uuid))
            // Send receipt before ending mirroring; delivery is still best effort.
            if let receipt, let id {
                var completed = receipt
                completed.phase = .completed; completed.healthWorkoutID = workout.uuid
                completed.revision += 1; completed.generatedAt = Date()
                completed.elapsed = workout.duration
                if completed.sessionID == id { await send(completed) }
            }
            WKInterfaceDevice.current().play(.success)
        } catch {
            onEvent?(.failed)
            WKInterfaceDevice.current().play(.failure)
        }
        primary.end()
        if session === primary { mirroring = false }
    }
    private enum ServiceError: Error { case permission, alreadyRunning, save }
}

extension WatchWorkoutService: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                   from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            switch toState {
            case .running:
                guard self.initialized else { return }
                self.onEvent?(.running(workoutSession.startDate ?? date))
                if fromState == .paused { WKInterfaceDevice.current().play(.start) }
            case .paused: self.onEvent?(.paused); WKInterfaceDevice.current().play(.stop)
            case .stopped, .ended: await self.complete(workoutSession, at: date)
            default: break
            }
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            self.finishing = true
            self.onEvent?(.failed)
            workoutSession.end()
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            for item in data {
                if case .requestSnapshot = try? WorkoutWireMessage.decode(item) {
                    self.mirroring = true
                    self.onEvent?(.connection(true))
                    self.onSnapshotRequest?()
                }
            }
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: (any Error)?) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession else { return }
            self.mirroring = false
            self.onEvent?(.connection(false))
        }
    }
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
        Task { @MainActor [weak self] in
            guard let self, self.builder === workoutBuilder else { return }
            self.onSnapshotRequest?()
        }
    }
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        Task { @MainActor [weak self] in
            guard let self, self.builder === workoutBuilder, collectedTypes.contains(self.heartType),
                  let stats = workoutBuilder.statistics(for: self.heartType),
                  let quantity = stats.mostRecentQuantity(), let interval = stats.mostRecentQuantityDateInterval() else { return }
            self.onEvent?(.heartRate(quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), interval.end))
        }
    }
}
