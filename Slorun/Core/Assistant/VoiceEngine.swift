import AVFoundation
import Foundation
import Observation

nonisolated struct VoiceLanguageOption: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let displayName: String
}

nonisolated struct SpeechRequest: Equatable, Sendable {
    let id: UUID
    let sessionID: UUID?
    let text: String
    let priority: FeedbackPriority
    let deduplicationKey: String
    let languageCode: String?
    let rate: Float
    let volume: Float

    init(
        id: UUID = UUID(),
        sessionID: UUID?,
        text: String,
        priority: FeedbackPriority,
        deduplicationKey: String,
        languageCode: String?,
        rate: Float,
        volume: Float
    ) {
        self.id = id
        self.sessionID = sessionID
        self.text = text
        self.priority = priority
        self.deduplicationKey = deduplicationKey
        self.languageCode = languageCode
        self.rate = rate
        self.volume = volume
    }
}

@MainActor
protocol SpeechSynthesizing: AnyObject {
    var isSpeaking: Bool { get }
    var onDidFinish: (@MainActor () -> Void)? { get set }
    var onDidCancel: (@MainActor () -> Void)? { get set }

    @discardableResult
    func speak(_ request: SpeechRequest) -> Bool
    func stopSpeaking(immediately: Bool)
    func availableLanguages() -> [VoiceLanguageOption]
    func hasVoice(for languageCode: String?) -> Bool
}

@MainActor
final class NativeSpeechSynthesizer: SpeechSynthesizing {
    private let synthesizer = AVSpeechSynthesizer()
    private var delegateBridge: DelegateBridge?

    var isSpeaking: Bool { synthesizer.isSpeaking }
    var onDidFinish: (@MainActor () -> Void)?
    var onDidCancel: (@MainActor () -> Void)?

    init() {
        let bridge = DelegateBridge(
            onFinish: { [weak self] in self?.onDidFinish?() },
            onCancel: { [weak self] in self?.onDidCancel?() }
        )
        self.delegateBridge = bridge
        synthesizer.delegate = bridge
    }

    @discardableResult
    func speak(_ request: SpeechRequest) -> Bool {
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.rate = min(
            AVSpeechUtteranceMaximumSpeechRate,
            max(AVSpeechUtteranceMinimumSpeechRate, request.rate)
        )
        utterance.volume = min(1.0, max(0.0, request.volume))

        if let languageCode = request.languageCode,
           let voice = AVSpeechSynthesisVoice(language: languageCode) {
            utterance.voice = voice
        } else if let currentVoice = AVSpeechSynthesisVoice(language: Locale.current.identifier) {
            utterance.voice = currentVoice
        }
        // If no matching local voice is available, AVSpeechSynthesizer uses the system fallback safely.

        synthesizer.speak(utterance)
        return true
    }

    func stopSpeaking(immediately: Bool) {
        guard synthesizer.isSpeaking || synthesizer.isPaused else { return }
        synthesizer.stopSpeaking(at: immediately ? .immediate : .word)
    }

    func availableLanguages() -> [VoiceLanguageOption] {
        let locale = Locale.current
        var seen = Set<String>()
        var options: [VoiceLanguageOption] = []
        for voice in AVSpeechSynthesisVoice.speechVoices() {
            let code = voice.language
            guard !code.isEmpty, seen.insert(code).inserted else { continue }
            let name = locale.localizedString(forIdentifier: code) ?? code
            options.append(VoiceLanguageOption(id: code, displayName: name))
        }
        return options.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    func hasVoice(for languageCode: String?) -> Bool {
        guard let languageCode, !languageCode.isEmpty else {
            return AVSpeechSynthesisVoice(language: Locale.current.identifier) != nil
                || !AVSpeechSynthesisVoice.speechVoices().isEmpty
        }
        return AVSpeechSynthesisVoice(language: languageCode) != nil
    }

    private final class DelegateBridge: NSObject, AVSpeechSynthesizerDelegate {
        let onFinish: @MainActor @Sendable () -> Void
        let onCancel: @MainActor @Sendable () -> Void

        init(
            onFinish: @escaping @MainActor @Sendable () -> Void,
            onCancel: @escaping @MainActor @Sendable () -> Void
        ) {
            self.onFinish = onFinish
            self.onCancel = onCancel
            super.init()
        }

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            let callback = onFinish
            Task { @MainActor in callback() }
        }

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            let callback = onCancel
            Task { @MainActor in callback() }
        }
    }
}

/// Bounded, session-scoped voice synthesis queue with prioritization, deduplication,
/// and audio-session lifecycle coordination. Failures never affect run recording.
@MainActor @Observable
final class VoiceEngine {
    static let maxQueueSize = 4

    private(set) var activeSessionID: UUID?
    private(set) var activeRequest: SpeechRequest?
    private(set) var queue: [SpeechRequest] = []
    private(set) var isSpeaking = false

    @ObservationIgnored private let synthesizer: any SpeechSynthesizing
    @ObservationIgnored private let audioSession: any AudioSessionManaging
    @ObservationIgnored private var recentDeduplicationKeys: [String] = []
    @ObservationIgnored private let maxRecentKeys = 64

