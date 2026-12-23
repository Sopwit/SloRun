import SwiftUI
import UIKit

/// User-controlled options for generating a shareable activity summary card (Task 13).
/// Route silhouette sharing is disabled by default; personal identity and raw coordinates are excluded.
nonisolated struct ActivityShareOptions: Equatable, Sendable {
    var includeRouteSilhouette: Bool = false
    var includeGoalOutcome: Bool = true
    var includeWorkoutCategory: Bool = true
}

/// Normalized, coordinate-free 2D silhouette of a recorded route preserving segment breaks.
nonisolated struct NormalizedRouteSilhouette: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        let x: Double // 0...1
        let y: Double // 0...1 (top-down canvas coordinates)
    }

    let segments: [[Point]]

    init?(route: [RunTrackPoint]) {
        var validSegments: [[LocationSample]] = []
        var prevSeg: Int? = nil

        for pt in route {
            let s = pt.sample
            guard s.latitude.isFinite, (-90...90).contains(s.latitude),
                  s.longitude.isFinite, (-180...180).contains(s.longitude) else {
                continue
            }
            if prevSeg != pt.segment {
                validSegments.append([])
                prevSeg = pt.segment
            }
            validSegments[validSegments.count - 1].append(s)
        }

        let allSamples = validSegments.flatMap { $0 }
        guard allSamples.count >= 2 else { return nil }

        // Project equirectangular locally around centroid so aspect ratio stays truthful without exposing lat/lon.
        let meanLat = allSamples.reduce(0.0) { $0 + $1.latitude } / Double(allSamples.count)
        let cosLat = max(0.1, cos(meanLat * .pi / 180.0))

        let projected: [[(x: Double, y: Double)]] = validSegments.compactMap { seg in
            guard !seg.isEmpty else { return nil }
            return seg.map { (x: $0.longitude * cosLat, y: $0.latitude) }
        }

        let flat = projected.flatMap { $0 }
        guard let minX = flat.map(\.x).min(),
              let maxX = flat.map(\.x).max(),
              let minY = flat.map(\.y).min(),
              let maxY = flat.map(\.y).max() else {
            return nil
        }

        let spanX = maxX - minX
        let spanY = maxY - minY
        let scale = max(spanX, spanY)
        guard scale > 1e-7 else { return nil }

        let offsetX = (scale - spanX) / 2.0
        let offsetY = (scale - spanY) / 2.0

        self.segments = projected.map { seg in
            seg.map { pt in
                Point(
                    x: min(1, max(0, (pt.x - minX + offsetX) / scale)),
                    y: min(1, max(0, 1.0 - ((pt.y - minY + offsetY) / scale)))
                )
            }
        }
    }
}

/// Pure presentation payload for shareable activity cards and text summaries.
nonisolated struct ActivityShareSummaryPayload: Equatable, Sendable {
    let dateText: String
    let distanceValueText: String
    let distanceUnitSymbol: String
    let activeDurationText: String
    let averagePaceText: String
    let paceUnitSymbol: String
    let goalSummaryText: String?
    let goalReached: Bool?
    let workoutCategoryText: String?
    let routeSilhouette: NormalizedRouteSilhouette?

    @MainActor static func build(
        snapshot: RunSessionSnapshot,
        format: DistanceFormat,
        options: ActivityShareOptions
    ) -> ActivityShareSummaryPayload {
        let meters = snapshot.recordedRun?.metrics.distanceMeters ?? (snapshot.distanceKilometers * 1_000)
        let activeSeconds = snapshot.recordedRun?.metrics.activeSeconds ?? Double(max(0, snapshot.elapsedSeconds))
        let dateText = snapshot.date.formatted(date: .abbreviated, time: .omitted)

        var goalText: String? = nil
        var reached: Bool? = nil
        if options.includeGoalOutcome, snapshot.goalIssue == nil, let goal = snapshot.goal, goal != .open {
            if let progress = snapshot.goalProgress {
                reached = progress.reached
                goalText = progress.reached
                    ? String(localized: "Goal reached · \(format.goalTitle(goal))")
                    : format.goalTitle(goal)
            } else {
                goalText = format.goalTitle(goal)
            }
        }

        var categoryText: String? = nil
        if options.includeWorkoutCategory {
            if let result = snapshot.structuredWorkoutResult {
                categoryText = result.snapshot.category.title
            } else if let name = snapshot.structuredWorkoutName, !name.isEmpty {
                categoryText = String(localized: "Structured Workout")
            } else if let planned = snapshot.plannedWorkout {
                categoryText = planned.title
            }
        }

        let silhouette: NormalizedRouteSilhouette?
        if options.includeRouteSilhouette,
           snapshot.routeIssue == nil,
           let route = snapshot.recordedRun?.route {
            silhouette = NormalizedRouteSilhouette(route: route)
        } else {
            silhouette = nil
        }

        return ActivityShareSummaryPayload(
            dateText: dateText,
            distanceValueText: format.number(meters: meters),
            distanceUnitSymbol: format.unit.symbol,
            activeDurationText: DistanceFormat.clock(activeSeconds),
            averagePaceText: format.pace(secondsPerKilometer: snapshot.actualAveragePace),
            paceUnitSymbol: format.unit.paceSymbol,
            goalSummaryText: goalText,
            goalReached: reached,
            workoutCategoryText: categoryText,
            routeSilhouette: silhouette
        )
    }

    var plainTextSummary: String {
        var lines: [String] = [
            "SloRun · \(dateText)",
            "\(distanceValueText) \(distanceUnitSymbol) · \(activeDurationText) · \(averagePaceText) \(paceUnitSymbol)"
        ]
        if let category = workoutCategoryText {
            lines.append(category)
        }
        if let goal = goalSummaryText {
            lines.append(goal)
        }
        return lines.joined(separator: "\n")
    }
}

