import Foundation
import SwiftData
import Testing
@testable import Slorun

@MainActor
struct StructuredWorkoutTests {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    private func sampleWorkout(name: String = "4x400m Intervals") -> StructuredWorkout {
        StructuredWorkout(
            name: name,
            category: .intervals,
            blocks: [
                .segment(WorkoutSegment(role: .warmUp, target: .duration(seconds: 300))),
                .repeatGroup(WorkoutRepeatGroup(
                    repetitions: 4,
                    segments: [
                        WorkoutSegment(
                            role: .work,
                            target: .distance(meters: 400),
                            targetPace: TargetPaceRange(fasterSecondsPerKilometer: 240, slowerSecondsPerKilometer: 270)
                        ),
                        WorkoutSegment(role: .recovery, target: .duration(seconds: 90))
                    ]
                )),
                .segment(WorkoutSegment(role: .coolDown, target: .manual))
            ],
            createdAt: epoch,
            updatedAt: epoch
        )
    }

    private func makeMetrics(distance: Double, active: TimeInterval, pace: Double? = nil) -> RunMetrics {
        RunMetrics(
            distanceMeters: distance,
            activeSeconds: active,
            currentPaceSecondsPerKilometer: pace,
            elevationGainMeters: nil,
            elevationIsComplete: false
        )
    }

    // MARK: - Domain Validation & Repetition Bounds

    @Test func validAndInvalidWorkoutDefinitions() {
        let valid = sampleWorkout()
        #expect(valid.isValid)
        #expect(valid.expandedSteps.count == 10) // 1 warm-up + 4*2 + 1 cool-down

        let emptyName = StructuredWorkout(name: "   ", category: .custom, blocks: valid.blocks, createdAt: epoch, updatedAt: epoch)
        #expect(!emptyName.isValid)

        let emptyBlocks = StructuredWorkout(name: "Empty", category: .custom, blocks: [], createdAt: epoch, updatedAt: epoch)
        #expect(!emptyBlocks.isValid)

        let badTimestamp = StructuredWorkout(
            name: "Bad Date",
            category: .custom,
            blocks: [.segment(WorkoutSegment(role: .easy, target: .duration(seconds: 60)))],
            createdAt: Date(timeIntervalSinceReferenceDate: .nan),
            updatedAt: epoch
        )
        #expect(!badTimestamp.isValid)
    }

    @Test func segmentTargetAndPaceValidationRejectsInvalidValues() {
        #expect(!WorkoutTarget.duration(seconds: 0).isValid)
        #expect(!WorkoutTarget.duration(seconds: -10).isValid)
        #expect(!WorkoutTarget.duration(seconds: .nan).isValid)
        #expect(!WorkoutTarget.duration(seconds: .infinity).isValid)
        #expect(!WorkoutTarget.duration(seconds: 13 * 3600).isValid)
        #expect(WorkoutTarget.duration(seconds: 60).isValid)

        #expect(!WorkoutTarget.distance(meters: 0).isValid)
        #expect(!WorkoutTarget.distance(meters: -50).isValid)
        #expect(!WorkoutTarget.distance(meters: .nan).isValid)
        #expect(!WorkoutTarget.distance(meters: 250_000).isValid)
        #expect(WorkoutTarget.distance(meters: 400).isValid)
        #expect(WorkoutTarget.manual.isValid)

        // Faster pace must be <= slower pace in seconds/km.
        #expect(!TargetPaceRange(fasterSecondsPerKilometer: 330, slowerSecondsPerKilometer: 300).isValid)
        #expect(!TargetPaceRange(fasterSecondsPerKilometer: 60, slowerSecondsPerKilometer: 300).isValid)
        #expect(!TargetPaceRange(fasterSecondsPerKilometer: .nan, slowerSecondsPerKilometer: 300).isValid)
        #expect(TargetPaceRange(fasterSecondsPerKilometer: 270, slowerSecondsPerKilometer: 300).isValid)
    }

