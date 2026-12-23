import ActivityKit
import Foundation

/// Lightweight, privacy-preserving ActivityKit model for an ongoing SloRun session.
///
/// Explicitly excludes:
/// - GPS coordinates or polylines
/// - Personal identifying profile details
/// - HealthKit measurements
/// - Large workout payloads (content state remains ~250–350 bytes, well below ActivityKit's 4 KB ceiling)
nonisolated struct RunLiveActivityAttributes: ActivityAttributes, Equatable, Hashable, Sendable {
    static let maxTitleLength = 48

    enum Mode: String, Codable, Equatable, Hashable, Sendable {
        case free
        case distanceGoal
        case durationGoal
        case plannedWorkout
        case structuredWorkout

        var title: String {
            switch self {
            case .free: String(localized: "Free Run")
            case .distanceGoal: String(localized: "Distance Goal")
            case .durationGoal: String(localized: "Duration Goal")
            case .plannedWorkout: String(localized: "Planned Workout")
            case .structuredWorkout: String(localized: "Structured Workout")
            }
        }

        var symbolName: String {
            switch self {
            case .free: "figure.run"
            case .distanceGoal: "flag.checkered"
            case .durationGoal: "timer"
            case .plannedWorkout: "calendar"
            case .structuredWorkout: "repeat"
            }
        }
    }

    enum RecordingState: String, Codable, Equatable, Hashable, Sendable {
        case active
        case pausedManual
        case pausedAutomatic
        case finishing
        case ended

        var isRunning: Bool { self == .active }
        var isPaused: Bool { self == .pausedManual || self == .pausedAutomatic || self == .finishing }

        var badgeTitle: String {
            switch self {
            case .active: String(localized: "Running")
            case .pausedManual: String(localized: "Paused")
            case .pausedAutomatic: String(localized: "Auto-Paused")
            case .finishing: String(localized: "Finish Check")
            case .ended: String(localized: "Finished")
            }
        }

        var compactSymbolName: String {
            switch self {
            case .active: "figure.run"
            case .pausedManual, .pausedAutomatic: "pause.fill"
            case .finishing: "stop.circle"
            case .ended: "checkmark.circle.fill"
            }
        }
    }

    struct GoalSnapshot: Codable, Equatable, Hashable, Sendable {
        enum Kind: String, Codable, Equatable, Hashable, Sendable {
            case distance
            case duration
        }

        let kind: Kind
        /// Clamped to `0...1`.
        let fraction: Double
        let targetDescription: String
        let remainingDescription: String?
        let isReached: Bool
    }

    struct SegmentSnapshot: Codable, Equatable, Hashable, Sendable {
        /// 1-based current step number (`1...totalSteps`).
        let stepNumber: Int
        let totalSteps: Int
        let title: String
        let roleSymbol: String
        let remainingDescription: String?
        let repetitionLabel: String?
        let isWorkoutCompleted: Bool
    }

    struct ContentState: Codable, Equatable, Hashable, Sendable {
        let recordingState: RecordingState
        /// Authoritative active running duration (`RunTracker.elapsed(at:)`), never wall-clock span.
        let activeDurationSeconds: TimeInterval
        /// Present ONLY when `recordingState == .active`: equals `capturedAt.addingTimeInterval(-activeDurationSeconds)`
        /// so SwiftUI `Text(timerInterval:)` advances 1:1 with real active time and freezes (`nil`) immediately on pause.
        let activeTimerOrigin: Date?
        /// Authoritative accepted GPS distance in meters.
        let distanceMeters: Double
        /// Latest valid rolling pace in seconds per kilometer, or `nil` when paused, acquiring GPS, or stale.
        let latestPaceSecondsPerKilometer: Double?
        /// Honest status note when pace is unavailable (e.g. `"GPS wait"` or `"Paused"`).
        let paceStatusNote: String?
        let distanceUnit: SharedDistanceUnit
        let goalProgress: GoalSnapshot?
        let currentSegment: SegmentSnapshot?
        /// Wall-clock timestamp at which this state snapshot was captured.
        let capturedAt: Date
        /// When `true`, hides workout names and goal details on Lock Screen surfaces.
        let redactLockScreenDetails: Bool

        /// Closed date range suitable for `Text(timerInterval:countsDown: false)` when `recordingState == .active`.
        var liveTimerInterval: ClosedRange<Date>? {
            guard recordingState == .active, let origin = activeTimerOrigin else { return nil }
            // ActivityKit allows Live Activities up to 8–12 hours; cap upper bound cleanly at +12h from origin.
            let upper = origin.addingTimeInterval(max(43_200, activeDurationSeconds + 43_200))
            return origin <= upper ? (origin...upper) : nil
        }
    }

    let sessionID: UUID
    let mode: Mode
    let workoutTitle: String?
    let startedAt: Date

    init(
        sessionID: UUID,
        mode: Mode,
        workoutTitle: String? = nil,
        startedAt: Date
    ) {
        self.sessionID = sessionID
        self.mode = mode
        let trimmed = workoutTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            self.workoutTitle = String(trimmed.prefix(Self.maxTitleLength))
        } else {
            self.workoutTitle = nil
        }
        self.startedAt = startedAt
    }

    func displayHeader(redacted: Bool) -> String {
        if redacted {
            return String(localized: "SloRun Session")
        }
        return workoutTitle ?? mode.title
    }
}
