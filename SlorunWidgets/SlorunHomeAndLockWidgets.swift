import SwiftUI
import WidgetKit

// MARK: - 1. Weekly Progress Widget (Home Screen + Lock Screen)

struct WeeklyProgressWidget: Widget {
    let kind = "SlorunWeeklyProgressWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SlorunSnapshotTimelineProvider()) { entry in
            WeeklyProgressWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(SlorunRoute.progress.url)
        }
        .configurationDisplayName("Weekly Progress")
        .description("View your recorded distance, run count, and daily activity for the current calendar week.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct WeeklyProgressWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SlorunWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        case .accessoryCircular:
            circularLockView
        case .accessoryRectangular:
            rectangularLockView
        case .accessoryInline:
            inlineLockView
        default:
            smallView
        }
    }

    @ViewBuilder
    private var smallView: some View {
        if let snap = entry.snapshot, snap.availability != .storageUnavailable {
            let weekly = snap.effectiveWeeklyProgress(at: entry.date)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "figure.run")
                        .foregroundStyle(SlorunWidgetPalette.accent)
                    Text("This Week")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Text(SharedMetricFormatter.distance(meters: weekly.totalDistanceMeters, unit: snap.distanceUnit))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive(entry.isPrivateMode)

                Text(weekly.runCount == 0
                     ? String(localized: "No runs recorded yet")
                     : String(localized: "\(weekly.runCount) \(weekly.runCount == 1 ? "run" : "runs") · \(SharedMetricFormatter.clock(weekly.totalActiveSeconds))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .privacySensitive(entry.isPrivateMode)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            WidgetUnavailableStateView(
                title: "This Week",
                symbol: "chart.bar",
                message: unavailableMessage(for: entry.readResult)
            )
        }
    }

    @ViewBuilder
    private var mediumView: some View {
        if let snap = entry.snapshot, snap.availability != .storageUnavailable {
            let weekly = snap.effectiveWeeklyProgress(at: entry.date)
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "figure.run")
                            .foregroundStyle(SlorunWidgetPalette.accent)
                        Text("This Week")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    Text(SharedMetricFormatter.distance(meters: weekly.totalDistanceMeters, unit: snap.distanceUnit))
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .privacySensitive(entry.isPrivateMode)

                    Text(weekly.runCount == 0
                         ? String(localized: "No saved runs this week")
                         : String(localized: "\(weekly.runCount) \(weekly.runCount == 1 ? "run" : "runs") · \(SharedMetricFormatter.clock(weekly.totalActiveSeconds)) active"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .privacySensitive(entry.isPrivateMode)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !weekly.dailyBuckets.isEmpty {
                    DailyDistanceBarsView(
                        buckets: weekly.dailyBuckets,
                        maxMeters: max(weekly.maxDailyDistanceMeters, 1_000)
                    )
                    .frame(width: 126)
                    .privacySensitive(entry.isPrivateMode)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            WidgetUnavailableStateView(
                title: "Weekly Progress",
                symbol: "chart.bar",
                message: unavailableMessage(for: entry.readResult)
            )
        }
    }

    @ViewBuilder
    private var circularLockView: some View {
        if let snap = entry.snapshot, snap.availability != .storageUnavailable {
            let weekly = snap.effectiveWeeklyProgress(at: entry.date)
            VStack(spacing: 1) {
                Image(systemName: "figure.run")
                    .font(.caption2)
                Text(SharedMetricFormatter.compactDistanceValue(meters: weekly.totalDistanceMeters, unit: snap.distanceUnit))
                    .font(.system(.footnote, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive(entry.isPrivateMode)
                Text(snap.distanceUnit.symbol)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        } else {
            VStack(spacing: 2) {
                Image(systemName: "figure.run")
                    .font(.caption)
                Text("—")
                    .font(.caption2.weight(.semibold))
            }
        }
    }

    @ViewBuilder
    private var rectangularLockView: some View {
        if let snap = entry.snapshot, snap.availability != .storageUnavailable {
            let weekly = snap.effectiveWeeklyProgress(at: entry.date)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "figure.run")
                    Text("This Week")
                        .fontWeight(.semibold)
                }
                .font(.caption)

                Text(SharedMetricFormatter.distance(meters: weekly.totalDistanceMeters, unit: snap.distanceUnit))
                    .font(.headline)
                    .monospacedDigit()
                    .privacySensitive(entry.isPrivateMode)

                Text("\(weekly.runCount) \(weekly.runCount == 1 ? "run" : "runs")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .privacySensitive(entry.isPrivateMode)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label("This Week", systemImage: "figure.run")
                    .font(.caption.weight(.semibold))
                Text("Open SloRun")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var inlineLockView: some View {
        if let snap = entry.snapshot, snap.availability != .storageUnavailable {
            let weekly = snap.effectiveWeeklyProgress(at: entry.date)
            Text("Week: \(SharedMetricFormatter.compactDistance(meters: weekly.totalDistanceMeters, unit: snap.distanceUnit)) · \(weekly.runCount) \(weekly.runCount == 1 ? "run" : "runs")")
                .privacySensitive(entry.isPrivateMode)
        } else {
            Text("SloRun · Weekly Progress")
        }
    }
}

private struct DailyDistanceBarsView: View {
    let buckets: [SlorunWidgetSnapshot.DailyDistanceBucket]
    let maxMeters: Double

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(buckets) { bucket in
                let ratio = maxMeters > 0 ? min(1.0, max(0.0, bucket.distanceMeters / maxMeters)) : 0
                VStack(spacing: 4) {
                    GeometryReader { proxy in
                        let fullHeight = max(8, proxy.size.height)
                        let barHeight = bucket.distanceMeters > 0
                            ? max(6, fullHeight * ratio)
                            : 3
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(bucket.distanceMeters > 0
                                      ? SlorunWidgetPalette.accent
                                      : Color.secondary.opacity(0.25))
                                .frame(height: barHeight)
                        }
                    }
                    .frame(height: 56)

                    Text(bucket.shortLabel)
                        .font(.system(size: 9, weight: bucket.isToday ? .bold : .medium))
                        .foregroundStyle(bucket.isToday ? SlorunWidgetPalette.accent : .secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 2. Next Workout Widget (Home Screen + Lock Screen)

struct NextWorkoutWidget: Widget {
    let kind = "SlorunNextWorkoutWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SlorunSnapshotTimelineProvider()) { entry in
            NextWorkoutWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(destinationURL(for: entry))
        }
        .configurationDisplayName("Next Workout")
        .description("Check the next scheduled workout from your active local training plan.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
            .accessoryInline
        ])
    }

    private func destinationURL(for entry: SlorunWidgetEntry) -> URL {
        if let next = entry.snapshot?.nextWorkout {
            return SlorunRoute.scheduledWorkout(planID: next.planID, workoutID: next.workoutID).url
        }
        return SlorunRoute.trainingPlan(planID: nil).url
    }
}

private struct NextWorkoutWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SlorunWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            homeView(compact: true)
        case .systemMedium:
            homeView(compact: false)
        case .accessoryRectangular:
            rectangularLockView
        case .accessoryInline:
            inlineLockView
        default:
            homeView(compact: true)
        }
    }

    @ViewBuilder
    private func homeView(compact: Bool) -> some View {
        if let snap = entry.snapshot, snap.availability != .storageUnavailable {
            if let next = snap.nextWorkout, !next.isPastScheduledDay(at: entry.date) {
                let isToday = next.isScheduledToday(at: entry.date)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .foregroundStyle(SlorunWidgetPalette.accent)
                        Text(isToday ? String(localized: "Today") : next.scheduledDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isToday ? SlorunWidgetPalette.accent : .secondary)
                    }

                    Spacer(minLength: 0)

                    Text(entry.isPrivateMode ? String(localized: "Scheduled Workout") : next.workoutTitle)
                        .font(compact ? .headline : .title3.weight(.bold))
                        .lineLimit(2)
                        .privacySensitive(entry.isPrivateMode)

                    HStack(spacing: 6) {
                        if !entry.isPrivateMode && next.categoryTitle != next.workoutTitle {
                            Text(next.categoryTitle)
                            Text("·")
                        }
                        Text(targetSummary(for: next, unit: snap.distanceUnit))
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                    if !compact && !entry.isPrivateMode {
                        Text(next.planTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                WidgetUnavailableStateView(
                    title: "Next Workout",
                    symbol: "calendar",
                    message: String(localized: "No upcoming scheduled workout. Tap to open Plan.")
                )
            }
        } else {
            WidgetUnavailableStateView(
                title: "Next Workout",
                symbol: "calendar",
                message: unavailableMessage(for: entry.readResult)
            )
        }
    }

    @ViewBuilder
    private var rectangularLockView: some View {
        if let snap = entry.snapshot,
           let next = snap.nextWorkout,
           !next.isPastScheduledDay(at: entry.date) {
            let isToday = next.isScheduledToday(at: entry.date)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                    Text(isToday ? String(localized: "Today") : next.scheduledDate.formatted(.dateTime.weekday(.abbreviated).day()))
                        .fontWeight(.semibold)
                }
                .font(.caption)

                Text(entry.isPrivateMode ? String(localized: "Scheduled Run") : next.workoutTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .privacySensitive(entry.isPrivateMode)

                Text(targetSummary(for: next, unit: snap.distanceUnit))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label("Training Plan", systemImage: "calendar")
                    .font(.caption.weight(.semibold))
                Text("No scheduled workout")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var inlineLockView: some View {
        if let snap = entry.snapshot,
           let next = snap.nextWorkout,
           !next.isPastScheduledDay(at: entry.date) {
            let dayText = next.isScheduledToday(at: entry.date)
                ? String(localized: "Today")
                : next.scheduledDate.formatted(.dateTime.weekday(.abbreviated))
            let name = entry.isPrivateMode ? String(localized: "Workout") : next.workoutTitle
            Text("\(dayText): \(name)")
                .privacySensitive(entry.isPrivateMode)
        } else {
            Text("No scheduled workout")
        }
    }

    private func targetSummary(
        for next: SlorunWidgetSnapshot.NextWorkoutSnapshot,
        unit: SharedDistanceUnit
    ) -> String {
        var parts: [String] = []
        if let duration = next.targetDurationSeconds {
            parts.append("\(Int((duration / 60).rounded())) min")
        }
        if let distance = next.targetDistanceMeters {
            parts.append(SharedMetricFormatter.distance(meters: distance, unit: unit))
        }
        return parts.isEmpty ? next.categoryTitle : parts.joined(separator: " + ")
    }
}

// MARK: - 3. Latest Activity Widget (Home Screen)

struct LatestActivityWidget: Widget {
    let kind = "SlorunLatestActivityWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SlorunSnapshotTimelineProvider()) { entry in
            LatestActivityWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(destinationURL(for: entry))
        }
        .configurationDisplayName("Latest Activity")
        .description("Review your most recently saved run summary and jump directly to its details.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium
        ])
    }

    private func destinationURL(for entry: SlorunWidgetEntry) -> URL {
        if let latest = entry.snapshot?.latestActivity {
            return SlorunRoute.recordedRun(runID: latest.runID).url
        }
        return SlorunRoute.runPreparation(preset: nil).url
    }
}

private struct LatestActivityWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SlorunWidgetEntry

    var body: some View {
        if let snap = entry.snapshot, snap.availability != .storageUnavailable {
            if let latest = snap.latestActivity {
                if family == .systemMedium {
                    mediumContent(latest: latest, unit: snap.distanceUnit)
                } else {
                    smallContent(latest: latest, unit: snap.distanceUnit)
                }
            } else {
                WidgetUnavailableStateView(
                    title: "Latest Run",
                    symbol: "clock.arrow.circlepath",
                    message: String(localized: "No saved runs yet. Tap to prepare a run.")
                )
            }
        } else {
            WidgetUnavailableStateView(
                title: "Latest Run",
                symbol: "clock.arrow.circlepath",
                message: unavailableMessage(for: entry.readResult)
            )
        }
    }

    private func smallContent(
        latest: SlorunWidgetSnapshot.LatestActivitySnapshot,
        unit: SharedDistanceUnit
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(latest.startedAt.formatted(date: .abbreviated, time: .omitted))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Text(SharedMetricFormatter.distance(meters: latest.distanceMeters, unit: unit))
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .privacySensitive(entry.isPrivateMode)

            Text(entry.isPrivateMode
                 ? SharedMetricFormatter.clock(latest.activeSeconds)
                 : "\(SharedMetricFormatter.clock(latest.activeSeconds)) · \(SharedMetricFormatter.paceWithUnit(secondsPerKilometer: latest.averagePaceSecondsPerKilometer, unit: unit))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .privacySensitive(entry.isPrivateMode)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func mediumContent(
        latest: SlorunWidgetSnapshot.LatestActivitySnapshot,
        unit: SharedDistanceUnit
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(
                    entry.isPrivateMode ? String(localized: "Saved Run") : latest.title,
                    systemImage: "figure.run"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(SlorunWidgetPalette.accent)
                .lineLimit(1)

                Spacer()

                Text(latest.startedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack(alignment: .firstTextBaseline, spacing: 20) {
                metricColumn(
                    label: "DISTANCE",
                    value: SharedMetricFormatter.distance(meters: latest.distanceMeters, unit: unit)
                )
                metricColumn(
                    label: "ACTIVE TIME",
                    value: SharedMetricFormatter.clock(latest.activeSeconds)
                )
                if !entry.isPrivateMode {
                    metricColumn(
                        label: "AVG PACE",
                        value: SharedMetricFormatter.paceWithUnit(
                            secondsPerKilometer: latest.averagePaceSecondsPerKilometer,
                            unit: unit
                        )
                    )
                }
            }
            .privacySensitive(entry.isPrivateMode)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func metricColumn(label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

// MARK: - 4. Quick Run Entry Widget (Home Screen + Lock Screen)

/// Fast launcher opening SloRun directly into Run Preparation.
/// Never starts GPS tracking silently and functions even without shared App Group provisioning.
struct QuickRunWidget: Widget {
    let kind = "SlorunQuickRunWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SlorunSnapshotTimelineProvider()) { _ in
            QuickRunWidgetView()
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(SlorunRoute.runPreparation(preset: nil).url)
        }
        .configurationDisplayName("Quick Run")
        .description("Open SloRun directly into Run Preparation to check GPS and start a run.")
        .supportedFamilies([
            .systemSmall,
            .accessoryCircular,
            .accessoryRectangular
        ])
    }
}

private struct QuickRunWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "figure.run")
                    .font(.title3.weight(.bold))
            }
            .accessibilityLabel("Prepare Run in SloRun")

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("Prepare Run", systemImage: "figure.run")
                    .font(.headline)
                Text("Check GPS & start")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        default:
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "figure.run.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(SlorunWidgetPalette.accent)

                Spacer(minLength: 0)

                Text("Prepare Run")
                    .font(.headline)

                Text("Opens GPS readiness & goal setup")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Shared Empty & Unavailable Widget States

private struct WidgetUnavailableStateView: View {
    let title: LocalizedStringKey
    let symbol: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .foregroundStyle(SlorunWidgetPalette.accent)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private func unavailableMessage(for result: WidgetSnapshotReadResult) -> String {
    switch result {
    case .absent:
        String(localized: "Open SloRun once to sync local activity summaries.")
    case .containerUnavailable:
        String(localized: "Shared widget container unavailable on this build. Tap to open SloRun.")
    case .incompatibleVersion:
        String(localized: "Open the latest version of SloRun to refresh widget data.")
    case .corrupt:
        String(localized: "Widget summary needs refresh. Tap to open SloRun.")
    case .available:
        String(localized: "Local storage unavailable. Tap to open SloRun.")
    }
}
