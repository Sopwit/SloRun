import Foundation
import Observation

@MainActor @Observable
final class RunSessionModel {
    enum State: Equatable {
        case preparing, countdown, active, paused, finishConfirmation, completed
    }
    enum SaveState: Equatable {
        case notSaved, saving, saved(UUID), failed(String)
    }
    private(set) var saveState: SaveState = .notSaved
    @ObservationIgnored private let store: (any RunSaving)?
    @ObservationIgnored private var pendingSaveID: UUID?

    enum Readiness: Equatable {
        case permissionRequired, denied, restricted, reducedAccuracy, acquiring, poorAccuracy, unavailable, ready
        var title: String {
            switch self {
            case .permissionRequired: "Location permission required"
            case .denied: "Location access denied"
            case .restricted: "Location access restricted"
            case .reducedAccuracy: "Precise Location required"
            case .acquiring: "Acquiring location"
            case .poorAccuracy: "Waiting for better GPS accuracy"
            case .unavailable: "Location unavailable"
            case .ready: "Ready to run"
            }
        }
        var explanation: String {
            switch self {
            case .permissionRequired: "Allow location access to record an outdoor run. Permission is requested only when you choose Enable Location."
            case .denied: "Allow location access in Settings. If Location Services is off, enable it in Privacy & Security."
            case .restricted: "Location access is restricted on this iPhone. Check device restrictions in Settings."
            case .reducedAccuracy: "Enable Precise Location for Slorun in Settings so distance and pace can be recorded accurately."
            case .acquiring: "Check GPS outdoors. Start becomes available after a recent, accurate location fix."
            case .poorAccuracy: "Move to an open area outdoors. GPS accuracy must be within 30 meters."
            case .unavailable: "GPS is temporarily unavailable. Check Location Services and try again outdoors."
            case .ready: "GPS is ready. Recording begins after the countdown."
            }
        }
    }
    enum CountdownStep: Int, CaseIterable {
        case three, two, one, go
        var display: String {
            switch self {
            case .three: "3"
            case .two: "2"
            case .one: "1"
            case .go: "GO"
            }
        }
    }

    private(set) var state: State = .preparing
    private(set) var countdownStep: CountdownStep = .three
    private(set) var tracker = RunTracker()
    private(set) var routeGeometry = RunRouteGeometry()
    private(set) var lastCompletedSnapshot: RunSessionSnapshot?
    private(set) var displayInstant: RunInstant
    @ObservationIgnored let location: any RunLocationSource
    @ObservationIgnored private let clock: @MainActor () -> RunInstant
    @ObservationIgnored private var readinessSample: LocationSample?
    @ObservationIgnored private var checkingGPS = false

    init(location: (any RunLocationSource)? = nil, store: (any RunSaving)? = nil, clock: @escaping @MainActor () -> RunInstant = RunInstant.clock()) {
        self.store = store
        self.location = location ?? LocationService()
        self.clock = clock
        displayInstant = clock()
        self.location.onSample = { [weak self] sample in self?.receive(sample) }
        self.location.onInterruption = { [weak self] in
            guard let self else { return }
            self.readinessSample = nil
            self.tracker.interruptLocation()
            self.refresh()
        }
    }

    var readiness: Readiness {
        switch location.authorization {
        case .notDetermined: return .permissionRequired
        case .denied: return .denied
        case .restricted: return .restricted
        case .reducedAccuracy: return .reducedAccuracy
        case .precise: break
        }
        if location.issue != nil { return .unavailable }
        if let latest = location.latestSample,
           LocationFilter().rejection(for: latest, now: displayInstant.date) == .accuracy { return .poorAccuracy }
        guard checkingGPS, let sample = readinessSample,
              LocationFilter().rejection(for: sample, now: displayInstant.date) == nil else { return .acquiring }
        return .ready
    }
    var isCheckingGPS: Bool { checkingGPS }
    var snapshot: RunSessionSnapshot {
        if state == .completed, let lastCompletedSnapshot { return lastCompletedSnapshot }
        return RunSessionSnapshot(metrics: tracker.metrics(at: displayInstant), date: displayInstant.date)
    }
    var trackingMessage: String? {
        if location.authorization != .precise { return "Location access unavailable. Time continues; distance needs Precise Location." }
        if location.issue != nil { return "GPS unavailable. Time continues; distance will resume with GPS." }
        guard let last = tracker.route.last,
              displayInstant.date.timeIntervalSince(last.sample.timestamp) <= LocationFilter.maximumAge,
              tracker.lastRejection == nil else { return "Waiting for accurate GPS. Time continues." }
        return nil
    }

