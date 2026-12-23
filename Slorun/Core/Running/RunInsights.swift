import Foundation

nonisolated struct RunTiming: Equatable, Sendable {
    let totalSeconds: TimeInterval
    let activeSeconds: TimeInterval

    init?(totalSeconds: TimeInterval, activeSeconds: TimeInterval) {
        guard totalSeconds.isFinite, activeSeconds.isFinite, activeSeconds >= 0,
              totalSeconds >= activeSeconds - 0.001 else { return nil }
        self.totalSeconds = max(totalSeconds, activeSeconds)
        self.activeSeconds = activeSeconds
    }

    var pausedSeconds: TimeInterval { totalSeconds - activeSeconds }
}

/// Recorded pause or resume transition captured from the live running engine.
/// Never synthesized or inferred retroactively for historical records.
nonisolated struct RunSessionTimingEvent: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case pause
        case resume
    }

    enum Source: String, Codable, Equatable, Hashable, Sendable {
        case manual
        case automatic
    }

    let kind: Kind
    let source: Source
    let occurredAt: Date
    let monotonicOffsetSeconds: TimeInterval
    let activeSecondsAtEvent: TimeInterval

    var isValid: Bool {
        occurredAt.timeIntervalSinceReferenceDate.isFinite
            && monotonicOffsetSeconds.isFinite
            && monotonicOffsetSeconds >= 0
            && monotonicOffsetSeconds < Double(Int.max / 2)
            && activeSecondsAtEvent.isFinite
            && activeSecondsAtEvent >= 0
            && activeSecondsAtEvent <= monotonicOffsetSeconds + 0.05
    }
}

/// Authoritative session timing captured during recording, pairing monotonic durations with
/// actual recorded pause/resume events and wall-clock consistency checks.
nonisolated struct AuthoritativeSessionTiming: Codable, Equatable, Hashable, Sendable {
    static let wallClockConsistencyToleranceSeconds: TimeInterval = 1.0

    var version: Int = 1
    let totalDurationSeconds: TimeInterval
    let activeDurationSeconds: TimeInterval
    let pausedDurationSeconds: TimeInterval
    let wallClockStartedAt: Date
    let wallClockEndedAt: Date
    let events: [RunSessionTimingEvent]

    init?(
        version: Int = 1,
        totalDurationSeconds: TimeInterval,
        activeDurationSeconds: TimeInterval,
        pausedDurationSeconds: TimeInterval? = nil,
        wallClockStartedAt: Date,
        wallClockEndedAt: Date,
        events: [RunSessionTimingEvent] = []
    ) {
        guard version == 1,
              totalDurationSeconds.isFinite,
              activeDurationSeconds.isFinite,
              activeDurationSeconds >= 0,
              activeDurationSeconds < Double(Int.max / 2),
              totalDurationSeconds >= activeDurationSeconds - 0.001,
              wallClockStartedAt.timeIntervalSinceReferenceDate.isFinite,
              wallClockEndedAt.timeIntervalSinceReferenceDate.isFinite else {
            return nil
        }
        let normalizedTotal = max(totalDurationSeconds, activeDurationSeconds)
        let computedPaused = normalizedTotal - activeDurationSeconds
        let resolvedPaused = pausedDurationSeconds ?? computedPaused
        guard resolvedPaused.isFinite,
              resolvedPaused >= -0.001,
              abs(resolvedPaused - computedPaused) <= 0.05 else {
            return nil
        }

        self.version = version
        self.totalDurationSeconds = normalizedTotal
        self.activeDurationSeconds = activeDurationSeconds
        self.pausedDurationSeconds = max(0, resolvedPaused)
        self.wallClockStartedAt = wallClockStartedAt
        self.wallClockEndedAt = wallClockEndedAt
        self.events = events

        guard isValid else { return nil }
    }

    var runTiming: RunTiming? {
        RunTiming(totalSeconds: totalDurationSeconds, activeSeconds: activeDurationSeconds)
    }

    var isValid: Bool {
        guard version == 1,
              totalDurationSeconds.isFinite,
              activeDurationSeconds.isFinite,
              pausedDurationSeconds.isFinite,
              activeDurationSeconds >= 0,
              activeDurationSeconds < Double(Int.max / 2),
              totalDurationSeconds >= activeDurationSeconds - 0.001,
              pausedDurationSeconds >= 0,
              abs((totalDurationSeconds - activeDurationSeconds) - pausedDurationSeconds) <= 0.05,
              wallClockStartedAt.timeIntervalSinceReferenceDate.isFinite,
              wallClockEndedAt.timeIntervalSinceReferenceDate.isFinite,
              events.allSatisfy(\.isValid) else {
            return false
        }

        var expectedKind: RunSessionTimingEvent.Kind = .pause
        var previousOffset: TimeInterval = 0
        var previousActive: TimeInterval = 0

        for event in events {
            guard event.kind == expectedKind else { return false }
            guard event.monotonicOffsetSeconds + 0.001 >= previousOffset,
                  event.monotonicOffsetSeconds <= totalDurationSeconds + 0.05,
                  event.activeSecondsAtEvent + 0.001 >= previousActive,
                  event.activeSecondsAtEvent <= activeDurationSeconds + 0.05 else {
                return false
            }
            previousOffset = event.monotonicOffsetSeconds
            previousActive = event.activeSecondsAtEvent
            expectedKind = (expectedKind == .pause) ? .resume : .pause
        }
        return true
    }

    /// True when wall-clock start, pause/resume event timestamps, and finish date align monotonically
    /// with the ContinuousClock durations without a mid-session system clock adjustment.
    var isWallClockConsistent: Bool {
        guard isValid else { return false }
        let wallTotal = wallClockEndedAt.timeIntervalSince(wallClockStartedAt)
        guard wallTotal.isFinite,
              wallTotal >= 0,
              abs(wallTotal - totalDurationSeconds) <= Self.wallClockConsistencyToleranceSeconds else {
            return false
        }

        var cursorDate = wallClockStartedAt
        var isRunning = true
        var wallActiveSum: TimeInterval = 0

        for event in events {
            guard event.occurredAt >= cursorDate,
                  event.occurredAt <= wallClockEndedAt else {
                return false
            }
            if isRunning {
                wallActiveSum += event.occurredAt.timeIntervalSince(cursorDate)
            }
            cursorDate = event.occurredAt
            isRunning = (event.kind == .resume)
        }

        if isRunning {
            wallActiveSum += wallClockEndedAt.timeIntervalSince(cursorDate)
        }

        return abs(wallActiveSum - activeDurationSeconds) <= Self.wallClockConsistencyToleranceSeconds
    }
}

nonisolated struct RunSplitInsights: Equatable, Sendable {
    let completed: Int
    let validPaces: Int
    let fastest: RunSplit?
    let slowest: RunSplit?

    init(splits: [RunSplit]) {
        completed = splits.count
        let valid = splits.filter {
            $0.distanceMeters.isFinite && $0.distanceMeters == RunTracker.splitLengthMeters
            && $0.durationSeconds.isFinite && $0.durationSeconds > 0 && $0.paceSecondsPerKilometer.isFinite
        }
        validPaces = valid.count
        fastest = valid.min { $0.durationSeconds < $1.durationSeconds }
        slowest = valid.max { $0.durationSeconds < $1.durationSeconds }
    }
}
