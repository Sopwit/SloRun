import ActivityKit
import Foundation
import Observation

nonisolated enum LiveActivityDismissalKind: Equatable, Sendable {
    case immediate
    case after(Date)
    case defaultPolicy
}

/// Abstract ActivityKit service boundary enabling deterministic unit testing without Simulator/device ActivityKit daemons.
@MainActor
protocol LiveActivityManaging: AnyObject {
    var areActivitiesEnabled: Bool { get }
    /// Returns currently existing system Live Activities mapped as `[activityID: sessionID]`.
    func existingActivities() -> [String: UUID]
    func requestActivity(
        attributes: RunLiveActivityAttributes,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) throws -> String
    func updateActivity(
        id: String,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) async
    func endActivity(
        id: String,
        finalState: RunLiveActivityAttributes.ContentState?,
        dismissal: LiveActivityDismissalKind
    ) async
}

/// Production ActivityKit adapter. Never instantiated in isolated unit-test environments unless explicitly requested.
@MainActor
final class SystemLiveActivityDriver: LiveActivityManaging {
    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func existingActivities() -> [String: UUID] {
        var result: [String: UUID] = [:]
        for activity in Activity<RunLiveActivityAttributes>.activities {
            result[activity.id] = activity.attributes.sessionID
        }
        return result
    }

    func requestActivity(
        attributes: RunLiveActivityAttributes,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) throws -> String {
        let content = ActivityContent(state: state, staleDate: staleDate)
        let activity = try Activity.request(
            attributes: attributes,
            content: content,
            pushType: nil
        )
        return activity.id
    }

    func updateActivity(
        id: String,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) async {
        await Self.performUpdate(id: id, state: state, staleDate: staleDate)
    }

    func endActivity(
        id: String,
        finalState: RunLiveActivityAttributes.ContentState?,
        dismissal: LiveActivityDismissalKind
    ) async {
        await Self.performEnd(id: id, finalState: finalState, dismissal: dismissal)
    }

    nonisolated private static func performUpdate(
        id: String,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) async {
        guard let activity = Activity<RunLiveActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let content = ActivityContent(state: state, staleDate: staleDate)
        await activity.update(content)
    }

    nonisolated private static func performEnd(
        id: String,
        finalState: RunLiveActivityAttributes.ContentState?,
        dismissal: LiveActivityDismissalKind
    ) async {
        guard let activity = Activity<RunLiveActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        let content = finalState.map { ActivityContent(state: $0, staleDate: nil) }
        let policy: ActivityUIDismissalPolicy = switch dismissal {
        case .immediate: .immediate
        case .after(let date): .after(date)
        case .defaultPolicy: .default
        }
        await activity.end(content, dismissalPolicy: policy)
    }
}

/// Pure mapper from authoritative `RunSessionModel` state into minimal `RunLiveActivityAttributes` and `ContentState`.
enum RunLiveActivityStateBuilder {
    static func makeAttributes(
        sessionID: UUID,
        options: RunOptions,
        startedAt: Date
    ) -> RunLiveActivityAttributes {
        let mode: RunLiveActivityAttributes.Mode = switch options.mode {
        case .free: .free
        case .distance: .distanceGoal
        case .duration: .durationGoal
        case .planned: .plannedWorkout
        case .structured: .structuredWorkout
        }

        let title: String?
        if let structured = options.structuredWorkout {
            title = structured.name
        } else if let planned = options.plannedWorkout {
            title = planned.title
        } else {
            title = nil
        }

        return RunLiveActivityAttributes(
            sessionID: sessionID,
            mode: mode,
            workoutTitle: title,
            startedAt: startedAt
        )
    }

