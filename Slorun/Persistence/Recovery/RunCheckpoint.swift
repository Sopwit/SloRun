import Foundation

/// Review DTO, not a restorable RunTracker or a continuously recorded/completed run.
nonisolated struct RunCheckpoint: Codable, Sendable {
    enum Phase: String, Codable, Sendable { case active, pausedManual, pausedAutomatic, finishConfirmation, finishedPendingSave }
    var version = 1
    let sessionID: UUID
    let phase: Phase
    let startedAt: Date
    let capturedAt: Date
    let activeSeconds: Double
    let distanceMeters: Double
    let goal: RunGoal
    let routeData: Data
    let splitData: Data
    let routeTruncated: Bool
    let splitsTruncated: Bool
    static let maximumPoints = 5_000
    static let maximumSplits = 1_000
    static let maximumBytes = 2 * 1024 * 1024

    init(sessionID: UUID, phase: Phase, run: RecordedRun, goal: RunGoal) throws {
        self.sessionID = sessionID; self.phase = phase; startedAt = run.startedAt; capturedAt = run.endedAt
        activeSeconds = run.metrics.activeSeconds; distanceMeters = run.metrics.distanceMeters; self.goal = goal
        routeTruncated = run.route.count > Self.maximumPoints; splitsTruncated = run.splits.count > Self.maximumSplits
        routeData = try RunPayloadCodec.encodeRoute(Array(run.route.suffix(Self.maximumPoints)))
        splitData = try RunPayloadCodec.encodeSplits(Array(run.splits.prefix(Self.maximumSplits)))
        try validate()
    }
    func validate() throws {
        guard version == 1, startedAt.timeIntervalSinceReferenceDate.isFinite, capturedAt.timeIntervalSinceReferenceDate.isFinite,
              activeSeconds.isFinite, (0..<Double(Int.max / 2)).contains(activeSeconds),
              distanceMeters.isFinite, distanceMeters >= 0, goal.isValid,
              routeData.count <= Self.maximumBytes, splitData.count <= Self.maximumBytes else { throw Invalid() }
        let route = try RunPayloadCodec.decodeRoute(routeData), splits = try RunPayloadCodec.decodeSplits(splitData)
        guard route.count <= Self.maximumPoints, splits.count <= Self.maximumSplits,
              route.allSatisfy({ $0.activeSeconds <= activeSeconds }),
              zip(route, route.dropFirst()).allSatisfy({ $0.activeSeconds <= $1.activeSeconds && $0.segment <= $1.segment }),
              splits.reduce(0, { $0 + $1.distanceMeters }) <= distanceMeters + 0.01,
              splits.reduce(0, { $0 + $1.durationSeconds }) <= activeSeconds + 0.01 else { throw Invalid() }
    }
    struct Invalid: Error {}
    func encode() throws -> Data {
        try validate()
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw Invalid() }
        return data
    }
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw Invalid() }
        let value = try PropertyListDecoder().decode(Self.self, from: data)
        try value.validate(); return value
    }
}
