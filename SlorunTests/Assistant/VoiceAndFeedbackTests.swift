import Foundation
import Testing
@testable import Slorun

@MainActor
private final class MockSpeechSynthesizer: SpeechSynthesizing {
    var isSpeaking = false
    var onDidFinish: (@MainActor () -> Void)?
    var onDidCancel: (@MainActor () -> Void)?
    var spoken: [SpeechRequest] = []
    var stopCount = 0
    var shouldFailSpeak = false
    var installedLanguages: [String] = ["en-US", "tr-TR"]

    @discardableResult
    func speak(_ request: SpeechRequest) -> Bool {
        if shouldFailSpeak { return false }
        isSpeaking = true
        spoken.append(request)
        return true
    }

    func stopSpeaking(immediately: Bool) {
        stopCount += 1
        isSpeaking = false
    }

    func finishCurrent() {
        isSpeaking = false
        onDidFinish?()
    }

    func availableLanguages() -> [VoiceLanguageOption] {
        installedLanguages.map { VoiceLanguageOption(id: $0, displayName: $0) }
    }

    func hasVoice(for languageCode: String?) -> Bool {
        guard let languageCode else { return !installedLanguages.isEmpty }
        return installedLanguages.contains(languageCode)
    }
}

@MainActor
private final class MockAudioSession: AudioSessionManaging {
    var isActive = false
    var isInterrupted = false
    var activateCalls = 0
    var deactivateCalls = 0
    var shouldFailActivation = false

    var onInterruptionBegan: (@MainActor () -> Void)?
    var onInterruptionEnded: (@MainActor (_ shouldResume: Bool) -> Void)?
    var onRouteChanged: (@MainActor (_ reason: AudioRouteChangeReason) -> Void)?

    @discardableResult
    func activateForSpeech() -> Bool {
        activateCalls += 1
        guard !isInterrupted, !shouldFailActivation else { return false }
        isActive = true
        return true
    }

    func deactivateAfterSpeech() {
        deactivateCalls += 1
        isActive = false
    }

    func simulateInterruptionBegan() {
        isInterrupted = true
        isActive = false
        onInterruptionBegan?()
    }

    func simulateInterruptionEnded(shouldResume: Bool) {
        isInterrupted = false
        onInterruptionEnded?(shouldResume)
    }

    func simulateRouteChange(_ reason: AudioRouteChangeReason) {
        onRouteChanged?(reason)
    }
}

@MainActor
private final class MockHapticProvider: HapticProviding {
    var triggered: [HapticPattern] = []
    func trigger(_ pattern: HapticPattern) { triggered.append(pattern) }
}

@MainActor
struct VoiceAndFeedbackTests {
    @Test func voicePreferenceDefaultsAreOptInAndPreserveLegacyKeys() throws {
        let suite = "slorun.test.assistant.prefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let initial = RunPreferences(defaults: defaults)
        #expect(!initial.assistant.voiceEnabled)
        #expect(initial.assistant.hapticsEnabled)
        #expect(initial.kilometerAlerts)
        #expect(!initial.autoPause)
        #expect(!initial.showWeather)
        #expect(initial.assistant.distanceInterval == .eachKilometer)
        #expect(initial.assistant.timeInterval == .off)

        initial.assistant.voiceEnabled = true
        initial.assistant.timeInterval = .fiveMinutes
        initial.assistant.speechRate = .fast
        initial.assistant.speechVolume = 0.8

        let reloaded = RunPreferences(defaults: defaults)
        #expect(reloaded.assistant.voiceEnabled)
        #expect(reloaded.assistant.timeInterval == .fiveMinutes)
        #expect(reloaded.assistant.speechRate == .fast)
        #expect(reloaded.assistant.speechVolume == 0.8)
        #expect(reloaded.kilometerAlerts)
    }

