import Foundation
import Observation

@MainActor @Observable
final class RunSessionModel {
    enum State: Equatable {
        case preparing, countdown, active, paused, finishConfirmation, completed
    }
    enum SaveState: Equatable {
        case notSaved, saving, saved(UUID), failed(String)
    }
    enum PauseReason { case manual, automatic }
    private(set) var sessionID = UUID()
    private(set) var options = RunOptions()
    private var automaticResumeAt: TimeInterval?
    private(set) var pauseReason: PauseReason = .manual
    private(set) var milestones: [RunMilestone] = []
    @ObservationIgnored private var deliveredMilestones = 0
    private(set) var feedbackEvents: [RunFeedbackEvent] = []
    @ObservationIgnored private var deliveredFeedbackEvents = 0
    @ObservationIgnored private var feedbackTracker = FeedbackMilestoneTracker()
    @ObservationIgnored private var autoPausePolicy = AutoPausePolicy()
    @ObservationIgnored private var resumeProbe: LocationSample?
    private(set) var saveState: SaveState = .notSaved
    @ObservationIgnored private let store: (any RunSaving)?
    @ObservationIgnored private let canStart: @MainActor () -> Bool
    @ObservationIgnored private let checkpoints: RunCheckpointStore?
    @ObservationIgnored private var pendingSaveID: UUID?
    /// Optional observer notified on session lifecycle transitions and accepted GPS updates (e.g., Live Activity sync).
    @ObservationIgnored var onSessionLifecycleChange: (@MainActor (RunSessionModel) -> Void)?

    enum Readiness: Equatable {
        case permissionRequired, denied, restricted, reducedAccuracy, acquiring, poorAccuracy, unavailable, ready
        var title: String {
            switch self {
            case .permissionRequired: "Location permission required"
            case .denied: "Location access denied"
            case .restricted: "Location access restricted"
            case .reducedAccuracy: "Precise Location required"
            case .acquiring: "Acquiring location"
            case .poorAccuracy: "Waiting for better GPS accuracy"
            case .unavailable: "Location unavailable"
            case .ready: "Ready to run"
            }
        }
        var explanation: String {
            switch self {
            case .permissionRequired: "Allow location access to record an outdoor run. Permission is requested only when you choose Enable Location."
            case .denied: "Allow location access in Settings. If Location Services is off, enable it in Privacy & Security."
            case .restricted: "Location access is restricted on this iPhone. Check device restrictions in Settings."
            case .reducedAccuracy: "Enable Precise Location for Slorun in Settings so distance and pace can be recorded accurately."
            case .acquiring: "Check GPS outdoors. Start becomes available after a recent, accurate location fix."
            case .poorAccuracy: "Move to an open area outdoors. GPS accuracy must be within 30 meters."
            case .unavailable: "GPS is temporarily unavailable. Check Location Services and try again outdoors."
            case .ready: "GPS is ready. Recording begins after the countdown."
            }
        }
    }
    enum CountdownStep: Int, CaseIterable {
        case three, two, one, go
        var display: String {
            switch self {
            case .three: "3"
            case .two: "2"
            case .one: "1"
            case .go: "GO"
            }
        }
    }

    private(set) var state: State = .preparing
    private(set) var countdownStep: CountdownStep = .three
    private(set) var tracker = RunTracker()
    private(set) var workoutEngine: StructuredWorkoutEngine?
    private(set) var routeGeometry = RunRouteGeometry()
    private(set) var lastCompletedSnapshot: RunSessionSnapshot?
    private(set) var displayInstant: RunInstant
    @ObservationIgnored let location: any RunLocationSource
    @ObservationIgnored private let clock: @MainActor () -> RunInstant
    @ObservationIgnored private var readinessSample: LocationSample?
    @ObservationIgnored private var checkingGPS = false

    init(location: (any RunLocationSource)? = nil, store: (any RunSaving)? = nil, checkpoints: RunCheckpointStore? = nil, canStart: @escaping @MainActor () -> Bool = { true }, clock: @escaping @MainActor () -> RunInstant = RunInstant.clock()) {
        self.checkpoints = checkpoints
        self.canStart = canStart
        self.store = store
        self.location = location ?? LocationService()
        self.clock = clock
        displayInstant = clock()
        self.location.onSample = { [weak self] sample in self?.receive(sample) }
        self.location.onInterruption = { [weak self] in
            guard let self else { return }
            self.readinessSample = nil
            self.tracker.interruptLocation()
            self.autoPausePolicy.invalidate()
            self.resumeProbe = nil
            self.refresh()
            self.onSessionLifecycleChange?(self)
        }
    }