    @MainActor
    static func makeContentState(
        from model: RunSessionModel,
        distanceUnit: DistanceUnit,
        redactLockScreenDetails: Bool
    ) -> RunLiveActivityAttributes.ContentState {
        let instant = model.displayInstant
        let metrics = model.tracker.metrics(at: instant)
        let sharedUnit = distanceUnit.sharedUnit
        let format = DistanceFormat(unit: distanceUnit)

        let recordingState: RunLiveActivityAttributes.RecordingState
        switch model.state {
        case .active:
            recordingState = .active
        case .paused:
            recordingState = model.pauseReason == .automatic ? .pausedAutomatic : .pausedManual
        case .finishConfirmation:
            recordingState = .finishing
        case .completed, .preparing, .countdown:
            recordingState = .ended
        }

        let activeSeconds = max(0, metrics.activeSeconds.isFinite ? metrics.activeSeconds : 0)
        let activeTimerOrigin: Date? = recordingState == .active
            ? instant.date.addingTimeInterval(-activeSeconds)
            : nil

        let latestPace: Double?
        let paceNote: String?
        switch recordingState {
        case .active:
            if model.trackingIssue != nil {
                latestPace = nil
                paceNote = String(localized: "GPS wait")
            } else if let pace = metrics.currentPaceSecondsPerKilometer, pace.isFinite, pace > 0 {
                latestPace = pace
                paceNote = nil
            } else {
                latestPace = nil
                paceNote = String(localized: "Calibrating")
            }
        case .pausedManual:
            latestPace = nil
            paceNote = String(localized: "Paused")
        case .pausedAutomatic:
            latestPace = nil
            paceNote = String(localized: "Auto-paused")
        case .finishing:
            latestPace = nil
            paceNote = String(localized: "Paused")
        case .ended:
            let completedMetrics = model.lastCompletedSnapshot?.recordedRun?.metrics ?? metrics
            latestPace = completedMetrics.averagePaceSecondsPerKilometer
            paceNote = latestPace != nil ? String(localized: "Avg pace") : nil
        }

        let goalSnapshot = makeGoalSnapshot(
            goal: model.options.goal,
            progress: model.goalProgress,
            format: format,
            sharedUnit: sharedUnit
        )

        let segmentSnapshot = makeSegmentSnapshot(
            workoutProgress: model.workoutProgress,
            sharedUnit: sharedUnit
        )

        let finalDistance = model.state == .completed
            ? (model.lastCompletedSnapshot?.distanceKilometers ?? (metrics.distanceMeters / 1_000)) * 1_000
            : max(0, metrics.distanceMeters.isFinite ? metrics.distanceMeters : 0)

        let finalActiveSeconds = model.state == .completed
            ? (model.lastCompletedSnapshot?.recordedRun?.metrics.activeSeconds ?? activeSeconds)
            : activeSeconds

        return RunLiveActivityAttributes.ContentState(
            recordingState: recordingState,
            activeDurationSeconds: finalActiveSeconds,
            activeTimerOrigin: activeTimerOrigin,
            distanceMeters: finalDistance,
            latestPaceSecondsPerKilometer: latestPace,
            paceStatusNote: paceNote,
            distanceUnit: sharedUnit,
            goalProgress: goalSnapshot,
            currentSegment: segmentSnapshot,
            capturedAt: instant.date,
            redactLockScreenDetails: redactLockScreenDetails
        )
    }

    static func makeGoalSnapshot(
        goal: RunGoal,
        progress: RunGoalProgress?,
        format: DistanceFormat,
        sharedUnit: SharedDistanceUnit
    ) -> RunLiveActivityAttributes.GoalSnapshot? {
        guard goal != .open, let progress else { return nil }
        switch goal {
        case .open:
            return nil
        case .distance(let targetMeters):
            let targetText = SharedMetricFormatter.distance(meters: targetMeters, unit: sharedUnit)
            let remText = progress.reached
                ? nil
                : String(localized: "\(SharedMetricFormatter.distance(meters: progress.remaining, unit: sharedUnit)) left")
            return RunLiveActivityAttributes.GoalSnapshot(
                kind: .distance,
                fraction: progress.fraction,
                targetDescription: targetText,
                remainingDescription: remText,
                isReached: progress.reached
            )
        case .duration(let targetSeconds):
            let targetText = SharedMetricFormatter.clock(targetSeconds)
            let remText = progress.reached
                ? nil
                : String(localized: "\(SharedMetricFormatter.clock(progress.remaining.rounded(.up))) left")
            return RunLiveActivityAttributes.GoalSnapshot(
                kind: .duration,
                fraction: progress.fraction,
                targetDescription: targetText,
                remainingDescription: remText,
                isReached: progress.reached
            )
        }
    }

