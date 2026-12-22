import SwiftUI

struct StructuredWorkoutResultView: View {
    @Environment(\.distanceFormat) private var format
    let result: StructuredWorkoutResult?
    var issue: String? = nil

    var body: some View {
        if let issue {
            SlorunSection("Structured Workout") {
                Text(issue).foregroundStyle(.secondary)
            }
        } else if let result {
            SlorunSection("Structured Workout") {
                VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                    VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                        Text(result.snapshot.name)
                            .font(.headline)
                        Label(result.status.title, systemImage: result.status.systemImage)
                            .font(.subheadline)
                            .foregroundStyle(statusColor(result.status))
                        Text(summaryCounts(result))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)

                    Text("Workout segments are shown separately from overall kilometer splits.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(result.segmentResults) { segment in
                        SegmentResultRow(segment: segment, format: format)
                    }
                }
            }
        }
    }

    private func summaryCounts(_ result: StructuredWorkoutResult) -> String {
        var parts = [
            String(localized: "\(result.completedSegmentCount) of \(result.segmentResults.count) completed")
        ]
        if result.skippedSegmentCount > 0 {
            parts.append(String(localized: "\(result.skippedSegmentCount) skipped"))
        }
        if result.partialSegmentCount > 0 {
            parts.append(String(localized: "\(result.partialSegmentCount) partial"))
        }
        if result.notStartedSegmentCount > 0 {
            parts.append(String(localized: "\(result.notStartedSegmentCount) not started"))
        }
        return parts.joined(separator: " · ")
    }

    private func statusColor(_ status: StructuredWorkoutCompletionStatus) -> Color {
        switch status {
        case .completed: SlorunTheme.success
        case .completedWithSkips, .partial: SlorunTheme.warning
        case .notStarted: .secondary
        }
    }
}

private struct SegmentResultRow: View {
    let segment: SegmentExecutionResult
    let format: DistanceFormat

    var body: some View {
        SlorunCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                    Label(segment.displayTitle, systemImage: segment.role.systemImage)
                        .font(.headline)
                    if let rep = segment.repetitionSummary {
                        Text(rep)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Label(segment.outcome.title, systemImage: segment.outcome.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(outcomeColor(segment.outcome))
            }

            LabeledContent("Planned", value: format.workoutTargetDescription(segment.target))
                .font(.subheadline)
                .monospacedDigit()

            if let targetPace = segment.targetPace {
                LabeledContent("Target pace", value: targetPace.formatted(using: format))
                    .font(.subheadline)
                    .monospacedDigit()
            }

            if segment.outcome != .notStarted {
                HStack(spacing: SlorunSpacing.large) {
                    VStack(alignment: .leading) {
                        Text("Active time").font(.caption).foregroundStyle(.secondary)
                        Text(segment.activeDurationSeconds.map(DistanceFormat.clock) ?? "Unavailable")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                    VStack(alignment: .leading) {
                        Text("Distance").font(.caption).foregroundStyle(.secondary)
                        Text(segment.recordedDistanceMeters.map { format.distance(meters: $0) } ?? "Unavailable")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                    VStack(alignment: .leading) {
                        Text("Avg pace").font(.caption).foregroundStyle(.secondary)
                        Text(segment.averagePaceSecondsPerKilometer.map { "\(format.pace(secondsPerKilometer: $0)) \(format.unit.paceSymbol)" } ?? "—")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                }
            }

            if segment.isMeasurementApproximate {
                Text("Segment measurements are approximate due to GPS gaps or multi-segment boundary crossing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func outcomeColor(_ outcome: WorkoutSegmentOutcome) -> Color {
        switch outcome {
        case .completed: SlorunTheme.success
        case .skipped, .partial: SlorunTheme.warning
        case .notStarted: .secondary
        }
    }
}
