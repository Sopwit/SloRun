import MapKit
import SwiftUI

struct RunRouteMapView: View {
    let route: RunRouteGeometry
    var checkpoint = false
    var live = false
    var paused = false
    var trackingMessage: String?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var position: MapCameraPosition = .automatic
    @State private var following = true
    @State private var cameraDistance: Double = 700

    private var positionLabel: String {
        if paused { return "Last recorded position · paused" }
        if trackingMessage != nil { return "Last recorded position · GPS unavailable or stale" }
        return "Current accepted GPS position"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            if route.pointCount == 0 {
                ContentUnavailableView("Route unavailable", systemImage: "map", description: Text(live ? (paused ? "No accepted GPS points were recorded before pausing." : "Waiting for an accepted GPS point. Recording time continues.") : "This run has no recorded coordinates."))
            } else {
                Map(position: $position, interactionModes: [.pan, .zoom]) {
                    ForEach(route.segments) { segment in
                        if segment.coordinates.count >= 2 {
                            MapPolyline(coordinates: segment.coordinates)
                                .stroke(SlorunTheme.accent, style: StrokeStyle(lineWidth: contrast == .increased ? 7 : 5, lineCap: .round, lineJoin: .round))
                        }
                    }
                    if live, let latest = route.latest {
                        if let accuracy = route.latestAccuracyMeters {
                            MapCircle(center: latest, radius: accuracy)
                                .foregroundStyle(SlorunTheme.accent.opacity(0.12))
                                .stroke(SlorunTheme.accent.opacity(0.5), lineWidth: 1)
                        }
                        Annotation(positionLabel, coordinate: latest) {
                            Image(systemName: "figure.run.circle.fill")
                                .font(.title).foregroundStyle(Color(uiColor: .systemBackground), SlorunTheme.accent)
                                .padding(3).background(.background, in: Circle())
                                .accessibilityLabel(positionLabel)
                        }
                        .annotationTitles(.hidden)
                    } else if route.pointCount >= 2, let first = route.first, let last = route.latest {
                        if first.latitude == last.latitude && first.longitude == last.longitude {
                            Marker(checkpoint ? "First and last retained checkpoint position" : "Run start and finish", systemImage: "flag.checkered", coordinate: first)
                        } else {
                            Marker(checkpoint ? "First retained checkpoint position" : "Run start", systemImage: "play.fill", coordinate: first).tint(SlorunTheme.accent)
                            Marker(checkpoint ? "Last accepted checkpoint position" : "Run finish", systemImage: "flag.checkered", coordinate: last).tint(.orange)
                        }
                    }
                }
                .frame(height: live ? 320 : 280)
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
                .mapControlVisibility(.hidden)
                .clipShape(RoundedRectangle(cornerRadius: SlorunRadius.prominent))
                .accessibilityLabel(checkpoint ? "Interrupted checkpoint route map" : (live ? "Live recorded route map" : "Completed recorded route map"))
                .accessibilityValue(route.summary)
                .accessibilityHint("Route gaps are not connected. A text route summary follows the map.")
                .onMapCameraChange(frequency: .onEnd) { context in
                    if live, context.camera.distance.isFinite, context.camera.distance > 0,
                       abs(cameraDistance - context.camera.distance) > 0.5 {
                        cameraDistance = context.camera.distance
                    }
                }
                .onChange(of: position.positionedByUser) { _, moved in
                    if moved { following = false }
                }
                .onChange(of: route.pointCount) { _, _ in
                    if live, following, !paused { followLatest() }
                }
                .onAppear {
                    if live { following = true; followLatest() }
                    else { position = route.fittedPosition }
                }
            }
            if live {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                        positionCaption
                        recenterButton
                    }
                } else {
                    HStack(alignment: .top) {
                        positionCaption
                        Spacer(minLength: 8)
                        recenterButton
                    }
                }
                if !following { Text("Map moved manually. Recenter to follow.").font(.caption).foregroundStyle(.secondary) }
            }
            if live, let accuracy = route.latestAccuracyMeters {
                Text("Accepted GPS accuracy: ±\(accuracy.formatted(.number.precision(.fractionLength(0)))) m")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(route.summary).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var positionCaption: some View {
        Text(route.pointCount == 0 ? "No accepted position yet" : positionLabel)
            .font(.caption).foregroundStyle(.secondary)
    }

    private var recenterButton: some View {
        Button { following = true; followLatest() } label: {
            Label("Recenter", systemImage: "location.fill")
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 44)
        }
        .disabled(route.latest == nil)
        .accessibilityHint("Centers on the latest accepted GPS position and resumes following.")
    }

    private func followLatest() {
        guard let coordinate = route.latest else { return }
        // Keep the runner visible without camera animation on every GPS callback.
        // Native camera callbacks retain zoom even when positionedByUser has no bound region.
        position = .camera(MapCamera(centerCoordinate: coordinate, distance: cameraDistance))
    }
}

struct CompletedRunMapView: View {
    @State private var route: RunRouteGeometry
    let checkpoint: Bool

    init(points: [RunTrackPoint], checkpoint: Bool = false) {
        self.checkpoint = checkpoint
        _route = State(initialValue: RunRouteGeometry(points: points))
    }

    var body: some View {
        RunRouteMapView(route: route, checkpoint: checkpoint)
    }
}
