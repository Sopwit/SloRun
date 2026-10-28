import CoreLocation
import Observation

@MainActor
protocol RunLocationSource: AnyObject {
    var authorization: LocationAuthorization { get }
    var latestSample: LocationSample? { get }
    var issue: LocationIssue? { get }
    var onSample: ((LocationSample) -> Void)? { get set }
    var onInterruption: (() -> Void)? { get set }
    func requestAccess()
    func setMovementMonitoring(_ enabled: Bool)
    func startUpdates(background: Bool)
    func stopUpdates()
    func refreshAuthorization()
}

@MainActor extension RunLocationSource {
    // Deterministic sources supply their own samples; hardware adapters override delivery policy.
    func setMovementMonitoring(_ enabled: Bool) {}
}

nonisolated enum RunLocationDeliveryPolicy {
    static func distanceFilter(recording: Bool, movementMonitoring: Bool) -> CLLocationDistance {
        recording && !movementMonitoring ? 3 : kCLDistanceFilterNone
    }
}

nonisolated enum LocationAuthorization: Equatable {
    case notDetermined, precise, reducedAccuracy, denied, restricted
}
nonisolated enum LocationIssue: Equatable { case temporarilyUnavailable, unavailable }

/// CLLocation objects and delegate details end at this boundary.
@MainActor @Observable
final class LocationService: NSObject, RunLocationSource, CLLocationManagerDelegate {
    private(set) var authorization: LocationAuthorization = .notDetermined
    private(set) var latestSample: LocationSample?
    private(set) var issue: LocationIssue?
    @ObservationIgnored var onSample: ((LocationSample) -> Void)?
    @ObservationIgnored var onInterruption: (() -> Void)?
    @ObservationIgnored private let manager: CLLocationManager
    @ObservationIgnored private var wantsUpdates = false
    @ObservationIgnored private var background = false
    @ObservationIgnored private var movementMonitoring = false

    override init() {
        // Created on MainActor: Apple's delegate delivery uses the creating run loop.
        manager = CLLocationManager()
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.distanceFilter = 3 // meters; avoid asking for every sub-meter change
        manager.pausesLocationUpdatesAutomatically = false // session orchestration owns active timing pauses
        manager.showsBackgroundLocationIndicator = true
        manager.delegate = self
        refreshAuthorization()
    }

    func requestAccess() {
        wantsUpdates = true
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { refreshAuthorization() }
    }

    func setMovementMonitoring(_ enabled: Bool) {
        movementMonitoring = enabled
        manager.distanceFilter = RunLocationDeliveryPolicy.distanceFilter(recording: background, movementMonitoring: enabled)
    }
    func startUpdates(background: Bool) {
        wantsUpdates = true
        self.background = background
        // Auto-pause needs fresh stationary evidence. Opt-in delivery changes do not relax acceptance gates.
        manager.distanceFilter = RunLocationDeliveryPolicy.distanceFilter(recording: background, movementMonitoring: movementMonitoring)
        refreshAuthorization()
    }

    func stopUpdates() {
        wantsUpdates = false
        background = false
        movementMonitoring = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        latestSample = nil
        issue = nil
    }

    func refreshAuthorization() {
        let old = authorization
        switch manager.authorizationStatus {
        case .notDetermined: authorization = .notDetermined
        case .restricted: authorization = .restricted
        case .denied: authorization = .denied
        case .authorizedAlways, .authorizedWhenInUse:
            authorization = manager.accuracyAuthorization == .fullAccuracy ? .precise : .reducedAccuracy
        @unknown default: authorization = .denied
        }
        if authorization != .precise {
            latestSample = nil
            if old == .precise { onInterruption?() }
        }
        if wantsUpdates, authorization == .precise {
            manager.allowsBackgroundLocationUpdates = background
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { refreshAuthorization() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard wantsUpdates, authorization == .precise else { return }
            issue = nil
            for location in locations {
                let sample = LocationSample(location)
                latestSample = sample
                onSample?(sample)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        MainActor.assumeIsolated {
            guard wantsUpdates else { return }
            latestSample = nil
            issue = (error as? CLError)?.code == .locationUnknown ? .temporarilyUnavailable : .unavailable
            onInterruption?()
            if (error as? CLError)?.code == .denied { refreshAuthorization() }
        }
    }
}