    @Test func repetitionExpansionRespectsSafetyBounds() {
        let seg = WorkoutSegment(role: .work, target: .duration(seconds: 60))
        let tooFew = WorkoutRepeatGroup(repetitions: 1, segments: [seg])
        #expect(!tooFew.isValid)

        let tooMany = WorkoutRepeatGroup(repetitions: 51, segments: [seg])
        #expect(!tooMany.isValid)

        let emptyGroup = WorkoutRepeatGroup(repetitions: 3, segments: [])
        #expect(!emptyGroup.isValid)

        // 25 * 5 = 125 expanded steps > maxExpandedSteps (100)
        let fiveSegs = (0..<5).map { _ in WorkoutSegment(role: .work, target: .duration(seconds: 30)) }
        let overflowWorkout = StructuredWorkout(
            name: "Too Big",
            category: .intervals,
            blocks: [.repeatGroup(WorkoutRepeatGroup(repetitions: 25, segments: fiveSegs))],
            createdAt: epoch,
            updatedAt: epoch
        )
        #expect(!overflowWorkout.isValid)
        #expect(overflowWorkout.expandedSteps.isEmpty)
    }

    @Test func workoutSummarySeparatesKnownDurationDistanceAndManual() {
        let summary = sampleWorkout().summary
        #expect(summary.stepCount == 10)
        #expect(summary.repeatGroupCount == 1)
        #expect(summary.knownDurationSeconds == 300 + 4 * 90)
        #expect(summary.knownDistanceMeters == 4 * 400)
        #expect(summary.manualStepCount == 1)
        #expect(summary.isMixed)
        #expect(summary.hasTargetPace)
    }

    // MARK: - Deterministic Segment Progression & Boundary Correctness

    @Test func durationProgressionCarriesResidualTimeAndInterpolatesDistance() throws {
        let workout = StructuredWorkout(
            name: "Two Timed",
            category: .easy,
            blocks: [
                .segment(WorkoutSegment(role: .warmUp, target: .duration(seconds: 100))),
                .segment(WorkoutSegment(role: .easy, target: .duration(seconds: 100)))
            ],
            createdAt: epoch,
            updatedAt: epoch
        )
        let snapshot = try #require(workout.makeSnapshot(capturedAt: epoch))
        var engine = try #require(StructuredWorkoutEngine(snapshot: snapshot))

        // First update at 80s, 400m
        let t1 = engine.update(metrics: makeMetrics(distance: 400, active: 80), at: 80, isPaused: false, hasGPSIssue: false)
        #expect(t1.isEmpty)
        #expect(engine.currentStepIndex == 0)

        // Crosses 100s boundary at 110s, 550m (10s residual into step 2; linear distance at 100s is 500m)
        let t2 = engine.update(metrics: makeMetrics(distance: 550, active: 110), at: 110, isPaused: false, hasGPSIssue: false)
        #expect(engine.currentStepIndex == 1)
        #expect(engine.completedResults.count == 1)
        let first = try #require(engine.completedResults.first)
        #expect(first.outcome == .completed)
        #expect(first.activeDurationSeconds == 100)
        #expect(abs((first.recordedDistanceMeters ?? 0) - 500) < 0.01)
        #expect(t2.contains { if case .segmentCompleted = $0 { return true }; return false })

        // Step 2 already has 10s residual time and 50m residual distance!
        let live = engine.progress(using: makeMetrics(distance: 550, active: 110))
        #expect(abs(live.segmentActiveSeconds - 10) < 0.01)
        #expect(abs(live.segmentDistanceMeters - 50) < 0.01)
    }

