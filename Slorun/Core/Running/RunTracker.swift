import Foundation

/// Deterministic value engine. Callers supply time; no timers or hardware dependencies.
nonisolated struct RunTracker {
    enum State: Equatable { case preparing, running, paused, finished }
    private(set) var state: State = .preparing
    private(set) var route: [RunTrackPoint] = []
    private(set) var splits: [RunSplit] = []
    private(set) var distanceMeters: Double = 0
    private(set) var lastRejection: LocationFilter.Rejection?
    private(set) var completedRun: RecordedRun?
    private(set) var timingEvents: [RunSessionTimingEvent] = []
    private var startedAt: Date?
    private var startedAtSeconds: TimeInterval?
    private var finishedAtDate: Date?
    private var finishedAtSeconds: TimeInterval?
    private var segmentStart: RunInstant?
    private var accumulatedSeconds: TimeInterval = 0
    private var previous: LocationSample?
    private var distanceAnchor: LocationSample?
    private var anchorActiveSeconds: TimeInterval = 0
    private var segment = 0
    private var paceWindow: [(time: TimeInterval, distance: Double)] = []
    private var latestFixSeconds: TimeInterval?
    private var lastSplitSeconds: TimeInterval = 0
    private var elevationAnchor: Double?
    private var elevationGain: Double = 0
    private var hasElevation = false
    private var elevationComplete = true
    private let filter = LocationFilter()

    static let paceWindowSeconds: TimeInterval = 20
    static let minimumPaceSeconds: TimeInterval = 5
    static let minimumPaceMeters: Double = 10
    static let elevationThreshold: Double = 3
    static let maximumVerticalAccuracy: Double = 10
    static let splitLengthMeters: Double = 1000

    mutating func start(at now: RunInstant) {
        guard state == .preparing else { return }
        startedAt = now.date
        startedAtSeconds = now.seconds
        finishedAtDate = nil
        finishedAtSeconds = nil
        timingEvents = []
        segmentStart = now
        state = .running
        lastRejection = nil
        clearBaseline()
    }

    func elapsed(at now: RunInstant) -> TimeInterval {
        accumulatedSeconds + (state == .running ? max(0, now.seconds - (segmentStart?.seconds ?? now.seconds)) : 0)
    }

    mutating func pause(at now: RunInstant, automatic: Bool = false) {
        guard state == .running else { return }
        accumulatedSeconds = elapsed(at: now)
        if let startedAtSeconds {
            let offset = max(accumulatedSeconds, now.seconds - startedAtSeconds)
            timingEvents.append(RunSessionTimingEvent(
                kind: .pause,
                source: automatic ? .automatic : .manual,
                occurredAt: now.date,
                monotonicOffsetSeconds: offset,
                activeSecondsAtEvent: accumulatedSeconds
            ))
        }
        segmentStart = nil
        state = .paused
        clearBaseline()
    }

    mutating func resume(at now: RunInstant, automatic: Bool = false) {
        guard state == .paused else { return }
        if let startedAtSeconds {
            let offset = max(accumulatedSeconds, now.seconds - startedAtSeconds)
            timingEvents.append(RunSessionTimingEvent(
                kind: .resume,
                source: automatic ? .automatic : .manual,
                occurredAt: now.date,
                monotonicOffsetSeconds: offset,
                activeSecondsAtEvent: accumulatedSeconds
            ))
        }
        segmentStart = now
        state = .running
        lastRejection = nil
        clearBaseline()
    }

    mutating func finish(at now: RunInstant) -> RecordedRun? {
        guard state == .running || state == .paused, let startedAt else { return completedRun }
        accumulatedSeconds = elapsed(at: now)
        segmentStart = nil
        state = .finished
        finishedAtDate = now.date
        finishedAtSeconds = now.seconds
        paceWindow.removeAll()
        let result = RecordedRun(startedAt: startedAt, endedAt: now.date, metrics: metrics(at: now), route: route, splits: splits)
        completedRun = result
        return result
    }

    /// Read-only capture in the current process's clock domain. Never used to resume after relaunch.
    func checkpoint(at now: RunInstant) -> RecordedRun? {
        guard state != .preparing, let startedAt else { return nil }
        return RecordedRun(startedAt: startedAt, endedAt: now.date, metrics: metrics(at: now), route: route, splits: splits)
    }

    /// Never joins distance across missing/revoked/poor-quality location periods.
    mutating func interruptLocation() {
        if state == .running { elevationComplete = false }
        clearBaseline()
    }

    @discardableResult
    mutating func receive(_ sample: LocationSample, at now: RunInstant) -> Bool {
        guard state == .running, let segmentStart,
              sample.timestamp >= segmentStart.date else { return false }
        if let rejection = filter.rejection(for: sample, after: previous, now: now.date) {
            lastRejection = rejection
            // A single spike keeps the last good anchor. Quality loss severs the route.
            if rejection == .accuracy || rejection == .stale {
                elevationComplete = false
                clearBaseline()
            }
            return false
        }
        if let previous, sample.timestamp.timeIntervalSince(previous.timestamp) > LocationFilter.maximumConnectionGap {
            elevationComplete = false
            clearBaseline()
        }
        let age = max(0, now.date.timeIntervalSince(sample.timestamp))
        let active = max(accumulatedSeconds, elapsed(at: now) - age)
        lastRejection = nil
        previous = sample
        latestFixSeconds = now.seconds - age
        route.append(RunTrackPoint(sample: sample, activeSeconds: active, segment: segment))
        addElevation(sample)
        guard let anchor = distanceAnchor else {
            distanceAnchor = sample
            anchorActiveSeconds = active
            paceWindow = [(active, distanceMeters)]
            return true
        }
        let distance = anchor.distance(to: sample)
        // Deadband uses an anchor, so successive sub-threshold forward movements accumulate.
        let noiseFloor = max(3, min(anchor.horizontalAccuracy, sample.horizontalAccuracy) * 0.5)
        if distance >= noiseFloor {
            let oldDistance = distanceMeters
            distanceMeters += distance
            while Double(splits.count + 1) * Self.splitLengthMeters <= distanceMeters {
                let boundary = Double(splits.count + 1) * Self.splitLengthMeters
                let fraction = (boundary - oldDistance) / distance
                let crossing = anchorActiveSeconds + (active - anchorActiveSeconds) * fraction
                splits.append(RunSplit(number: splits.count + 1, distanceMeters: Self.splitLengthMeters,
                                       durationSeconds: max(0, crossing - lastSplitSeconds)))
                lastSplitSeconds = crossing
            }
            distanceAnchor = sample
            anchorActiveSeconds = active
        }
        paceWindow.append((active, distanceMeters))
        // Keep a predecessor to span the window boundary without discarding its distance.
        while paceWindow.count > 2, paceWindow[1].time < active - Self.paceWindowSeconds {
            paceWindow.removeFirst()
        }
        return true
    }

    func metrics(at now: RunInstant) -> RunMetrics {
        var pace: Double?
        if state == .running, let latestFixSeconds,
           now.seconds - latestFixSeconds <= LocationFilter.maximumAge,
           let first = paceWindow.first, let last = paceWindow.last {
            let duration = last.time - first.time
            let meters = last.distance - first.distance
            if duration >= Self.minimumPaceSeconds, meters >= Self.minimumPaceMeters {
                let value = duration / (meters / 1000)
                if value.isFinite, value > 0 { pace = value }
            }
        }
        return RunMetrics(distanceMeters: distanceMeters, activeSeconds: elapsed(at: now),
                          currentPaceSecondsPerKilometer: pace,
                          elevationGainMeters: hasElevation ? elevationGain : nil,
                          elevationIsComplete: hasElevation && elevationComplete)
    }

    func timing(at now: RunInstant) -> RunTiming? {
        guard let startedAtSeconds else { return nil }
        return RunTiming(totalSeconds: (finishedAtSeconds ?? now.seconds) - startedAtSeconds,
                         activeSeconds: elapsed(at: now))
    }

    func authoritativeTiming(at now: RunInstant) -> AuthoritativeSessionTiming? {
        guard let startedAt, let startedAtSeconds else { return nil }
        let endSeconds = finishedAtSeconds ?? now.seconds
        let endDate = finishedAtDate ?? now.date
        let active = elapsed(at: now)
        let total = max(active, endSeconds - startedAtSeconds)
        return AuthoritativeSessionTiming(
            totalDurationSeconds: total,
            activeDurationSeconds: active,
            wallClockStartedAt: startedAt,
            wallClockEndedAt: endDate,
            events: timingEvents
        )
    }

    var hasAcceptedFixInSegment: Bool { latestFixSeconds != nil }

    func stableGoalPace(at now: RunInstant) -> Double? {
        guard state == .running, lastRejection == nil,
              let latestFixSeconds, (0...LocationFilter.maximumAge).contains(now.seconds - latestFixSeconds),
              paceWindow.count >= 4, let first = paceWindow.first, let last = paceWindow.last,
              last.time - first.time >= 15, last.distance - first.distance >= 50,
              let middle = paceWindow.dropFirst().dropLast().min(by: {
                  abs($0.time - (first.time + last.time) / 2) < abs($1.time - (first.time + last.time) / 2)
              }), middle.time - first.time >= 5, last.time - middle.time >= 5 else { return nil }
        let early = (middle.time - first.time) * 1000 / (middle.distance - first.distance)
        let late = (last.time - middle.time) * 1000 / (last.distance - middle.distance)
        guard RunGoalEstimate.validPace.contains(early), RunGoalEstimate.validPace.contains(late),
              max(early, late) <= 1.5 * min(early, late) else { return nil }
        return (last.time - first.time) * 1000 / (last.distance - first.distance)
    }

    private mutating func clearBaseline() {
        previous = nil
        distanceAnchor = nil
        elevationAnchor = nil
        paceWindow.removeAll()
        latestFixSeconds = nil
        segment += 1
    }

    private mutating func addElevation(_ sample: LocationSample) {
        guard sample.altitude.isFinite, sample.verticalAccuracy.isFinite,
              sample.verticalAccuracy >= 0, sample.verticalAccuracy <= Self.maximumVerticalAccuracy else {
            elevationComplete = false
            elevationAnchor = nil
            return
        }
        hasElevation = true
        guard let anchor = elevationAnchor else { elevationAnchor = sample.altitude; return }
        let change = sample.altitude - anchor
        if abs(change) >= Self.elevationThreshold {
            if change > 0 { elevationGain += change }
            elevationAnchor = sample.altitude
        }
    }
}
