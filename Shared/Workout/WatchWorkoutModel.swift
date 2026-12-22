import Foundation
import Observation

nonisolated enum WatchBackendEvent: Sendable {
    case running(Date), paused, saving
    case connection(Bool)
    case heartRate(Double, Date)
    case saved(UUID)
    case failed
    case recovered(UUID, WatchWorkoutPhase, Date?, UInt64)
    case recoveryFinished
}

@MainActor protocol WatchWorkoutBackend: AnyObject {
    var onEvent: ((WatchBackendEvent) -> Void)? { get set }
    var onSnapshotRequest: (() -> Void)? { get set }
    var available: Bool { get }
    func authorize() async throws -> Bool
    func recover() async
    func start(id: UUID) async throws
    func reconnect()
    func pause()
    func resume()
    func finish()
    func elapsed(at date: Date) -> TimeInterval
    func send(_ snapshot: WatchWorkoutSnapshot) async
    var hasUnidentifiedSession: Bool { get }
    func clearUnidentifiedSession()
}

@MainActor extension WatchWorkoutBackend {
    var hasUnidentifiedSession: Bool { false }
    func clearUnidentifiedSession() {}
}

@MainActor @Observable
final class WatchWorkoutModel {
    private(set) var phase: WatchWorkoutPhase = .recovering
    private(set) var sessionID: UUID?
    private(set) var revision: UInt64 = 0
    private(set) var countdown = 3
    private(set) var permissionRequested = false
    private(set) var permissionFailed = false
    private(set) var heartRate: Double?
    private(set) var heartRateDate: Date?
    private(set) var elapsed: TimeInterval = 0
    private(set) var startedAt: Date?
    private(set) var healthWorkoutID: UUID?
    private(set) var phoneConnected = false
    private(set) var pendingAction = false
    @ObservationIgnored private let backend: any WatchWorkoutBackend
    @ObservationIgnored private var commands = WorkoutCommandGuard()
    @ObservationIgnored private var lastPublished: Date = .distantPast
    @ObservationIgnored private var recovering = false

    init(backend: any WatchWorkoutBackend) {
        self.backend = backend
        backend.onEvent = { [weak self] event in self?.receive(event) }
        backend.onSnapshotRequest = { [weak self] in self?.publish() }
    }
    var available: Bool { backend.available }
    var hasUnidentifiedSession: Bool { backend.hasUnidentifiedSession }
    func clearUnidentifiedSession() {
        backend.clearUnidentifiedSession()
        acknowledgeCompletion()
    }
    func recover() async {
        guard phase == .recovering, !recovering else { return }
        recovering = true
        await backend.recover()
        if phase == .recovering { phase = .ready }
        recovering = false
    }
    func configure() async {
        guard phase == .ready, available else { return }
        phase = .requestingPermission
        permissionFailed = false
        do {
            permissionRequested = try await backend.authorize()
            permissionFailed = !permissionRequested
        } catch { permissionRequested = false; permissionFailed = true }
        phase = .ready
    }
    func beginCountdown() {
        guard phase == .ready, available, permissionRequested else { return }
        sessionID = UUID()
        revision = 1
        countdown = 3
        commands = WorkoutCommandGuard()
        phase = .countdown
    }
    func cancelCountdown() {
        guard phase == .countdown else { return }
        phase = .ready
        sessionID = nil
    }
    func advanceCountdown() async {
        guard phase == .countdown else { return }
        if countdown > 1 { countdown -= 1; return }
        guard let sessionID else { return }
        phase = .starting
        do { try await backend.start(id: sessionID) }
        catch { phase = .failed; pendingAction = false; publish() }
    }
    func command(_ action: WorkoutAction) -> WorkoutCommand? {
        sessionID.map { WorkoutCommand(id: UUID(), sessionID: $0, owner: .watch, expectedRevision: revision, action: action) }
    }
    func perform(_ command: WorkoutCommand) {
        guard !pendingAction, commands.accepts(command, sessionID: sessionID, revision: revision, phase: phase) else { return }
        pendingAction = true
        revision += 1
        switch command.action {
        case .pause: backend.pause()
        case .resume: backend.resume()
        case .finish: phase = .saving; backend.finish()
        }
    }
    func reconnect() { if phase.isInFlight { backend.reconnect() } }
    func requestFinish() {
        guard phase == .paused, !pendingAction else { return }
        phase = .finishConfirmation
        publish()
    }
    func cancelFinish() {
        guard phase == .finishConfirmation else { return }
        phase = .paused
        publish()
    }
    func freshHeartRate(at now: Date) -> Double? {
        guard phase == .active, let heartRateDate,
              (-2...15).contains(now.timeIntervalSince(heartRateDate)) else { return nil }
        return heartRate
    }
    func refresh(at now: Date = Date()) {
        if phase.isInFlight { elapsed = max(0, backend.elapsed(at: now)) }
        if phase.isInFlight, now.timeIntervalSince(lastPublished) >= 5 { publish(at: now) }
    }
    private func receive(_ event: WatchBackendEvent) {
        switch event {
        case .connection(let connected): phoneConnected = connected; return
        case .running(let date):
            guard phase == .starting || phase == .paused || phase == .active else { return }
            if startedAt == nil { startedAt = date }
            phase = .active; pendingAction = false
        case .paused:
            guard phase == .active || phase == .paused else { return }
            phase = .paused; pendingAction = false; heartRate = nil; heartRateDate = nil
        case .saving:
            guard phase.isInFlight else { return }
            phase = .saving; pendingAction = true
        case .heartRate(let value, let date):
            guard phase == .active, value.isFinite, value > 0, value < Double(Int.max / 2),
                  heartRateDate.map({ date > $0 }) ?? true else { return }
            heartRate = value; heartRateDate = date
        case .saved(let id):
            guard phase == .saving || phase == .recovering else { return }
            healthWorkoutID = id; phase = .completed; pendingAction = false
        case .failed: phase = .failed; pendingAction = false
        case .recovered(let id, let recoveredPhase, let start, let savedRevision):
            guard phase == .recovering else { return }
            sessionID = id; phase = recoveredPhase; startedAt = start; revision = savedRevision; permissionRequested = true
        case .recoveryFinished: if phase == .recovering { phase = .ready }; return
        }
        elapsed = max(0, backend.elapsed(at: Date()))
        publish()
    }
    func acknowledgeCompletion() {
        guard phase == .completed || phase == .failed else { return }
        phase = .ready; sessionID = nil; elapsed = 0; heartRate = nil; heartRateDate = nil
        healthWorkoutID = nil; startedAt = nil; pendingAction = false
    }
    func publish(at now: Date = Date()) {
        guard let sessionID else { return }
        revision += 1
        lastPublished = now
        let snapshot = WatchWorkoutSnapshot(sessionID: sessionID, revision: revision, phase: phase,
            generatedAt: now, startedAt: startedAt, elapsed: elapsed, heartRate: heartRate,
            heartRateDate: heartRateDate, healthWorkoutID: healthWorkoutID)
        Task { await backend.send(snapshot) }
    }
}