    init(
        synthesizer: (any SpeechSynthesizing)? = nil,
        audioSession: (any AudioSessionManaging)? = nil
    ) {
        let synth = synthesizer ?? NativeSpeechSynthesizer()
        let audio = audioSession ?? NativeAudioSessionController()
        self.synthesizer = synth
        self.audioSession = audio

        synth.onDidFinish = { [weak self] in self?.handleSpeechFinished() }
        synth.onDidCancel = { [weak self] in self?.handleSpeechCancelled() }

        audio.onInterruptionBegan = { [weak self] in
            self?.cancelAll()
        }
        audio.onRouteChanged = { [weak self] reason in
            if reason == .oldDeviceUnavailable {
                self?.cancelAll()
            }
        }
    }

    func beginSession(_ sessionID: UUID) {
        if activeSessionID != sessionID {
            cancelAll()
            activeSessionID = sessionID
            recentDeduplicationKeys.removeAll()
        }
    }

    func endSession(_ sessionID: UUID) {
        guard activeSessionID == sessionID else { return }
        cancelAll()
        activeSessionID = nil
        recentDeduplicationKeys.removeAll()
    }

    @discardableResult
    func enqueue(_ request: SpeechRequest) -> Bool {
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Reject events belonging to a different session.
        if let reqSession = request.sessionID, let activeSessionID, reqSession != activeSessionID {
            return false
        }

        // Ignore while audio session is externally interrupted (e.g., phone call).
        guard !audioSession.isInterrupted else { return false }

        // Deduplicate within session.
        if !request.deduplicationKey.isEmpty,
           recentDeduplicationKeys.contains(request.deduplicationKey) {
            return false
        }

        // Critical events (e.g., session completed) stop stale speech and flush lower-priority queued items.
        if request.priority == .critical {
            queue.removeAll()
            if activeRequest != nil {
                synthesizer.stopSpeaking(immediately: true)
                activeRequest = nil
                isSpeaking = false
            }
            recordDeduplicationKey(request.deduplicationKey)
            queue.append(request)
            pumpQueue()
            return true
        }

        // Low-priority events (e.g., GPS status) never interrupt active or queued periodic/high feedback.
        if request.priority == .low {
            if activeRequest != nil || !queue.isEmpty {
                return false
            }
        }

        // High-priority events can preempt a currently speaking low-priority utterance.
        if request.priority == .high, let current = activeRequest, current.priority == .low {
            synthesizer.stopSpeaking(immediately: true)
            activeRequest = nil
            isSpeaking = false
        }

        recordDeduplicationKey(request.deduplicationKey)

        // Insert by priority (higher priority ahead of lower, FIFO within same priority).
        if let insertionIndex = queue.firstIndex(where: { $0.priority < request.priority }) {
            queue.insert(request, at: insertionIndex)
        } else {
            queue.append(request)
        }

        // Enforce bounded queue size by dropping the lowest-priority oldest item.
        while queue.count > Self.maxQueueSize {
            if let lowestIndex = queue.indices.min(by: { queue[$0].priority < queue[$1].priority }) {
                queue.remove(at: lowestIndex)
            } else {
                queue.removeLast()
            }
        }

        pumpQueue()
        return true
    }

    func preview(text: String, preferences: AssistantPreferences) {
        cancelAll()
        let request = SpeechRequest(
            sessionID: nil,
            text: text,
            priority: .high,
            deduplicationKey: "",
            languageCode: preferences.speechLanguageCode,
            rate: preferences.speechRate.avSpeechRate,
            volume: preferences.clampedVolume
        )
        _ = enqueue(request)
    }

    func cancelAll() {
        queue.removeAll()
        if activeRequest != nil || synthesizer.isSpeaking {
            synthesizer.stopSpeaking(immediately: true)
        }
        activeRequest = nil
        isSpeaking = false
        audioSession.deactivateAfterSpeech()
    }

    func availableLanguages() -> [VoiceLanguageOption] {
        synthesizer.availableLanguages()
    }

    func hasVoice(for languageCode: String?) -> Bool {
        synthesizer.hasVoice(for: languageCode)
    }

    private func pumpQueue() {
        guard activeRequest == nil, !queue.isEmpty else {
            if activeRequest == nil {
                isSpeaking = false
                audioSession.deactivateAfterSpeech()
            }
            return
        }

        guard !audioSession.isInterrupted else {
            cancelAll()
            return
        }

        let next = queue.removeFirst()
        guard audioSession.activateForSpeech() else {
            // Audio unavailable; drop cleanly without impacting run tracking.
            activeRequest = nil
            isSpeaking = false
            queue.removeAll()
            return
        }

        activeRequest = next
        isSpeaking = true
        if !synthesizer.speak(next) {
            activeRequest = nil
            isSpeaking = false
            pumpQueue()
        }
    }

    private func handleSpeechFinished() {
        activeRequest = nil
        isSpeaking = false
        pumpQueue()
    }

    private func handleSpeechCancelled() {
        activeRequest = nil
        isSpeaking = false
        if queue.isEmpty {
            audioSession.deactivateAfterSpeech()
        } else {
            pumpQueue()
        }
    }

    private func recordDeduplicationKey(_ key: String) {
        guard !key.isEmpty else { return }
        recentDeduplicationKeys.append(key)
        if recentDeduplicationKeys.count > maxRecentKeys {
            recentDeduplicationKeys.removeFirst(recentDeduplicationKeys.count - maxRecentKeys)
        }
    }
}
