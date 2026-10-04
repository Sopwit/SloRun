import Foundation

nonisolated struct RunInstant: Sendable {
    let date: Date
    let seconds: TimeInterval // monotonic, independent of wall-clock adjustments

    static func clock() -> @Sendable () -> Self {
        let clock = ContinuousClock()
        let origin = clock.now
        return {
            let duration = origin.duration(to: clock.now).components
            return Self(date: Date(), seconds: Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
        }
    }
}

nonisolated struct RunMetrics: Sendable {
    let distanceMeters: Double
    let activeSeconds: TimeInterval
    let currentPaceSecondsPerKilometer: Double?
    let elevationGainMeters: Double?
    let elevationIsComplete: Bool

    var averagePaceSecondsPerKilometer: Double? {
        guard distanceMeters > 0, activeSeconds > 0 else { return nil }
        let pace = activeSeconds / (distanceMeters / 1000)
        return pace.isFinite ? pace : nil
    }
}

nonisolated struct RunSplit: Equatable, Sendable {
    let number: Int
    let distanceMeters: Double
    let durationSeconds: TimeInterval
    var paceSecondsPerKilometer: Double { durationSeconds / (distanceMeters / 1000) }
}

nonisolated struct RunTrackPoint: Equatable, Sendable {
    let sample: LocationSample
    let activeSeconds: TimeInterval
    /// A new segment after pause or GPS loss; a future map must not bridge segments.
    let segment: Int
}

nonisolated struct RecordedRun: Sendable {
    let startedAt: Date
    let endedAt: Date
    let metrics: RunMetrics
    let route: [RunTrackPoint]
    let splits: [RunSplit]
}