    var readiness: Readiness {
        switch location.authorization {
        case .notDetermined: return .permissionRequired
        case .denied: return .denied
        case .restricted: return .restricted
        case .reducedAccuracy: return .reducedAccuracy
        case .precise: break
        }
        if location.issue != nil { return .unavailable }
        if let latest = location.latestSample,
           LocationFilter().rejection(for: latest, now: displayInstant.date) == .accuracy { return .poorAccuracy }
        guard checkingGPS, let sample = readinessSample,
              LocationFilter().rejection(for: sample, now: displayInstant.date) == nil else { return .acquiring }
        return .ready
    }
    var isCheckingGPS: Bool { checkingGPS }
    var snapshot: RunSessionSnapshot {
        if state == .completed, let lastCompletedSnapshot { return lastCompletedSnapshot }
        var snapshot = RunSessionSnapshot(metrics: tracker.metrics(at: displayInstant), date: displayInstant.date)
        snapshot.goal = options.goal
        return snapshot
    }
    var goalProgress: RunGoalProgress? {
        let metrics = tracker.metrics(at: displayInstant)
        return options.goal.progress(distanceMeters: metrics.distanceMeters, activeSeconds: metrics.activeSeconds)
    }
    var goalEstimate: RunGoalEstimate? {
        guard state == .active, trackingIssue == nil else { return nil }
        return goalProgress?.estimate(at: displayInstant.date, stablePace: tracker.stableGoalPace(at: displayInstant),
                                      activelyTracking: true)
    }

    var workoutProgress: StructuredWorkoutLiveProgress? {
        guard let workoutEngine else { return nil }
        return workoutEngine.progress(using: tracker.metrics(at: displayInstant))
    }

    func completeCurrentWorkoutSegment() {
        guard state == .active || state == .paused, workoutEngine != nil else { return }
        refresh()
        let live = tracker.metrics(at: displayInstant)
        guard let transitions = workoutEngine?.completeCurrentSegment(metrics: live) else { return }
        emitWorkoutTransitions(transitions)
        captureCheckpoint(force: true)
        onSessionLifecycleChange?(self)
    }

    func skipCurrentWorkoutSegment() {
        guard state == .active || state == .paused, workoutEngine != nil else { return }
        refresh()
        let live = tracker.metrics(at: displayInstant)
        guard let transitions = workoutEngine?.skipCurrentSegment(metrics: live) else { return }
        emitWorkoutTransitions(transitions)
        captureCheckpoint(force: true)
        onSessionLifecycleChange?(self)
    }

    var recentlyAutoResumed: Bool {
        guard state == .active, let automaticResumeAt else { return false }
        return (0...8).contains(displayInstant.seconds - automaticResumeAt)
    }

    var recentMilestone: RunMilestone? {
        guard options.kilometerAlerts, state == .active || state == .paused,
              let event = milestones.last, (0...8).contains(displayInstant.seconds - event.occurredAt) else { return nil }
        return event
    }
    func takeNextMilestoneNotification() -> RunMilestone? {
        guard options.kilometerAlerts, state == .active || state == .paused,
              deliveredMilestones < milestones.count else { return nil }
        let event = milestones[deliveredMilestones]
        deliveredMilestones += 1
        return event
    }
    func takeNextFeedbackEvent() -> RunFeedbackEvent? {
        guard deliveredFeedbackEvents < feedbackEvents.count else { return nil }
        let event = feedbackEvents[deliveredFeedbackEvents]
        deliveredFeedbackEvents += 1
        return event
    }
    private func currentFeedbackMetrics() -> RunFeedbackMetricsSnapshot {
        let live = tracker.metrics(at: displayInstant)
        let progress = options.goal.progress(distanceMeters: live.distanceMeters, activeSeconds: live.activeSeconds)
        return RunFeedbackMetricsSnapshot(metrics: live, goal: options.goal, goalProgress: progress)
    }
    private func emitFeedback(_ kind: RunFeedbackEvent.Kind, metrics: RunFeedbackMetricsSnapshot? = nil) {
        let event = RunFeedbackEvent(
            sessionID: sessionID,
            occurredAt: displayInstant.seconds,
            kind: kind,
            metrics: metrics ?? currentFeedbackMetrics()
        )
        feedbackEvents.append(event)
    }
    private func evaluateActiveFeedback() {
        guard state == .active else { return }
        evaluateStructuredWorkout()
        let events = feedbackTracker.evaluateActiveUpdate(
            sessionID: sessionID,
            at: displayInstant.seconds,
            metrics: currentFeedbackMetrics(),
            preferences: options.assistant,
            hasGPSIssue: trackingIssue != nil
        )
        if !events.isEmpty {
            feedbackEvents.append(contentsOf: events)
        }
    }
    private func evaluateStructuredWorkout() {
        guard workoutEngine != nil else { return }
        let live = tracker.metrics(at: displayInstant)
        let transitions = workoutEngine?.update(
            metrics: live,
            at: displayInstant.seconds,
            isPaused: state != .active,
            hasGPSIssue: trackingIssue != nil
        ) ?? []
        emitWorkoutTransitions(transitions)
    }
    private func emitWorkoutTransitions(_ transitions: [StructuredWorkoutTransition]) {
        guard !transitions.isEmpty, let workoutName = workoutEngine?.snapshot.name else { return }
        for transition in transitions {
            switch transition {
            case .segmentApproachingCompletion(let step, let remSec, let remMeters):
                emitFeedback(.workoutSegmentApproaching(step: step, remainingSeconds: remSec, remainingMeters: remMeters))
            case .segmentCompleted(let completed, let next):
                emitFeedback(.workoutSegmentCompleted(role: completed.role, nextStep: next))
            case .segmentSkipped(_, let next):
                if let next {
                    emitFeedback(.workoutSegmentStarted(step: next))
                }
            case .repetitionChanged(let step):
                emitFeedback(.workoutRepetitionChanged(step: step))
            case .paceStatusChanged(let status, let targetPace):
                emitFeedback(.workoutPaceStatus(status: status, targetPace: targetPace))
            case .workoutCompleted(let completedCount, let skippedCount):
                emitFeedback(.structuredWorkoutCompleted(
                    workoutName: workoutName,
                    completedSegments: completedCount,
                    skippedSegments: skippedCount
                ))
            }
        }
    }
    @discardableResult
    func configure(options: RunOptions) -> Bool {
        guard state == .preparing, options.isValid else { return false }
        self.options = options
        return true
    }

