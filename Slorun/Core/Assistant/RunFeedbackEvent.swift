import Foundation

nonisolated enum FeedbackPriority: Int, Comparable, Sendable {
    case low = 1
    case normal = 2
    case high = 3
    case critical = 4

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

nonisolated struct RunFeedbackMetricsSnapshot: Equatable, Sendable {
    let distanceMeters: Double
    let activeSeconds: TimeInterval
    let averagePaceSecondsPerKilometer: Double?
    let currentPaceSecondsPerKilometer: Double?
    let goal: RunGoal
    let goalProgress: RunGoalProgress?

    init(metrics: RunMetrics, goal: RunGoal, goalProgress: RunGoalProgress?) {
        distanceMeters = metrics.distanceMeters
        activeSeconds = metrics.activeSeconds
        averagePaceSecondsPerKilometer = metrics.averagePaceSecondsPerKilometer
        currentPaceSecondsPerKilometer = metrics.currentPaceSecondsPerKilometer
        self.goal = goal
        self.goalProgress = goalProgress
    }

    init(
        distanceMeters: Double = 0,
        activeSeconds: TimeInterval = 0,
        averagePaceSecondsPerKilometer: Double? = nil,
        currentPaceSecondsPerKilometer: Double? = nil,
        goal: RunGoal = .open,
        goalProgress: RunGoalProgress? = nil
    ) {
        self.distanceMeters = distanceMeters
        self.activeSeconds = activeSeconds
        self.averagePaceSecondsPerKilometer = averagePaceSecondsPerKilometer
        self.currentPaceSecondsPerKilometer = currentPaceSecondsPerKilometer
        self.goal = goal
        self.goalProgress = goalProgress
    }
}

nonisolated struct RunFeedbackEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case countdownCompleted
        case sessionStarted
        case distanceMilestone(index: Int, distanceMeters: Double)
        case timeMilestone(index: Int, activeSeconds: TimeInterval)
        case goalProgressMilestone(percent: Int)
        case goalAchieved
        case pausedManually
        case pausedAutomatically
        case resumedManually
        case resumedAutomatically
        case gpsDegraded
        case gpsRestored
        case sessionCompleted
        case structuredWorkoutStarted(workoutName: String, firstStep: ExpandedWorkoutStep)
        case workoutSegmentStarted(step: ExpandedWorkoutStep)
        case workoutSegmentApproaching(step: ExpandedWorkoutStep, remainingSeconds: TimeInterval?, remainingMeters: Double?)
        case workoutSegmentCompleted(role: WorkoutSegmentRole, nextStep: ExpandedWorkoutStep?)
        case workoutRepetitionChanged(step: ExpandedWorkoutStep)
        case workoutPaceStatus(status: TargetPaceStatus, targetPace: TargetPaceRange)
        case structuredWorkoutCompleted(workoutName: String, completedSegments: Int, skippedSegments: Int)
    }

    let sessionID: UUID
    let occurredAt: TimeInterval
    let kind: Kind
    let metrics: RunFeedbackMetricsSnapshot

    var priority: FeedbackPriority {
        switch kind {
        case .sessionCompleted:
            .critical
        case .sessionStarted, .goalAchieved, .pausedManually, .pausedAutomatically, .resumedManually, .resumedAutomatically,
             .structuredWorkoutStarted, .workoutSegmentStarted, .workoutSegmentCompleted, .structuredWorkoutCompleted:
            .high
        case .distanceMilestone, .timeMilestone, .goalProgressMilestone, .countdownCompleted,
             .workoutSegmentApproaching, .workoutRepetitionChanged:
            .normal
        case .gpsDegraded, .gpsRestored, .workoutPaceStatus:
            .low
        }
    }

    var deduplicationKey: String {
        let prefix = sessionID.uuidString
        switch kind {
        case .countdownCompleted: return "\(prefix):countdown-completed"
        case .sessionStarted: return "\(prefix):session-started"
        case .distanceMilestone(let index, _): return "\(prefix):distance-\(index)"
        case .timeMilestone(let index, _): return "\(prefix):time-\(index)"
        case .goalProgressMilestone(let percent): return "\(prefix):goal-progress-\(percent)"
        case .goalAchieved: return "\(prefix):goal-achieved"
        case .pausedManually: return "\(prefix):paused-manual-\(Int(occurredAt))"
        case .pausedAutomatically: return "\(prefix):paused-auto-\(Int(occurredAt))"
        case .resumedManually: return "\(prefix):resumed-manual-\(Int(occurredAt))"
        case .resumedAutomatically: return "\(prefix):resumed-auto-\(Int(occurredAt))"
        case .gpsDegraded: return "\(prefix):gps-degraded-\(Int(occurredAt / 10))"
        case .gpsRestored: return "\(prefix):gps-restored-\(Int(occurredAt / 10))"
        case .sessionCompleted: return "\(prefix):session-completed"
        case .structuredWorkoutStarted: return "\(prefix):workout-started"
        case .workoutSegmentStarted(let step): return "\(prefix):workout-segment-started-\(step.stepIndex)"
        case .workoutSegmentApproaching(let step, _, _): return "\(prefix):workout-segment-approaching-\(step.stepIndex)"
        case .workoutSegmentCompleted(_, let nextStep):
            return "\(prefix):workout-segment-completed-next-\(nextStep?.stepIndex ?? -1)"
        case .workoutRepetitionChanged(let step):
            return "\(prefix):workout-rep-\(step.stepIndex)-\(step.repetitionIndex ?? 0)"
        case .workoutPaceStatus(let status, _):
            return "\(prefix):workout-pace-\(status.rawValue)-\(Int(occurredAt / 15))"
        case .structuredWorkoutCompleted: return "\(prefix):workout-completed"
        }
    }
}