    @Test func distanceProgressionCarriesResidualDistanceAndIgnoresZeroUpdates() throws {
        let workout = StructuredWorkout(
            name: "Two Distance",
            category: .intervals,
            blocks: [
                .segment(WorkoutSegment(role: .work, target: .distance(meters: 400))),
                .segment(WorkoutSegment(role: .recovery, target: .distance(meters: 200)))
            ],
            createdAt: epoch,
            updatedAt: epoch
        )
        let snapshot = try #require(workout.makeSnapshot(capturedAt: epoch))
        var engine = try #require(StructuredWorkoutEngine(snapshot: snapshot))

        // Zero distance update never triggers progression.
        let t0 = engine.update(metrics: makeMetrics(distance: 0, active: 30), at: 30, isPaused: false, hasGPSIssue: false)
        #expect(t0.isEmpty)
        #expect(engine.currentStepIndex == 0)

        // Cross 400m at 450m in 90s -> 50m residual into step 2.
        _ = engine.update(metrics: makeMetrics(distance: 450, active: 90), at: 90, isPaused: false, hasGPSIssue: false)
        #expect(engine.currentStepIndex == 1)
        #expect(engine.completedResults[0].recordedDistanceMeters == 400)
        #expect(abs((engine.completedResults[0].activeDurationSeconds ?? 0) - 80) < 0.01)

        let live = engine.progress(using: makeMetrics(distance: 450, active: 90))
        #expect(abs(live.segmentDistanceMeters - 50) < 0.01)
    }

    @Test func multipleBoundaryCrossingsCoalesceEventsAndDoNotFabricateIntermediateDistances() throws {
        let workout = StructuredWorkout(
            name: "Three Timed",
            category: .tempo,
            blocks: [
                .segment(WorkoutSegment(role: .warmUp, target: .duration(seconds: 60))),
                .segment(WorkoutSegment(role: .work, target: .duration(seconds: 60))),
                .segment(WorkoutSegment(role: .coolDown, target: .duration(seconds: 60)))
            ],
            createdAt: epoch,
            updatedAt: epoch
        )
        let snapshot = try #require(workout.makeSnapshot(capturedAt: epoch))
        var engine = try #require(StructuredWorkoutEngine(snapshot: snapshot))

        // Single huge update (e.g. foreground re-entry) crosses step 0 and step 1, landing at 140s (20s into step 2).
        let transitions = engine.update(metrics: makeMetrics(distance: 700, active: 140), at: 140, isPaused: false, hasGPSIssue: false)
        #expect(engine.currentStepIndex == 2)
        #expect(engine.completedResults.count == 2)
        #expect(engine.completedResults[0].activeDurationSeconds == 60)
        #expect(engine.completedResults[0].recordedDistanceMeters == nil)
        #expect(engine.completedResults[0].isMeasurementApproximate)
        #expect(engine.completedResults[1].activeDurationSeconds == 60)
        #expect(engine.completedResults[1].recordedDistanceMeters == nil)
        #expect(engine.completedResults[1].isMeasurementApproximate)

        // Only ONE segmentCompleted transition emitted for the actual current step (no outdated flood).
        let completedTransitions = transitions.filter {
            if case .segmentCompleted = $0 { return true }
            return false
        }
        #expect(completedTransitions.count == 1)
    }

    @Test func duplicateCallbacksAndPauseDoNotAdvanceSegments() throws {
        let workout = StructuredWorkout(
            name: "Single Timed",
            category: .easy,
            blocks: [.segment(WorkoutSegment(role: .easy, target: .duration(seconds: 60)))],
            createdAt: epoch,
            updatedAt: epoch
        )
        let snapshot = try #require(workout.makeSnapshot(capturedAt: epoch))
        var engine = try #require(StructuredWorkoutEngine(snapshot: snapshot))

        // Paused update does not advance even if metrics >= target.
        let pausedTransitions = engine.update(metrics: makeMetrics(distance: 300, active: 70), at: 70, isPaused: true, hasGPSIssue: false)
        #expect(pausedTransitions.isEmpty)
        #expect(!engine.isWorkoutCompleted)

        // Duplicate callback produces no duplicate transitions.
        _ = engine.update(metrics: makeMetrics(distance: 100, active: 20), at: 20, isPaused: false, hasGPSIssue: false)
        let dup = engine.update(metrics: makeMetrics(distance: 100, active: 20), at: 21, isPaused: false, hasGPSIssue: false)
        #expect(dup.isEmpty)
    }

