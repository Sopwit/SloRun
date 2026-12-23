import Foundation

/// Persistence DTOs; the running core needs no serialization or SwiftData conformance.
nonisolated enum RunPayloadCodec {
    enum InvalidData: Error { case unsupportedVersion, invalidValues }
    struct Route: Codable {
        let version: Int
        let points: [Point]
    }
    struct Point: Codable {
        let latitude: Double
        let longitude: Double
        let altitude: Double?
        let horizontalAccuracy: Double
        let verticalAccuracy: Double?
        let speed: Double?
        let course: Double?
        let timestamp: Double // reference-date seconds retain the original binary precision
        let activeSeconds: Double
        let segment: Int

        init(_ point: RunTrackPoint) {
            let sample = point.sample
            latitude = sample.latitude; longitude = sample.longitude
            altitude = sample.altitude.isFinite ? sample.altitude : nil
            horizontalAccuracy = sample.horizontalAccuracy
            verticalAccuracy = sample.verticalAccuracy.isFinite ? sample.verticalAccuracy : nil
            speed = sample.speed.isFinite ? sample.speed : nil
            course = sample.course.isFinite ? sample.course : nil
            timestamp = sample.timestamp.timeIntervalSinceReferenceDate
            activeSeconds = point.activeSeconds; segment = point.segment
        }
        var isValid: Bool {
            latitude.isFinite && (-90...90).contains(latitude) && longitude.isFinite && (-180...180).contains(longitude)
                && horizontalAccuracy.isFinite && horizontalAccuracy >= 0 && timestamp.isFinite
                && activeSeconds.isFinite && activeSeconds >= 0 && segment >= 0
                && [altitude, verticalAccuracy, speed, course].allSatisfy { $0?.isFinite ?? true }
        }
        var point: RunTrackPoint {
            RunTrackPoint(sample: LocationSample(latitude: latitude, longitude: longitude,
                                                 altitude: altitude ?? .nan, horizontalAccuracy: horizontalAccuracy,
                                                 verticalAccuracy: verticalAccuracy ?? -1, speed: speed ?? -1,
                                                 course: course ?? -1, timestamp: Date(timeIntervalSinceReferenceDate: timestamp)),
                          activeSeconds: activeSeconds, segment: segment)
        }
    }
    struct Splits: Codable {
        let version: Int
        let values: [Split]
    }
    struct Split: Codable {
        let number: Int
        let distanceMeters: Double
        let durationSeconds: Double
        init(_ split: RunSplit) {
            number = split.number; distanceMeters = split.distanceMeters; durationSeconds = split.durationSeconds
        }
        var isValid: Bool {
            number > 0 && distanceMeters.isFinite && distanceMeters > 0
                && durationSeconds.isFinite && durationSeconds >= 0 && durationSeconds < Double(Int.max) / 2
        }
        var split: RunSplit { RunSplit(number: number, distanceMeters: distanceMeters, durationSeconds: durationSeconds) }
    }

    static func encodeRoute(_ points: [RunTrackPoint]) throws -> Data {
        let payload = Route(version: 1, points: points.map(Point.init))
        guard payload.points.allSatisfy(\.isValid) else { throw InvalidData.invalidValues }
        return try encode(payload)
    }
    static func decodeRoute(_ data: Data) throws -> [RunTrackPoint] {
        let payload = try PropertyListDecoder().decode(Route.self, from: data)
        guard payload.version == 1 else { throw InvalidData.unsupportedVersion }
        guard payload.points.allSatisfy(\.isValid) else { throw InvalidData.invalidValues }
        // Stored order and semantic IDs are authoritative. Do not run a future GPS filter here.
        return payload.points.map(\.point)
    }
    static func encodeSplits(_ splits: [RunSplit]) throws -> Data {
        let payload = Splits(version: 1, values: splits.map(Split.init))
        try validate(payload)
        return try encode(payload)
    }
    static func decodeSplits(_ data: Data) throws -> [RunSplit] {
        let payload = try PropertyListDecoder().decode(Splits.self, from: data)
        try validate(payload)
        return payload.values.map(\.split)
    }
    private static func validate(_ payload: Splits) throws {
        guard payload.version == 1 else { throw InvalidData.unsupportedVersion }
        guard payload.values.allSatisfy(\.isValid),
              payload.values.map(\.number) == payload.values.map(\.number).sorted(),
              Set(payload.values.map(\.number)).count == payload.values.count else { throw InvalidData.invalidValues }
    }
    struct StructuredWorkoutEnvelope: Codable {
        let version: Int
        let workout: StructuredWorkout
    }

    struct WorkoutResultEnvelope: Codable {
        let version: Int
        let result: StructuredWorkoutResult
    }

    struct SessionTimingEnvelope: Codable {
        let version: Int
        let timing: AuthoritativeSessionTiming
    }

    static func encodeStructuredWorkout(_ workout: StructuredWorkout) throws -> Data {
        guard workout.isValid else { throw InvalidData.invalidValues }
        return try encode(StructuredWorkoutEnvelope(version: 1, workout: workout))
    }

    static func decodeStructuredWorkout(_ data: Data) throws -> StructuredWorkout {
        let envelope = try PropertyListDecoder().decode(StructuredWorkoutEnvelope.self, from: data)
        guard envelope.version == 1 else { throw InvalidData.unsupportedVersion }
        guard envelope.workout.isValid else { throw InvalidData.invalidValues }
        return envelope.workout
    }

    static func encodeWorkoutResult(_ result: StructuredWorkoutResult) throws -> Data {
        guard result.isValid else { throw InvalidData.invalidValues }
        return try encode(WorkoutResultEnvelope(version: 1, result: result))
    }

    static func decodeWorkoutResult(_ data: Data) throws -> StructuredWorkoutResult {
        let envelope = try PropertyListDecoder().decode(WorkoutResultEnvelope.self, from: data)
        guard envelope.version == 1 else { throw InvalidData.unsupportedVersion }
        guard envelope.result.isValid else { throw InvalidData.invalidValues }
        return envelope.result
    }

    static func encodeSessionTiming(_ timing: AuthoritativeSessionTiming) throws -> Data {
        guard timing.isValid else { throw InvalidData.invalidValues }
        return try encode(SessionTimingEnvelope(version: 1, timing: timing))
    }

    static func decodeSessionTiming(_ data: Data) throws -> AuthoritativeSessionTiming {
        let envelope = try PropertyListDecoder().decode(SessionTimingEnvelope.self, from: data)
        guard envelope.version == 1 else { throw InvalidData.unsupportedVersion }
        guard envelope.timing.isValid else { throw InvalidData.invalidValues }
        return envelope.timing
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(value)
    }
}
