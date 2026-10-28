import Foundation
import SwiftData

nonisolated enum RunSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(3, 0, 0) }
    static var models: [any PersistentModel.Type] { [StoredRun.self, StoredRunContent.self] }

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
}

nonisolated enum RunMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [RunSchemaV1.self, RunSchemaV2.self, RunSchemaV3.self] }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: RunSchemaV1.self, toVersion: RunSchemaV2.self),
         .lightweight(fromVersion: RunSchemaV2.self, toVersion: RunSchemaV3.self)]
    }
}

typealias StoredRun = RunSchemaV3.StoredRun
typealias StoredRunContent = RunSchemaV3.StoredRunContent
