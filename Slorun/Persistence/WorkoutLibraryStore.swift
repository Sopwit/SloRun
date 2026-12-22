import Foundation
import Observation
import SwiftData

/// Manages user-created structured workouts using the shared RunStore ModelContext.
/// Templates are read-only configuration examples and are never written to run history.
@MainActor @Observable final class WorkoutLibraryStore {
    enum Failure: LocalizedError {
        case invalid(String)
        case missing
        case unavailable

        var errorDescription: String? {
            switch self {
            case .invalid(let message): message
            case .missing: String(localized: "This workout is no longer available.")
            case .unavailable: String(localized: "Workout library could not be loaded. Retry before making changes.")
            }
        }
    }

    private(set) var workouts: [StructuredWorkout] = []
    private(set) var invalidWorkoutCount = 0
    private(set) var error: String?

    var templates: [StructuredWorkout] { StructuredWorkoutTemplates.all }

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let onChange: () -> Void

    init(
        context: ModelContext,
        now: @escaping () -> Date = { .now },
        onChange: @escaping () -> Void = {}
    ) {
        self.context = context
        self.now = now
        self.onChange = onChange
    }

    func refresh() {
        do {
            let rows = try context.fetch(FetchDescriptor<StoredStructuredWorkout>())
            var loaded: [StructuredWorkout] = []
            var invalid = 0
            for row in rows {
                guard row.version == 1,
                      row.createdAt.timeIntervalSinceReferenceDate.isFinite,
                      row.updatedAt.timeIntervalSinceReferenceDate.isFinite,
                      let decoded = try? RunPayloadCodec.decodeStructuredWorkout(row.payload),
                      decoded.id == row.id else {
                    invalid += 1
                    continue
                }
                loaded.append(decoded)
            }
            workouts = loaded.sorted {
                $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt
            }
            invalidWorkoutCount = invalid
            error = nil
        } catch {
            self.error = String(localized: "Saved workouts could not be loaded. Retry without deleting your data.")
        }
    }

    func workout(id: UUID) -> StructuredWorkout? {
        if let custom = workouts.first(where: { $0.id == id }) { return custom }
        return templates.first(where: { $0.id == id })
    }

    @discardableResult
    func save(_ workout: StructuredWorkout) throws -> StructuredWorkout {
        guard error == nil else { throw Failure.unavailable }
        var normalized = workout
        normalized.isTemplate = false
        normalized.updatedAt = now()
        if let issue = normalized.validationIssue {
            throw Failure.invalid(issue)
        }
        let payload = try RunPayloadCodec.encodeStructuredWorkout(normalized)
        if let existing = try row(normalized.id) {
            existing.payload = payload
            existing.version = 1
            existing.updatedAt = normalized.updatedAt
        } else {
            let created = StoredStructuredWorkout(
                id: normalized.id,
                payload: payload,
                version: 1,
                createdAt: normalized.createdAt,
                updatedAt: normalized.updatedAt
            )
            context.insert(created)
        }
        try commit()
        return normalized
    }

    @discardableResult
    func duplicate(_ workout: StructuredWorkout, newName: String? = nil) throws -> StructuredWorkout {
        let copy = workout.duplicated(newName: newName, now: now())
        return try save(copy)
    }

    func delete(_ id: UUID) throws {
        guard error == nil else { throw Failure.unavailable }
        guard let existing = try row(id) else { throw Failure.missing }
        // Clear references on scheduled training plan workouts atomically; historical run snapshots are untouched.
        let linked = try context.fetch(FetchDescriptor<StoredWorkout>(predicate: #Predicate { $0.structuredWorkoutID == id }))
        for item in linked {
            item.structuredWorkoutID = nil
        }
        context.delete(existing)
        try commit()
    }

    private func commit() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            refresh()
            throw error
        }
        refresh()
        onChange()
    }

    private func row(_ id: UUID) throws -> StoredStructuredWorkout? {
        var query = FetchDescriptor<StoredStructuredWorkout>(predicate: #Predicate { $0.id == id })
        query.fetchLimit = 1
        return try context.fetch(query).first
    }
}
