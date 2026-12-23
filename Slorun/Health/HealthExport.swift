import Foundation
import Observation

nonisolated enum HealthExportState: String, Sendable {
    case notConfigured, pending, exported, failed
    var title: String {
        switch self {
        case .notConfigured: "Not added to Apple Health"
        case .pending: "Apple Health export unfinished"
        case .exported: "Added to Apple Health"
        case .failed: "Apple Health export failed"
        }
    }
}

nonisolated enum HealthAvailability: Sendable { case unavailable, notConfigured, ready, denied }

/// Frozen local values only. Every segment contains original accepted points in stored order.
nonisolated struct HealthRunExport: Sendable {
    let id: UUID
    let run: RecordedRun
    var authoritativeTiming: AuthoritativeSessionTiming? = nil
    var identity: String { "slorun.run.\(id.uuidString)" }
    var segments: [[LocationSample]] {
        var result: [[LocationSample]] = []
        var previous: Int?
        for point in run.route {
            if previous != point.segment { result.append([]) }
            result[result.count - 1].append(point.sample)
            previous = point.segment
        }
        return result
    }
    func routeIdentity(_ index: Int) -> String { "\(identity).route.\(index)" }
}

@MainActor protocol HealthExporting {
    var availability: HealthAvailability { get }
    func requestAuthorization() async throws
    /// Must reconcile stable identity before writing; repeats must return the same workout.
    func ensureWorkout(_ request: HealthRunExport) async throws -> UUID
    /// Must reconcile the segment identity, including an earlier ambiguous save result.
    func ensureRoute(_ points: [LocationSample], identity: String, workoutID: UUID) async throws
}

@MainActor @Observable
final class HealthExportController {
    private(set) var availability: HealthAvailability
    private(set) var configuring = false
    private(set) var configurationMessage: String?
    private(set) var exporting: Set<UUID> = []
    private(set) var messages: [UUID: String] = [:]
    @ObservationIgnored private let adapter: any HealthExporting
    @ObservationIgnored private let defaults: UserDefaults
    private var configured: Bool { defaults.bool(forKey: "healthExportConfigured") }
    var autoExportEnabled: Bool {
        get {
            guard configured else { return false }
            return defaults.object(forKey: "healthAutoExportEnabled") as? Bool ?? true
        }
        set {
            defaults.set(newValue, forKey: "healthAutoExportEnabled")
        }
    }

    init(adapter: (any HealthExporting)? = nil, defaults: UserDefaults = .standard) {
        let adapter = adapter ?? HealthKitAdapter()
        self.adapter = adapter
        self.defaults = defaults
        availability = .notConfigured
    }
    var exportsNewRuns: Bool { configured }
    func refresh() { availability = adapter.availability }
    func configure() async {
        guard !configuring else { return }
        configuring = true
        defer { configuring = false; refresh() }
        guard adapter.availability != .unavailable else {
            configurationMessage = "Apple Health is unavailable on this device. Runs still save to Slorun."
            return
        }
        do {
            try await adapter.requestAuthorization()
            // Completion means the request finished, not that every permission was granted.
            defaults.set(true, forKey: "healthExportConfigured")
            configurationMessage = "Authorization requested. Export depends on the write permissions you chose."
        } catch {
            configurationMessage = "Apple Health could not be configured. Try again. Your saved runs are safe."
        }
    }
    func export(_ id: UUID, store: RunStore, automatic: Bool = false) async {
        guard !exporting.contains(id), !automatic || autoExportEnabled else { return }
        exporting.insert(id)
        messages[id] = nil
        defer { exporting.remove(id); refresh() }
        var workoutID: UUID?
        do {
            let record = try store.healthRecord(id)
            if record.0 == .exported { return }
            workoutID = record.1
            guard configured else {
                messages[id] = "Connect Apple Health in Profile first. Your run is saved to Slorun."
                return
            }
            // Durably mark an attempt BEFORE crossing the external-write boundary.
            try store.setHealth(id, state: .pending, workoutID: workoutID)
            guard adapter.availability == .ready else { throw ExportError.unavailable }
            let snapshot = try store.load(id)
            guard snapshot.routeIssue == nil, let run = snapshot.recordedRun,
                  run.endedAt >= run.startedAt else { throw ExportError.invalidRun }
            let request = HealthRunExport(id: id, run: run, authoritativeTiming: snapshot.authoritativeTiming)
            // Always reconcile externally, even when a prior workout UUID was checkpointed.
            let savedID = try await adapter.ensureWorkout(request)
            workoutID = savedID
            try store.setHealth(id, state: .pending, workoutID: savedID)
            for (index, points) in request.segments.enumerated() {
                try await adapter.ensureRoute(points, identity: request.routeIdentity(index), workoutID: savedID)
            }
            try store.setHealth(id, state: .exported, workoutID: savedID)
        } catch {
            // Never roll back, delete or overwrite the locally saved run.
            do { try store.setHealth(id, state: .failed, workoutID: workoutID) }
            catch { messages[id] = "Your run is saved to Slorun. Export status could not be saved; retry to check Apple Health." }
            if messages[id] == nil {
                messages[id] = workoutID == nil
                    ? "Your run is saved to Slorun. Apple Health export failed. Check Health permissions and retry."
                    : "Your run is saved to Slorun. The workout was added, but its route is unfinished. Retry to finish the export."
            }
        }
    }
    private enum ExportError: Error { case unavailable, invalidRun }
}
