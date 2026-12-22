import AVFoundation
import Foundation

nonisolated enum AudioRouteChangeReason: Equatable, Sendable {
    case oldDeviceUnavailable
    case newDeviceAvailable
    case categoryChange
    case other
}

@MainActor
protocol AudioSessionManaging: AnyObject {
    var isActive: Bool { get }
    var isInterrupted: Bool { get }
    var onInterruptionBegan: (@MainActor () -> Void)? { get set }
    var onInterruptionEnded: (@MainActor (_ shouldResume: Bool) -> Void)? { get set }
    var onRouteChanged: (@MainActor (_ reason: AudioRouteChangeReason) -> Void)? { get set }

    @discardableResult
    func activateForSpeech() -> Bool
    func deactivateAfterSpeech()
}

/// Manages AVAudioSession only while speech feedback is active.
/// Uses ducking and spoken-audio mixing so music/podcasts are minimally disrupted,
/// and releases the session with notifyOthersOnDeactivation when speech ends.
@MainActor
final class NativeAudioSessionController: AudioSessionManaging {
    private(set) var isActive = false
    private(set) var isInterrupted = false

    var onInterruptionBegan: (@MainActor () -> Void)?
    var onInterruptionEnded: (@MainActor (_ shouldResume: Bool) -> Void)?
    var onRouteChanged: (@MainActor (_ reason: AudioRouteChangeReason) -> Void)?

    private var interruptionToken: NotificationToken?
    private var routeToken: NotificationToken?

    init(notificationCenter: NotificationCenter = .default) {
        let interruption = notificationCenter.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
            }
        }
        interruptionToken = NotificationToken(center: notificationCenter, token: interruption)

        let route = notificationCenter.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleRouteChange(reasonRaw: reasonRaw)
            }
        }
        routeToken = NotificationToken(center: notificationCenter, token: route)
    }

    @discardableResult
    func activateForSpeech() -> Bool {
        guard !isInterrupted else { return false }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .voicePrompt,
                options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
            )
            try session.setActive(true)
            isActive = true
            return true
        } catch {
            isActive = false
            return false
        }
    }

    func deactivateAfterSpeech() {
        guard isActive else { return }
        isActive = false
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            isInterrupted = true
            isActive = false
            onInterruptionBegan?()
        case .ended:
            isInterrupted = false
            let options = optionsRaw.map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            onInterruptionEnded?(options.contains(.shouldResume))
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonRaw: UInt?) {
        guard let reasonRaw, let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { return }
        let mapped: AudioRouteChangeReason
        switch reason {
        case .oldDeviceUnavailable: mapped = .oldDeviceUnavailable
        case .newDeviceAvailable: mapped = .newDeviceAvailable
        case .categoryChange: mapped = .categoryChange
        default: mapped = .other
        }
        onRouteChanged?(mapped)
    }
}

private nonisolated final class NotificationToken: @unchecked Sendable {
    private let center: NotificationCenter
    private let token: any NSObjectProtocol

    init(center: NotificationCenter, token: any NSObjectProtocol) {
        self.center = center
        self.token = token
    }

    deinit {
        center.removeObserver(token)
    }
}
