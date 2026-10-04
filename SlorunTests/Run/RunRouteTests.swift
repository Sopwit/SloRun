import Foundation
import MapKit
import Testing
@testable import Slorun

@MainActor
struct RunRouteTests {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    private func point(_ index: Int, segment: Int = 1) -> RunTrackPoint {
        RunTrackPoint(sample: LocationSample(latitude: 37 + Double(index) / 100_000,
                                             longitude: -122, timestamp: epoch.addingTimeInterval(Double(index))),
                      activeSeconds: Double(index), segment: segment)
    }

    @Test func continuousRoutePreservesOrderAndEndpoints() {
        let points = (0..<100).map { point($0) }
        let geometry = RunRouteGeometry(points: points)
        #expect(geometry.segments.count == 1)
        #expect(geometry.pointCount == 100)
        #expect(geometry.segments[0].coordinates.map(\.latitude) == points.map(\.sample.latitude))
        #expect(geometry.first?.latitude == points.first?.sample.latitude)
        #expect(geometry.latest?.latitude == points.last?.sample.latitude)
        #expect(geometry.latestTimestamp == points.last?.sample.timestamp)
        let rect = geometry.fittedPosition.rect!
        #expect(points.allSatisfy { rect.contains(MKMapPoint(CLLocationCoordinate2D(latitude: $0.sample.latitude, longitude: $0.sample.longitude))) })
    }

    @Test func semanticSegmentsNeverMergeAcrossBreaksAndNoEmptySegments() {
        let geometry = RunRouteGeometry(points: [point(0), point(1), point(2, segment: 4), point(3, segment: 4), point(4, segment: 8), point(5, segment: 1)])
        #expect(geometry.segments.map(\.sourceID) == [1, 4, 8, 1])
        #expect(geometry.segments.map { $0.coordinates.count } == [2, 2, 1, 1])
        #expect(Set(geometry.segments.map(\.id)).count == 4)
        #expect(RunRouteGeometry().segments.isEmpty)
        #expect(RunRouteGeometry().first == nil)
    }

    @Test func invalidProjectionDoesNotLeakOrBridge() {
        let invalid = RunTrackPoint(sample: LocationSample(latitude: .nan, longitude: -122, timestamp: epoch), activeSeconds: 1, segment: 1)
        let geometry = RunRouteGeometry(points: [point(0), invalid, point(2)])
        #expect(geometry.pointCount == 2)
        #expect(geometry.segments.map { $0.coordinates.count } == [1, 1])
        #expect(RunRouteGeometry(points: [invalid]).segments.isEmpty)
    }

    @Test func realLifecycleExcludesRejectedAndPausedFixesAndFreezesSegments() {
        let source = TestLocationSource()
        var now = RunInstant(date: epoch, seconds: 0)
        let model = RunSessionModel(location: source, clock: { now })
        func send(_ seconds: Int, accuracy: Double = 5) {
            now = RunInstant(date: epoch.addingTimeInterval(Double(seconds)), seconds: Double(seconds))
            let sample = point(seconds).sample
            source.send(LocationSample(latitude: sample.latitude, longitude: sample.longitude,
                                       horizontalAccuracy: accuracy, timestamp: now.date))
        }
        model.enableLocation(); send(0); model.start()
        for _ in 0..<4 { model.advanceCountdown() }
        send(1); send(2)
        model.pause(); send(3); model.resume(); send(4); send(5)
        model.pause(); model.resume(); model.pause(); model.resume(); send(6)
        send(7, accuracy: 100); send(8)
        #expect(model.routeGeometry.pointCount == 6)
        #expect(model.routeGeometry.segments.map { $0.coordinates.count } == [2, 2, 1, 1])
        #expect(model.routeGeometry.latestTimestamp == epoch.addingTimeInterval(8))
        let ids = model.tracker.route.map(\.segment)
        model.pause(); model.requestFinish(); model.finish()
        #expect(model.snapshot.recordedRun?.route.map(\.segment) == ids)
        #expect(model.snapshot.recordedRun?.route.count == 6)
        #expect(!model.snapshot.isSample)
        let completed = RunRouteGeometry(points: model.snapshot.recordedRun!.route)
        #expect(completed.segments.map(\.sourceID) == model.routeGeometry.segments.map(\.sourceID))
        model.reset()
        #expect(model.routeGeometry.pointCount == 0)
        #expect(model.lastCompletedSnapshot?.recordedRun?.route.count == 6)
        #expect(RunDemoData.sample.recordedRun == nil)
    }

    @Test func thousandsOfPointsRemainInOriginalOrderWithoutSimplification() {
        let route = RunRouteGeometry()
        for index in 0..<10_000 { route.append(point(index, segment: index / 2_000)) }
        #expect(route.pointCount == 10_000)
        #expect(route.segments.map { $0.coordinates.count } == [2_000, 2_000, 2_000, 2_000, 2_000])
        #expect(route.latest?.latitude == point(9_999).sample.latitude)
    }
}
