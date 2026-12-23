import Foundation
import SwiftData

nonisolated enum RunSchemaV6: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(6, 0, 0) }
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
        // Additive V6 optional authoritative monotonic total and paused durations.
        // Historical V1–V5 records remain nil rather than inventing pause durations.
        var totalDurationSeconds: Double?
        var pausedDurationSeconds: Double?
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
        // Additive V6 optional authoritative session timing log (pause/resume events + consistency).
        var sessionTimingData: Data?

        init(
            routeData: Data,
            splitData: Data,
            workoutResultData: Data? = nil,
            sessionTimingData: Data? = nil
        ) {
            self.routeData = routeData
            self.splitData = splitData
            self.workoutResultData = workoutResultData
            self.sessionTimingData = sessionTimingData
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

nonisolated enum RunMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            RunSchemaV1.self,
            RunSchemaV2.self,
            RunSchemaV3.self,
            RunSchemaV4.self,
            RunSchemaV5.self,
            RunSchemaV6.self
        ]
    }
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: RunSchemaV1.self, toVersion: RunSchemaV2.self),
            .lightweight(fromVersion: RunSchemaV2.self, toVersion: RunSchemaV3.self),
            .lightweight(fromVersion: RunSchemaV3.self, toVersion: RunSchemaV4.self),
            .lightweight(fromVersion: RunSchemaV4.self, toVersion: RunSchemaV5.self),
            .lightweight(fromVersion: RunSchemaV5.self, toVersion: RunSchemaV6.self)
        ]
    }
}

typealias StoredRun = RunSchemaV6.StoredRun
typealias StoredRunContent = RunSchemaV6.StoredRunContent
typealias StoredPlan = RunSchemaV6.StoredPlan
typealias StoredWorkout = RunSchemaV6.StoredWorkout
typealias StoredStructuredWorkout = RunSchemaV6.StoredStructuredWorkout
