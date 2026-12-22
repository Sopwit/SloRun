import Foundation
import Observation
import SwiftData

@MainActor protocol RunSaving {
    func save(_ snapshot: RunSessionSnapshot, id: UUID) throws -> UUID
}

struct RunHistoryEntry: Identifiable {
    let id: UUID
    let snapshot: RunSessionSnapshot
    let fastestKilometerSeconds: Double?
}

@MainActor @Observable
final class RunStore: RunSaving {
    enum StoreError: LocalizedError {
        case sampleRun, invalidSummary, missingRun
        var errorDescription: String? {
            switch self {
            case .sampleRun: "Sample activities cannot be saved as real runs."
            case .invalidSummary: "This run contains invalid summary values."
            case .missingRun: "This run is no longer available."
            }
        }
    }
    let training: TrainingStore
    let health: HealthExportController
    private(set) var history: [RunHistoryEntry] = []
    private(set) var historyError: String?
    private(set) var invalidSummaryCount = 0
    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let context: ModelContext

    init(container: ModelContainer, health: HealthExportController? = nil) {
        self.health = health ?? HealthExportController()
        self.container = container
        let sharedContext = ModelContext(container)
        context = sharedContext
        sharedContext.autosaveEnabled = false
        training = TrainingStore(context: sharedContext)
        refresh()
    }