    static func makeSegmentSnapshot(
        workoutProgress: StructuredWorkoutLiveProgress?,
        sharedUnit: SharedDistanceUnit
    ) -> RunLiveActivityAttributes.SegmentSnapshot? {
        guard let workoutProgress else { return nil }
        if workoutProgress.isWorkoutCompleted {
            return RunLiveActivityAttributes.SegmentSnapshot(
                stepNumber: workoutProgress.totalSteps,
                totalSteps: workoutProgress.totalSteps,
                title: String(localized: "Segments complete"),
                roleSymbol: "checkmark.seal.fill",
                remainingDescription: nil,
                repetitionLabel: nil,
                isWorkoutCompleted: true
            )
        }
        guard let step = workoutProgress.currentStep else { return nil }
        let remainingText: String?
        if let remSec = workoutProgress.remainingSeconds {
            remainingText = String(localized: "\(SharedMetricFormatter.clock(remSec.rounded(.up))) left")
        } else if let remMeters = workoutProgress.remainingMeters {
            remainingText = String(localized: "\(SharedMetricFormatter.distance(meters: remMeters, unit: sharedUnit)) left")
        } else {
            remainingText = String(localized: "Manual step")
        }

        let trimmedTitle = String(step.displayTitle.prefix(RunLiveActivityAttributes.maxTitleLength))
        return RunLiveActivityAttributes.SegmentSnapshot(
            stepNumber: step.stepIndex + 1,
            totalSteps: workoutProgress.totalSteps,
            title: trimmedTitle,
            roleSymbol: step.role.systemImage,
            remainingDescription: remainingText,
            repetitionLabel: step.repetitionSummary,
            isWorkoutCompleted: false
        )
    }
}

/// Bounded, event-driven Live Activity lifecycle controller.
///
/// Guarantees:
/// - Never creates an activity during `.preparing` or `.countdown`.
/// - Associates at most one Live Activity with `RunSessionModel.sessionID`; cleans up orphaned activities safely.
/// - Immediately updates on semantic transitions (pause, auto-pause, resume, finish check, segment change, goal completion, pace availability change).
/// - Throttles continuous GPS metric updates (`>= 8 s` or `>= 50 m` after `>= 4 s`) and suppresses no-op 1 Hz UI refresh updates.
/// - Isolates all ActivityKit failures so GPS recording, checkpointing, and run persistence are never interrupted.
@MainActor @Observable
final class RunLiveActivityController {
    nonisolated static let minimumTimeUpdateIntervalSeconds: TimeInterval = 8.0
    nonisolated static let minimumDistanceUpdateIntervalSeconds: TimeInterval = 4.0
    nonisolated static let minimumDistanceDeltaMeters: Double = 50.0
    nonisolated static let activeStaleIntervalSeconds: TimeInterval = 120.0
    nonisolated static let pausedStaleIntervalSeconds: TimeInterval = 900.0
    nonisolated static let completedRetentionSeconds: TimeInterval = 300.0

    @ObservationIgnored private let driver: any LiveActivityManaging
    private(set) var activeActivityID: String?
    private(set) var activeSessionID: UUID?
    private(set) var lastPublishedState: RunLiveActivityAttributes.ContentState?
    private(set) var lastDiagnosticMessage: String?
    @ObservationIgnored private var lastUpdateMonotonicSeconds: TimeInterval?
    @ObservationIgnored private var endedSessionIDs: Set<UUID> = []

    init(driver: (any LiveActivityManaging)? = nil) {
        let isTestOrPreview = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        self.driver = driver ?? (isTestOrPreview ? InertLiveActivityDriver() : SystemLiveActivityDriver())
    }

    var isSystemAuthorized: Bool {
        driver.areActivitiesEnabled
    }

