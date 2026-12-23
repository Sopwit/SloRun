import Foundation
import SwiftData

nonisolated enum RunSchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(5, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [StoredRun.self, StoredRunContent.self, StoredPlan.self, StoredWorkout.self, StoredStructuredWorkout.self]
    }

    @Model final class StoredRun {
        @Attribute(.unique) var id: UUID
        var goalKindRaw: String?
        var goalTarget: Double?
        var healthStateRaw: String = "notConfigured"
        var healthWorkoutID: UUID?
        var startedAt: Date
        var endedAt: Date
        var distanceMeters: Double
        var activeSeconds: Double
        var elevationGainMeters: Double?
        var elevationIsComplete: Bool
        // A summary index permits a 1K record without decoding all historical payloads.
        var fastestKilometerSeconds: Double?
        // Additive V5 summary metadata: allows history and recommendations to reference
        // the workout name without decoding StoredRunContent blobs.
        var structuredWorkoutName: String?
        @Relationship(deleteRule: .cascade, inverse: \StoredRunContent.run)
        var content: StoredRunContent?

        init(id: UUID, run: RecordedRun, content: StoredRunContent) {
            self.id = id
            startedAt = run.startedAt
            endedAt = run.endedAt
            distanceMeters = run.metrics.distanceMeters
            activeSeconds = run.metrics.activeSeconds
            elevationGainMeters = run.metrics.elevationGainMeters
            elevationIsComplete = run.metrics.elevationIsComplete
            fastestKilometerSeconds = run.splits.filter { abs($0.distanceMeters - 1000) < 0.001 }
                .map(\.durationSeconds).min()
            self.content = content
        }
    }

    @Model final class StoredRunContent {
        var run: StoredRun?
        @Attribute(.externalStorage) var routeData: Data
        var splitData: Data
        // Additive V5 immutable structured workout execution result payload.
        @Attribute(.externalStorage) var workoutResultData: Data?

        init(routeData: Data, splitData: Data, workoutResultData: Data? = nil) {
            self.routeData = routeData
            self.splitData = splitData
            self.workoutResultData = workoutResultData
        }
    }

    @Model final class StoredPlan {
        @Attribute(.unique) var id: UUID
        var configuration: Data
        var generatorVersion: Int
        var lifecycleRaw: String
        var createdAt: Date
        init(id: UUID, configuration: Data, createdAt: Date) {
            self.id = id; self.configuration = configuration; self.createdAt = createdAt
            generatorVersion = 1; lifecycleRaw = "draft"
        }
    }

    @Model final class StoredWorkout {
        @Attribute(.unique) var id: UUID
        var planID: UUID
        var dayOffset: Int
        var kindRaw: String
        var targetMinutes: Int
        var runID: UUID?
        var skipped: Bool
        // Additive V5 optional link to a user-created or template structured workout.
        var structuredWorkoutID: UUID?

        init(id: UUID, planID: UUID, dayOffset: Int, kindRaw: String, targetMinutes: Int, structuredWorkoutID: UUID? = nil) {
            self.id = id; self.planID = planID; self.dayOffset = dayOffset
            self.kindRaw = kindRaw; self.targetMinutes = targetMinutes; skipped = false
            self.structuredWorkoutID = structuredWorkoutID
        }
    }

    @Model final class StoredStructuredWorkout {
        @Attribute(.unique) var id: UUID
        var payload: Data
        var version: Int
        var createdAt: Date
        var updatedAt: Date

        init(id: UUID, payload: Data, version: Int = 1, createdAt: Date, updatedAt: Date) {
            self.id = id
            self.payload = payload
            self.version = version
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}
