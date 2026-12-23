import Foundation

/// Presentation adapter for explicit fixtures, live metrics, and real completed recordings.
struct RunSessionSnapshot {
    struct Split: Identifiable {
        let id: Int
        let distanceKilometers: Double
        let durationSeconds: Int
        var exactDurationSeconds: Double? = nil
        var paceSecondsPerKilometer: Double? {
            guard distanceKilometers > 0 else { return nil }
            let duration = exactDurationSeconds ?? Double(durationSeconds)
            let value = duration / distanceKilometers
            return value.isFinite && value > 0 ? value : nil
        }
        var pace: String {
            guard let paceSecondsPerKilometer else { return "—" }
            return RunSessionSnapshot.clock(Int(paceSecondsPerKilometer.rounded()))
        }
    }

    let date: Date
    let distanceKilometers: Double
    let currentPaceSecondsPerKilometer: Int?
    let elapsedSeconds: Int
    let heartRate: Int?
    let splits: [Split]
    var goal: RunGoal? = nil
    var plannedWorkout: PlannedRunContext?
    var structuredWorkoutName: String? = nil
    var structuredWorkoutResult: StructuredWorkoutResult? = nil
    var workoutResultIssue: String? = nil
    var timing: RunTiming?
    var authoritativeTiming: AuthoritativeSessionTiming? = nil
    var timingIssue: String? = nil

    var splitInsights: RunSplitInsights? {
        guard splitIssue == nil, let recordedRun else { return nil }
        return RunSplitInsights(splits: recordedRun.splits)
    }

    var recordedClockSpan: TimeInterval? {
        guard let recordedRun else { return nil }
        let span = recordedRun.endedAt.timeIntervalSince(recordedRun.startedAt)
        return RunTiming(totalSeconds: span, activeSeconds: recordedRun.metrics.activeSeconds)?.totalSeconds
    }
    var goalIssue: String?
    var healthState: HealthExportState = .notConfigured
    var storedID: UUID?
    var routeIssue: String?
    var splitIssue: String?
    var isSample = true
    var recordedRun: RecordedRun? = nil
    var elevationGainMeters: Double? = nil
    var elevationIsComplete = false

    init(date: Date, distanceKilometers: Double, currentPaceSecondsPerKilometer: Int?,
         elapsedSeconds: Int, heartRate: Int?, splits: [Split]) {
        self.date = date
        self.distanceKilometers = distanceKilometers
        self.currentPaceSecondsPerKilometer = currentPaceSecondsPerKilometer
        self.elapsedSeconds = elapsedSeconds
        self.heartRate = heartRate
        self.splits = splits
    }

    init(metrics: RunMetrics, date: Date) {
        self.init(date: date, distanceKilometers: metrics.distanceMeters / 1000,
                  currentPaceSecondsPerKilometer: Self.paceValue(metrics.currentPaceSecondsPerKilometer),
                  elapsedSeconds: Int(metrics.activeSeconds), heartRate: nil, splits: [])
        isSample = false
        elevationGainMeters = metrics.elevationGainMeters
        elevationIsComplete = metrics.elevationIsComplete
    }

    init(recorded: RecordedRun) {
        self.init(date: recorded.startedAt, distanceKilometers: recorded.metrics.distanceMeters / 1000,
                  currentPaceSecondsPerKilometer: nil, elapsedSeconds: Int(recorded.metrics.activeSeconds),
                  heartRate: nil, splits: recorded.splits.map {
            // Domain splits retain fractional seconds; rounding happens only for display.
            Split(id: $0.number, distanceKilometers: $0.distanceMeters / 1000,
                  durationSeconds: Int($0.durationSeconds.rounded()),
                  exactDurationSeconds: $0.durationSeconds)
        })
        isSample = false
        recordedRun = recorded
        elevationGainMeters = recorded.metrics.elevationGainMeters
        elevationIsComplete = recorded.metrics.elevationIsComplete
    }

    var goalProgress: RunGoalProgress? {
        goal?.progress(distanceMeters: recordedRun?.metrics.distanceMeters ?? distanceKilometers * 1000,
                       activeSeconds: recordedRun?.metrics.activeSeconds ?? Double(elapsedSeconds))
    }
    var distance: String { distanceKilometers.formatted(.number.precision(.fractionLength(2))) }
    var currentPace: String { currentPaceSecondsPerKilometer.map(Self.clock) ?? "—" }
    var averagePace: String {
        let pace = recordedRun?.metrics.averagePaceSecondsPerKilometer
            ?? (distanceKilometers > 0 && elapsedSeconds > 0 ? Double(elapsedSeconds) / distanceKilometers : nil)
        return Self.paceValue(pace).map(Self.clock) ?? "—"
    }
    var elapsedTime: String { Self.clock(elapsedSeconds) }

    private static func paceValue(_ seconds: Double?) -> Int? {
        guard let seconds, seconds.isFinite, seconds > 0, seconds < Double(Int.max) else { return nil }
        return Int(seconds.rounded())
    }
    static func clock(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remainder = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%d:%02d", minutes, remainder)
    }
}
