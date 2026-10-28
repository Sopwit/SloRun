import Foundation
import SwiftData

nonisolated enum RunSchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(4, 0, 0) }
    static var models: [any PersistentModel.Type] { [StoredRun.self, StoredRunContent.self, StoredPlan.self, StoredWorkout.self] }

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

        init(routeData: Data, splitData: Data) {
            self.routeData = routeData
            self.splitData = splitData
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
        init(id: UUID, planID: UUID, dayOffset: Int, kindRaw: String, targetMinutes: Int) {
            self.id = id; self.planID = planID; self.dayOffset = dayOffset
            self.kindRaw = kindRaw; self.targetMinutes = targetMinutes; skipped = false
        }
    }
}

nonisolated enum RunMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [RunSchemaV1.self, RunSchemaV2.self, RunSchemaV3.self, RunSchemaV4.self]
    }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: RunSchemaV1.self, toVersion: RunSchemaV2.self),
         .lightweight(fromVersion: RunSchemaV2.self, toVersion: RunSchemaV3.self),
         .lightweight(fromVersion: RunSchemaV3.self, toVersion: RunSchemaV4.self)]
    }
}
typealias StoredRun = RunSchemaV4.StoredRun
typealias StoredRunContent = RunSchemaV4.StoredRunContent
typealias StoredPlan = RunSchemaV4.StoredPlan
typealias StoredWorkout = RunSchemaV4.StoredWorkout
