import Foundation

nonisolated enum StructuredWorkoutTransition: Equatable, Sendable {
    case segmentApproachingCompletion(step: ExpandedWorkoutStep, remainingSeconds: TimeInterval?, remainingMeters: Double?)
    case segmentCompleted(completed: SegmentExecutionResult, next: ExpandedWorkoutStep?)
    case segmentSkipped(skipped: SegmentExecutionResult, next: ExpandedWorkoutStep?)
    case repetitionChanged(step: ExpandedWorkoutStep)
    case paceStatusChanged(status: TargetPaceStatus, targetPace: TargetPaceRange)
    case workoutCompleted(completedCount: Int, skippedCount: Int)
}

nonisolated struct StructuredWorkoutLiveProgress: Equatable, Sendable {
    let currentStep: ExpandedWorkoutStep?
    let nextStep: ExpandedWorkoutStep?
    let completedCount: Int
    let skippedCount: Int
    let totalSteps: Int
    let segmentActiveSeconds: TimeInterval
    let segmentDistanceMeters: Double
    let remainingSeconds: TimeInterval?
    let remainingMeters: Double?
    let segmentFraction: Double?
    let paceStatus: TargetPaceStatus
    let isWorkoutCompleted: Bool
}

/// Deterministic structured workout execution engine.
/// Consumes authoritative RunTracker metrics without maintaining an independent clock or GPS tracker.
/// Completing the final segment never terminates or saves the underlying run recording.
nonisolated struct StructuredWorkoutEngine: Sendable {
    static let durationApproachingThresholdSeconds: TimeInterval = 10
    static let durationApproachingMinimumTargetSeconds: TimeInterval = 30
    static let distanceApproachingThresholdMeters: Double = 100
    static let distanceApproachingMinimumTargetMeters: Double = 300

    let snapshot: StructuredWorkoutSnapshot
    private(set) var currentStepIndex: Int?
    private(set) var completedResults: [SegmentExecutionResult] = []
    private(set) var isWorkoutCompleted: Bool = false

    private var segmentStartActiveSeconds: TimeInterval
    private var segmentStartDistanceMeters: Double
    private var segmentExperiencedGPSIssue: Bool = false
    private var announcedApproachingForCurrentStep: Bool = false
    private var lastActiveSeconds: TimeInterval
    private var lastDistanceMeters: Double
    private var paceEvaluator: TargetPaceEvaluator

    init?(
        snapshot: StructuredWorkoutSnapshot,
        initialMetrics: RunMetrics = RunMetrics(
            distanceMeters: 0,
            activeSeconds: 0,
            currentPaceSecondsPerKilometer: nil,
            elevationGainMeters: nil,
            elevationIsComplete: false
        ),
        paceEvaluator: TargetPaceEvaluator = TargetPaceEvaluator()
    ) {
        guard snapshot.isValid, !snapshot.steps.isEmpty else { return nil }
        self.snapshot = snapshot
        self.currentStepIndex = 0
        self.segmentStartActiveSeconds = max(0, initialMetrics.activeSeconds.isFinite ? initialMetrics.activeSeconds : 0)
        self.segmentStartDistanceMeters = max(0, initialMetrics.distanceMeters.isFinite ? initialMetrics.distanceMeters : 0)
        self.lastActiveSeconds = self.segmentStartActiveSeconds
        self.lastDistanceMeters = self.segmentStartDistanceMeters
        self.paceEvaluator = paceEvaluator
    }

    var currentStep: ExpandedWorkoutStep? {
        guard let idx = currentStepIndex, snapshot.steps.indices.contains(idx) else { return nil }
        return snapshot.steps[idx]
    }

    var nextStep: ExpandedWorkoutStep? {
        guard let idx = currentStepIndex, snapshot.steps.indices.contains(idx + 1) else { return nil }
        return snapshot.steps[idx + 1]
    }

    var currentPaceStatus: TargetPaceStatus {
        paceEvaluator.currentStatus
    }

    func progress(using metrics: RunMetrics) -> StructuredWorkoutLiveProgress {
        let safeActive = max(lastActiveSeconds, metrics.activeSeconds.isFinite ? metrics.activeSeconds : lastActiveSeconds)
        let safeDistance = max(lastDistanceMeters, metrics.distanceMeters.isFinite ? metrics.distanceMeters : lastDistanceMeters)
        let segActive = max(0, safeActive - segmentStartActiveSeconds)
        let segDistance = max(0, safeDistance - segmentStartDistanceMeters)

        var remSeconds: TimeInterval?
        var remMeters: Double?
        var fraction: Double?

        if let step = currentStep {
            switch step.target {
            case .duration(let target):
                remSeconds = max(0, target - segActive)
                fraction = min(1, max(0, segActive / target))
            case .distance(let target):
                remMeters = max(0, target - segDistance)
                fraction = min(1, max(0, segDistance / target))
            case .manual:
                break
            }
        }

        return StructuredWorkoutLiveProgress(
            currentStep: currentStep,
            nextStep: nextStep,
            completedCount: completedResults.filter { $0.outcome == .completed }.count,
            skippedCount: completedResults.filter { $0.outcome == .skipped }.count,
            totalSteps: snapshot.steps.count,
            segmentActiveSeconds: segActive,
            segmentDistanceMeters: segDistance,
            remainingSeconds: remSeconds,
            remainingMeters: remMeters,
            segmentFraction: fraction,
            paceStatus: currentStep?.targetPace != nil ? paceEvaluator.currentStatus : .insufficientData,
            isWorkoutCompleted: isWorkoutCompleted
        )
    }

    /// Consumes an authoritative RunTracker metrics update.
    /// Returns coalesced transition events suitable for UI and voice assistant consumption.
    mutating func update(
        metrics: RunMetrics,
        at monotonicSeconds: TimeInterval,
        isPaused: Bool,
        hasGPSIssue: Bool
    ) -> [StructuredWorkoutTransition] {
        guard !isWorkoutCompleted, currentStepIndex != nil else { return [] }
        guard metrics.activeSeconds.isFinite, metrics.distanceMeters.isFinite, monotonicSeconds.isFinite else { return [] }

        if isPaused {
            // Paused sessions never advance segments or emit pace guidance.
            _ = paceEvaluator.evaluate(
                paceSecondsPerKilometer: nil,
                target: currentStep?.targetPace,
                at: monotonicSeconds,
                isPaused: true,
                hasGPSIssue: hasGPSIssue
            )
            return []
        }

        if hasGPSIssue {
            segmentExperiencedGPSIssue = true
        }

        let prevActive = lastActiveSeconds
        let prevDistance = lastDistanceMeters
        let newActive = max(prevActive, metrics.activeSeconds)
        let newDistance = max(prevDistance, metrics.distanceMeters)
        let deltaTime = newActive - prevActive
        let deltaDistance = newDistance - prevDistance

        // Advance through any crossed segment boundaries deterministically.
        var crossedResults: [SegmentExecutionResult] = []
        let startingStepBeforeLoop = currentStep

        // Pre-scan to detect whether this single update crosses more than one segment boundary.
        let predictedCrossings = countPredictedCrossings(newActive: newActive, newDistance: newDistance, deltaDistance: deltaDistance)
        let isMultiCrossing = predictedCrossings > 1

        while let idx = currentStepIndex, snapshot.steps.indices.contains(idx) {
            let step = snapshot.steps[idx]
            switch step.target {
            case .manual:
                // Manual segments never auto-advance.
                break

            case .duration(let targetSeconds):
                let elapsedInSegment = newActive - segmentStartActiveSeconds
                guard elapsedInSegment >= targetSeconds else {
                    break
                }
                let crossingActive = segmentStartActiveSeconds + targetSeconds
                let segDistance: Double?
                let approx: Bool
                let nextStartDistance: Double

                if isMultiCrossing {
                    if deltaDistance > 0 {
                        // Do not fabricate exact per-segment distances across a multi-segment jump.
                        segDistance = nil
                        approx = true
                        nextStartDistance = newDistance
                    } else {
                        segDistance = max(0, prevDistance - segmentStartDistanceMeters)
                        approx = segmentExperiencedGPSIssue || hasGPSIssue
                        nextStartDistance = prevDistance
                    }
                } else {
                    if deltaTime > 0, deltaDistance >= 0, !hasGPSIssue {
                        let fraction = min(1, max(0, (crossingActive - prevActive) / deltaTime))
                        let crossingDistance = prevDistance + deltaDistance * fraction
                        segDistance = max(0, crossingDistance - segmentStartDistanceMeters)
                        approx = segmentExperiencedGPSIssue
                        nextStartDistance = crossingDistance
                    } else if deltaDistance == 0 {
                        segDistance = max(0, prevDistance - segmentStartDistanceMeters)
                        approx = segmentExperiencedGPSIssue || hasGPSIssue
                        nextStartDistance = prevDistance
                    } else {
                        segDistance = nil
                        approx = true
                        nextStartDistance = newDistance
                    }
                }

                let result = SegmentExecutionResult(
                    stepIndex: step.stepIndex,
                    segmentID: step.segmentID,
                    role: step.role,
                    label: step.label,
                    repetitionIndex: step.repetitionIndex,
                    repetitionCount: step.repetitionCount,
                    target: step.target,
                    targetPace: step.targetPace,
                    outcome: .completed,
                    activeDurationSeconds: targetSeconds,
                    recordedDistanceMeters: segDistance,
                    isMeasurementApproximate: approx
                )
                completedResults.append(result)
                crossedResults.append(result)
                advanceToNextStep(startActive: crossingActive, startDistance: nextStartDistance)
                continue

            case .distance(let targetMeters):
                // Zero-distance updates or GPS loss cannot advance a distance segment.
                guard deltaDistance > 0 else { break }
                let distanceInSegment = newDistance - segmentStartDistanceMeters
                guard distanceInSegment >= targetMeters else { break }

                let crossingDistance = segmentStartDistanceMeters + targetMeters
                let segDuration: TimeInterval?
                let approx: Bool
                let nextStartActive: TimeInterval

                if isMultiCrossing {
                    // Do not fabricate exact transition timestamps across multiple crossed distance segments.
                    segDuration = nil
                    approx = true
                    nextStartActive = newActive
                } else {
                    let fraction = min(1, max(0, (crossingDistance - prevDistance) / deltaDistance))
                    let crossingActive = prevActive + deltaTime * fraction
                    segDuration = max(0, crossingActive - segmentStartActiveSeconds)
                    approx = segmentExperiencedGPSIssue || hasGPSIssue
                    nextStartActive = crossingActive
                }

                let result = SegmentExecutionResult(
                    stepIndex: step.stepIndex,
                    segmentID: step.segmentID,
                    role: step.role,
                    label: step.label,
                    repetitionIndex: step.repetitionIndex,
                    repetitionCount: step.repetitionCount,
                    target: step.target,
                    targetPace: step.targetPace,
                    outcome: .completed,
                    activeDurationSeconds: segDuration,
                    recordedDistanceMeters: targetMeters,
                    isMeasurementApproximate: approx
                )
                completedResults.append(result)
                crossedResults.append(result)
                advanceToNextStep(startActive: nextStartActive, startDistance: crossingDistance)
                continue
            }
            break
        }

        lastActiveSeconds = newActive
        lastDistanceMeters = newDistance

        var transitions: [StructuredWorkoutTransition] = []

        if let lastCrossed = crossedResults.last {
            if isWorkoutCompleted {
                transitions.append(.workoutCompleted(
                    completedCount: completedResults.filter { $0.outcome == .completed }.count,
                    skippedCount: completedResults.filter { $0.outcome == .skipped }.count
                ))
                return transitions
            } else {
                // Prioritize only the actual current segment; do not flood with outdated intermediate segments.
                let nowStep = currentStep
                transitions.append(.segmentCompleted(completed: lastCrossed, next: nowStep))
                if let nowStep, didRepetitionChange(from: startingStepBeforeLoop, to: nowStep) {
                    transitions.append(.repetitionChanged(step: nowStep))
                }
            }
        }

        // Approaching completion check for the active segment.
        if let step = currentStep, !announcedApproachingForCurrentStep {
            let live = progress(using: metrics)
            switch step.target {
            case .duration(let targetSeconds):
                if targetSeconds >= Self.durationApproachingMinimumTargetSeconds,
                   let rem = live.remainingSeconds,
                   rem > 0,
                   rem <= Self.durationApproachingThresholdSeconds {
                    announcedApproachingForCurrentStep = true
                    transitions.append(.segmentApproachingCompletion(step: step, remainingSeconds: rem, remainingMeters: nil))
                }
            case .distance(let targetMeters):
                if targetMeters >= Self.distanceApproachingMinimumTargetMeters,
                   let rem = live.remainingMeters,
                   rem > 0,
                   rem <= Self.distanceApproachingThresholdMeters {
                    announcedApproachingForCurrentStep = true
                    transitions.append(.segmentApproachingCompletion(step: step, remainingSeconds: nil, remainingMeters: rem))
                }
            case .manual:
                break
            }
        }

        // Optional target pace evaluation (only when no segment transition just fired on this tick).
        if crossedResults.isEmpty, let step = currentStep, let targetPace = step.targetPace {
            if let announcedStatus = paceEvaluator.evaluate(
                paceSecondsPerKilometer: metrics.currentPaceSecondsPerKilometer,
                target: targetPace,
                at: monotonicSeconds,
                isPaused: false,
                hasGPSIssue: hasGPSIssue
            ) {
                transitions.append(.paceStatusChanged(status: announcedStatus, targetPace: targetPace))
            }
        }

        return transitions
    }

    /// Explicitly completes the current segment (primarily for manual segments, or early manual completion).
    mutating func completeCurrentSegment(metrics: RunMetrics) -> [StructuredWorkoutTransition] {
        finishCurrentSegmentManually(outcome: .completed, metrics: metrics)
    }

    /// Explicitly skips the current segment. Skipped segments are never marked as completed.
    mutating func skipCurrentSegment(metrics: RunMetrics) -> [StructuredWorkoutTransition] {
        finishCurrentSegmentManually(outcome: .skipped, metrics: metrics)
    }

    /// Produces the immutable post-run StructuredWorkoutResult when the user finishes the run.
    func finalize(metrics: RunMetrics) -> StructuredWorkoutResult {
        var results = completedResults
        let safeActive = max(lastActiveSeconds, metrics.activeSeconds.isFinite ? metrics.activeSeconds : lastActiveSeconds)
        let safeDistance = max(lastDistanceMeters, metrics.distanceMeters.isFinite ? metrics.distanceMeters : lastDistanceMeters)

        if let idx = currentStepIndex, snapshot.steps.indices.contains(idx) {
            let step = snapshot.steps[idx]
            let segActive = max(0, safeActive - segmentStartActiveSeconds)
            let segDistance = max(0, safeDistance - segmentStartDistanceMeters)
            let hasAnyActivity = segActive > 0 || segDistance > 0
            results.append(SegmentExecutionResult(
                stepIndex: step.stepIndex,
                segmentID: step.segmentID,
                role: step.role,
                label: step.label,
                repetitionIndex: step.repetitionIndex,
                repetitionCount: step.repetitionCount,
                target: step.target,
                targetPace: step.targetPace,
                outcome: hasAnyActivity ? .partial : .notStarted,
                activeDurationSeconds: hasAnyActivity ? segActive : nil,
                recordedDistanceMeters: hasAnyActivity ? segDistance : nil,
                isMeasurementApproximate: segmentExperiencedGPSIssue
            ))

            if idx + 1 < snapshot.steps.count {
                for remainingIdx in (idx + 1)..<snapshot.steps.count {
                    let remainingStep = snapshot.steps[remainingIdx]
                    results.append(SegmentExecutionResult(
                        stepIndex: remainingStep.stepIndex,
                        segmentID: remainingStep.segmentID,
                        role: remainingStep.role,
                        label: remainingStep.label,
                        repetitionIndex: remainingStep.repetitionIndex,
                        repetitionCount: remainingStep.repetitionCount,
                        target: remainingStep.target,
                        targetPace: remainingStep.targetPace,
                        outcome: .notStarted,
                        activeDurationSeconds: nil,
                        recordedDistanceMeters: nil,
                        isMeasurementApproximate: false
                    ))
                }
            }
        }

        let completedCount = results.filter { $0.outcome == .completed }.count
        let skippedCount = results.filter { $0.outcome == .skipped }.count
        let partialCount = results.filter { $0.outcome == .partial }.count
        let notStartedCount = results.filter { $0.outcome == .notStarted }.count

        let status: StructuredWorkoutCompletionStatus
        if partialCount == 0 && notStartedCount == 0 {
            status = skippedCount == 0 ? .completed : .completedWithSkips
        } else if completedCount == 0 && skippedCount == 0 && partialCount == 0 {
            status = .notStarted
        } else {
            status = .partial
        }

        return StructuredWorkoutResult(
            snapshot: snapshot,
            status: status,
            segmentResults: results
        )
    }

    // MARK: - Private Helpers

    private mutating func finishCurrentSegmentManually(
        outcome: WorkoutSegmentOutcome,
        metrics: RunMetrics
    ) -> [StructuredWorkoutTransition] {
        guard !isWorkoutCompleted, let idx = currentStepIndex, snapshot.steps.indices.contains(idx) else {
            return []
        }
        let step = snapshot.steps[idx]
        let safeActive = max(lastActiveSeconds, metrics.activeSeconds.isFinite ? metrics.activeSeconds : lastActiveSeconds)
        let safeDistance = max(lastDistanceMeters, metrics.distanceMeters.isFinite ? metrics.distanceMeters : lastDistanceMeters)
        let segActive = max(0, safeActive - segmentStartActiveSeconds)
        let segDistance = max(0, safeDistance - segmentStartDistanceMeters)

        let result = SegmentExecutionResult(
            stepIndex: step.stepIndex,
            segmentID: step.segmentID,
            role: step.role,
            label: step.label,
            repetitionIndex: step.repetitionIndex,
            repetitionCount: step.repetitionCount,
            target: step.target,
            targetPace: step.targetPace,
            outcome: outcome,
            activeDurationSeconds: segActive,
            recordedDistanceMeters: segDistance,
            isMeasurementApproximate: segmentExperiencedGPSIssue
        )
        completedResults.append(result)
        lastActiveSeconds = safeActive
        lastDistanceMeters = safeDistance
        advanceToNextStep(startActive: safeActive, startDistance: safeDistance)

        if isWorkoutCompleted {
            return [.workoutCompleted(
                completedCount: completedResults.filter { $0.outcome == .completed }.count,
                skippedCount: completedResults.filter { $0.outcome == .skipped }.count
            )]
        }

        var transitions: [StructuredWorkoutTransition] = []
        if outcome == .skipped {
            transitions.append(.segmentSkipped(skipped: result, next: currentStep))
        } else {
            transitions.append(.segmentCompleted(completed: result, next: currentStep))
        }
        if let next = currentStep, didRepetitionChange(from: step, to: next) {
            transitions.append(.repetitionChanged(step: next))
        }
        return transitions
    }

    private mutating func advanceToNextStep(startActive: TimeInterval, startDistance: Double) {
        segmentStartActiveSeconds = startActive
        segmentStartDistanceMeters = startDistance
        segmentExperiencedGPSIssue = false
        announcedApproachingForCurrentStep = false
        paceEvaluator.reset()

        guard let idx = currentStepIndex else { return }
        if idx + 1 < snapshot.steps.count {
            currentStepIndex = idx + 1
        } else {
            currentStepIndex = nil
            isWorkoutCompleted = true
        }
    }

    private func didRepetitionChange(from oldStep: ExpandedWorkoutStep?, to newStep: ExpandedWorkoutStep) -> Bool {
        guard let newRep = newStep.repetitionIndex, let newGroup = newStep.repeatGroupID else { return false }
        if oldStep?.repeatGroupID == newGroup {
            return oldStep?.repetitionIndex != newRep
        }
        return newRep > 1
    }

    private func countPredictedCrossings(
        newActive: TimeInterval,
        newDistance: Double,
        deltaDistance: Double
    ) -> Int {
        guard var idx = currentStepIndex else { return 0 }
        var simStartActive = segmentStartActiveSeconds
        var simStartDistance = segmentStartDistanceMeters
        var count = 0
        while snapshot.steps.indices.contains(idx) {
            switch snapshot.steps[idx].target {
            case .manual:
                return count
            case .duration(let targetSeconds):
                if newActive - simStartActive >= targetSeconds {
                    simStartActive += targetSeconds
                    count += 1
                    idx += 1
                } else {
                    return count
                }
            case .distance(let targetMeters):
                if deltaDistance > 0, newDistance - simStartDistance >= targetMeters {
                    simStartDistance += targetMeters
                    count += 1
                    idx += 1
                } else {
                    return count
                }
            }
        }
        return count
    }
}
