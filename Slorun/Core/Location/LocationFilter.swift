import Foundation

/// Conservative quality gates, not a smoothing or GPS correction algorithm.
nonisolated struct LocationFilter: Sendable {
    enum Rejection: Equatable { case coordinate, accuracy, stale, order, speed }
    static let maximumAccuracy: Double = 30 // meters; reduced accuracy cannot meet readiness
    static let maximumAge: TimeInterval = 15
    static let maximumSpeed: Double = 12 // m/s; permits elite sprinting with GPS tolerance
    static let maximumConnectionGap: TimeInterval = 15 // do not invent distance across outages
    static let futureTolerance: TimeInterval = 2

    func rejection(for sample: LocationSample, after previous: LocationSample? = nil, now: Date) -> Rejection? {
        guard sample.latitude.isFinite, sample.longitude.isFinite,
              (-90...90).contains(sample.latitude), (-180...180).contains(sample.longitude) else { return .coordinate }
        guard sample.horizontalAccuracy.isFinite, sample.horizontalAccuracy >= 0,
              sample.horizontalAccuracy <= Self.maximumAccuracy else { return .accuracy }
        let age = now.timeIntervalSince(sample.timestamp)
        guard age.isFinite, age >= -Self.futureTolerance, age <= Self.maximumAge else { return .stale }
        // A negative speed is Apple's unavailable sentinel; it is not a zero-speed claim.
        if sample.speed.isFinite, sample.speed > Self.maximumSpeed { return .speed }
        if let previous {
            let delta = sample.timestamp.timeIntervalSince(previous.timestamp)
            guard delta > 0 else { return .order }
            if delta <= Self.maximumConnectionGap, previous.distance(to: sample) / delta > Self.maximumSpeed {
                return .speed
            }
        }
        return nil
    }
}