    /// Cleans up stale or orphaned Live Activities left behind by an earlier terminated process.
    func cleanupOrphanedActivities(keepingSessionID: UUID? = nil) {
        let existing = driver.existingActivities()
        for (activityID, sessionID) in existing where sessionID != keepingSessionID {
            if activeActivityID == activityID {
                clearTracking()
            }
            Task { [driver] in
                await driver.endActivity(id: activityID, finalState: nil, dismissal: .immediate)
            }
        }
    }

    func endCurrentActivityImmediately() {
        guard let id = activeActivityID else {
            cleanupOrphanedActivities(keepingSessionID: nil)
            return
        }
        clearTracking()
        Task { [driver] in
            await driver.endActivity(id: id, finalState: nil, dismissal: .immediate)
        }
    }

    /// Synchronizes Live Activity lifecycle and state with the authoritative `RunSessionModel`.
    func sync(
        with model: RunSessionModel,
        preferences: RunPreferences
    ) {
        guard preferences.platform.liveActivitiesEnabled, driver.areActivitiesEnabled else {
            if activeActivityID != nil || !driver.existingActivities().isEmpty {
                endCurrentActivityImmediately()
            }
            return
        }

        switch model.state {
        case .preparing, .countdown:
            if activeActivityID != nil || !driver.existingActivities().isEmpty {
                endCurrentActivityImmediately()
            }

        case .active, .paused, .finishConfirmation:
            let contentState = RunLiveActivityStateBuilder.makeContentState(
                from: model,
                distanceUnit: preferences.distanceUnit,
                redactLockScreenDetails: preferences.platform.redactLiveActivityOnLockScreen
            )
            let staleDate = staleDate(for: contentState)

            // Ensure existing activity matches current sessionID; otherwise end stale ones and create/adopt once.
            if activeSessionID != model.sessionID || activeActivityID == nil {
                guard !endedSessionIDs.contains(model.sessionID) else { return }
                cleanupOrphanedActivities(keepingSessionID: model.sessionID)

                if let existingMatch = driver.existingActivities().first(where: { $0.value == model.sessionID }) {
                    activeActivityID = existingMatch.key
                    activeSessionID = model.sessionID
                    publishUpdate(
                        activityID: existingMatch.key,
                        state: contentState,
                        staleDate: staleDate,
                        monotonicSeconds: model.displayInstant.seconds
                    )
                    return
                }

                let attributes = RunLiveActivityStateBuilder.makeAttributes(
                    sessionID: model.sessionID,
                    options: model.options,
                    startedAt: model.displayInstant.date.addingTimeInterval(-contentState.activeDurationSeconds)
                )
                do {
                    let id = try driver.requestActivity(
                        attributes: attributes,
                        state: contentState,
                        staleDate: staleDate
                    )
                    activeActivityID = id
                    activeSessionID = model.sessionID
                    lastPublishedState = contentState
                    lastUpdateMonotonicSeconds = model.displayInstant.seconds
                    lastDiagnosticMessage = nil
                } catch {
                    // Never interrupt GPS recording or run session behavior.
                    lastDiagnosticMessage = String(localized: "Live Activity could not start (\(error.localizedDescription)).")
                }
                return
            }

            guard let activityID = activeActivityID else { return }
            if Self.shouldEmitUpdate(
                previous: lastPublishedState,
                lastMonotonicSeconds: lastUpdateMonotonicSeconds,
                next: contentState,
                nowMonotonicSeconds: model.displayInstant.seconds
            ) {
                publishUpdate(
                    activityID: activityID,
                    state: contentState,
                    staleDate: staleDate,
                    monotonicSeconds: model.displayInstant.seconds
                )
            }

        case .completed:
            endedSessionIDs.insert(model.sessionID)
            let finalState = RunLiveActivityStateBuilder.makeContentState(
                from: model,
                distanceUnit: preferences.distanceUnit,
                redactLockScreenDetails: preferences.platform.redactLiveActivityOnLockScreen
            )
            let retainUntil = model.displayInstant.date.addingTimeInterval(Self.completedRetentionSeconds)
            if let activityID = activeActivityID, activeSessionID == model.sessionID {
                clearTracking()
                lastPublishedState = finalState
                Task { [driver] in
                    await driver.endActivity(
                        id: activityID,
                        finalState: finalState,
                        dismissal: .after(retainUntil)
                    )
                }
            } else {
                cleanupOrphanedActivities(keepingSessionID: nil)
            }
        }
    }

