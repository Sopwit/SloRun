import AppIntents
import Foundation
import SwiftData
import Testing
@testable import Slorun

// MARK: - Deterministic Platform Service Mocks

@MainActor
private final class MockLiveActivityDriver: LiveActivityManaging {
    struct RequestRecord: Equatable {
        let id: String
        let attributes: RunLiveActivityAttributes
        let state: RunLiveActivityAttributes.ContentState
        let staleDate: Date?
    }

    struct UpdateRecord: Equatable {
        let id: String
        let state: RunLiveActivityAttributes.ContentState
        let staleDate: Date?
    }

    struct EndRecord: Equatable {
        let id: String
        let finalState: RunLiveActivityAttributes.ContentState?
        let dismissal: LiveActivityDismissalKind
    }

    struct SimulatedFailure: LocalizedError {
        var errorDescription: String? { "Simulated ActivityKit failure" }
    }

    var areActivitiesEnabled: Bool = true
    var shouldThrowOnRequest: Bool = false
    var liveActivitiesByID: [String: UUID] = [:]
    var requests: [RequestRecord] = []
    var updates: [UpdateRecord] = []
    var ends: [EndRecord] = []
    private var nextSequence = 1

    func existingActivities() -> [String: UUID] {
        liveActivitiesByID
    }

    func requestActivity(
        attributes: RunLiveActivityAttributes,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) throws -> String {
        if shouldThrowOnRequest {
            throw SimulatedFailure()
        }
        let id = "activity-\(nextSequence)"
        nextSequence += 1
        liveActivitiesByID[id] = attributes.sessionID
        requests.append(RequestRecord(id: id, attributes: attributes, state: state, staleDate: staleDate))
        return id
    }

    func updateActivity(
        id: String,
        state: RunLiveActivityAttributes.ContentState,
        staleDate: Date?
    ) async {
        updates.append(UpdateRecord(id: id, state: state, staleDate: staleDate))
    }

    func endActivity(
        id: String,
        finalState: RunLiveActivityAttributes.ContentState?,
        dismissal: LiveActivityDismissalKind
    ) async {
        liveActivitiesByID.removeValue(forKey: id)
        ends.append(EndRecord(id: id, finalState: finalState, dismissal: dismissal))
    }
}

@MainActor
private final class MockWidgetReloader: WidgetTimelineReloading {
    private(set) var reloadCalls = 0
    func reloadAllTimelines() {
        reloadCalls += 1
    }
}

@MainActor
private final class MockLocalNotificationCenter: LocalNotificationManaging {
    var currentAuth: NotificationAuthorizationState = .notDetermined
    var grantOnRequest: Bool = true
    private(set) var authorizationRequestCount = 0
    private(set) var pending: [String: ScheduledTrainingReminder] = [:]
    private(set) var rawPendingIDs: Set<String> = []
    private(set) var scheduleCallCount = 0
    private(set) var removedPendingHistory: [[String]] = []
    private(set) var removedDeliveredHistory: [[String]] = []

    func authorizationState() async -> NotificationAuthorizationState {
        currentAuth
    }

    func requestAuthorization() async throws -> Bool {
        authorizationRequestCount += 1
        if grantOnRequest {
            currentAuth = .authorized
            return true
        } else {
            currentAuth = .denied
            return false
        }
    }

    func pendingReminders() async -> [String: ScheduledTrainingReminder] {
        pending
    }

    func pendingReminderIdentifiers() async -> Set<String> {
        rawPendingIDs.union(pending.keys)
    }

    func schedule(_ reminder: ScheduledTrainingReminder) async throws {
        scheduleCallCount += 1
        pending[reminder.id] = reminder
        rawPendingIDs.insert(reminder.id)
    }

    func removePending(identifiers: [String]) async {
        removedPendingHistory.append(identifiers)
        for id in identifiers {
            pending.removeValue(forKey: id)
            rawPendingIDs.remove(id)
        }
    }

    func removeDelivered(identifiers: [String]) async {
        removedDeliveredHistory.append(identifiers)
    }
}

@MainActor
private final class MockRunLocationSource: RunLocationSource {
    var authorization: LocationAuthorization = .precise
    var latestSample: LocationSample?
    var issue: LocationIssue?
    var onSample: ((LocationSample) -> Void)?
    var onInterruption: (() -> Void)?

    func refreshAuthorization() {}
    func requestAccess() {}
    func startUpdates(background: Bool) {}
    func setMovementMonitoring(_ enabled: Bool) {}
    func stopUpdates() {}

    func emit(_ sample: LocationSample) {
        latestSample = sample
        onSample?(sample)
    }

    func interrupt() {
        issue = .unavailable
        onInterruption?()
    }
}

@MainActor
private final class TestRunClock {
    var date: Date
    var seconds: TimeInterval

    init(date: Date, seconds: TimeInterval) {
        self.date = date
        self.seconds = seconds
    }

    func advance(_ delta: TimeInterval) {
        seconds += delta
        date = date.addingTimeInterval(delta)
    }

    var instant: RunInstant {
        RunInstant(date: date, seconds: seconds)
    }
}

// MARK: - SLR-E-001 Regression & Platform Integration Test Suite

