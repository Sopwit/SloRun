import Foundation
import Observation
import UIKit

/// Coordinates voice announcements, haptics, and VoiceOver notifications for a run session.
/// Ensures competing speech is avoided when VoiceOver is active, and keeps all failures
/// isolated from the authoritative RunSessionModel.
@MainActor @Observable
final class RunAssistantCoordinator {
    let voice: VoiceEngine
    @ObservationIgnored private let haptics: HapticFeedbackController
    @ObservationIgnored private let isVoiceOverRunning: @MainActor () -> Bool
    @ObservationIgnored private let postVoiceOver: @MainActor (String) -> Void

    init(
        voice: VoiceEngine? = nil,
        haptics: HapticFeedbackController? = nil,
        isVoiceOverRunning: @escaping @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning },
        postVoiceOver: @escaping @MainActor (String) -> Void = {
            UIAccessibility.post(notification: .announcement, argument: $0)
        }
    ) {
        self.voice = voice ?? VoiceEngine()
        self.haptics = haptics ?? HapticFeedbackController()
        self.isVoiceOverRunning = isVoiceOverRunning
        self.postVoiceOver = postVoiceOver
    }

    func beginSession(_ sessionID: UUID) {
        voice.beginSession(sessionID)
        haptics.reset()
    }

    func endSession(_ sessionID: UUID) {
        voice.endSession(sessionID)
        haptics.reset()
    }

    func cancelForDisabledVoice() {
        voice.cancelAll()
    }

    func handle(
        _ event: RunFeedbackEvent,
        preferences: AssistantPreferences,
        format: DistanceFormat
    ) {
        // 1. Optional, restrained haptic feedback.
        if let pattern = hapticPattern(for: event.kind) {
            haptics.trigger(pattern, enabled: preferences.hapticsEnabled, at: event.occurredAt)
        }

        // 2. Spoken / VoiceOver feedback.
        let message = VoiceMessageFormatter.message(for: event, preferences: preferences, format: format)

        if isVoiceOverRunning() {
            // Avoid overlapping AVSpeechSynthesizer audio with VoiceOver speech.
            // Route concise announcements through VoiceOver instead.
            if let message {
                postVoiceOver(message)
            }
            return
        }

        guard preferences.voiceEnabled, let message else { return }

        let request = SpeechRequest(
            sessionID: event.sessionID,
            text: message,
            priority: event.priority,
            deduplicationKey: event.deduplicationKey,
            languageCode: preferences.speechLanguageCode,
            rate: preferences.speechRate.avSpeechRate,
            volume: preferences.clampedVolume
        )
        _ = voice.enqueue(request)
    }

    func announceKilometerLegacy(milestone: RunMilestone, hapticsEnabled: Bool, voiceEnabled: Bool) {
        // Preserves existing kilometer-alert haptic & VoiceOver behavior when voice interval is off.
        haptics.trigger(.milestone, enabled: hapticsEnabled, at: milestone.occurredAt)
        if isVoiceOverRunning(), !voiceEnabled {
            postVoiceOver(String(localized: "Kilometer \(milestone.id) completed"))
        }
    }

    func announceCountdown(_ step: RunSessionModel.CountdownStep) {
        if isVoiceOverRunning() {
            postVoiceOver(step.display)
        }
    }

    func previewVoice(preferences: AssistantPreferences, format: DistanceFormat) {
        let sample = VoiceMessageFormatter.previewMessage(preferences: preferences, format: format)
        if isVoiceOverRunning() {
            postVoiceOver(sample)
        } else {
            voice.preview(text: sample, preferences: preferences)
        }
    }

    func stopPreview() {
        voice.cancelAll()
    }

    private func hapticPattern(for kind: RunFeedbackEvent.Kind) -> HapticPattern? {
        switch kind {
        case .countdownCompleted: .countdownComplete
        case .distanceMilestone, .workoutSegmentStarted, .workoutSegmentCompleted: .milestone
        case .goalAchieved, .structuredWorkoutCompleted: .goalAchieved
        case .pausedManually, .pausedAutomatically: .pause
        case .resumedManually, .resumedAutomatically: .resume
        case .sessionStarted, .timeMilestone, .goalProgressMilestone, .gpsDegraded, .gpsRestored, .sessionCompleted,
             .structuredWorkoutStarted, .workoutSegmentApproaching, .workoutRepetitionChanged, .workoutPaceStatus:
            nil
        }
    }
}