/// Shareable card view rendered with the SloRun Design System.
struct ActivityShareCardView: View {
    let payload: ActivityShareSummaryPayload

    var body: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
            HStack {
                Label("SloRun", systemImage: "figure.run")
                    .font(.headline)
                    .foregroundStyle(SlorunTheme.accent)
                Spacer()
                Text(payload.dateText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let category = payload.workoutCategoryText {
                Text(category)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(SlorunTheme.accent.opacity(0.12), in: Capsule())
                    .foregroundStyle(SlorunTheme.accent)
            }

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(payload.distanceValueText)
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(payload.distanceUnitSymbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: SlorunSpacing.large) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active time")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(payload.activeDurationText)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Average pace")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(payload.averagePaceText) \(payload.paceUnitSymbol)")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
            }

            if let silhouette = payload.routeSilhouette {
                Divider()
                RouteSilhouetteCanvas(silhouette: silhouette)
                    .frame(height: 110)
                    .padding(.vertical, 4)
            }

            if let goal = payload.goalSummaryText {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: payload.goalReached == true ? "checkmark.circle.fill" : "target")
                        .foregroundStyle(payload.goalReached == true ? SlorunTheme.success : SlorunTheme.accent)
                    Text(goal)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(SlorunSpacing.large)
        .frame(width: 340, alignment: .leading)
        .background(SlorunTheme.surface, in: RoundedRectangle(cornerRadius: SlorunRadius.prominent, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SlorunRadius.prominent, style: .continuous)
                .strokeBorder(SlorunTheme.border, lineWidth: 1)
        }
    }
}

private struct RouteSilhouetteCanvas: View {
    let silhouette: NormalizedRouteSilhouette

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 10
            let drawWidth = max(1, size.width - inset * 2)
            let drawHeight = max(1, size.height - inset * 2)

            for segment in silhouette.segments where segment.count >= 2 {
                var path = Path()
                for (idx, pt) in segment.enumerated() {
                    let point = CGPoint(
                        x: inset + CGFloat(pt.x) * drawWidth,
                        y: inset + CGFloat(pt.y) * drawHeight
                    )
                    if idx == 0 {
                        path.move(to: point)
                    } else {
                        path.addLine(to: point)
                    }
                }
                context.stroke(
                    path,
                    with: .color(SlorunTheme.accent),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .accessibilityLabel("Route shape preview without street map or coordinates")
    }
}

@MainActor
enum ActivityShareRenderer {
    static func renderImage(payload: ActivityShareSummaryPayload, colorScheme: ColorScheme = .light) -> UIImage? {
        let view = ActivityShareCardView(payload: payload)
            .environment(\.colorScheme, colorScheme)
            .padding(12)
            .background(colorScheme == .dark ? Color.black : Color(uiColor: .systemGroupedBackground))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3.0
        return renderer.uiImage
    }
}
