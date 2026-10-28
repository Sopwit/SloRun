import Foundation

/// Movement evidence only; never owns metrics, accepts coordinates into a route, or edits GPS gates.
/// Call only after the existing LocationFilter/RunTracker has accepted the sample.
nonisolated struct AutoPausePolicy: Sendable {
    enum Action: Equatable { case pause, resume }
    static let maximumEvidenceAccuracy: Double = 10
    static let maximumEvidenceAge: TimeInterval = 3
    static let maximumEvidenceGap: TimeInterval = 5
    static let stationarySeconds: TimeInterval = 15
    static let stationaryRadius: Double = 4
    static let cooldownSeconds: TimeInterval = 20
    static let movingSeconds: TimeInterval = 5

    private var anchor: LocationSample?
    private var last: LocationSample?
    private var began: TimeInterval?
    private var samples = 0
    private var movingSteps = 0
    private var lastDisplacement = 0.0
    private var mayPauseAfter: TimeInterval = 0

    mutating func reset(at now: RunInstant) {
        invalidate()
        mayPauseAfter = now.seconds + Self.cooldownSeconds
    }
    mutating func invalidate() {
        anchor = nil; last = nil; began = nil; samples = 0; movingSteps = 0; lastDisplacement = 0
    }
    mutating func receiveAccepted(_ sample: LocationSample, at now: RunInstant, autoPaused: Bool) -> Action? {
        guard sample.horizontalAccuracy <= Self.maximumEvidenceAccuracy,
              (0...Self.maximumEvidenceAge).contains(now.date.timeIntervalSince(sample.timestamp)) else {
            invalidate(); return nil
        }
        if let last, sample.timestamp.timeIntervalSince(last.timestamp) > Self.maximumEvidenceGap { invalidate() }
        if let last, sample.timestamp <= last.timestamp { invalidate(); return nil }
        guard let anchor, let began else {
            seed(sample, at: now); return nil
        }
        let displacement = anchor.distance(to: sample)
        last = sample
        samples += 1
        if autoPaused {
            // Require sustained forward displacement, not a single accuracy jump or stationary jitter.
            let step = displacement - lastDisplacement
            if step < 1 { seed(sample, at: now); return nil }
            movingSteps += 1
            lastDisplacement = displacement
            let duration = now.seconds - began
            let threshold = max(12, 2 * max(anchor.horizontalAccuracy, sample.horizontalAccuracy))
            if duration >= Self.movingSeconds, samples >= 4, movingSteps >= 3,
               displacement >= threshold, displacement / max(duration, 1) >= 1,
               (!sample.speed.isFinite || sample.speed < 0 || sample.speed >= 0.8) {
                reset(at: now)
                return .resume
            }
        } else {
            if displacement > Self.stationaryRadius || (sample.speed.isFinite && sample.speed > 0.5) {
                seed(sample, at: now); return nil
            }
            if now.seconds >= mayPauseAfter, now.seconds - began >= Self.stationarySeconds, samples >= 6 {
                invalidate()
                return .pause
            }
        }
        return nil
    }
    private mutating func seed(_ sample: LocationSample, at now: RunInstant) {
        anchor = sample; last = sample; began = now.seconds; samples = 1
        movingSteps = 0; lastDisplacement = 0
    }
}
