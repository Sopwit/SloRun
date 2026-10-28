import Foundation

nonisolated enum WorkoutOwner: String, Codable, Sendable { case phone, watch }
nonisolated enum WatchWorkoutPhase: String, Codable, Sendable {
    case recovering, ready, requestingPermission, countdown, starting, active, paused, finishConfirmation, saving, completed, failed
    var isInFlight: Bool {
        [.countdown, .starting, .active, .paused, .finishConfirmation, .saving].contains(self)
    }
}

/// Transport receipt only. It is never a RunSessionSnapshot or input to RunStore/Phase 5 export.
nonisolated struct WatchWorkoutSnapshot: Codable, Equatable, Sendable {
    var protocolVersion = 1
    let sessionID: UUID
    var owner: WorkoutOwner = .watch
    var revision: UInt64
    var phase: WatchWorkoutPhase
    var generatedAt: Date
    var startedAt: Date?
    var elapsed: TimeInterval
    var heartRate: Double?
    var heartRateDate: Date?
    var healthWorkoutID: UUID?
    // This phase deliberately has no Watch GPS, distance/pace source or history ingestion.
    var isValid: Bool {
        protocolVersion == 1 && owner == .watch && revision > 0
            && generatedAt.timeIntervalSinceReferenceDate.isFinite
            && elapsed.isFinite && elapsed >= 0
            && (heartRate.map { $0.isFinite && $0 > 0 && $0 < Double(Int.max / 2) } ?? true)
            && (heartRate == nil || heartRateDate != nil)
            && (heartRateDate?.timeIntervalSinceReferenceDate.isFinite ?? true)
            && (startedAt?.timeIntervalSinceReferenceDate.isFinite ?? true)
            && (phase != .completed || healthWorkoutID != nil)
    }
    func freshHeartRate(at now: Date) -> Double? {
        guard phase == .active, let date = heartRateDate,
              (-2...15).contains(now.timeIntervalSince(date)) else { return nil }
        return heartRate
    }
}

nonisolated enum WorkoutWireMessage: Codable, Sendable {
    case snapshot(WatchWorkoutSnapshot)
    // Read-only handshake. No remote start/finish or implicit recording command exists.
    case requestSnapshot(UUID)

    func encoded() throws -> Data { try JSONEncoder().encode(self) }
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 16_384 else { throw WireError.oversized }
        let value = try JSONDecoder().decode(Self.self, from: data)
        if case .snapshot(let snapshot) = value, !snapshot.isValid { throw WireError.invalid }
        return value
    }
    private enum WireError: Error { case oversized, invalid }
}

nonisolated enum WorkoutAction: String, Sendable { case pause, resume, finish }
nonisolated struct WorkoutCommand: Sendable {
    let id: UUID
    let sessionID: UUID
    let owner: WorkoutOwner
    let expectedRevision: UInt64
    let action: WorkoutAction
}

/// Commands express an action, never a toggle; a delayed command cannot affect a newer state/run.
nonisolated struct WorkoutCommandGuard {
    private var handled: Set<UUID> = []
    mutating func accepts(_ command: WorkoutCommand, sessionID: UUID?, revision: UInt64,
                          phase: WatchWorkoutPhase) -> Bool {
        guard command.owner == .watch, command.sessionID == sessionID,
              command.expectedRevision == revision, !handled.contains(command.id) else { return false }
        let allowed: Bool
        switch command.action {
        case .pause: allowed = phase == .active
        case .resume: allowed = phase == .paused
        case .finish: allowed = phase == .finishConfirmation
        }
        guard allowed else { return false }
        handled.insert(command.id)
        return true
    }
}

/// Each new native mirrored session gets a new connection token; old callbacks cannot mutate it.
nonisolated struct WorkoutMirrorState {
    private(set) var connection: UUID?
    private(set) var snapshot: WatchWorkoutSnapshot?
    private(set) var disconnected = false
    private(set) var awaitingIdentity = false
    private var lastNativeChange: Date?

    mutating func attach(_ token: UUID) {
        guard connection != token else { return }
        connection = token
        disconnected = false
        awaitingIdentity = true
        lastNativeChange = nil
    }
    mutating func receive(_ value: WatchWorkoutSnapshot, connection token: UUID) {
        guard connection == token, value.isValid else { return }
        if let existing = snapshot, existing.sessionID == value.sessionID {
            guard value.revision > existing.revision else { return }
            if existing.phase == .completed && value.phase != .completed { return }
        } else if !awaitingIdentity { return }
        snapshot = value
        awaitingIdentity = false
        disconnected = false
    }
    mutating func nativeChange(at date: Date, connection token: UUID) {
        guard connection == token, lastNativeChange.map({ date >= $0 }) ?? true else { return }
        lastNativeChange = date
    }
    mutating func disconnect(_ token: UUID) {
        guard connection == token else { return }
        connection = nil
        disconnected = true
        awaitingIdentity = false
    }
    /// A disconnected recording may still be active. Require explicit acknowledgment before a new phone run.
    var blocksPhoneStart: Bool {
        awaitingIdentity || (snapshot?.phase.isInFlight == true)
            || (disconnected && snapshot?.phase != .completed)
    }
    mutating func acknowledgeDisconnectedWorkout() {
        guard connection == nil else { return }
        snapshot = nil
        disconnected = false
    }
}
