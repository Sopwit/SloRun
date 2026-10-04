import Foundation
import Testing
@testable import Slorun

@MainActor
struct RunTrackerTests {
    let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    func instant(_ seconds: Double) -> RunInstant {
        RunInstant(date: epoch.addingTimeInterval(seconds), seconds: seconds)
    }
    func sample(_ meters: Double, _ seconds: Double, accuracy: Double = 5,
                altitude: Double = 0, vertical: Double = 5, speed: Double = -1) -> LocationSample {
        LocationSample(latitude: meters / 111_000, longitude: 0, altitude: altitude,
                       horizontalAccuracy: accuracy, verticalAccuracy: vertical,
                       speed: speed, timestamp: epoch.addingTimeInterval(seconds))
    }
    func close(_ actual: Double?, _ expected: Double, tolerance: Double = 0.1) -> Bool {
        guard let actual else { return false }
        return abs(actual - expected) < tolerance
    }

    @Test func stationaryAndSmallNoiseDoNotAddDistance() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        for second in 0...20 {
            tracker.receive(sample(Double(second % 3) - 1, Double(second)), at: instant(Double(second)))
        }
        #expect(tracker.distanceMeters == 0)
        #expect(tracker.route.count == 21)
        #expect(tracker.metrics(at: instant(20)).currentPaceSecondsPerKilometer == nil)
        #expect(tracker.metrics(at: instant(20)).averagePaceSecondsPerKilometer == nil)
    }

    @Test func distanceUsesAcceptedGeodesicMovement() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        let first = sample(0, 0)
        let second = sample(30, 10)
        let mutationResult1 = tracker.receive(first, at: instant(0))
        #expect(mutationResult1)
        let mutationResult2 = tracker.receive(second, at: instant(10))
        #expect(mutationResult2)
        #expect(close(tracker.distanceMeters, first.distance(to: second)))
        #expect(tracker.route.count == 2)
    }

    @Test func rejectedSpikeDoesNotPoisonNextBaseline() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        tracker.receive(sample(0, 0), at: instant(0))
        let mutationResult3 = !tracker.receive(sample(500, 1), at: instant(1))
        #expect(mutationResult3)
        #expect(tracker.distanceMeters == 0)
        #expect(tracker.route.count == 1)
        let mutationResult4 = tracker.receive(sample(30, 10), at: instant(10))
        #expect(mutationResult4)
        #expect(close(tracker.distanceMeters, sample(0, 0).distance(to: sample(30, 10))))
    }

    @Test func poorAccuracyDoesNotAddRouteOrBridgeQualityLoss() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        tracker.receive(sample(0, 0), at: instant(0))
        let mutationResult5 = !tracker.receive(sample(20, 5, accuracy: 80), at: instant(5))
        #expect(mutationResult5)
        tracker.receive(sample(200, 10), at: instant(10))
        #expect(tracker.distanceMeters == 0)
        #expect(tracker.route.count == 2)
        #expect(tracker.route[0].segment != tracker.route[1].segment)
    }

    @Test func timeIncludesOnlyActiveIntervals() {
        var tracker = RunTracker()
        #expect(tracker.elapsed(at: instant(10)) == 0)
        tracker.start(at: instant(10))
        #expect(tracker.elapsed(at: instant(30)) == 20)
        tracker.pause(at: instant(40))
        #expect(tracker.elapsed(at: instant(100)) == 30)
        tracker.resume(at: instant(100))
        #expect(tracker.elapsed(at: instant(115)) == 45)
        let result = tracker.finish(at: instant(120))
        #expect(result?.metrics.activeSeconds == 50)
        #expect(result?.startedAt == instant(10).date)
        #expect(result?.endedAt == instant(120).date)
        #expect(tracker.elapsed(at: instant(500)) == 50)
        #expect(tracker.state == .finished)
        tracker.receive(sample(10, 121), at: instant(121))
        #expect(tracker.route.isEmpty)
    }

    @Test func wallClockChangeDoesNotChangeActiveTime() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        let changed = RunInstant(date: epoch.addingTimeInterval(3600), seconds: 10)
        #expect(tracker.elapsed(at: changed) == 10)
        let mutationResult6 = tracker.finish(at: changed)?.metrics.activeSeconds == 10
        #expect(mutationResult6)
    }

    @Test func pausedMovementAndDelayedSamplesAreExcluded() {
        var tracker = RunTracker()
        tracker.receive(sample(0, 0), at: instant(0))
        #expect(tracker.route.isEmpty)
        tracker.start(at: instant(10))
        let mutationResult7 = !tracker.receive(sample(0, 9), at: instant(10))
        #expect(mutationResult7)
        tracker.receive(sample(0, 10), at: instant(10))
        tracker.receive(sample(30, 20), at: instant(20))
        let distance = tracker.distanceMeters
        tracker.pause(at: instant(20))
        let mutationResult8 = !tracker.receive(sample(1000, 30), at: instant(30))
        #expect(mutationResult8)
        tracker.resume(at: instant(40))
        let mutationResult9 = !tracker.receive(sample(1100, 39), at: instant(40))
        #expect(mutationResult9)
        tracker.receive(sample(1200, 40), at: instant(40))
        #expect(tracker.distanceMeters == distance)
        tracker.receive(sample(1230, 50), at: instant(50))
        #expect(close(tracker.distanceMeters, distance * 2, tolerance: 0.2))
        #expect(tracker.route[1].segment != tracker.route[2].segment)
    }

    @Test func averageAndRollingPaceAreUnitSafe() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        for second in stride(from: 0, through: 30, by: 5) {
            tracker.receive(sample(Double(second) * 3, Double(second)), at: instant(Double(second)))
        }
        let metrics = tracker.metrics(at: instant(30))
        let expected = 30 / (tracker.distanceMeters / 1000)
        #expect(close(metrics.averagePaceSecondsPerKilometer, expected))
        #expect(close(metrics.currentPaceSecondsPerKilometer, expected, tolerance: 0.5))
        #expect(tracker.metrics(at: instant(46)).currentPaceSecondsPerKilometer == nil)
        tracker.pause(at: instant(46))
        #expect(tracker.metrics(at: instant(46)).currentPaceSecondsPerKilometer == nil)
        tracker.resume(at: instant(60))
        #expect(tracker.metrics(at: instant(60)).currentPaceSecondsPerKilometer == nil)
    }

    @Test func rollingPaceRespondsToRecentMovementRatherThanWholeRun() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        for second in stride(from: 0, through: 60, by: 5) {
            let distance = second <= 30 ? Double(second) * 2 : 60 + Double(second - 30) * 4
            tracker.receive(sample(distance, Double(second)), at: instant(Double(second)))
        }
        let metrics = tracker.metrics(at: instant(60))
        #expect(close(metrics.currentPaceSecondsPerKilometer, 250, tolerance: 2))
        #expect((metrics.averagePaceSecondsPerKilometer ?? 0) > 330)
    }

    @Test func paceRequiresEnoughTimeAndDistance() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        tracker.receive(sample(0, 0), at: instant(0))
        tracker.receive(sample(9, 3), at: instant(3))
        #expect(tracker.metrics(at: instant(3)).currentPaceSecondsPerKilometer == nil)
        #expect(RunMetrics(distanceMeters: 0, activeSeconds: 10, currentPaceSecondsPerKilometer: nil,
                           elevationGainMeters: nil, elevationIsComplete: false).averagePaceSecondsPerKilometer == nil)
    }

    @Test func kilometerSplitsInterpolateAndCrossMultipleBoundaries() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        // 100 m every 10 seconds: under the speed ceiling, crosses 1 km between samples.
        for index in 0...31 {
            tracker.receive(sample(Double(index) * 100, Double(index) * 10), at: instant(Double(index) * 10))
        }
        #expect(tracker.splits.count == 3)
        let firstKMSeconds = 1000 / sample(0, 0).distance(to: sample(100, 10)) * 10
        for split in tracker.splits {
            #expect(split.distanceMeters == 1000)
            #expect(close(split.durationSeconds, firstKMSeconds, tolerance: 0.01))
            #expect(close(split.paceSecondsPerKilometer, firstKMSeconds, tolerance: 0.01))
        }
        #expect(tracker.splits.map(\.number) == [1, 2, 3])
        #expect(tracker.splits[0].durationSeconds > 100)
        #expect(tracker.splits[0].durationSeconds < 110)
    }

    @Test func splitTimeExcludesPauseButIncludesTimeWaitingForGPS() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        for index in 0...9 {
            tracker.receive(sample(Double(index) * 100, Double(index) * 10), at: instant(Double(index) * 10))
        }
        tracker.pause(at: instant(90))
        tracker.resume(at: instant(190))
        tracker.receive(sample(2000, 190), at: instant(190))
        tracker.receive(sample(2100, 200), at: instant(200))
        tracker.receive(sample(2200, 210), at: instant(210))
        #expect(tracker.splits.count == 1)
        #expect(tracker.splits[0].durationSeconds > 100)
        #expect(tracker.splits[0].durationSeconds < 110)
    }

    @Test func GPSOutageDoesNotFinishRunOrInventDistance() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        tracker.receive(sample(0, 0), at: instant(0))
        tracker.receive(sample(30, 10), at: instant(10))
        let distance = tracker.distanceMeters
        tracker.receive(sample(1000, 40), at: instant(40))
        #expect(tracker.distanceMeters == distance)
        #expect(tracker.elapsed(at: instant(40)) == 40)
        #expect(tracker.state == .running)
        #expect(tracker.metrics(at: instant(40)).currentPaceSecondsPerKilometer == nil)
        tracker.interruptLocation()
        tracker.receive(sample(2000, 45), at: instant(45))
        #expect(tracker.distanceMeters == distance)
    }

    @Test func elevationIgnoresNoiseCountsAscentAndReportsIncompleteQuality() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        for (index, altitude) in [100.0, 101, 99, 102, 104, 102, 100, 105].enumerated() {
            tracker.receive(sample(0, Double(index), altitude: altitude), at: instant(Double(index)))
        }
        #expect(tracker.metrics(at: instant(7)).elevationGainMeters == 9)
        #expect(tracker.metrics(at: instant(7)).elevationIsComplete)
        tracker.receive(sample(0, 8, altitude: 200, vertical: 50), at: instant(8))
        tracker.receive(sample(0, 9, altitude: 150), at: instant(9))
        #expect(tracker.metrics(at: instant(9)).elevationGainMeters == 9)
        #expect(!tracker.metrics(at: instant(9)).elevationIsComplete)
    }

    @Test func unavailableElevationAndZeroDistanceFinishAreHonest() {
        var tracker = RunTracker()
        tracker.start(at: instant(0))
        tracker.receive(sample(0, 0, vertical: -1), at: instant(0))
        let run = tracker.finish(at: instant(10))!
        let snapshot = RunSessionSnapshot(recorded: run)
        #expect(snapshot.elevationGainMeters == nil)
        #expect(snapshot.averagePace == "—")
        #expect(snapshot.currentPace == "—")
        #expect(snapshot.heartRate == nil)
        #expect(!snapshot.isSample)
        #expect(snapshot.recordedRun?.route.count == 1)
    }

    @Test func filterRejectsInvalidStaleOutOfOrderAndImpossibleSamples() {
        let filter = LocationFilter()
        #expect(filter.rejection(for: sample(0, 0), now: instant(16).date) == .stale)
        #expect(filter.rejection(for: sample(0, 3), now: instant(0).date) == .stale)
        #expect(filter.rejection(for: sample(0, 0, accuracy: -1), now: epoch) == .accuracy)
        #expect(filter.rejection(for: sample(0, 0, accuracy: .nan), now: epoch) == .accuracy)
        #expect(filter.rejection(for: sample(0, 0, accuracy: 31), now: epoch) == .accuracy)
        #expect(filter.rejection(for: sample(0, 0, speed: 15), now: epoch) == .speed)
        #expect(filter.rejection(for: sample(100, 1), after: sample(0, 0), now: instant(1).date) == .speed)
        #expect(filter.rejection(for: sample(0, 0), after: sample(0, 0), now: epoch) == .order)
        #expect(filter.rejection(for: LocationSample(latitude: .nan, longitude: 0, timestamp: epoch), now: epoch) == .coordinate)
        #expect(filter.rejection(for: LocationSample(latitude: 91, longitude: 0, timestamp: epoch), now: epoch) == .coordinate)
        #expect(filter.rejection(for: sample(10, 1), after: sample(0, 0), now: instant(1).date) == nil)
    }
}