    enum TrackingIssue: Equatable {
        case unauthorized, signalLost, acquiring, poorAccuracy, stale, rejected

        var message: String {
            switch self {
            case .unauthorized: String(localized: "Precise Location is unavailable. Active time continues.")
            case .signalLost: String(localized: "GPS signal lost. Active time continues.")
            case .acquiring: String(localized: "Acquiring GPS. Active time continues.")
            case .poorAccuracy: String(localized: "GPS accuracy is low. Active time continues.")
            case .stale: String(localized: "The last GPS fix is out of date. Active time continues.")
            case .rejected: String(localized: "Waiting for a reliable GPS fix. Active time continues.")
            }
        }
    }

    var trackingIssue: TrackingIssue? {
        if location.authorization != .precise { return .unauthorized }
        if location.issue != nil { return .signalLost }
        switch tracker.lastRejection {
        case .accuracy: return .poorAccuracy
        case .stale: return .stale
        case .speed, .order, .coordinate: return .rejected
        case nil: break
        }
        guard tracker.hasAcceptedFixInSegment, let last = tracker.route.last else { return .acquiring }
        return displayInstant.date.timeIntervalSince(last.sample.timestamp) > LocationFilter.maximumAge ? .stale : nil
    }

    var trackingMessage: String? {
        state == .active ? trackingIssue?.message : nil
    }

    var weatherRegion: WeatherRegion? {
        guard state == .preparing, readiness == .ready, let readinessSample else { return nil }
        return WeatherRegion(latitude: readinessSample.latitude, longitude: readinessSample.longitude)
    }