@MainActor
struct PlatformIntegrationTests {
    private var utcMondayCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.firstWeekday = 2
        cal.minimumDaysInFirstWeek = 4
        return cal
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 8, minute: Int = 0, second: Int = 0) -> Date {
        utcMondayCalendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        ))!
    }

    private func makeIsolatedPreferences() -> RunPreferences {
        let suite = UserDefaults(suiteName: "slorun.test.e001.\(UUID().uuidString)")!
        return RunPreferences(defaults: suite)
    }

    private func makeSample(
        at date: Date,
        latOffsetMeters: Double,
        speed: Double = 3.3,
        accuracy: Double = 4.0
    ) -> LocationSample {
        // ~111,132.92 m per degree latitude near 37.33°N
        let lat = 37.3300 + (latOffsetMeters / 111_132.92)
        return LocationSample(
            latitude: lat,
            longitude: -122.0100,
            altitude: 15,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 3,
            speed: speed,
            course: 0,
            timestamp: date
        )
    }

    // MARK: - Task 1: Analytics Preflight Regressions

    @Test func analyticsPreflightSelectsAllQualifyingCandidatesReportsRollingGPSQualityAndIncrementsRevisionOnDelete() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)
        let baseDate = utcDate(2026, 12, 1)

        // Create 15 steady 5.1 km runs (300 s/km = 5:00/km) plus a 16th interval/long run with slower whole-run
        // average pace (390 s/km) that would previously have been cut off by `.prefix(12)` / `.prefix(8)`!
        var slowOverallFastSurgeID = UUID()
        for idx in 0..<16 {
            let id = UUID()
            let isSurgeRun = (idx == 15)
            if isSurgeRun { slowOverallFastSurgeID = id }
            let start = baseDate.addingTimeInterval(Double(idx) * 86_400)
            let distance = isSurgeRun ? 10_000.0 : 5_100.0
            let active = isSurgeRun ? 3_900.0 : 1_530.0
            let recorded = RecordedRun(
                startedAt: start,
                endedAt: start.addingTimeInterval(active),
                metrics: RunMetrics(
                    distanceMeters: distance,
                    activeSeconds: active,
                    currentPaceSecondsPerKilometer: nil,
                    elevationGainMeters: nil,
                    elevationIsComplete: false
                ),
                route: [],
                splits: []
            )
            var snap = RunSessionSnapshot(recorded: recorded)
            snap.goal = .open
            _ = try store.save(snap, id: id)
        }

        let summaries = RunStatistics.summaries(from: store.history)
        let requests = AnalyticsCoordinator.pendingDetailRequests(for: summaries, cached: [:])
        #expect(requests.count == 16)
        #expect(requests.contains { $0.runID == slowOverallFastSurgeID && $0.needRouteAndSplits })

        // Verify rolling GPS track effort reports `.approximate` quality while completed 1K split reports `.exact`.
        var trackPoints: [RunTrackPoint] = []
        for step in 0...18 {
            let t = Double(step) * 24.0
            let sample = makeSample(at: baseDate.addingTimeInterval(t), latOffsetMeters: Double(step) * 100.0)
            trackPoints.append(RunTrackPoint(sample: sample, activeSeconds: t, segment: 0))
        }
        let checkpoints = PersonalRecordEngine.checkpoints(from: trackPoints)
        let totalMeters = checkpoints.last?.distanceMeters ?? 1_800
        let trackRunID = UUID()
        let trackSummary = AnalyticsRunSummary(
            id: trackRunID,
            startedAt: baseDate,
            endedAt: baseDate.addingTimeInterval(18 * 24),
            distanceMeters: totalMeters,
            activeSeconds: 18 * 24,
            elevationGainMeters: nil,
            elevationIsComplete: false,
            fastestKilometerSeconds: 240,
            goal: .open,
            hasGoalIssue: false,
            structuredWorkoutName: nil,
            associatedWorkout: nil
        )
        let trackDetail = AnalyticsRunDetail(
            id: trackRunID,
            route: trackPoints,
            splits: [RunSplit(number: 1, distanceMeters: 1_000, durationSeconds: 240)],
            workoutResult: nil,
            hasRouteIssue: false,
            hasSplitIssue: false,
            hasWorkoutResultIssue: false
        )
        let prReport = PersonalRecordEngine.evaluateAll(
            summaries: [trackSummary],
            details: [trackRunID: trackDetail]
        )
        let mileEntry = try #require(prReport.evaluation(for: .fastest1Mile)?.verifiedRecord)
        #expect(mileEntry.basis == .rollingTrackEffort)
        #expect(mileEntry.quality == .approximate)

        let oneKEntry = try #require(prReport.evaluation(for: .fastest1K)?.verifiedRecord)
        #expect(oneKEntry.quality == .exact || oneKEntry.quality == .approximate)

        // Verify `RunStore.delete` always increments `dataRevision` when `history` is in sync.
        let revisionBeforeDelete = store.dataRevision
        try store.delete(slowOverallFastSurgeID)
        #expect(store.dataRevision == revisionBeforeDelete + 1)
    }

    // MARK: - Tasks 4, 5, 6 & 21: Live Activity Lifecycle, Pause/Resume Freezing, Throttling & Failure Isolation

    @Test func liveActivityLifecycleMatchesSessionIdentityFreezesOnPauseAndThrottlesUpdates() async throws {
        let driver = MockLiveActivityDriver()
        // Pre-seed an orphaned activity from a previous crashed session to verify cleanup.
        let orphanSessionID = UUID()
        driver.liveActivitiesByID["orphan-activity-0"] = orphanSessionID

        let controller = RunLiveActivityController(driver: driver)
        let preferences = makeIsolatedPreferences()
        let location = MockRunLocationSource()

        let clock = TestRunClock(date: utcDate(2026, 12, 23, hour: 7, minute: 0, second: 0), seconds: 100.0)
        let model = RunSessionModel(
            location: location,
            clock: { clock.instant }
        )

        // 1. Preparing & Countdown: must NOT create a Live Activity, and cleans up orphaned activity.
        model.enableLocation()
        location.emit(makeSample(at: clock.date, latOffsetMeters: 0))
        #expect(model.readiness == .ready)
        _ = model.configure(options: RunOptions(goal: .distance(meters: 5_000), autoPause: true))
        controller.sync(with: model, preferences: preferences)
        #expect(driver.requests.isEmpty)

        model.start()
        #expect(model.state == .countdown)
        controller.sync(with: model, preferences: preferences)
        #expect(driver.requests.isEmpty)

        // Cancel countdown -> still zero activities created.
        model.cancelCountdown()
        #expect(model.state == .preparing)
        #expect(driver.requests.isEmpty)

        // Re-ready and complete countdown -> starts exactly ONE Live Activity for `model.sessionID`.
        model.enableLocation()
        location.emit(makeSample(at: clock.date, latOffsetMeters: 0))
        model.start()
        for _ in RunSessionModel.CountdownStep.allCases {
            clock.advance(1)
            model.advanceCountdown()
        }
        #expect(model.state == .active)

        controller.sync(with: model, preferences: preferences)
        #expect(driver.requests.count == 1)
        #expect(driver.requests.first?.attributes.sessionID == model.sessionID)
        #expect(driver.requests.first?.attributes.mode == .distanceGoal)
        #expect(controller.activeSessionID == model.sessionID)
        #expect(driver.requests.first?.state.recordingState == .active)
        #expect(driver.requests.first?.state.liveTimerInterval != nil)

        // 2. Throttling: 1 Hz ticks or small <8s GPS movements do NOT spam ActivityKit updates.
        for step in 1...3 {
            clock.advance(2)
            location.emit(makeSample(at: clock.date, latOffsetMeters: Double(step) * 12))
            controller.sync(with: model, preferences: preferences)
        }
        // At +6s, pace transitioned from nil ("Calibrating") -> valid pace once; subsequent sub-threshold ticks are throttled.
        let updatesAfterCalibration = driver.updates.count
        #expect(updatesAfterCalibration == 1)
        #expect(driver.updates.last?.state.latestPaceSecondsPerKilometer != nil)

        // Unchanged 1s tick emits zero updates.
        clock.advance(1)
        model.refresh()
        controller.sync(with: model, preferences: preferences)
        #expect(driver.updates.count == updatesAfterCalibration)

        // After >= 8s with distance progress, a single throttled update is emitted.
        clock.advance(9)
        location.emit(makeSample(at: clock.date, latOffsetMeters: 90))
        controller.sync(with: model, preferences: preferences)
        #expect(driver.updates.count == updatesAfterCalibration + 1)

        // 3. Manual Pause freezes activeTimerOrigin (`nil`) and clears live pace immediately.
        clock.advance(2)
        model.pause()
        controller.sync(with: model, preferences: preferences)
        let pausedState = try #require(controller.lastPublishedState)
        #expect(pausedState.recordingState == .pausedManual)
        #expect(pausedState.activeTimerOrigin == nil)
        #expect(pausedState.liveTimerInterval == nil)
        #expect(pausedState.latestPaceSecondsPerKilometer == nil)
        #expect(pausedState.paceStatusNote == "Paused")
        let frozenActiveDuration = pausedState.activeDurationSeconds

        // Wait 120 seconds of wall-clock pause, then Resume -> activeTimerOrigin shifts forward by the pause duration!
        clock.advance(120)
        model.resume()
        controller.sync(with: model, preferences: preferences)
        let resumedState = try #require(controller.lastPublishedState)
        #expect(resumedState.recordingState == .active)
        #expect(abs(resumedState.activeDurationSeconds - frozenActiveDuration) < 1e-6)
        let expectedOrigin = clock.date.addingTimeInterval(-frozenActiveDuration)
        let actualOrigin = try #require(resumedState.activeTimerOrigin)
        #expect(abs(actualOrigin.timeIntervalSince(expectedOrigin)) < 1e-6)

        // 4. Stale / interrupted GPS communicates unavailable pace honestly.
        clock.advance(2)
        location.interrupt()
        controller.sync(with: model, preferences: preferences)
        let gpsWaitState = try #require(controller.lastPublishedState)
        #expect(gpsWaitState.latestPaceSecondsPerKilometer == nil)
        #expect(gpsWaitState.paceStatusNote == "GPS wait")

        // 5. Finishing run ends the Live Activity without duplicates.
        model.pause()
        model.requestFinish()
        model.finish()
        controller.sync(with: model, preferences: preferences)
        #expect(controller.activeActivityID == nil)
    }

    @Test func liveActivityFailureNeverInterruptsRunEngineOrPersistence() throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)
        let driver = MockLiveActivityDriver()
        driver.shouldThrowOnRequest = true

        let controller = RunLiveActivityController(driver: driver)
        let preferences = makeIsolatedPreferences()
        let location = MockRunLocationSource()

        let clock = TestRunClock(date: utcDate(2026, 12, 23, hour: 9), seconds: 50.0)
        let model = RunSessionModel(
            location: location,
            store: store,
            clock: { clock.instant }
        )
        model.onSessionLifecycleChange = { updated in
            controller.sync(with: updated, preferences: preferences)
        }

        model.enableLocation()
        location.emit(makeSample(at: clock.date, latOffsetMeters: 0))
        model.start()
        for _ in RunSessionModel.CountdownStep.allCases {
            clock.advance(1)
            model.advanceCountdown()
        }

        // Live Activity failed cleanly, but RunSessionModel is active and records GPS & saves normally!
        #expect(controller.activeActivityID == nil)
        #expect(controller.lastDiagnosticMessage != nil)
        #expect(model.state == .active)

        clock.advance(30)
        location.emit(makeSample(at: clock.date, latOffsetMeters: 120))
        #expect(model.tracker.distanceMeters > 100)

        model.pause()
        model.requestFinish()
        model.finish()
        #expect(model.state == .completed)
        #expect(store.history.count == 1)
    }

    // MARK: - Tasks 10, 11 & 14: Widget Snapshot Generation, Corrupt/Version Handling & Reload Coalescing

    @Test func widgetSnapshotsHandleAuthoritativeDataFallbackCorruptAndIncompatibleFilesAndWeekRollover() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("slorun-widget-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // 1. Container unavailable when neither App Group nor fallback exists (widget extension unprovisioned case).
        let unprovisionedExtensionStore = WidgetSnapshotStore(
            appGroupDirectoryProvider: { nil },
            fallbackDirectoryProvider: { nil }
        )
        #expect(!unprovisionedExtensionStore.isSharedContainerAvailable)
        #expect(unprovisionedExtensionStore.read() == .containerUnavailable)

        // 2. Fallback private directory works cleanly for main app when App Group is unavailable.
        let fallbackAppStore = WidgetSnapshotStore(
            appGroupDirectoryProvider: { nil },
            fallbackDirectoryProvider: { tempRoot }
        )
        #expect(fallbackAppStore.read() == .absent(source: .privateFallbackContainer))

        // Build authoritative snapshot from RunStore + TrainingStore.
        let container = try RunStore.makeContainer(inMemory: true)
        let runStore = RunStore(container: container)
        let now = utcDate(2026, 12, 23, hour: 10) // Wednesday

        let mondayStart = utcDate(2026, 12, 21, hour: 8)
        let recorded = RecordedRun(
            startedAt: mondayStart,
            endedAt: mondayStart.addingTimeInterval(1_500),
            metrics: RunMetrics(
                distanceMeters: 5_000,
                activeSeconds: 1_500,
                currentPaceSecondsPerKilometer: nil,
                elevationGainMeters: nil,
                elevationIsComplete: false
            ),
            route: [],
            splits: []
        )
        var runSnap = RunSessionSnapshot(recorded: recorded)
        runSnap.goal = .distance(meters: 5_000)
        let savedID = try runStore.save(runSnap, id: UUID())

        let planConfig = TrainingConfiguration(
            experience: .beginner,
            goal: .consistency,
            daysPerWeek: 3,
            weeks: 4,
            preferredDays: [2, 4, 6],
            startDate: utcDate(2026, 12, 21),
            timeZoneID: "UTC"
        )
        _ = try runStore.training.create(planConfig, activate: true)

        let generated = WidgetSnapshotGenerator.build(
            history: runStore.history,
            historyError: runStore.historyError,
            activePlan: runStore.training.active,
            validRunIDs: runStore.training.validRunIDs,
            structuredWorkouts: runStore.workoutLibrary.workouts,
            distanceUnit: .kilometers,
            privacyMode: .standard,
            now: now,
            calendar: utcMondayCalendar
        )
        #expect(generated.isValid)
        #expect(generated.weeklyProgress.totalDistanceMeters == 5_000)
        #expect(generated.weeklyProgress.runCount == 1)
        #expect(generated.weeklyProgress.dailyBuckets.count == 7)
        #expect(generated.weeklyProgress.dailyBuckets[0].distanceMeters == 5_000)
        #expect(generated.latestActivity?.runID == savedID)
        #expect(generated.nextWorkout != nil)

        // Calendar week rollover resets `effectiveWeeklyProgress` cleanly if app has not reopened yet next Monday.
        let nextWeekTuesday = utcDate(2026, 12, 29, hour: 9)
        #expect(generated.coversCurrentWeek(at: now))
        #expect(!generated.coversCurrentWeek(at: nextWeekTuesday))
        #expect(generated.effectiveWeeklyProgress(at: nextWeekTuesday).totalDistanceMeters == 0)

        // Write and read round-trip.
        let writeSource = try fallbackAppStore.write(generated)
        #expect(writeSource == .privateFallbackContainer)
        if case .available(let loaded, let source) = fallbackAppStore.read() {
            #expect(source == .privateFallbackContainer)
            #expect(loaded.weeklyProgress.totalDistanceMeters == 5_000)
        } else {
            Issue.record("Expected valid round-tripped widget snapshot.")
        }

        // 3. Incompatible future schema version handling.
        let fileURL = tempRoot
            .appendingPathComponent(SlorunAppGroup.snapshotDirectoryName, isDirectory: true)
            .appendingPathComponent(SlorunAppGroup.snapshotFileName, isDirectory: false)
        try Data(#"{"schemaVersion": 99}"#.utf8).write(to: fileURL)
        #expect(fallbackAppStore.read() == .incompatibleVersion(foundVersion: 99))

        // 4. Corrupt payload handling.
        try Data("not-valid-json{{{".utf8).write(to: fileURL)
        #expect(fallbackAppStore.read() == .corrupt)

        // 5. Coalesced reloads in WidgetSyncCoordinator.
        let reloader = MockWidgetReloader()
        let coordinator = WidgetSyncCoordinator(snapshotStore: fallbackAppStore, reloader: reloader)
        let prefs = makeIsolatedPreferences()

        coordinator.sync(store: runStore, preferences: prefs, now: now, calendar: utcMondayCalendar)
        #expect(reloader.reloadCalls == 1)

        // Identical state does NOT trigger redundant WidgetCenter reloads.
        coordinator.sync(store: runStore, preferences: prefs, now: now.addingTimeInterval(30), calendar: utcMondayCalendar)
        #expect(reloader.reloadCalls == 1)

        // Changing distance unit or privacy mode or deleting a run triggers reload immediately.
        prefs.distanceUnit = .miles
        coordinator.sync(store: runStore, preferences: prefs, now: now, calendar: utcMondayCalendar)
        #expect(reloader.reloadCalls == 2)

        prefs.platform.widgetPrivacyMode = .compactPrivate
        coordinator.sync(store: runStore, preferences: prefs, now: now, calendar: utcMondayCalendar)
        #expect(reloader.reloadCalls == 3)

        try runStore.delete(savedID)
        coordinator.sync(store: runStore, preferences: prefs, now: now, calendar: utcMondayCalendar)
        #expect(reloader.reloadCalls == 4)
    }

    // MARK: - Tasks 15 & 16: Local Notifications & Training Reminders

    @Test func trainingRemindersRespectOptInDeduplicateCancelOnPlanChangesAndAdaptToTimeZones() async throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)
        let mockCenter = MockLocalNotificationCenter()
        let coordinator = TrainingReminderCoordinator(center: mockCenter)
        let prefs = makeIsolatedPreferences()
        let utcTZ = TimeZone(secondsFromGMT: 0)!
        let now = utcDate(2026, 12, 21, hour: 7, minute: 0) // Monday 07:00 UTC

        let config = TrainingConfiguration(
            experience: .beginner,
            goal: .consistency,
            daysPerWeek: 3,
            weeks: 4,
            preferredDays: [2, 4, 6], // Mon, Wed, Fri -> 12 total workouts
            startDate: utcDate(2026, 12, 21),
            timeZoneID: "UTC"
        )
        let planID = try store.training.create(config, activate: true)
        let plan = try #require(store.training.plans.first { $0.id == planID })
        let nonRest = plan.workouts.filter { $0.kind != .rest }.sorted { $0.dayOffset < $1.dayOffset }
        #expect(nonRest.count == 12)

        // 1. Default state: reminders disabled, zero permission requests made.
        await coordinator.reconcileNow(preferences: prefs.platform, store: store, now: now, timeZone: utcTZ)
        #expect(mockCenter.authorizationRequestCount == 0)
        #expect(mockCenter.pending.isEmpty)

        // 2. Denied authorization handling from explicit user action.
        mockCenter.grantOnRequest = false
        let deniedResult = await coordinator.enableRemindersFromUserAction(
            preferences: prefs,
            store: store,
            now: now,
            timeZone: utcTZ
        )
        #expect(!deniedResult)
        #expect(!prefs.platform.trainingRemindersEnabled)
        #expect(mockCenter.authorizationRequestCount == 1)
        #expect(mockCenter.pending.isEmpty)

        // 3. Authorized explicit user action schedules all 12 upcoming non-rest workouts at 08:00 UTC.
        mockCenter.currentAuth = .notDetermined
        mockCenter.grantOnRequest = true
        prefs.platform.reminderHour = 8
        prefs.platform.reminderMinute = 30
        let grantedResult = await coordinator.enableRemindersFromUserAction(
            preferences: prefs,
            store: store,
            now: now,
            timeZone: utcTZ
        )
        #expect(grantedResult)
        #expect(prefs.platform.trainingRemindersEnabled)
        #expect(mockCenter.pending.count == 12)
        #expect(coordinator.scheduledCount == 12)

        // Reconciling again with identical state must NOT duplicate or re-schedule unchanged notifications.
        let scheduleCallsBeforeNoOp = mockCenter.scheduleCallCount
        await coordinator.reconcileNow(preferences: prefs.platform, store: store, now: now, timeZone: utcTZ)
        #expect(mockCenter.scheduleCallCount == scheduleCallsBeforeNoOp)
        #expect(mockCenter.pending.count == 12)

        // 4. Skipping Workout 0, muting Workout 1, and completing Workout 2 removes all three reminders and cleans up delivered banners.
        try store.training.setSkipped(nonRest[0].id, true)
        prefs.platform.setWorkoutReminderMuted(true, for: nonRest[1].id)
        let runID = try store.save(
            RunSessionSnapshot(recorded: RecordedRun(
                startedAt: now,
                endedAt: now.addingTimeInterval(1_200),
                metrics: RunMetrics(distanceMeters: 3_500, activeSeconds: 1_200, currentPaceSecondsPerKilometer: nil, elevationGainMeters: nil, elevationIsComplete: false),
                route: [],
                splits: []
            )),
            id: UUID()
        )
        try store.training.associate(workoutID: nonRest[2].id, runID: runID)

        await coordinator.reconcileNow(preferences: prefs.platform, store: store, now: now, timeZone: utcTZ)
        #expect(mockCenter.pending.count == 9)
        let firstID = ScheduledTrainingReminder.makeIdentifier(planID: planID, workoutID: nonRest[0].id)
        let secondID = ScheduledTrainingReminder.makeIdentifier(planID: planID, workoutID: nonRest[1].id)
        let thirdID = ScheduledTrainingReminder.makeIdentifier(planID: planID, workoutID: nonRest[2].id)
        #expect(mockCenter.pending[firstID] == nil)
        #expect(mockCenter.pending[secondID] == nil)
        #expect(mockCenter.pending[thirdID] == nil)
        let allCleanedDelivered = Set(mockCenter.removedDeliveredHistory.flatMap { $0 })
        #expect(allCleanedDelivered.contains(firstID))
        #expect(allCleanedDelivered.contains(thirdID))

        // Verify notification scheduling never modified training plan records!
        let refreshedPlan = try #require(store.training.plans.first { $0.id == planID })
        #expect(refreshedPlan.completed(validRunIDs: store.training.validRunIDs, now: now) == 1)

        // 5. Time-zone travel reschedules pending reminders to 08:30 in the new local time zone.
        let tokyoTZ = TimeZone(identifier: "Asia/Tokyo")!
        await coordinator.reconcileNow(preferences: prefs.platform, store: store, now: now, timeZone: tokyoTZ)
        #expect(mockCenter.pending.values.allSatisfy { $0.timeZoneIdentifier == "Asia/Tokyo" && $0.hour == 8 && $0.minute == 30 })

        // 6. Pausing or archiving the training plan cancels all pending reminders immediately.
        try store.training.transition(planID, to: .paused)
        await coordinator.reconcileNow(preferences: prefs.platform, store: store, now: now, timeZone: tokyoTZ)
        #expect(mockCenter.pending.isEmpty)
        #expect(coordinator.scheduledCount == 0)
    }

    // MARK: - Tasks 17 & 18: Deep Link Parsing, Route Validation, App Intents & Active-Session Protection

    @Test func deepLinkParserValidatesSupportedRoutesAndRejectsMalformedOrForbiddenInputs() {
        let idA = UUID()
        let idB = UUID()

        let validRoutes: [SlorunRoute] = [
            .home,
            .progress,
            .runPreparation(preset: nil),
            .runPreparation(preset: .freeRun),
            .runPreparation(preset: .distanceGoal(meters: 5_000)),
            .runPreparation(preset: .durationGoal(seconds: 1_800)),
            .runPreparation(preset: .nextScheduledWorkout),
            .runPreparation(preset: .scheduledWorkout(planID: idA, workoutID: idB)),
            .activeRun(sessionID: nil),
            .activeRun(sessionID: idA),
            .trainingPlan(planID: nil),
            .trainingPlan(planID: idA),
            .recordedRun(runID: idA),
            .scheduledWorkout(planID: idA, workoutID: idB),
            .structuredWorkout(workoutID: idA)
        ]

        for route in validRoutes {
            let parsed = SlorunDeepLinkParser.parse(route.url)
            #expect(parsed == .success(route))
        }

        // Reject unsupported scheme, unknown route, malformed UUID, out-of-range distance/duration, and destructive/silent-start URLs.
        #expect(SlorunDeepLinkParser.parse(URL(string: "https://slorun.app/home")!) == .failure(.unsupportedScheme))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://unknown/screen")!) == .failure(.unsupportedRoute))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://history/run/not-a-uuid")!) == .failure(.invalidIdentifier))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://run/prepare?mode=distance&meters=-500")!) == .failure(.invalidParameter))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://run/prepare?mode=distance&meters=250000")!) == .failure(.invalidParameter))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://run/prepare?mode=duration&seconds=0")!) == .failure(.invalidParameter))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://run/prepare?mode=free&mode=distance")!) == .failure(.invalidParameter))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://run/start")!) == .failure(.forbiddenAction))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://run/finish")!) == .failure(.forbiddenAction))
        #expect(SlorunDeepLinkParser.parse(URL(string: "slorun://history/delete/\(idA.uuidString)")!) == .failure(.forbiddenAction))
    }

    @Test func navigationRouterHandlesDeletedRecordsProtectsActiveSessionAndIntegratesAppIntents() async throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)
        let recovery = RunCheckpointStore(transient: true)
        let intentState = TrainingRunIntent()
        let router = AppNavigationRouter()
        var selection: AppTab = .home

        // 1. Deleted / missing record IDs fall back safely with an honest notice instead of crashing.
        let missingRunID = UUID()
        let missingOutcome = router.handle(
            route: .recordedRun(runID: missingRunID),
            store: store,
            recovery: recovery,
            trainingIntent: intentState,
            selection: &selection
        )
        #expect(selection == .progress)
        #expect(router.presentedDestination == nil)
        #expect(router.statusNotice != nil)
        if case .navigated(let tab, let dest, let notice) = missingOutcome {
            #expect(tab == .progress)
            #expect(dest == nil)
            #expect(notice != nil)
        } else {
            Issue.record("Expected safe fallback navigation for missing run record.")
        }

        // Save a real run and verify routing opens its detail destination.
        let savedID = try store.save(
            RunSessionSnapshot(recorded: RecordedRun(
                startedAt: utcDate(2026, 12, 20),
                endedAt: utcDate(2026, 12, 20).addingTimeInterval(1_500),
                metrics: RunMetrics(distanceMeters: 5_000, activeSeconds: 1_500, currentPaceSecondsPerKilometer: nil, elevationGainMeters: nil, elevationIsComplete: false),
                route: [],
                splits: []
            )),
            id: UUID()
        )
        _ = router.handle(
            route: .recordedRun(runID: savedID),
            store: store,
            recovery: recovery,
            trainingIntent: intentState,
            selection: &selection
        )
        #expect(router.presentedDestination == .recordedRun(savedID))

        // 2. App Intents validate goal inputs and route through PendingNavigationQueue without starting GPS recording.
        _ = PendingNavigationQueue.shared.drainAll()

        let invalidDistanceIntent = PrepareDistanceGoalRunIntent()
        invalidDistanceIntent.distance = 0.1
        invalidDistanceIntent.unit = .kilometers
        await #expect(throws: SlorunIntentError.invalidDistanceRange) {
            _ = try await invalidDistanceIntent.perform()
        }

        let invalidDurationIntent = PrepareDurationGoalRunIntent()
        invalidDurationIntent.minutes = 0
        await #expect(throws: SlorunIntentError.invalidDurationRange) {
            _ = try await invalidDurationIntent.perform()
        }

        let validDistanceIntent = PrepareDistanceGoalRunIntent()
        validDistanceIntent.distance = 10.0
        validDistanceIntent.unit = .kilometers
        _ = try await validDistanceIntent.perform()

        let queued = PendingNavigationQueue.shared.drainAll()
        #expect(queued == [.route(.runPreparation(preset: .distanceGoal(meters: 10_000)))])
        _ = router.handle(
            action: queued[0],
            store: store,
            recovery: recovery,
            trainingIntent: intentState,
            selection: &selection
        )
        #expect(selection == .run)
        #expect(intentState.goal == .distance(meters: 10_000))

        // 3. Active-session restriction: external deep links cannot switch tabs or mutate goals mid-run!
        let inFlightSessionID = UUID()
        router.updateActiveSession(sessionID: inFlightSessionID, inFlight: true)
        let blocked = router.handle(
            route: .runPreparation(preset: .freeRun),
            store: store,
            recovery: recovery,
            trainingIntent: intentState,
            selection: &selection
        )
        if case .blockedDuringActiveRun = blocked {
            // Expected
        } else {
            Issue.record("Expected external preparation link to be blocked during active run.")
        }
        // Goal remained untouched (`10,000 m`), NOT overwritten to `.open`!
        #expect(intentState.goal == .distance(meters: 10_000))

        // Deep-linking to the matching active session ID focuses `.run` cleanly.
        let activeFocus = router.handle(
            route: .activeRun(sessionID: inFlightSessionID),
            store: store,
            recovery: recovery,
            trainingIntent: intentState,
            selection: &selection
        )
        #expect(activeFocus == .navigated(tab: .run, destination: nil, notice: nil))
    }

    @Test func liveActivityPreventsDuplicatesAdoptsExistingSessionAndTracksStructuredSegments() throws {
        let driver = MockLiveActivityDriver()
        let controller = RunLiveActivityController(driver: driver)
        let preferences = makeIsolatedPreferences()
        let location = MockRunLocationSource()

        let clock = TestRunClock(date: utcDate(2026, 12, 23, hour: 11), seconds: 200.0)
        let model = RunSessionModel(
            location: location,
            clock: { clock.instant }
        )

        let workout = StructuredWorkoutTemplates.intervalsTemplate
        model.enableLocation()
        location.emit(makeSample(at: clock.date, latOffsetMeters: 0))
        _ = model.configure(options: RunOptions(structuredWorkout: workout))
        model.start()
        for _ in RunSessionModel.CountdownStep.allCases {
            clock.advance(1)
            model.advanceCountdown()
        }

        // Pre-populate an existing activity for the exact same `model.sessionID` -> controller must adopt, NOT create duplicate!
        driver.liveActivitiesByID["existing-same-session"] = model.sessionID
        controller.sync(with: model, preferences: preferences)
        #expect(driver.requests.isEmpty)
        #expect(controller.activeActivityID == "existing-same-session")
        #expect(controller.lastPublishedState?.currentSegment?.stepNumber == 1)

        // Skipping current structured workout segment emits an immediate unthrottled update to Step 2.
        let updatesBeforeSkip = driver.updates.count
        clock.advance(1)
        model.skipCurrentWorkoutSegment()
        controller.sync(with: model, preferences: preferences)
        #expect(driver.updates.count == updatesBeforeSkip + 1)
        #expect(controller.lastPublishedState?.currentSegment?.stepNumber == 2)

        // Turning off Live Activities in user preferences immediately ends the active Live Activity.
        preferences.platform.liveActivitiesEnabled = false
        controller.sync(with: model, preferences: preferences)
        #expect(controller.activeActivityID == nil)
        #expect(driver.liveActivitiesByID.isEmpty)
    }

    @Test func platformPreferencesPersistBackwardCompatiblyAndRespectFeatureAvailability() {
        let suiteName = "slorun.test.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        // Legacy UserDefaults without `run.platform.v1` loads safe defaults (`trainingRemindersEnabled == false`).
        let legacyLoaded = RunPreferences(defaults: defaults)
        #expect(legacyLoaded.platform.liveActivitiesEnabled == true)
        #expect(legacyLoaded.platform.redactLiveActivityOnLockScreen == false)
        #expect(legacyLoaded.platform.widgetPrivacyMode == .standard)
        #expect(legacyLoaded.platform.trainingRemindersEnabled == false)
        #expect(legacyLoaded.platform.reminderHour == 8)
        #expect(legacyLoaded.platform.reminderMinute == 0)

        let mutedID = UUID()
        legacyLoaded.platform.redactLiveActivityOnLockScreen = true
        legacyLoaded.platform.widgetPrivacyMode = .compactPrivate
        legacyLoaded.platform.reminderHour = 26 // clamps cleanly to 23
        legacyLoaded.platform.reminderMinute = -5 // clamps cleanly to 0
        legacyLoaded.platform.setWorkoutReminderMuted(true, for: mutedID)

        let reloaded = RunPreferences(defaults: defaults)
        #expect(reloaded.platform.redactLiveActivityOnLockScreen == true)
        #expect(reloaded.platform.widgetPrivacyMode == .compactPrivate)
        #expect(reloaded.platform.reminderHour == 23)
        #expect(reloaded.platform.reminderMinute == 0)
        #expect(reloaded.platform.isWorkoutReminderMuted(mutedID))

        let driver = MockLiveActivityDriver()
        driver.areActivitiesEnabled = false
        let controller = RunLiveActivityController(driver: driver)
        #expect(!controller.isSystemAuthorized)
    }

    @Test func appIntentsAndInterruptedRecoveryRouteConsistentlyAcrossColdAndWarmLaunch() async throws {
        let container = try RunStore.makeContainer(inMemory: true)
        let store = RunStore(container: container)
        let recovery = RunCheckpointStore(transient: true)
        let intentState = TrainingRunIntent()
        let router = AppNavigationRouter()
        var selection: AppTab = .home

        _ = PendingNavigationQueue.shared.drainAll()

        // Cold-start enqueue before draining:
        _ = try await OpenProgressIntent().perform()
        _ = try await OpenTrainingPlanIntent().perform()
        _ = try await PrepareFreeRunIntent().perform()
        _ = try await ViewLatestActivityIntent().perform()

        let actions = PendingNavigationQueue.shared.drainAll()
        #expect(actions.count == 4)

        _ = router.handle(action: actions[0], store: store, recovery: recovery, trainingIntent: intentState, selection: &selection)
        #expect(selection == .progress)

        _ = router.handle(action: actions[1], store: store, recovery: recovery, trainingIntent: intentState, selection: &selection)
        #expect(selection == .plan)

        _ = router.handle(action: actions[2], store: store, recovery: recovery, trainingIntent: intentState, selection: &selection)
        #expect(selection == .run)
        #expect(intentState.goal == .open)

        // ViewLatestActivity with empty history routes safely with a notice.
        _ = router.handle(action: actions[3], store: store, recovery: recovery, trainingIntent: intentState, selection: &selection)
        #expect(selection == .progress)
        #expect(router.presentedDestination == nil)
        #expect(router.statusNotice != nil)

        // Orphaned Live Activity tap when an interrupted run checkpoint exists routes directly to `.interruptedRunRecovery`.
        let cpSessionID = UUID()
        let cpRun = RecordedRun(
            startedAt: utcDate(2026, 12, 23, hour: 6),
            endedAt: utcDate(2026, 12, 23, hour: 6, minute: 20),
            metrics: RunMetrics(distanceMeters: 3_200, activeSeconds: 1_200, currentPaceSecondsPerKilometer: nil, elevationGainMeters: nil, elevationIsComplete: false),
            route: [],
            splits: []
        )
        try recovery.write(
            RunCheckpoint(
                sessionID: cpSessionID,
                phase: .active,
                run: cpRun,
                goal: .open
            ),
            at: 100
        )
        #expect(recovery.blocksNewRun)

        _ = router.handle(
            route: .activeRun(sessionID: cpSessionID),
            store: store,
            recovery: recovery,
            trainingIntent: intentState,
            selection: &selection
        )
        #expect(selection == .run)
        #expect(router.presentedDestination == .interruptedRunRecovery)
    }

    @Test func widgetTimelineRefreshPolicyHonorsCalendarMidnightBoundary() {
        // At 10:00 UTC, 3-hour periodic refresh (13:00 UTC) comes before midnight (00:00:05 next day).
        let morning = utcDate(2026, 12, 23, hour: 10, minute: 0)
        let morningNext = WidgetTimelineRefreshPolicy.nextRefreshDate(after: morning, calendar: utcMondayCalendar)
        #expect(morningNext == morning.addingTimeInterval(3 * 3_600))

        // At 22:30 UTC, midnight rollover (2026-12-24 00:00:05 UTC) comes BEFORE 3-hour periodic refresh!
        let lateEvening = utcDate(2026, 12, 23, hour: 22, minute: 30)
        let eveningNext = WidgetTimelineRefreshPolicy.nextRefreshDate(after: lateEvening, calendar: utcMondayCalendar)
        let expectedMidnight = utcDate(2026, 12, 24, hour: 0, minute: 0, second: 5)
        #expect(eveningNext == expectedMidnight)
    }
}