    @Test func manualCompletionAndManualSkippingPreserveHonestOutcomes() throws {
        let workout = StructuredWorkout(
            name: "Manual and Skip",
            category: .custom,
            blocks: [
                .segment(WorkoutSegment(role: .warmUp, target: .manual)),
                .segment(WorkoutSegment(role: .work, target: .duration(seconds: 300))),
                .segment(WorkoutSegment(role: .coolDown, target: .duration(seconds: 120)))
            ],
            createdAt: epoch,
            updatedAt: epoch
        )
        let snapshot = try #require(workout.makeSnapshot(capturedAt: epoch))
        var engine = try #require(StructuredWorkoutEngine(snapshot: snapshot))

        // Manual segment never auto-advances.
        _ = engine.update(metrics: makeMetrics(distance: 500, active: 180), at: 180, isPaused: false, hasGPSIssue: false)
        #expect(engine.currentStepIndex == 0)

        // Explicitly complete manual segment.
        let completeTransitions = engine.completeCurrentSegment(metrics: makeMetrics(distance: 500, active: 180))
        #expect(!completeTransitions.isEmpty)
        #expect(engine.currentStepIndex == 1)
        #expect(engine.completedResults[0].outcome == .completed)
        #expect(engine.completedResults[0].activeDurationSeconds == 180)

        // Explicitly skip work segment after 30s -> marked .skipped, NEVER .completed.
        _ = engine.skipCurrentSegment(metrics: makeMetrics(distance: 600, active: 210))
        #expect(engine.currentStepIndex == 2)
        #expect(engine.completedResults[1].outcome == .skipped)
        #expect(engine.completedResults[1].activeDurationSeconds == 30)

        // Finalize early during cool-down -> partial workout result.
        let result = engine.finalize(metrics: makeMetrics(distance: 650, active: 240))
        #expect(result.status == .partial)
        #expect(result.completedSegmentCount == 1)
        #expect(result.skippedSegmentCount == 1)
        #expect(result.partialSegmentCount == 1)
        #expect(result.segmentResults[2].outcome == .partial)
        #expect(result.segmentResults[2].activeDurationSeconds == 30)
    }

    // MARK: - Target Pace System

    @Test func targetPaceComparisonRespectsSpeedVsPaceSemanticsAndCooldown() {
        // Target: 4:30/km (270s) to 5:00/km (300s)
        let range = TargetPaceRange(fasterSecondsPerKilometer: 270, slowerSecondsPerKilometer: 300)

        // 4:10/km (250s) is FASTER than target (above speed range).
        #expect(TargetPaceEvaluator.classify(paceSecondsPerKilometer: 250, target: range) == .fasterThanTarget)
        // 5:20/km (320s) is SLOWER than target (below speed range).
        #expect(TargetPaceEvaluator.classify(paceSecondsPerKilometer: 320, target: range) == .slowerThanTarget)
        // 4:45/km (285s) is IN RANGE.
        #expect(TargetPaceEvaluator.classify(paceSecondsPerKilometer: 285, target: range) == .inRange)
        // Nil / NaN -> insufficientData.
        #expect(TargetPaceEvaluator.classify(paceSecondsPerKilometer: nil, target: range) == .insufficientData)
        #expect(TargetPaceEvaluator.classify(paceSecondsPerKilometer: .nan, target: range) == .insufficientData)

        var evaluator = TargetPaceEvaluator(stabilizationSeconds: 5, hysteresisSecondsPerKilometer: 5, announcementCooldownSeconds: 30)
        // First slow sample starts stabilization window (no announcement yet).
        #expect(evaluator.evaluate(paceSecondsPerKilometer: 320, target: range, at: 10, isPaused: false, hasGPSIssue: false) == nil)
        // Stabilized after 5s -> emits .slowerThanTarget.
        #expect(evaluator.evaluate(paceSecondsPerKilometer: 320, target: range, at: 16, isPaused: false, hasGPSIssue: false) == .slowerThanTarget)
        // Within 30s cooldown -> suppressed.
        #expect(evaluator.evaluate(paceSecondsPerKilometer: 325, target: range, at: 25, isPaused: false, hasGPSIssue: false) == nil)
        // GPS loss -> insufficientData, never fabricates pace.
        #expect(evaluator.evaluate(paceSecondsPerKilometer: 320, target: range, at: 50, isPaused: false, hasGPSIssue: true) == nil)
        #expect(evaluator.currentStatus == .insufficientData)
    }

