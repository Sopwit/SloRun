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
