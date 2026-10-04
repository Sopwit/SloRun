import Foundation
import SwiftData

nonisolated enum RunSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [StoredRun.self, StoredRunContent.self] }

    @Model final class StoredRun {
        @Attribute(.unique) var id: UUID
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

typealias StoredRun = RunSchemaV1.StoredRun
typealias StoredRunContent = RunSchemaV1.StoredRunContent
