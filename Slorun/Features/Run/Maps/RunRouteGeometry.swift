import MapKit
import SwiftUI
import Observation

/// Map-only projection of accepted points. Camera state belongs to the views.
@MainActor @Observable
final class RunRouteGeometry {
    struct Segment: Identifiable {
        let id: Int
        let sourceID: Int
        var coordinates: [CLLocationCoordinate2D]
    }

    private(set) var segments: [Segment] = []
    private(set) var pointCount = 0
    private(set) var first: CLLocationCoordinate2D?
    private(set) var latest: CLLocationCoordinate2D?
    private(set) var latestTimestamp: Date?
    private(set) var latestAccuracyMeters: Double?
    private var bounds: MKMapRect?
    private var needsBreak = false

    init(points: [RunTrackPoint] = []) {
        for point in points { append(point) }
    }

    func append(_ point: RunTrackPoint) {
        let coordinate = CLLocationCoordinate2D(latitude: point.sample.latitude, longitude: point.sample.longitude)
        guard CLLocationCoordinate2DIsValid(coordinate),
              coordinate.latitude.isFinite, coordinate.longitude.isFinite else {
            needsBreak = true
            return
        }
        if !needsBreak, segments.last?.sourceID == point.segment {
            segments[segments.count - 1].coordinates.append(coordinate)
        } else {
            segments.append(Segment(id: segments.count, sourceID: point.segment, coordinates: [coordinate]))
        }
        needsBreak = false
        first = first ?? coordinate
        latest = coordinate
        latestTimestamp = point.sample.timestamp
        latestAccuracyMeters = point.sample.horizontalAccuracy.isFinite && point.sample.horizontalAccuracy >= 0 ? point.sample.horizontalAccuracy : nil
        pointCount += 1
        let mapPoint = MKMapPoint(coordinate)
        let pointRect = MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 0, height: 0)
        bounds = bounds.map { $0.union(pointRect) } ?? pointRect
    }

    var fittedPosition: MapCameraPosition {
        guard let bounds, let latest else { return .automatic }
        // A minimum extent also gives stationary and single-point recordings a useful viewport.
        let minimum = 250 * MKMapPointsPerMeterAtLatitude(latest.latitude)
        let width = max(bounds.width * 1.35, minimum)
        let height = max(bounds.height * 1.35, minimum)
        return .rect(MKMapRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height))
    }

    var summary: String {
        "Recorded route: \(pointCount) accepted GPS points in \(segments.count) \(segments.count == 1 ? "segment" : "segments"). Gaps are not connected."
    }
}
