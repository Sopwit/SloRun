import CoreLocation
import HealthKit

/// All HealthKit objects stay inside this iOS-only adapter. No live workout session or import.
@MainActor
final class HealthKitAdapter: HealthExporting {
    private lazy var store = HKHealthStore()
    private let workoutType = HKObjectType.workoutType()
    private let routeType = HKSeriesType.workoutRoute()
    private let distanceType = HKQuantityType(.distanceWalkingRunning)

    var availability: HealthAvailability {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        let statuses = [workoutType, routeType, distanceType].map { store.authorizationStatus(for: $0) }
        if statuses.contains(.sharingDenied) { return .denied }
        return statuses.allSatisfy { $0 == .sharingAuthorized } ? .ready : .notConfigured
    }
    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [workoutType, routeType, distanceType],
                                             read: [workoutType, routeType])
    }

    func ensureWorkout(_ request: HealthRunExport) async throws -> UUID {
        let workout: HKWorkout
        if let existing = try await sample(type: workoutType, identity: request.identity) as? HKWorkout {
            workout = existing
        } else {
            let candidate = Self.makeWorkout(request)
            try await store.save(candidate)
            // Do not assume candidate.uuid was inserted: a same-version retry may be ignored.
            guard let saved = try await sample(type: workoutType, identity: request.identity) as? HKWorkout else {
                throw AdapterError.reconciliation
            }
            workout = saved
        }
        // A truthful aggregate, not fabricated speed or individual GPS distance increments.
        if request.run.metrics.distanceMeters > 0 {
            let identity = "\(request.identity).distance"
            let distance = try await sample(type: distanceType, identity: identity)
                ?? HKQuantitySample(type: distanceType,
                    quantity: HKQuantity(unit: .meter(), doubleValue: request.run.metrics.distanceMeters),
                    start: request.run.startedAt, end: request.run.endedAt, metadata: Self.metadata(identity))
            try await store.addSamples([distance], to: workout)
        }
        return workout.uuid
    }

    func ensureRoute(_ points: [LocationSample], identity: String, workoutID: UUID) async throws {
        guard !points.isEmpty else { return }
        if try await sample(type: routeType, identity: identity) != nil { return }
        guard let workout = try await samples(type: workoutType,
            predicate: HKQuery.predicateForObject(with: workoutID)).first as? HKWorkout else {
            throw AdapterError.reconciliation
        }
        // Separate route objects preserve every accepted segment without bridging pauses/outages.
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        for start in stride(from: 0, to: points.count, by: 500) {
            let batch = points[start..<min(start + 500, points.count)].map { point in
                CLLocation(coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude),
                    altitude: point.altitude.isFinite ? point.altitude : 0,
                    horizontalAccuracy: point.horizontalAccuracy,
                    verticalAccuracy: point.altitude.isFinite ? point.verticalAccuracy : -1,
                    timestamp: point.timestamp)
            }
            try await builder.insertRouteData(batch)
        }
        _ = try await builder.finishRoute(with: workout, metadata: Self.metadata(identity))
        // Resolve an ambiguous route write before ever treating export as finished.
        guard try await sample(type: routeType, identity: identity) != nil else {
            throw AdapterError.reconciliation
        }
    }

    static func makeWorkout(_ request: HealthRunExport) -> HKWorkout {
        // The stored engine has exact monotonic active duration, but no pause event log.
        // Deliberately use the duration initializer rather than inventing pause timestamps.
        // This API is deprecated since iOS 17; see PHASE5_VALIDATION for the tradeoff.
        return HKWorkout(activityType: .running, start: request.run.startedAt,
            end: request.run.endedAt, duration: request.run.metrics.activeSeconds,
            totalEnergyBurned: nil,
            totalDistance: HKQuantity(unit: .meter(), doubleValue: request.run.metrics.distanceMeters),
            metadata: metadata(request.identity).merging([HKMetadataKeyIndoorWorkout: false]) { _, new in new })
    }

    private static func metadata(_ identity: String) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: identity, HKMetadataKeySyncVersion: 1]
    }
    private func sample(type: HKSampleType, identity: String) async throws -> HKSample? {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [identity]),
            HKQuery.predicateForObjects(from: HKSource.default())
        ])
        return try await samples(type: type, predicate: predicate).first
    }
    private func samples(type: HKSampleType, predicate: NSPredicate) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 1, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples ?? []) }
            }
            store.execute(query)
        }
    }
    private enum AdapterError: Error { case reconciliation }
}
