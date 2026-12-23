import ActivityKit
import SwiftUI
import WidgetKit

enum SlorunWidgetPalette {
    static let accent = Color(red: 0.14, green: 0.56, blue: 0.42)
    static let pausedAmber = Color(red: 0.86, green: 0.55, blue: 0.12)
}

/// Active-duration view that ticks via system `Text(timerInterval:)` ONLY when actively recording and fresh,
/// and freezes immediately to the exact captured active duration whenever paused, ended, or marked stale.
struct LiveActiveDurationText: View {
    let state: RunLiveActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if !isStale, let interval = state.liveTimerInterval {
            Text(timerInterval: interval, countsDown: false)
                .monospacedDigit()
        } else {
            Text(SharedMetricFormatter.clock(state.activeDurationSeconds))
                .monospacedDigit()
        }
    }
}

struct RunLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunLiveActivityAttributes.self) { context in
            RunLiveActivityLockScreenView(
                attributes: context.attributes,
                state: context.state,
                isStale: context.isStale
            )
            .widgetURL(SlorunRoute.activeRun(sessionID: context.attributes.sessionID).url)
        } dynamicIsland: { context in
            let state = context.state
            let deepLinkURL = SlorunRoute.activeRun(sessionID: context.attributes.sessionID).url
            let statusColor = state.recordingState.isRunning && !context.isStale
                ? SlorunWidgetPalette.accent
                : SlorunWidgetPalette.pausedAmber

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Image(systemName: state.recordingState.compactSymbolName)
                                .foregroundStyle(statusColor)
                            Text(context.isStale ? String(localized: "Update paused") : state.recordingState.badgeTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(statusColor)
                        }
                        LiveActiveDurationText(state: state, isStale: context.isStale)
                            .font(.title3.weight(.bold))
                        Text("Active time")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(SharedMetricFormatter.distance(meters: state.distanceMeters, unit: state.distanceUnit))
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                        if let pace = state.latestPaceSecondsPerKilometer, !context.isStale {
                            Text(SharedMetricFormatter.paceWithUnit(secondsPerKilometer: pace, unit: state.distanceUnit))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            Text(state.paceStatusNote ?? "—")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    dynamicIslandBottomRow(
                        attributes: context.attributes,
                        state: state,
                        isStale: context.isStale
                    )
                }
            } compactLeading: {
                Image(systemName: state.recordingState.compactSymbolName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(statusColor)
                    .accessibilityLabel(state.recordingState.badgeTitle)
            } compactTrailing: {
                LiveActiveDurationText(state: state, isStale: context.isStale)
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: 56, alignment: .trailing)
            } minimal: {
                Image(systemName: state.recordingState.compactSymbolName)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(statusColor)
                    .accessibilityLabel(state.recordingState.badgeTitle)
            }
            .widgetURL(deepLinkURL)
            .keylineTint(statusColor)
        }
    }

    @ViewBuilder
    private func dynamicIslandBottomRow(
        attributes: RunLiveActivityAttributes,
        state: RunLiveActivityAttributes.ContentState,
        isStale: Bool
    ) -> some View {
        if !state.redactLockScreenDetails, let segment = state.currentSegment {
            HStack(spacing: 6) {
                Image(systemName: segment.roleSymbol)
                    .font(.caption)
                    .foregroundStyle(SlorunWidgetPalette.accent)
                Text(segment.isWorkoutCompleted ? segment.title : "Step \(segment.stepNumber)/\(segment.totalSteps) · \(segment.title)")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let rem = segment.remainingDescription {
                    Text(rem)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } else if !state.redactLockScreenDetails, let goal = state.goalProgress {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(goal.isReached ? String(localized: "Goal reached") : goal.targetDescription)
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int((goal.fraction * 100).rounded()))%")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: goal.fraction)
                    .tint(SlorunWidgetPalette.accent)
            }
        } else {
            HStack {
                Text(attributes.displayHeader(redacted: state.redactLockScreenDetails))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(isStale ? "Tap to open SloRun" : "Open Run")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SlorunWidgetPalette.accent)
            }
        }
    }
}

/// Self-contained Lock Screen Live Activity banner.
/// Completely independent of Dynamic Island availability so iPhone 13 and all iOS 17+ devices render identically on Lock Screen.
struct RunLiveActivityLockScreenView: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    let attributes: RunLiveActivityAttributes
    let state: RunLiveActivityAttributes.ContentState
    let isStale: Bool

    private var statusColor: Color {
        if isStale || !state.recordingState.isRunning {
            return SlorunWidgetPalette.pausedAmber
        }
        return SlorunWidgetPalette.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Header: Status + Run Mode / Title
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: state.recordingState.compactSymbolName)
                        .font(.caption.weight(.bold))
                    Text(isStale ? String(localized: "Out of date") : state.recordingState.badgeTitle)
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(statusColor)

                Text("·")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(attributes.displayHeader(redacted: state.redactLockScreenDetails))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }

            // Primary 3-column metrics hierarchy: Active Time | Distance | Valid Pace
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ACTIVE TIME")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    LiveActiveDurationText(state: state, isStale: isStale)
                        .font(.title2.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text("DISTANCE")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(SharedMetricFormatter.distanceValue(meters: state.distanceMeters, unit: state.distanceUnit))
                            .font(.title2.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(state.distanceUnit.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    Text("PACE")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if let pace = state.latestPaceSecondsPerKilometer, !isStale {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(SharedMetricFormatter.pace(secondsPerKilometer: pace, unit: state.distanceUnit))
                                .font(.title2.weight(.bold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text(state.distanceUnit.paceSymbol)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("—")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.secondary)
                        if let note = state.paceStatusNote {
                            Text(note)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            // Contextual single-line footer for Structured Workout OR Goal Progress (only when applicable & unredacted)
            if !state.redactLockScreenDetails {
                if let segment = state.currentSegment {
                    Divider()
                    HStack(spacing: 6) {
                        Image(systemName: segment.roleSymbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SlorunWidgetPalette.accent)
                        if segment.isWorkoutCompleted {
                            Text(segment.title)
                                .font(.caption.weight(.semibold))
                        } else {
                            Text("Step \(segment.stepNumber)/\(segment.totalSteps): \(segment.title)")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        if let rep = segment.repetitionLabel {
                            Text("(\(rep))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let rem = segment.remainingDescription {
                            Text(rem)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                } else if let goal = state.goalProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: goal.fraction)
                            .tint(SlorunWidgetPalette.accent)
                        HStack {
                            Text(goal.isReached ? String(localized: "Goal reached · \(goal.targetDescription)") : goal.targetDescription)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let rem = goal.remainingDescription, !goal.isReached {
                                Text(rem)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            } else {
                                Text("\(Int((goal.fraction * 100).rounded()))%")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .opacity(isLuminanceReduced ? 0.88 : 1.0)
        .accessibilityElement(children: .combine)
    }
}