    /// Pure decision rule determining whether a candidate `ContentState` warrants an ActivityKit IPC update.
    nonisolated static func shouldEmitUpdate(
        previous: RunLiveActivityAttributes.ContentState?,
        lastMonotonicSeconds: TimeInterval?,
        next: RunLiveActivityAttributes.ContentState,
        nowMonotonicSeconds: TimeInterval
    ) -> Bool {
        guard let previous else { return true }

        // 1. Immediate high-priority state transitions:
        if previous.recordingState != next.recordingState { return true }
        if previous.distanceUnit != next.distanceUnit { return true }
        if previous.redactLockScreenDetails != next.redactLockScreenDetails { return true }
        if previous.goalProgress?.isReached != next.goalProgress?.isReached { return true }
        if previous.currentSegment?.stepNumber != next.currentSegment?.stepNumber { return true }
        if previous.currentSegment?.isWorkoutCompleted != next.currentSegment?.isWorkoutCompleted { return true }
        if (previous.latestPaceSecondsPerKilometer == nil) != (next.latestPaceSecondsPerKilometer == nil) { return true }
        if previous.paceStatusNote != next.paceStatusNote { return true }

        // While paused or in finish confirmation, metrics are frozen — suppress redundant updates.
        guard next.recordingState == .active else { return false }

        // 2. Bounded throttling for continuous active metrics:
        let elapsed = lastMonotonicSeconds.map { max(0, nowMonotonicSeconds - $0) } ?? .greatestFiniteMagnitude
        let distanceDelta = abs(next.distanceMeters - previous.distanceMeters)
        let paceDelta = abs((next.latestPaceSecondsPerKilometer ?? 0) - (previous.latestPaceSecondsPerKilometer ?? 0))
        let hasMetricChange = distanceDelta >= 5.0
            || paceDelta >= 2.0
            || previous.currentSegment?.remainingDescription != next.currentSegment?.remainingDescription

        if elapsed >= minimumDistanceUpdateIntervalSeconds && distanceDelta >= minimumDistanceDeltaMeters {
            return true
        }
        if elapsed >= minimumTimeUpdateIntervalSeconds && hasMetricChange {
            return true
        }
        return false
    }

    private func publishUpdate(
        activityID: String,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?,
        monotonicSeconds: TimeInterval
    ) {
        lastPublishedState = state
        lastUpdateMonotonicSeconds = monotonicSeconds
        Task { [driver] in
            await driver.updateActivity(id: activityID, state: state, staleDate: staleDate)
        }
    }

    private func staleDate(for state: RunLiveActivityAttributes.ContentState) -> Date? {
        switch state.recordingState {
        case .active:
            state.capturedAt.addingTimeInterval(Self.activeStaleIntervalSeconds)
        case .pausedManual, .pausedAutomatic, .finishing:
            state.capturedAt.addingTimeInterval(Self.pausedStaleIntervalSeconds)
        case .ended:
            nil
        }
    }

    private func clearTracking() {
        activeActivityID = nil
        activeSessionID = nil
        lastPublishedState = nil
        lastUpdateMonotonicSeconds = nil
    }
}

/// Inert driver used automatically in test hosts and SwiftUI previews when no mock driver is injected.
@MainActor
private final class InertLiveActivityDriver: LiveActivityManaging {
    var areActivitiesEnabled: Bool { false }
    func existingActivities() -> [String: UUID] { [:] }
    func requestActivity(
        attributes: RunLiveActivityAttributes,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) throws -> String { "inert" }
    func updateActivity(id: String, state: RunLiveActivityAttributes.ContentState, staleDate: Date?) async {}
    func endActivity(id: String, finalState: RunLiveActivityAttributes.ContentState?, dismissal: LiveActivityDismissalKind) async {}
}