    // MARK: - Final Workout Completion Preserves Active RunSessionModel

    @Test func completingFinalWorkoutSegmentDoesNotTerminateRunSession() throws {
        final class StubLocation: RunLocationSource {
            var authorization: LocationAuthorization = .precise
            var latestSample: LocationSample?
            var issue: LocationIssue?
            var onSample: ((LocationSample) -> Void)?
            var onInterruption: (() -> Void)?
            func requestAccess() {}
            func refreshAuthorization() {}
            func startUpdates(background: Bool) {}
            func setMovementMonitoring(_ enabled: Bool) {}
            func stopUpdates() {}
        }

        @MainActor final class ClockBox { var seconds: TimeInterval = 0 }
        let location = StubLocation()
        let clockBox = ClockBox()
        let clock: @MainActor () -> RunInstant = {
            RunInstant(date: epoch.addingTimeInterval(clockBox.seconds), seconds: clockBox.seconds)
        }
        let model = RunSessionModel(location: location, clock: clock)
        model.enableLocation()
        location.onSample?(LocationSample(
            latitude: 37.33, longitude: -122.01, altitude: 10,
            horizontalAccuracy: 5, verticalAccuracy: 4, speed: 3, course: 0,
            timestamp: epoch
        ))

        let shortWorkout = StructuredWorkout(
            name: "Quick Step",
            category: .easy,
            blocks: [.segment(WorkoutSegment(role: .easy, target: .duration(seconds: 30)))],
            createdAt: epoch,
            updatedAt: epoch
        )
        #expect(model.configure(options: RunOptions(goal: .open, structuredWorkout: shortWorkout)))
        model.start()
        for _ in RunSessionModel.CountdownStep.allCases { model.advanceCountdown() }
        #expect(model.state == .active)

        // Advance past the 30s workout duration.
        clockBox.seconds = 35
        model.refresh()
        #expect(model.workoutEngine?.isWorkoutCompleted == true)
        // RunSessionModel MUST remain active — never auto-finishes or auto-saves!
        #expect(model.state == .active)
        #expect(model.feedbackEvents.contains {
            if case .structuredWorkoutCompleted = $0.kind { return true }
            return false
        })

        // Explicit Pause -> Finish workflow produces completed StructuredWorkoutResult.
        model.pause()
        model.requestFinish()
        model.finish()
        #expect(model.state == .completed)
        #expect(model.lastCompletedSnapshot?.structuredWorkoutResult?.status == .completed)
    }

    // MARK: - Persistence, Immutable Snapshots, Training Plan Integration & V4 -> V5 Migration

    @Test func payloadCodecRoundTripsAndRejectsCorruptData() throws {
        let workout = sampleWorkout()
        let encoded = try RunPayloadCodec.encodeStructuredWorkout(workout)
        let decoded = try RunPayloadCodec.decodeStructuredWorkout(encoded)
        #expect(decoded == workout)

        #expect(throws: Error.self) {
            _ = try RunPayloadCodec.decodeStructuredWorkout(Data("invalid".utf8))
        }
        #expect(throws: Error.self) {
            _ = try RunPayloadCodec.decodeWorkoutResult(Data("invalid".utf8))
        }
    }

    @Test func editingOrDeletingLibraryWorkoutPreservesHistoricalRunSnapshot() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)

        let workout = try store.workoutLibrary.save(sampleWorkout(name: "Original Name"))
        let snapshot = try #require(workout.makeSnapshot(capturedAt: epoch))
        let engine = try #require(StructuredWorkoutEngine(snapshot: snapshot))
        let result = engine.finalize(metrics: makeMetrics(distance: 1_000, active: 300))

        let run = RecordedRun(
            startedAt: epoch,
            endedAt: epoch.addingTimeInterval(300),
            metrics: makeMetrics(distance: 1_000, active: 300),
            route: [],
            splits: []
        )
        var runSnapshot = RunSessionSnapshot(recorded: run)
        runSnapshot.goal = .open
        runSnapshot.structuredWorkoutResult = result
        runSnapshot.structuredWorkoutName = result.snapshot.name

        let runID = UUID()
        _ = try store.save(runSnapshot, id: runID)

        // Edit and then delete the workout from the library.
        var edited = workout
        edited.name = "Renamed Workout"
        _ = try store.workoutLibrary.save(edited)
        try store.workoutLibrary.delete(workout.id)

        // Historical run still has the immutable original snapshot!
        let loaded = try store.load(runID)
        #expect(loaded.structuredWorkoutName == "Original Name")
        #expect(loaded.structuredWorkoutResult?.snapshot.name == "Original Name")
        #expect(loaded.structuredWorkoutResult?.segmentResults.count == 10)
    }

    @Test func trainingPlanAssociatesStructuredWorkoutAndClearsOnLibraryDelete() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)

        var config = TrainingConfiguration()
        config.startDate = epoch
        let planID = try store.training.create(config, activate: true)
        let plan = try #require(store.training.plans.first(where: { $0.id == planID }))
        let scheduled = try #require(plan.workouts.first(where: { $0.kind != .rest }))

        let custom = try store.workoutLibrary.save(sampleWorkout(name: "Plan Tempo"))
        try store.training.setStructuredWorkout(custom.id, for: scheduled.id)

        let updatedWorkout = try #require(store.training.plans.first?.workouts.first(where: { $0.id == scheduled.id }))
        #expect(updatedWorkout.structuredWorkoutID == custom.id)

        // Deleting from library clears the scheduled link atomically.
        try store.workoutLibrary.delete(custom.id)
        let clearedWorkout = try #require(store.training.plans.first?.workouts.first(where: { $0.id == scheduled.id }))
        #expect(clearedWorkout.structuredWorkoutID == nil)
    }

    @Test func checkpointBackwardCompatibilityWithV1Payloads() throws {
        // Simulate a legacy V1 checkpoint dictionary without structuredWorkoutName / structuredWorkoutStepSummary.
        let run = RecordedRun(
            startedAt: epoch,
            endedAt: epoch.addingTimeInterval(120),
            metrics: makeMetrics(distance: 500, active: 120),
            route: [],
            splits: []
        )
        let checkpoint = try RunCheckpoint(
            sessionID: UUID(),
            phase: .active,
            run: run,
            goal: .open,
            structuredWorkoutName: "Tempo Run",
            structuredWorkoutStepSummary: "Step 2 of 4: Work"
        )
        let encoded = try checkpoint.encode()
        let decoded = try RunCheckpoint.decode(encoded)
        #expect(decoded.structuredWorkoutName == "Tempo Run")
        #expect(decoded.structuredWorkoutStepSummary == "Step 2 of 4: Work")

        // Also test omitting optional keys (legacy V1 format).
        let legacy = try RunCheckpoint(sessionID: UUID(), phase: .pausedManual, run: run, goal: .open)
        let legacyDecoded = try RunCheckpoint.decode(try legacy.encode())
        #expect(legacyDecoded.structuredWorkoutName == nil)
        #expect(legacyDecoded.structuredWorkoutStepSummary == nil)
    }

    @Test func schemaV4ToV5LightweightMigrationPreservesExistingData() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("slorun-v4-v5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("migration.store")

        let runID = UUID()
        let planID = UUID()

        // 1. Create and populate an isolated V4 on-disk store.
        do {
            let v4Schema = Schema(versionedSchema: RunSchemaV4.self)
            let v4Config = ModelConfiguration("SlorunRuns", schema: v4Schema, url: storeURL, cloudKitDatabase: .none)
            let v4Container = try ModelContainer(for: v4Schema, configurations: [v4Config])
            let v4Context = ModelContext(v4Container)
            let content = RunSchemaV4.StoredRunContent(
                routeData: try RunPayloadCodec.encodeRoute([]),
                splitData: try RunPayloadCodec.encodeSplits([])
            )
            let run = RecordedRun(
                startedAt: epoch,
                endedAt: epoch.addingTimeInterval(600),
                metrics: makeMetrics(distance: 2_000, active: 600),
                route: [],
                splits: []
            )
            v4Context.insert(RunSchemaV4.StoredRun(id: runID, run: run, content: content))
            v4Context.insert(RunSchemaV4.StoredPlan(
                id: planID,
                configuration: try JSONEncoder().encode(TrainingConfiguration(startDate: epoch)),
                createdAt: epoch
            ))
            try v4Context.save()
        }

        // 2. Open with V5 container + RunMigrationPlan.
        let v5Container = try RunStore.makeContainer(url: storeURL)
        let store = RunStore(container: v5Container)
        #expect(store.history.count == 1)
        #expect(store.history.first?.id == runID)
        let loaded = try store.load(runID)
        #expect(loaded.recordedRun?.metrics.distanceMeters == 2_000)
        #expect(loaded.structuredWorkoutResult == nil)

        // 3. New V5 custom workout saves cleanly into migrated store.
        let savedWorkout = try store.workoutLibrary.save(sampleWorkout(name: "Migrated Store Workout"))
        #expect(store.workoutLibrary.workouts.contains(where: { $0.id == savedWorkout.id }))
    }

    // MARK: - Voice Formatting & Recommendations

    @Test func voiceFormatterHandlesStructuredWorkoutEventsInBothUnits() throws {
        let workout = sampleWorkout()
        let step = try #require(workout.expandedSteps.first)
        let prefs = AssistantPreferences(voiceEnabled: true)
        let metrics = RunFeedbackMetricsSnapshot(distanceMeters: 1_000, activeSeconds: 300)

        let startedEvent = RunFeedbackEvent(
            sessionID: UUID(),
            occurredAt: 0,
            kind: .structuredWorkoutStarted(workoutName: workout.name, firstStep: step),
            metrics: metrics
        )
        let kmMessage = VoiceMessageFormatter.message(for: startedEvent, preferences: prefs, format: DistanceFormat(unit: .kilometers))
        #expect(kmMessage != nil)
        #expect(kmMessage?.contains(workout.name) == true)

        let paceEvent = RunFeedbackEvent(
            sessionID: UUID(),
            occurredAt: 60,
            kind: .workoutPaceStatus(status: .fasterThanTarget, targetPace: TargetPaceRange(fasterSecondsPerKilometer: 270, slowerSecondsPerKilometer: 300)),
            metrics: metrics
        )
        let paceMessage = VoiceMessageFormatter.message(for: paceEvent, preferences: prefs, format: DistanceFormat(unit: .miles))
        #expect(paceMessage != nil)
    }

    @Test func recommendationEngineSurfacesCustomStructuredWorkout() {
        let custom = sampleWorkout(name: "Tuesday Track")
        let recs = LocalRecommendationEngine.recommendations(
            history: [],
            activePlan: nil,
            validRunIDs: [],
            defaultGoal: .open,
            format: DistanceFormat(unit: .kilometers),
            structuredWorkouts: [custom],
            now: epoch
        )
        #expect(recs.contains { $0.category == .structuredWorkout })
        #expect(recs.first?.action == .prepareStructuredWorkout(workoutID: custom.id, title: "Tuesday Track"))
    }

    @Test func workoutDraftPreservesOriginalOnCancelAndValidates() {
        let original = sampleWorkout(name: "Keep Me")
        var draft = WorkoutDraft(editing: original)
        draft.name = "   "
        #expect(!draft.isValid)
        // Original value type is untouched.
        #expect(original.name == "Keep Me")
    }
}
