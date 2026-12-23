import Foundation
import Observation
import SwiftData

/// Uses the same transaction context as RunStore. No Health writes, route decoding or recordings.
@MainActor @Observable final class TrainingStore {
    enum Failure: LocalizedError {
        case invalid(String), missing, conflict, duplicate, unavailable
        var errorDescription: String? {
            switch self {
            case .invalid(let message): message
            case .missing: "This plan, workout or saved run is no longer available."
            case .conflict: "Pause or archive the current active plan before activating another."
            case .duplicate: "This run is already associated with a workout. Remove that association first."
            case .unavailable: "Training data could not be read. Retry before making changes."
            }
        }
    }
    private(set) var plans: [TrainingPlan] = []
    private(set) var error: String?
    private(set) var invalidPlanCount = 0
    private(set) var validRunIDs: Set<UUID> = []
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let beforeSave: () throws -> Void
    @ObservationIgnored private let onChange: () -> Void
    init(context: ModelContext, now: @escaping () -> Date = { .now }, beforeSave: @escaping () throws -> Void = {}, onChange: @escaping () -> Void = {}) {
        self.context = context; self.now = now; self.beforeSave = beforeSave; self.onChange = onChange
    }
    var active: TrainingPlan? { plans.first { $0.lifecycle == .active } }
    func refresh(validRunIDs: Set<UUID>) {
        self.validRunIDs = validRunIDs
        do {
            let rows = try context.fetch(FetchDescriptor<StoredPlan>())
            let workouts = try context.fetch(FetchDescriptor<StoredWorkout>())
            let references = Dictionary(grouping: workouts.compactMap { $0.runID }, by: { $0 })
            let duplicateRunIDs = Set(references.filter { $0.value.count > 1 }.map(\.key))
            var invalid = 0
            plans = rows.compactMap { row in
                guard row.createdAt.timeIntervalSinceReferenceDate.isFinite, row.generatorVersion == TrainingGenerator.version,
                      let config = try? JSONDecoder().decode(TrainingConfiguration.self, from: row.configuration),
                      let expected = try? TrainingGenerator.generate(config),
                      let lifecycle = TrainingLifecycle(rawValue: row.lifecycleRaw) else { invalid += 1; return nil }
                let items = workouts.filter { $0.planID == row.id }.sorted { $0.dayOffset < $1.dayOffset }
                guard items.count == expected.count, zip(items, expected).allSatisfy({ item, generated in
                    (item.runID.map { !duplicateRunIDs.contains($0) } ?? true)
                        && item.dayOffset == generated.dayOffset && item.kindRaw == generated.kind.rawValue && item.targetMinutes == generated.targetMinutes
                        && !(item.skipped && item.runID != nil) && (item.kindRaw != "rest" || (item.runID == nil && !item.skipped))
                }) else { invalid += 1; return nil }
                return TrainingPlan(id: row.id, configuration: config, lifecycle: lifecycle, createdAt: row.createdAt,
                    workouts: items.map { TrainingWorkout(id: $0.id, planID: $0.planID, dayOffset: $0.dayOffset,
                        kind: TrainingWorkoutKind(rawValue: $0.kindRaw)!, targetMinutes: $0.targetMinutes, runID: $0.runID, skipped: $0.skipped, structuredWorkoutID: $0.structuredWorkoutID) })
            }.sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt }
            invalidPlanCount = invalid
            // Corruption never authorizes a replacement active plan over an unreadable one.
            error = rows.filter { $0.lifecycleRaw == "active" }.count > 1 ? "Conflicting active plans. Archive one before resuming training." : nil
        } catch { self.error = "Training plans could not be loaded. Retry without deleting your data." }
    }
    @discardableResult func create(_ configuration: TrainingConfiguration, id: UUID = UUID(), activate: Bool = false) throws -> UUID {
        let schedule = try TrainingGenerator.generate(configuration)
        if let existing = try planRow(id) {
            guard (try? JSONDecoder().decode(TrainingConfiguration.self, from: existing.configuration)) == configuration else { throw Failure.invalid("That plan identifier is already in use.") }
            if activate { try transition(id, to: .active) }
            return id
        }
        if activate {
            guard error == nil else { throw Failure.unavailable }
            if try context.fetch(FetchDescriptor<StoredPlan>()).contains(where: { $0.lifecycleRaw == "active" }) { throw Failure.conflict }
            guard now() < configuration.date(dayOffset: configuration.weeks * 7) else { throw Failure.invalid("This schedule has already ended.") }
        }
        let row = StoredPlan(id: id, configuration: try JSONEncoder().encode(configuration), createdAt: now())
        if activate { row.lifecycleRaw = "active" }
        context.insert(row)
        for item in schedule {
            context.insert(StoredWorkout(id: UUID(), planID: id, dayOffset: item.dayOffset,
                kindRaw: item.kind.rawValue, targetMinutes: item.targetMinutes))
        }
        try commit()
        return id
    }
    func reviseDraft(_ id: UUID, configuration: TrainingConfiguration) throws {
        let schedule = try TrainingGenerator.generate(configuration)
        guard let row = try planRow(id), row.lifecycleRaw == "draft", error == nil else { throw Failure.unavailable }
        let items = try context.fetch(FetchDescriptor<StoredWorkout>()).filter { $0.planID == id }
        guard items.allSatisfy({ $0.runID == nil && !$0.skipped }) else {
            throw Failure.invalid("Remove workout associations and skips before editing this draft.")
        }
        row.configuration = try JSONEncoder().encode(configuration)
        for item in items { context.delete(item) }
        for item in schedule {
            context.insert(StoredWorkout(id: UUID(), planID: id, dayOffset: item.dayOffset,
                kindRaw: item.kind.rawValue, targetMinutes: item.targetMinutes))
        }
        try commit()
    }
    func transition(_ id: UUID, to target: TrainingLifecycle) throws {
        guard let row = try planRow(id) else { throw Failure.missing }
        guard let current = TrainingLifecycle(rawValue: row.lifecycleRaw) else { throw Failure.unavailable }
        if target == .archived { row.lifecycleRaw = target.rawValue; try commit(); return }
        guard error == nil, plans.contains(where: { $0.id == id }) else { throw Failure.unavailable }
        guard (target == .active && [.draft, .paused, .active].contains(current)) || (target == .paused && current == .active) else {
            throw Failure.invalid("This plan cannot make that transition.")
        }
        if target == .active {
            guard let plan = plans.first(where: { $0.id == id }), !plan.isEnded(now: now()) else { throw Failure.invalid("This schedule has ended. Create a new plan.") }
            if try context.fetch(FetchDescriptor<StoredPlan>()).contains(where: { $0.id != id && $0.lifecycleRaw == "active" }) { throw Failure.conflict }
        }
        row.lifecycleRaw = target.rawValue
        try commit()
    }
    func associate(workoutID: UUID, runID: UUID) throws {
        guard error == nil else { throw Failure.unavailable }
        guard validRunIDs.contains(runID), let item = try workoutRow(workoutID), item.kindRaw != "rest",
              plans.contains(where: { $0.id == item.planID }) else { throw Failure.missing }
        // Repeated confirmation of exactly the same association is idempotent.
        if item.runID == runID { return }
        if item.runID != nil { throw Failure.duplicate }
        var duplicateQuery = FetchDescriptor<StoredWorkout>(predicate: #Predicate { $0.runID == runID && $0.id != workoutID })
        duplicateQuery.fetchLimit = 1
        if try context.fetch(duplicateQuery).first != nil { throw Failure.duplicate }
        var runQuery = FetchDescriptor<StoredRun>(predicate: #Predicate { $0.id == runID })
        runQuery.fetchLimit = 1
        guard try context.fetch(runQuery).first != nil else { throw Failure.missing }
        item.runID = runID; item.skipped = false
        try commit()
    }
    func removeAssociation(_ id: UUID) throws {
        guard let row = try workoutRow(id) else { throw Failure.missing }
        row.runID = nil
        try commit()
    }
    func setSkipped(_ id: UUID, _ skipped: Bool) throws {
        guard error == nil, let row = try workoutRow(id), row.kindRaw != "rest", row.runID == nil,
              plans.contains(where: { $0.id == row.planID }) else { throw Failure.missing }
        row.skipped = skipped
        try commit()
    }
    func setStructuredWorkout(_ structuredWorkoutID: UUID?, for workoutID: UUID) throws {
        guard error == nil, let row = try workoutRow(workoutID), row.kindRaw != "rest",
              plans.contains(where: { $0.id == row.planID }) else { throw Failure.missing }
        row.structuredWorkoutID = structuredWorkoutID
        try commit()
    }
    private func commit() throws {
        do { try beforeSave(); try context.save() } catch { context.rollback(); refresh(validRunIDs: validRunIDs); throw error }
        refresh(validRunIDs: validRunIDs)
        onChange()
    }
    private func planRow(_ id: UUID) throws -> StoredPlan? {
        var query = FetchDescriptor<StoredPlan>(predicate: #Predicate { $0.id == id }); query.fetchLimit = 1
        return try context.fetch(query).first
    }
    private func workoutRow(_ id: UUID) throws -> StoredWorkout? {
        var query = FetchDescriptor<StoredWorkout>(predicate: #Predicate { $0.id == id }); query.fetchLimit = 1
        return try context.fetch(query).first
    }
}
