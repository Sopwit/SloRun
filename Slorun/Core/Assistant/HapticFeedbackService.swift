import Foundation
import UIKit

nonisolated enum HapticPattern: Equatable, Hashable, Sendable {
    case countdownComplete
    case milestone
    case goalAchieved
    case pause
    case resume
}

@MainActor
protocol HapticProviding: AnyObject {
    func trigger(_ pattern: HapticPattern)
}

@MainActor
final class NativeHapticProvider: HapticProviding {
    private let notification = UINotificationFeedbackGenerator()
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)

    func trigger(_ pattern: HapticPattern) {
        switch pattern {
        case .countdownComplete:
            mediumImpact.prepare()
            mediumImpact.impactOccurred()
        case .milestone, .goalAchieved:
            notification.prepare()
            notification.notificationOccurred(.success)
        case .pause, .resume:
            lightImpact.prepare()
            lightImpact.impactOccurred()
        }
    }
}

/// Restrained haptic feedback controller with rate-limiting so rapid transitions never spam vibration.
@MainActor
final class HapticFeedbackController {
    static let minimumRepeatInterval: TimeInterval = 1.0

    private let provider: any HapticProviding
    private var lastTriggeredAt: [HapticPattern: TimeInterval] = [:]

    init(provider: (any HapticProviding)? = nil) {
        self.provider = provider ?? NativeHapticProvider()
    }

    @discardableResult
    func trigger(
        _ pattern: HapticPattern,
        enabled: Bool,
        at seconds: TimeInterval
    ) -> Bool {
        guard enabled else { return false }
        if let last = lastTriggeredAt[pattern], seconds - last < Self.minimumRepeatInterval {
            return false
        }
        lastTriggeredAt[pattern] = seconds
        provider.trigger(pattern)
        return true
    }

    func reset() {
        lastTriggeredAt.removeAll()
    }
}