    func enableLocation() {
        checkingGPS = true
        location.requestAccess()
        location.startUpdates(background: false)
        refresh()
    }
    func refresh() {
        displayInstant = clock()
        evaluateActiveFeedback()
        captureCheckpoint()
    }
    func background() { refresh(); captureCheckpoint(force: true) }
    var checkpointIssue: String? { checkpoints?.issue }
    func foreground() { location.refreshAuthorization(); refresh() }
    func leavePreparation() {
        guard state == .preparing else { return }
        stopPreparation()
    }
    private func stopPreparation() {
        checkingGPS = false
        readinessSample = nil
        location.stopUpdates()
        location.setMovementMonitoring(false)
    }
    private func receive(_ sample: LocationSample) {
        let now = clock()
        displayInstant = now
        if state == .preparing || state == .countdown {
            if LocationFilter().rejection(for: sample, after: readinessSample, now: now.date) == nil {
                readinessSample = sample
            } else {
                readinessSample = nil
            }
        } else if state == .active {
            if tracker.receive(sample, at: now), let point = tracker.route.last {
                routeGeometry.append(point)
                for split in tracker.splits.dropFirst(milestones.count) {
                    milestones.append(RunMilestone(split: split, occurredAt: now.seconds))
                }
                if options.autoPause {
                    if location.authorization != .precise || location.issue != nil { autoPausePolicy.invalidate() }
                    else if autoPausePolicy.receiveAccepted(sample, at: now, autoPaused: false) == .pause {
                        suspend(reason: .automatic)
                    }
                }
            } else { autoPausePolicy.invalidate() }
            evaluateActiveFeedback()
            captureCheckpoint()
            onSessionLifecycleChange?(self)
        } else if state == .paused, pauseReason == .automatic, options.autoPause {
            guard location.authorization == .precise, location.issue == nil else {
                autoPausePolicy.invalidate(); resumeProbe = nil; return
            }
            if let rejection = LocationFilter().rejection(for: sample, after: resumeProbe, now: now.date) {
                autoPausePolicy.invalidate()
                if rejection == .accuracy || rejection == .stale { resumeProbe = nil }
                return
            }
            resumeProbe = sample
            // Quality-approved movement probes never enter RunTracker, distance or the paused route.
            if autoPausePolicy.receiveAccepted(sample, at: now, autoPaused: true) == .resume { resume(automatically: true) }
        }
    }

    func start() {
        refresh()
        guard state == .preparing, readiness == .ready, options.isValid, canStart(), checkpoints?.blocksNewRun != true else { return }
        tracker = RunTracker()
        workoutEngine = nil
        routeGeometry = RunRouteGeometry()
        sessionID = UUID()
        milestones = []; deliveredMilestones = 0; resumeProbe = nil; pauseReason = .manual
        feedbackEvents = []; deliveredFeedbackEvents = 0
        feedbackTracker.reset(sessionID: sessionID)
        automaticResumeAt = nil
        saveState = .notSaved
        pendingSaveID = nil
        countdownStep = .three
        state = .countdown
    }
    func advanceCountdown() {
        guard state == .countdown else { return }
        if let next = CountdownStep(rawValue: countdownStep.rawValue + 1) {
            countdownStep = next
        } else {
            refresh()
            guard readiness == .ready, options.isValid, canStart(), checkpoints?.blocksNewRun != true else { cancelCountdown(); return }
            pendingSaveID = UUID()
            tracker.start(at: displayInstant)
            if let structured = options.structuredWorkout,
               let snapshot = structured.makeSnapshot(capturedAt: displayInstant.date) {
                workoutEngine = StructuredWorkoutEngine(
                    snapshot: snapshot,
                    initialMetrics: tracker.metrics(at: displayInstant)
                )
            } else {
                workoutEngine = nil
            }
            autoPausePolicy.reset(at: displayInstant)
            location.setMovementMonitoring(options.autoPause)
            location.startUpdates(background: true)
            state = .active
            feedbackTracker.reset(sessionID: sessionID)
            emitFeedback(.countdownCompleted)
            if let engine = workoutEngine, let firstStep = engine.currentStep {
                emitFeedback(.structuredWorkoutStarted(workoutName: engine.snapshot.name, firstStep: firstStep))
            } else {
                emitFeedback(.sessionStarted)
            }
            captureCheckpoint(force: true)
            onSessionLifecycleChange?(self)
        }
    }
    func cancelCountdown() {
        guard state == .countdown else { return }
        countdownStep = .three
        state = .preparing
        stopPreparation()
        onSessionLifecycleChange?(self)
    }
    func pause() {
        guard state == .active else { return }
        refresh()
        suspend(reason: .manual)
    }
    private func suspend(reason: PauseReason) {
        tracker.pause(at: displayInstant, automatic: reason == .automatic)
        pauseReason = reason
        state = .paused
        evaluateStructuredWorkout()
        resumeProbe = nil
        autoPausePolicy.invalidate()
        emitFeedback(reason == .automatic ? .pausedAutomatically : .pausedManually)
        captureCheckpoint(force: true)
        onSessionLifecycleChange?(self)
        // Existing native GPS stays alive. Paused probes cannot accumulate distance or route points.
    }
    func resume() { resume(automatically: false) }

