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
    let workoutLibrary: WorkoutLibraryStore
    let health: HealthExportController
    private(set) var history: [RunHistoryEntry] = []
    private(set) var historyError: String?
    private(set) var invalidSummaryCount = 0
    /// Monotonic counter incremented on every history, training plan, or workout library mutation to drive O(1) analytics cache invalidation.
    private(set) var dataRevision: UInt64 = 0
    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored let context: ModelContext

    var modelContainer: ModelContainer { container }

    init(container: ModelContainer, health: HealthExportController? = nil) {
        self.health = health ?? HealthExportController()
        self.container = container
        let sharedContext = ModelContext(container)
        context = sharedContext
        sharedContext.autosaveEnabled = false
        var notifyChange: () -> Void = {}
        let trainingStore = TrainingStore(context: sharedContext, onChange: {
            notifyChange()
        })
        training = trainingStore
        workoutLibrary = WorkoutLibraryStore(context: sharedContext, onChange: {
            trainingStore.refresh(validRunIDs: trainingStore.validRunIDs)
            notifyChange()
        })
        notifyChange = { [weak self] in
            self?.dataRevision &+= 1
        }
        refresh()
    }

    static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: RunSchemaV6.self)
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
        let previousIDs = history.map(\.id)
        let previousInvalid = invalidSummaryCount
        let previousError = historyError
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
                snapshot.structuredWorkoutName = row.structuredWorkoutName
                if let total = row.totalDurationSeconds {
                    snapshot.timing = RunTiming(totalSeconds: total, activeSeconds: run.metrics.activeSeconds)
                }
                applyGoal(row, to: &snapshot)
                let fastest = row.fastestKilometerSeconds
                entries.append(RunHistoryEntry(id: row.id, snapshot: snapshot,
                    fastestKilometerSeconds: fastest.flatMap { $0.isFinite && $0 >= 0 && $0 < Double(Int.max) / 2 ? $0 : nil }))
            }
            history = entries.sorted {
                $0.snapshot.date == $1.snapshot.date ? $0.id.uuidString < $1.id.uuidString : $0.snapshot.date > $1.snapshot.date
            }; invalidSummaryCount = invalid; historyError = nil
            training.refresh(validRunIDs: Set(entries.map(\.id)))
            workoutLibrary.refresh()
        } catch { historyError = "Run history could not be loaded. Retry without deleting your data."
            training.refresh(validRunIDs: [])
            workoutLibrary.refresh()
        }
        if history.map(\.id) != previousIDs || invalidSummaryCount != previousInvalid || historyError != previousError || dataRevision == 0 {
            dataRevision &+= 1
        }
    }

    func refreshAfterExternalMutation() {
        let revision = dataRevision
        refresh()
        if dataRevision == revision { dataRevision &+= 1 }
    }

    func save(_ snapshot: RunSessionSnapshot, id: UUID) throws -> UUID {
        guard !snapshot.isSample, let run = snapshot.recordedRun else { throw StoreError.sampleRun }
        guard validSummary(run), snapshot.goal?.isValid ?? true,
              snapshot.structuredWorkoutResult?.isValid ?? true,
              snapshot.authoritativeTiming?.isValid ?? true else { throw StoreError.invalidSummary }
        if let auth = snapshot.authoritativeTiming {
            guard abs(auth.activeDurationSeconds - run.metrics.activeSeconds) <= 0.05,
                  auth.wallClockStartedAt == run.startedAt, auth.wallClockEndedAt == run.endedAt else {
                throw StoreError.invalidSummary
            }
        }
        // A retry uses the same UUID. An already committed save cannot create a duplicate.
        if try row(id) != nil { refresh(); return id }
        let workoutResultData = try snapshot.structuredWorkoutResult.map { try RunPayloadCodec.encodeWorkoutResult($0) }
        let sessionTimingData = try snapshot.authoritativeTiming.map { try RunPayloadCodec.encodeSessionTiming($0) }
        let content = StoredRunContent(routeData: try RunPayloadCodec.encodeRoute(run.route),
                                       splitData: try RunPayloadCodec.encodeSplits(run.splits),
                                       workoutResultData: workoutResultData,
                                       sessionTimingData: sessionTimingData)
        let stored = StoredRun(id: id, run: run, content: content)
        stored.goalKindRaw = snapshot.goal?.kind
        stored.goalTarget = snapshot.goal?.target
        stored.structuredWorkoutName = snapshot.structuredWorkoutResult?.snapshot.name ?? snapshot.structuredWorkoutName
        if let auth = snapshot.authoritativeTiming {
            stored.totalDurationSeconds = auth.totalDurationSeconds
            stored.pausedDurationSeconds = auth.pausedDurationSeconds
        } else if let timing = snapshot.timing,
                  abs(timing.activeSeconds - run.metrics.activeSeconds) <= 0.05 {
            stored.totalDurationSeconds = timing.totalSeconds
            stored.pausedDurationSeconds = timing.pausedSeconds
        }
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
        var workoutResult: StructuredWorkoutResult?
        var authoritativeTiming: AuthoritativeSessionTiming?
        var routeIssue: String?
        var splitIssue: String?
        var workoutResultIssue: String?
        var timingIssue: String?
        if let content = row.content {
            do { route = try RunPayloadCodec.decodeRoute(content.routeData) }
            catch { routeIssue = "Recorded route unavailable: its stored data could not be read." }
            do { splits = try RunPayloadCodec.decodeSplits(content.splitData) }
            catch { splitIssue = "Recorded splits unavailable: their stored data could not be read." }
            if let data = content.workoutResultData {
                do { workoutResult = try RunPayloadCodec.decodeWorkoutResult(data) }
                catch { workoutResultIssue = "Structured workout details unavailable: stored data could not be read." }
            }
            if let data = content.sessionTimingData {
                do {
                    let decoded = try RunPayloadCodec.decodeSessionTiming(data)
                    if abs(decoded.activeDurationSeconds - base.metrics.activeSeconds) <= 0.05,
                       decoded.wallClockStartedAt == base.startedAt, decoded.wallClockEndedAt == base.endedAt {
                        authoritativeTiming = decoded
                    } else {
                        timingIssue = "Session timing log unavailable: stored timing did not match active duration."
                    }
                } catch {
                    timingIssue = "Session timing details unavailable: stored data could not be read."
                }
            }
        } else {
            routeIssue = "Recorded route unavailable: stored detail data is missing."
            splitIssue = "Recorded splits unavailable: stored detail data is missing."
        }
        var snapshot = RunSessionSnapshot(recorded: RecordedRun(startedAt: base.startedAt, endedAt: base.endedAt,
                                                                metrics: base.metrics, route: route, splits: splits))
        snapshot.storedID = id
        snapshot.healthState = HealthExportState(rawValue: row.healthStateRaw) ?? .failed
        snapshot.structuredWorkoutName = workoutResult?.snapshot.name ?? row.structuredWorkoutName
        snapshot.structuredWorkoutResult = workoutResult
        snapshot.workoutResultIssue = workoutResultIssue
        snapshot.authoritativeTiming = authoritativeTiming
        snapshot.timingIssue = timingIssue
        if let auth = authoritativeTiming {
            snapshot.timing = auth.runTiming
        } else if let total = row.totalDurationSeconds {
            snapshot.timing = RunTiming(totalSeconds: total, activeSeconds: base.metrics.activeSeconds)
        }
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
        let revisionBeforeRefresh = dataRevision
        refresh()
        if dataRevision == revisionBeforeRefresh {
            dataRevision &+= 1
        }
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