    @Test func distanceMilestonesHandleSkippedThresholdsAndConsolidateWithGoalCompletion() {
        let sessionID = UUID()
        var tracker = FeedbackMilestoneTracker()
        tracker.reset(sessionID: sessionID)
        var prefs = AssistantPreferences()
        prefs.distanceInterval = .eachKilometer

        let goal = RunGoal.distance(meters: 3_000)

        // Jump directly to 2,200 m (skips 1 km threshold -> emits index 2 once, not 1 then 2).
        let firstMetrics = RunFeedbackMetricsSnapshot(
            distanceMeters: 2_200,
            activeSeconds: 660,
            averagePaceSecondsPerKilometer: 300,
            goal: goal,
            goalProgress: goal.progress(distanceMeters: 2_200, activeSeconds: 660)
        )
        let firstEvents = tracker.evaluateActiveUpdate(
            sessionID: sessionID,
            at: 660,
            metrics: firstMetrics,
            preferences: prefs,
            hasGPSIssue: false
        )
        #expect(firstEvents.contains { $0.kind == .goalProgressMilestone(percent: 50) })
        #expect(firstEvents.contains { $0.kind == .distanceMilestone(index: 2, distanceMeters: 2_000) })
        #expect(!firstEvents.contains { $0.kind == .distanceMilestone(index: 1, distanceMeters: 1_000) })

        // Crossing 3,000 m reaches the distance goal simultaneously: consolidated into goalAchieved.
        let finalMetrics = RunFeedbackMetricsSnapshot(
            distanceMeters: 3_010,
            activeSeconds: 905,
            averagePaceSecondsPerKilometer: 300,
            goal: goal,
            goalProgress: goal.progress(distanceMeters: 3_010, activeSeconds: 905)
        )
        let finalEvents = tracker.evaluateActiveUpdate(
            sessionID: sessionID,
            at: 905,
            metrics: finalMetrics,
            preferences: prefs,
            hasGPSIssue: false
        )
        #expect(finalEvents.contains { $0.kind == .goalAchieved })
        #expect(!finalEvents.contains {
            if case .distanceMilestone = $0.kind { return true }
            return false
        })

        // Further updates do not repeat goalAchieved or distance index 3.
        let repeatEvents = tracker.evaluateActiveUpdate(
            sessionID: sessionID,
            at: 920,
            metrics: finalMetrics,
            preferences: prefs,
            hasGPSIssue: false
        )
        #expect(repeatEvents.isEmpty)
    }

    @Test func timeMilestonesTrackActiveSecondsAndIgnoreUnchangedPausedTime() {
        let sessionID = UUID()
        var tracker = FeedbackMilestoneTracker()
        tracker.reset(sessionID: sessionID)
        var prefs = AssistantPreferences()
        prefs.distanceInterval = .off
        prefs.timeInterval = .fiveMinutes

        let at4Min = RunFeedbackMetricsSnapshot(distanceMeters: 800, activeSeconds: 240)
        #expect(tracker.evaluateActiveUpdate(sessionID: sessionID, at: 240, metrics: at4Min, preferences: prefs, hasGPSIssue: false).isEmpty)

        // Simulate pause: wall/monotonic clock advances to 600s, activeSeconds stays 240s.
        #expect(tracker.evaluateActiveUpdate(sessionID: sessionID, at: 600, metrics: at4Min, preferences: prefs, hasGPSIssue: false).isEmpty)

        // Resume and cross 5 minutes of active time.
        let at5Min = RunFeedbackMetricsSnapshot(distanceMeters: 1_000, activeSeconds: 305)
        let events = tracker.evaluateActiveUpdate(sessionID: sessionID, at: 665, metrics: at5Min, preferences: prefs, hasGPSIssue: false)
        #expect(events.count == 1)
        #expect(events.first?.kind == .timeMilestone(index: 1, activeSeconds: 300))
    }

    @Test func gpsStatusTransitionsAreDebouncedAndRequirePriorGoodFix() {
        let sessionID = UUID()
        var tracker = FeedbackMilestoneTracker()
        tracker.reset(sessionID: sessionID)
        var prefs = AssistantPreferences()
        prefs.distanceInterval = .off

        let metrics = RunFeedbackMetricsSnapshot(distanceMeters: 100, activeSeconds: 30)

        // Initial acquiring state before first good fix does not announce GPS degraded.
        #expect(tracker.evaluateActiveUpdate(sessionID: sessionID, at: 5, metrics: metrics, preferences: prefs, hasGPSIssue: true).isEmpty)

        // First good fix establishes baseline.
        #expect(tracker.evaluateActiveUpdate(sessionID: sessionID, at: 10, metrics: metrics, preferences: prefs, hasGPSIssue: false).isEmpty)

        // Degraded after good fix emits once.
        let degraded = tracker.evaluateActiveUpdate(sessionID: sessionID, at: 15, metrics: metrics, preferences: prefs, hasGPSIssue: true)
        #expect(degraded.map(\.kind) == [.gpsDegraded])

        // Immediate recovery within cooldown is debounced.
        #expect(tracker.evaluateActiveUpdate(sessionID: sessionID, at: 20, metrics: metrics, preferences: prefs, hasGPSIssue: false).isEmpty)

        // Recovery after cooldown emits gpsRestored.
        let restored = tracker.evaluateActiveUpdate(sessionID: sessionID, at: 40, metrics: metrics, preferences: prefs, hasGPSIssue: false)
        #expect(restored.map(\.kind) == [.gpsRestored])
    }

    @Test func voiceEngineDeduplicatesScopesBySessionAndRespectsPriority() {
        let synth = MockSpeechSynthesizer()
        let audio = MockAudioSession()
        let engine = VoiceEngine(synthesizer: synth, audioSession: audio)
        let sessionA = UUID()
        let sessionB = UUID()

        engine.beginSession(sessionA)

        // Enqueue normal milestone.
        let milestone = SpeechRequest(
            sessionID: sessionA,
            text: "1 kilometer.",
            priority: .normal,
            deduplicationKey: "\(sessionA):distance-1",
            languageCode: "en-US",
            rate: 0.5,
            volume: 1.0
        )
        #expect(engine.enqueue(milestone))
        #expect(synth.spoken.count == 1)
        #expect(audio.isActive)

        // Duplicate key is ignored.
        #expect(!engine.enqueue(milestone))
        #expect(synth.spoken.count == 1)

        // Low-priority GPS message does not interrupt active milestone.
        let gps = SpeechRequest(
            sessionID: sessionA,
            text: "GPS signal weakened.",
            priority: .low,
            deduplicationKey: "\(sessionA):gps-1",
            languageCode: "en-US",
            rate: 0.5,
            volume: 1.0
        )
        #expect(!engine.enqueue(gps))

        // Event from another session is rejected.
        let foreign = SpeechRequest(
            sessionID: sessionB,
            text: "Foreign session.",
            priority: .high,
            deduplicationKey: "\(sessionB):high",
            languageCode: "en-US",
            rate: 0.5,
            volume: 1.0
        )
        #expect(!engine.enqueue(foreign))

        // Critical session completion cancels active speech and flushes queue.
        let completed = SpeechRequest(
            sessionID: sessionA,
            text: "Run completed.",
            priority: .critical,
            deduplicationKey: "\(sessionA):completed",
            languageCode: "en-US",
            rate: 0.5,
            volume: 1.0
        )
        #expect(engine.enqueue(completed))
        #expect(synth.stopCount == 1)
        #expect(synth.spoken.last?.text == "Run completed.")

        // Finishing drains queue and deactivates audio session.
        synth.finishCurrent()
        #expect(!engine.isSpeaking)
        #expect(!audio.isActive)
        #expect(audio.deactivateCalls >= 1)
    }

    @Test func audioInterruptionsAndRouteChangesCancelSpeechSafely() {
        let synth = MockSpeechSynthesizer()
        let audio = MockAudioSession()
        let engine = VoiceEngine(synthesizer: synth, audioSession: audio)
        let session = UUID()
        engine.beginSession(session)

        let req = SpeechRequest(
            sessionID: session,
            text: "Run started.",
            priority: .high,
            deduplicationKey: "\(session):start",
            languageCode: nil,
            rate: 0.5,
            volume: 1.0
        )
        #expect(engine.enqueue(req))
        #expect(engine.isSpeaking)

        // Incoming phone call interruption cancels active speech and blocks new speech until ended.
        audio.simulateInterruptionBegan()
        #expect(!engine.isSpeaking)
        #expect(!engine.enqueue(SpeechRequest(
            sessionID: session,
            text: "During call.",
            priority: .high,
            deduplicationKey: "\(session):call",
            languageCode: nil,
            rate: 0.5,
            volume: 1.0
        )))

        audio.simulateInterruptionEnded(shouldResume: true)
        #expect(engine.enqueue(SpeechRequest(
            sessionID: session,
            text: "After call.",
            priority: .normal,
            deduplicationKey: "\(session):after-call",
            languageCode: nil,
            rate: 0.5,
            volume: 1.0
        )))

        // Disconnecting headphones cancels active speech cleanly.
        audio.simulateRouteChange(.oldDeviceUnavailable)
        #expect(!engine.isSpeaking)
        #expect(!audio.isActive)
    }

    @Test func formatterRespectsUnitsAndOmitsInvalidMetrics() throws {
        let sessionID = UUID()
        var prefs = AssistantPreferences()
        prefs.includedMetrics = [.distance, .activeDuration, .averagePace, .currentPace, .goalProgress]

        // Invalid paces (NaN, negative, infinity) must never appear in announcements.
        let invalidMetrics = RunFeedbackMetricsSnapshot(
            distanceMeters: 1_000,
            activeSeconds: 300,
            averagePaceSecondsPerKilometer: .nan,
            currentPaceSecondsPerKilometer: -10,
            goal: .open,
            goalProgress: nil
        )
        let kmEvent = RunFeedbackEvent(
            sessionID: sessionID,
            occurredAt: 300,
            kind: .distanceMilestone(index: 1, distanceMeters: 1_000),
            metrics: invalidMetrics
        )
        let kmFormat = DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US"))
        let kmMessage = try #require(VoiceMessageFormatter.message(for: kmEvent, preferences: prefs, format: kmFormat))
        #expect(kmMessage.localizedCaseInsensitiveContains("kilometer"))
        #expect(!kmMessage.localizedCaseInsensitiveContains("pace"))
        #expect(!kmMessage.contains("nan"))

        // Valid pace with miles unit formats in miles.
        let validMetrics = RunFeedbackMetricsSnapshot(
            distanceMeters: 1_609.344,
            activeSeconds: 480,
            averagePaceSecondsPerKilometer: 298.258,
            currentPaceSecondsPerKilometer: nil,
            goal: .open,
            goalProgress: nil
        )
        let mileEvent = RunFeedbackEvent(
            sessionID: sessionID,
            occurredAt: 480,
            kind: .distanceMilestone(index: 1, distanceMeters: 1_609.344),
            metrics: validMetrics
        )
        let mileFormat = DistanceFormat(unit: .miles, locale: Locale(identifier: "en_US"))
        let mileMessage = try #require(VoiceMessageFormatter.message(for: mileEvent, preferences: prefs, format: mileFormat))
        #expect(mileMessage.localizedCaseInsensitiveContains("mile"))
        #expect(mileMessage.localizedCaseInsensitiveContains("per mile"))
    }

    @Test func coordinatorRoutesToVoiceOverWhenActiveAndRateLimitsHaptics() {
        @MainActor final class VoiceOverSpy {
            var isRunning = true
            var messages: [String] = []
        }
        let synth = MockSpeechSynthesizer()
        let audio = MockAudioSession()
        let haptics = MockHapticProvider()
        let spy = VoiceOverSpy()

        let coordinator = RunAssistantCoordinator(
            voice: VoiceEngine(synthesizer: synth, audioSession: audio),
            haptics: HapticFeedbackController(provider: haptics),
            isVoiceOverRunning: { spy.isRunning },
            postVoiceOver: { spy.messages.append($0) }
        )

        let sessionID = UUID()
        coordinator.beginSession(sessionID)

        var prefs = AssistantPreferences()
        prefs.voiceEnabled = true
        prefs.hapticsEnabled = true

        let format = DistanceFormat(unit: .kilometers, locale: Locale(identifier: "en_US"))
        let event1 = RunFeedbackEvent(
            sessionID: sessionID,
            occurredAt: 10,
            kind: .distanceMilestone(index: 1, distanceMeters: 1_000),
            metrics: RunFeedbackMetricsSnapshot(distanceMeters: 1_000, activeSeconds: 300)
        )

        // When VoiceOver is running, AVSpeechSynthesizer is NOT invoked simultaneously.
        coordinator.handle(event1, preferences: prefs, format: format)
        #expect(synth.spoken.isEmpty)
        #expect(spy.messages.count == 1)
        #expect(haptics.triggered == [.milestone])

        // Rapid duplicate haptic within 1s is suppressed.
        let event2 = RunFeedbackEvent(
            sessionID: sessionID,
            occurredAt: 10.4,
            kind: .distanceMilestone(index: 2, distanceMeters: 2_000),
            metrics: RunFeedbackMetricsSnapshot(distanceMeters: 2_000, activeSeconds: 600)
        )
        coordinator.handle(event2, preferences: prefs, format: format)
        #expect(haptics.triggered.count == 1)

        // When VoiceOver is off and voice is enabled, AVSpeechSynthesizer speaks.
        spy.isRunning = false
        let event3 = RunFeedbackEvent(
            sessionID: sessionID,
            occurredAt: 20,
            kind: .pausedManually,
            metrics: RunFeedbackMetricsSnapshot(distanceMeters: 2_000, activeSeconds: 600)
        )
        coordinator.handle(event3, preferences: prefs, format: format)
        #expect(synth.spoken.count == 1)
        #expect(haptics.triggered == [.milestone, .pause])
    }
}
