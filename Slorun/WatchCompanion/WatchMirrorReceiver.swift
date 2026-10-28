import Foundation
import HealthKit
import Observation

/// Registers during App initialization, before SwiftData startup. Never saves/imports a workout.
@MainActor @Observable
final class WatchMirrorReceiver: NSObject {
    static let shared = WatchMirrorReceiver()
    private(set) var state = WorkoutMirrorState()
    @ObservationIgnored private var health: HKHealthStore?
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var token: UUID?
    @ObservationIgnored private var registered = false

    func register() {
        guard !registered else { return }
        registered = true
        let health = HKHealthStore()
        self.health = health
        health.workoutSessionMirroringStartHandler = { [weak self] mirrored in
            Task { @MainActor in self?.attach(mirrored) }
        }
    }
    private func attach(_ mirrored: HKWorkoutSession) {
        guard mirrored.type == .mirrored, session !== mirrored else { return }
        if let oldDate = session?.startDate, let newDate = mirrored.startDate, newDate < oldDate { return }
        session?.delegate = nil
        session = mirrored
        let token = UUID()
        self.token = token
        state.attach(token)
        mirrored.delegate = self
        requestLatest()
    }
    func requestLatest() {
        guard let session, token != nil else { return }
        Task {
            // Read-only, idempotent handshake; send failure does not start another workout.
            try? await session.sendToRemoteWorkoutSession(data: WorkoutWireMessage.requestSnapshot(UUID()).encoded())
        }
    }
    func acknowledgeDisconnectedWorkout() { state.acknowledgeDisconnectedWorkout() }
}

extension WatchMirrorReceiver: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                   from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession, let token = self.token else { return }
            self.state.nativeChange(at: date, connection: token)
            if toState == .ended { self.disconnect(workoutSession) }
            else { self.requestLatest() }
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        Task { @MainActor [weak self] in self?.disconnect(workoutSession) }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: (any Error)?) {
        Task { @MainActor [weak self] in self?.disconnect(workoutSession) }
    }
    private func disconnect(_ workoutSession: HKWorkoutSession) {
        guard session === workoutSession, let token else { return }
        state.disconnect(token)
        workoutSession.delegate = nil
        session = nil
        self.token = nil
        // HealthKit reconnects by invoking the start handler with a NEW valid mirrored session.
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor [weak self] in
            guard let self, self.session === workoutSession, let token = self.token else { return }
            for item in data {
                if case .snapshot(let snapshot) = try? WorkoutWireMessage.decode(item) {
                    self.state.receive(snapshot, connection: token)
                }
            }
        }
    }
}