    func enableLocation() {
        checkingGPS = true
        location.requestAccess()
        location.startUpdates(background: false)
        refresh()
    }
    func refresh() { displayInstant = clock() }
    func foreground() { location.refreshAuthorization(); refresh() }
    func leavePreparation() {
        guard state == .preparing else { return }
        stopPreparation()
    }
    private func stopPreparation() {
        checkingGPS = false
        readinessSample = nil
        location.stopUpdates()
    }
    private func receive(_ sample: LocationSample) {
        let now = clock()
        displayInstant = now
        if state == .preparing || state == .countdown {
            if LocationFilter().rejection(for: sample, after: readinessSample, now: now.date) == nil {
                readinessSample = sample
            } else {
                readinessSample = nil
            }
        } else if state == .active {
            if tracker.receive(sample, at: now), let point = tracker.route.last {
                routeGeometry.append(point)
            }
        }
    }
    func start() {
        refresh()
        guard state == .preparing, readiness == .ready else { return }
        tracker = RunTracker()
        routeGeometry = RunRouteGeometry()
        saveState = .notSaved
        pendingSaveID = nil
        countdownStep = .three
        state = .countdown
    }
    func advanceCountdown() {
        guard state == .countdown else { return }
        if let next = CountdownStep(rawValue: countdownStep.rawValue + 1) {
            countdownStep = next
        } else {
            refresh()
            guard readiness == .ready else { cancelCountdown(); return }
            tracker.start(at: displayInstant)
            location.startUpdates(background: true)
            state = .active
        }
    }
    func cancelCountdown() {
        guard state == .countdown else { return }
        countdownStep = .three
        state = .preparing
        stopPreparation()
    }
    func pause() {
        guard state == .active else { return }
        refresh()
        tracker.pause(at: displayInstant)
        state = .paused
        // Keep the native location session alive while paused, including screen lock.
        // The engine ignores all paused samples and resume establishes a fresh baseline.
    }
    func resume() {
        guard state == .paused else { return }
        refresh()
        tracker.resume(at: displayInstant)
        state = .active
    }
    func requestFinish() {
        guard state == .paused else { return }
        state = .finishConfirmation
    }
    func continueRun() {
        guard state == .finishConfirmation else { return }
        state = .paused
    }
    func finish() {
        guard state == .finishConfirmation else { return }
        refresh()
        guard let run = tracker.finish(at: displayInstant) else { return }
        lastCompletedSnapshot = RunSessionSnapshot(recorded: run)
        location.stopUpdates()
        checkingGPS = false
        readinessSample = nil
        state = .completed
        pendingSaveID = UUID()
        retrySave()
    }
    func retrySave() {
        guard state == .completed, let snapshot = lastCompletedSnapshot,
              let id = pendingSaveID else { return }
        if case .saved = saveState { return }
        guard let store else {
            saveState = .failed("Local storage is unavailable. Keep Slorun open to retain this completed run.")
            return
        }
        saveState = .saving
        do {
            let savedID = try store.save(snapshot, id: id)
            lastCompletedSnapshot?.storedID = savedID
            saveState = .saved(savedID)
            if let localStore = store as? RunStore {
                // Local save has been acknowledged before any external export starts.
                Task { await localStore.health.export(savedID, store: localStore, automatic: true) }
            }
        } catch {
            saveState = .failed("Your run could not be saved. It remains in memory. Keep Slorun open, check available device storage, and retry.")
        }
    }
    func reset() {
        guard state == .completed else { return }
        if store != nil, lastCompletedSnapshot?.storedID == nil { return }
        tracker = RunTracker()
        routeGeometry = RunRouteGeometry()
        state = .preparing
        countdownStep = .three
        // The latest completed run remains reviewable for this app session only.
    }
}