    static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: RunSchemaV4.self)
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration("SlorunRuns", schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration("SlorunRuns", schema: schema, isStoredInMemoryOnly: inMemory,
                                               groupContainer: .none, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, migrationPlan: RunMigrationPlan.self, configurations: [configuration])
    }

    func refresh() {
        do {
            // Content is a separate, faulted one-to-one model; summaries never access its blobs.
            let descriptor = FetchDescriptor<StoredRun>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
            let rows = try context.fetch(descriptor)
            var entries: [RunHistoryEntry] = []
            var invalid = 0
            for row in rows {
                guard let run = summary(row) else { invalid += 1; continue }
                var snapshot = RunSessionSnapshot(recorded: run)
                snapshot.storedID = row.id
                snapshot.healthState = HealthExportState(rawValue: row.healthStateRaw) ?? .failed
                applyGoal(row, to: &snapshot)
                let fastest = row.fastestKilometerSeconds
                entries.append(RunHistoryEntry(id: row.id, snapshot: snapshot,
                    fastestKilometerSeconds: fastest.flatMap { $0.isFinite && $0 >= 0 && $0 < Double(Int.max) / 2 ? $0 : nil }))
            }
            history = entries.sorted {
                $0.snapshot.date == $1.snapshot.date ? $0.id.uuidString < $1.id.uuidString : $0.snapshot.date > $1.snapshot.date
            }; invalidSummaryCount = invalid; historyError = nil
            training.refresh(validRunIDs: Set(entries.map(\.id)))
        } catch { historyError = "Run history could not be loaded. Retry without deleting your data."
            training.refresh(validRunIDs: [])
        }
    }

    func save(_ snapshot: RunSessionSnapshot, id: UUID) throws -> UUID {
        guard !snapshot.isSample, let run = snapshot.recordedRun else { throw StoreError.sampleRun }
        guard validSummary(run), snapshot.goal?.isValid ?? true else { throw StoreError.invalidSummary }
        // A retry uses the same UUID. An already committed save cannot create a duplicate.
        if try row(id) != nil { refresh(); return id }
        let content = StoredRunContent(routeData: try RunPayloadCodec.encodeRoute(run.route),
                                       splitData: try RunPayloadCodec.encodeSplits(run.splits))
        let stored = StoredRun(id: id, run: run, content: content)
        stored.goalKindRaw = snapshot.goal?.kind
        stored.goalTarget = snapshot.goal?.target
        context.insert(stored)
        do { try context.save() }
        catch { context.rollback(); throw error }
        refresh()
        return id
    }

    func load(_ id: UUID) throws -> RunSessionSnapshot {
        guard let row = try row(id) else { throw StoreError.missingRun }
        guard let base = summary(row) else { throw StoreError.invalidSummary }
        var route: [RunTrackPoint] = []
        var splits: [RunSplit] = []
        var routeIssue: String?
        var splitIssue: String?
        if let content = row.content {
            do { route = try RunPayloadCodec.decodeRoute(content.routeData) }
            catch { routeIssue = "Recorded route unavailable: its stored data could not be read." }
            do { splits = try RunPayloadCodec.decodeSplits(content.splitData) }
            catch { splitIssue = "Recorded splits unavailable: their stored data could not be read." }
        } else {
            routeIssue = "Recorded route unavailable: stored detail data is missing."
            splitIssue = "Recorded splits unavailable: stored detail data is missing."
        }
        var snapshot = RunSessionSnapshot(recorded: RecordedRun(startedAt: base.startedAt, endedAt: base.endedAt,
                                                                metrics: base.metrics, route: route, splits: splits))
        snapshot.storedID = id
        snapshot.healthState = HealthExportState(rawValue: row.healthStateRaw) ?? .failed
        applyGoal(row, to: &snapshot)
        snapshot.routeIssue = routeIssue; snapshot.splitIssue = splitIssue
        return snapshot
    }

    func healthRecord(_ id: UUID) throws -> (HealthExportState, UUID?) {
        guard let row = try row(id) else { throw StoreError.missingRun }
        return (HealthExportState(rawValue: row.healthStateRaw) ?? .failed, row.healthWorkoutID)
    }

    func setHealth(_ id: UUID, state: HealthExportState, workoutID: UUID?) throws {
        guard let row = try row(id) else { throw StoreError.missingRun }
        row.healthStateRaw = state.rawValue
        row.healthWorkoutID = workoutID
        do { try context.save() }
        catch { context.rollback(); throw error }
        refresh()
    }

    func delete(_ id: UUID) throws {
        guard let stored = try row(id) else { throw StoreError.missingRun }
        let linkedWorkouts = try context.fetch(FetchDescriptor<StoredWorkout>(predicate: #Predicate { $0.runID == id }))
        for workout in linkedWorkouts { workout.runID = nil }
        context.delete(stored) // Cascades to the one content model, including both payloads.
        do { try context.save() }
        catch { context.rollback(); throw error }
        history.removeAll { $0.id == id }
        refresh()
    }

    private func applyGoal(_ row: StoredRun, to snapshot: inout RunSessionSnapshot) {
        guard let kind = row.goalKindRaw else {
            if row.goalTarget != nil { snapshot.goalIssue = "Goal details unavailable." }
            return // Legacy records have no goal; do not manufacture an open-run selection.
        }
        snapshot.goal = RunGoal(kind: kind, target: row.goalTarget)
        if snapshot.goal == nil { snapshot.goalIssue = "Goal details unavailable." }
    }
    private func row(_ id: UUID) throws -> StoredRun? {
        var descriptor = FetchDescriptor<StoredRun>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
    private func summary(_ row: StoredRun) -> RecordedRun? {
        let run = RecordedRun(startedAt: row.startedAt, endedAt: row.endedAt,
                              metrics: RunMetrics(distanceMeters: row.distanceMeters, activeSeconds: row.activeSeconds,
                                                  currentPaceSecondsPerKilometer: nil, elevationGainMeters: row.elevationGainMeters,
                                                  elevationIsComplete: row.elevationIsComplete), route: [], splits: [])
        return validSummary(run) ? run : nil
    }
    private func validSummary(_ run: RecordedRun) -> Bool {
        let metrics = run.metrics
        return run.startedAt.timeIntervalSinceReferenceDate.isFinite && run.endedAt.timeIntervalSinceReferenceDate.isFinite
            && metrics.distanceMeters.isFinite && metrics.distanceMeters >= 0 && metrics.activeSeconds.isFinite
            && metrics.activeSeconds >= 0 && metrics.activeSeconds < Double(Int.max) / 2
            && (metrics.elevationGainMeters.map { $0.isFinite && $0 >= 0 } ?? true)
        // Wall-clock end can precede start after a clock adjustment; active time is monotonic.
    }
}