/// Deterministic, session-scoped tracker that derives feedback events from authoritative run metrics.
/// Never mutates GPS measurements, distance, or elapsed time.
nonisolated struct FeedbackMilestoneTracker: Sendable {
    static let gpsAnnouncementCooldownSeconds: TimeInterval = 20

    private(set) var sessionID: UUID?
    private var lastDistanceMilestoneIndex = 0
    private var lastTimeMilestoneIndex = 0
    private var announcedGoalHalfway = false
    private var announcedGoalAchieved = false
    private var hasSeenGoodGPS = false
    private var lastAnnouncedGPSDegraded = false
    private var lastGPSAnnouncementAt: TimeInterval?

    mutating func reset(sessionID: UUID) {
        self.sessionID = sessionID
        lastDistanceMilestoneIndex = 0
        lastTimeMilestoneIndex = 0
        announcedGoalHalfway = false
        announcedGoalAchieved = false
        hasSeenGoodGPS = false
        lastAnnouncedGPSDegraded = false
        lastGPSAnnouncementAt = nil
    }

    mutating func evaluateActiveUpdate(
        sessionID: UUID,
        at seconds: TimeInterval,
        metrics: RunFeedbackMetricsSnapshot,
        preferences: AssistantPreferences,
        hasGPSIssue: Bool
    ) -> [RunFeedbackEvent] {
        guard self.sessionID == sessionID else { return [] }
        var emitted: [RunFeedbackEvent] = []

        // 1. Check goal completion first so simultaneous distance/time milestones can be consolidated.
        var achievedGoalThisTick = false
        if let progress = metrics.goalProgress {
            if progress.reached, !announcedGoalAchieved {
                announcedGoalAchieved = true
                announcedGoalHalfway = true
                achievedGoalThisTick = true
                if preferences.goalCompletionAnnouncements {
                    emitted.append(RunFeedbackEvent(sessionID: sessionID, occurredAt: seconds, kind: .goalAchieved, metrics: metrics))
                }
            } else if !progress.reached, !announcedGoalHalfway, progress.fraction >= 0.5 {
                announcedGoalHalfway = true
                if preferences.goalProgressAnnouncements {
                    emitted.append(RunFeedbackEvent(sessionID: sessionID, occurredAt: seconds, kind: .goalProgressMilestone(percent: 50), metrics: metrics))
                }
            }
        }

        // 2. Distance interval crossings (handles skipped thresholds by advancing to the latest crossed index).
        if let intervalMeters = preferences.distanceInterval.meters,
           intervalMeters > 0,
           metrics.distanceMeters.isFinite,
           metrics.distanceMeters >= intervalMeters {
            let currentIndex = Int(floor(metrics.distanceMeters / intervalMeters))
            if currentIndex > lastDistanceMilestoneIndex {
                lastDistanceMilestoneIndex = currentIndex
                if !achievedGoalThisTick {
                    emitted.append(RunFeedbackEvent(
                        sessionID: sessionID,
                        occurredAt: seconds,
                        kind: .distanceMilestone(index: currentIndex, distanceMeters: Double(currentIndex) * intervalMeters),
                        metrics: metrics
                    ))
                }
            }
        }

        // 3. Active-time interval crossings (paused time never advances activeSeconds).
        if let intervalSeconds = preferences.timeInterval.seconds,
           intervalSeconds > 0,
           metrics.activeSeconds.isFinite,
           metrics.activeSeconds >= intervalSeconds {
            let currentIndex = Int(floor(metrics.activeSeconds / intervalSeconds))
            if currentIndex > lastTimeMilestoneIndex {
                lastTimeMilestoneIndex = currentIndex
                if !achievedGoalThisTick {
                    emitted.append(RunFeedbackEvent(
                        sessionID: sessionID,
                        occurredAt: seconds,
                        kind: .timeMilestone(index: currentIndex, activeSeconds: Double(currentIndex) * intervalSeconds),
                        metrics: metrics
                    ))
                }
            }
        }

        // 4. GPS degraded / restored transitions with debounce cooldown.
        if !hasGPSIssue {
            if hasSeenGoodGPS, lastAnnouncedGPSDegraded {
                if canAnnounceGPS(at: seconds) {
                    lastAnnouncedGPSDegraded = false
                    lastGPSAnnouncementAt = seconds
                    if preferences.gpsStatusAnnouncements {
                        emitted.append(RunFeedbackEvent(sessionID: sessionID, occurredAt: seconds, kind: .gpsRestored, metrics: metrics))
                    }
                }
            }
            hasSeenGoodGPS = true
        } else if hasSeenGoodGPS, !lastAnnouncedGPSDegraded {
            if canAnnounceGPS(at: seconds) {
                lastAnnouncedGPSDegraded = true
                lastGPSAnnouncementAt = seconds
                if preferences.gpsStatusAnnouncements {
                    emitted.append(RunFeedbackEvent(sessionID: sessionID, occurredAt: seconds, kind: .gpsDegraded, metrics: metrics))
                }
            }
        }

        return emitted
    }

    private func canAnnounceGPS(at seconds: TimeInterval) -> Bool {
        guard let lastGPSAnnouncementAt else { return true }
        return seconds - lastGPSAnnouncementAt >= Self.gpsAnnouncementCooldownSeconds
    }
}