    private func resume(automatically: Bool) {
        guard state == .paused else { return }
        refresh()
        tracker.resume(at: displayInstant, automatic: automatically)
        automaticResumeAt = automatically ? displayInstant.seconds : nil
        autoPausePolicy.reset(at: displayInstant)
        resumeProbe = nil
        state = .active
        emitFeedback(automatically ? .resumedAutomatically : .resumedManually)
        captureCheckpoint(force: true)
        onSessionLifecycleChange?(self)
    }
    func requestFinish() {
        guard state == .paused else { return }
        state = .finishConfirmation
        captureCheckpoint(force: true)
        onSessionLifecycleChange?(self)
    }
    func continueRun() {
        guard state == .finishConfirmation else { return }
        state = .paused
        captureCheckpoint(force: true)
        onSessionLifecycleChange?(self)
    }
    func finish() {
        guard state == .finishConfirmation else { return }
        refresh()
        guard let run = tracker.finish(at: displayInstant) else { return }
        lastCompletedSnapshot = RunSessionSnapshot(recorded: run)
        lastCompletedSnapshot?.goal = options.goal
        lastCompletedSnapshot?.plannedWorkout = options.plannedWorkout
        let authTiming = tracker.authoritativeTiming(at: displayInstant)
        lastCompletedSnapshot?.authoritativeTiming = authTiming
        lastCompletedSnapshot?.timing = authTiming?.runTiming ?? tracker.timing(at: displayInstant)
        if let engine = workoutEngine {
            let result = engine.finalize(metrics: run.metrics)
            lastCompletedSnapshot?.structuredWorkoutResult = result
            lastCompletedSnapshot?.structuredWorkoutName = result.snapshot.name
        }
        location.stopUpdates()
        location.setMovementMonitoring(false)
        checkingGPS = false
        readinessSample = nil
        state = .completed
        let completedMetrics = RunFeedbackMetricsSnapshot(
            metrics: run.metrics,
            goal: options.goal,
            goalProgress: options.goal.progress(distanceMeters: run.metrics.distanceMeters, activeSeconds: run.metrics.activeSeconds)
        )
        emitFeedback(.sessionCompleted, metrics: completedMetrics)
        if pendingSaveID == nil { pendingSaveID = UUID() }
        captureCheckpoint(force: true)
        retrySave()
        onSessionLifecycleChange?(self)
    }
    func retrySave() {
        guard state == .completed, let snapshot = lastCompletedSnapshot,
              let id = pendingSaveID else { return }
        if case .saved = saveState { return }
        guard let store else {
            saveState = .failed("Local storage is unavailable. Keep Slorun open to retain this completed run.")
            return
        }
        saveState = .saving
        do {
            let savedID = try store.save(snapshot, id: id)
            lastCompletedSnapshot?.storedID = savedID
            saveState = .saved(savedID)
            try? checkpoints?.clearAfterSave(sessionID: savedID)
            if let localStore = store as? RunStore {
                // Local save has been acknowledged before any external export starts.
                Task { await localStore.health.export(savedID, store: localStore, automatic: true) }
            }
        } catch {
            saveState = .failed("Your run could not be saved. It remains in memory. Keep Slorun open, check available device storage, and retry.")
        }
    }
    private func captureCheckpoint(force: Bool = false) {
        guard let checkpoints, let id = pendingSaveID,
              [.active, .paused, .finishConfirmation, .completed].contains(state),
              checkpoints.shouldWrite(at: displayInstant.seconds, force: force) else { return }
        if case .saved = saveState { return }
        guard let run = tracker.checkpoint(at: displayInstant) else { return }
        let phase: RunCheckpoint.Phase
        switch state {
        case .active: phase = .active
        case .paused: phase = pauseReason == .automatic ? .pausedAutomatic : .pausedManual
        case .finishConfirmation: phase = .finishConfirmation
        default: phase = .finishedPendingSave
        }
        let workoutName = workoutEngine?.snapshot.name
        let stepSummary: String?
        if let engine = workoutEngine {
            if engine.isWorkoutCompleted {
                stepSummary = String(localized: "All workout segments completed")
            } else if let step = engine.currentStep {
                stepSummary = String(localized: "Step \(step.stepIndex + 1) of \(step.totalSteps): \(step.displayTitle)")
            } else {
                stepSummary = nil
            }
        } else {
            stepSummary = nil
        }
        do {
            try checkpoints.write(
                RunCheckpoint(
                    sessionID: id,
                    phase: phase,
                    run: run,
                    goal: options.goal,
                    structuredWorkoutName: workoutName,
                    structuredWorkoutStepSummary: stepSummary
                ),
                at: displayInstant.seconds
            )
        }
        catch { /* CheckpointStore retains a visible issue. Recording/local save remain authoritative. */ }
    }
    func reset() {
        guard state == .completed else { return }
        if store != nil, lastCompletedSnapshot?.storedID == nil { return }
        tracker = RunTracker()
        workoutEngine = nil
        routeGeometry = RunRouteGeometry()
        state = .preparing
        countdownStep = .three
        onSessionLifecycleChange?(self)
        // The latest completed run remains reviewable for this app session only.
    }
}