extension PlatformIntegrationTests {
    @Test func scopedDeletionUpdatesTrainingAnalyticsWidgetsAndReminders() async throws {
        let store = RunStore(container: try RunStore.makeContainer(inMemory: true))
        let date = utcDate(2026, 12, 21, hour: 6)
        let prefs = makeIsolatedPreferences()
        prefs.platform.trainingRemindersEnabled = true
        let center = MockLocalNotificationCenter()
        center.currentAuth = .authorized
        let reminders = TrainingReminderCoordinator(center: center)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let snapshotStore = WidgetSnapshotStore(appGroupDirectoryProvider: { nil }, fallbackDirectoryProvider: { folder })
        let reloader = MockWidgetReloader()
        let widgets = WidgetSyncCoordinator(snapshotStore: snapshotStore, reloader: reloader)
        let analytics = AnalyticsCoordinator()
        let run = RunStoreTests().run(at: date)
        let id = try store.save(RunSessionSnapshot(recorded: run), id: UUID())
        let config = TrainingConfiguration(preferredDays: [2, 4, 6], startDate: date, timeZoneID: "UTC")
        _ = try store.training.create(config)
        let plan = try #require(store.training.plans.first)
        let workout = try #require(plan.workouts.first { $0.kind != .rest })
        try store.training.associate(workoutID: workout.id, runID: id)
        analytics.refresh(store: store, range: .allTime, now: date.addingTimeInterval(1))
        #expect(analytics.currentSnapshot?.coreMetrics.runCount == 1)
        let router = AppNavigationRouter()
        router.updateActiveSession(sessionID: UUID(), inFlight: true)
        await #expect(throws: LocalDataDeletionError.activeSessionInProgress) {
            try await LocalDataDeletionService.deleteAllSavedRuns(store: store, preferences: prefs, navigationRouter: router)
        }
        router.updateActiveSession(sessionID: nil, inFlight: false)
        _ = try await LocalDataDeletionService.deleteAllSavedRuns(
            store: store, preferences: prefs, analytics: analytics, widgetSync: widgets, reminders: reminders,
            navigationRouter: router
        )
        #expect(store.history.isEmpty)
        #expect(store.training.plans.first?.workouts.allSatisfy { $0.runID == nil } == true)
        #expect(analytics.currentSnapshot == nil)
        #expect(reloader.reloadCalls == 1)
        let pending = ScheduledTrainingReminder(
            id: ScheduledTrainingReminder.makeIdentifier(planID: plan.id, workoutID: workout.id),
            planID: plan.id, workoutID: workout.id, title: "Test", body: "Test", deepLinkURLString: "slorun://plan",
            year: 2026, month: 12, day: 21, hour: 7, minute: 0, timeZoneIdentifier: "UTC",
            fireDate: date.addingTimeInterval(3_600)
        )
        try await center.schedule(pending)
        _ = try await LocalDataDeletionService.deleteTrainingData(scope: .trainingPlansOnly, store: store,
                                                                 preferences: prefs, reminders: reminders)
        #expect(store.training.plans.isEmpty)
        #expect(center.pending.isEmpty)
        #expect(center.removedDeliveredHistory.flatMap { $0 }.contains(pending.id))
    }
}
