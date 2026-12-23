import SwiftUI
import Charts

// MARK: - Dashboard Metric Lens

enum AnalyticsTrendMetric: String, CaseIterable, Identifiable {
    case distance
    case duration
    case pace
    case frequency

    var id: String { rawValue }

    var title: String {
        switch self {
        case .distance: String(localized: "Distance")
        case .duration: String(localized: "Duration")
        case .pace: String(localized: "Avg Pace")
        case .frequency: String(localized: "Runs")
        }
    }
}

// MARK: - Primary Trend Chart Section (Task 8)

struct AnalyticsTrendsSection: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let interval: AnalyticsResolvedInterval
    let buckets: [AnalyticsTimeBucket]
    let granularity: AnalyticsBucketGranularity
    let periodMetrics: AnalyticsCoreMetrics
    @Binding var selectedMetric: AnalyticsTrendMetric
    @Binding var granularityOverride: AnalyticsBucketGranularity?

    @State private var selectedDate: Date?
    @State private var showTextValues = false

    private var selectedBucket: AnalyticsTimeBucket? {
        guard let selectedDate else { return nil }
        return buckets.first { selectedDate >= $0.start && selectedDate < max($0.end, $0.start.addingTimeInterval(1)) }
            ?? buckets.min(by: { abs($0.start.timeIntervalSince(selectedDate)) < abs($1.start.timeIntervalSince(selectedDate)) })
    }

    private var paceBuckets: [AnalyticsTimeBucket] {
        buckets.filter { $0.weightedPaceSecondsPerKilometer != nil }
    }

    var body: some View {
        SlorunSection("Trends") {
            VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                HStack(spacing: SlorunSpacing.small) {
                    if dynamicTypeSize.isAccessibilitySize {
                        metricPicker.pickerStyle(.menu)
                    } else {
                        metricPicker.pickerStyle(.segmented)
                    }
                }

                if interval.availableGranularities.count > 1 {
                    HStack {
                        Text("Grouping")
                            .font(SlorunTypography.supporting)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Grouping", selection: Binding(
                            get: { granularity },
                            set: { granularityOverride = $0 }
                        )) {
                            ForEach(interval.availableGranularities) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 220)
                    }
                }

                if selectedMetric == .pace {
                    Label(
                        "Lower time per \(format.unit.symbol) represents faster running. Empty periods are omitted rather than connected.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if let bucket = selectedBucket {
                    selectedBucketCallout(bucket)
                }

                if dynamicTypeSize.isAccessibilitySize {
                    accessibleBucketList
                } else {
                    chartContent
                    DisclosureGroup("Exact \(granularity.title.lowercased()) values", isExpanded: $showTextValues) {
                        accessibleBucketList
                            .padding(.top, SlorunSpacing.small)
                    }
                    .font(SlorunTypography.supporting)
                }
            }
        }
        .onChange(of: selectedMetric) { _, _ in selectedDate = nil }
        .onChange(of: granularity) { _, _ in selectedDate = nil }
    }

    private var metricPicker: some View {
        Picker("Metric", selection: $selectedMetric) {
            ForEach(AnalyticsTrendMetric.allCases) { metric in
                Text(metric.title).tag(metric)
            }
        }
        .frame(minHeight: SlorunLayout.minimumTarget)
    }

    @ViewBuilder
    private var chartContent: some View {
        switch selectedMetric {
        case .distance:
            Chart(buckets) { bucket in
                BarMark(
                    x: .value("Period", bucket.start, unit: granularity.calendarComponent),
                    y: .value("Distance", format.value(meters: bucket.distanceMeters))
                )
                .foregroundStyle(selectedBucket?.id == bucket.id ? SlorunTheme.accent.opacity(0.75) : SlorunTheme.accent)
                if let sel = selectedBucket, sel.id == bucket.id {
                    RuleMark(x: .value("Selected", sel.start, unit: granularity.calendarComponent))
                        .foregroundStyle(.secondary.opacity(0.4))
                }
            }
            .chartYScale(domain: 0...max(1.0, (buckets.map { format.value(meters: $0.distanceMeters) }.max() ?? 1.0) * 1.15))
            .chartXAxis { xAxisMarks }
            .chartYAxisLabel(format.unit.symbol)
            .chartXSelection(value: $selectedDate)
            .frame(height: 190)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(granularity.title) distance chart")
            .accessibilityValue(
                Text("\(format.distance(meters: periodMetrics.totalDistanceMeters)) across \(periodMetrics.runCount) saved runs. Expand exact values below for individual entries.")
            )

        case .duration:
            Chart(buckets) { bucket in
                BarMark(
                    x: .value("Period", bucket.start, unit: granularity.calendarComponent),
                    y: .value("Active Minutes", bucket.activeMinutes)
                )
                .foregroundStyle(selectedBucket?.id == bucket.id ? SlorunTheme.accent.opacity(0.75) : SlorunTheme.accent)
                if let sel = selectedBucket, sel.id == bucket.id {
                    RuleMark(x: .value("Selected", sel.start, unit: granularity.calendarComponent))
                        .foregroundStyle(.secondary.opacity(0.4))
                }
            }
            .chartYScale(domain: 0...max(10.0, (buckets.map(\.activeMinutes).max() ?? 10.0) * 1.15))
            .chartXAxis { xAxisMarks }
            .chartYAxisLabel("min")
            .chartXSelection(value: $selectedDate)
            .frame(height: 190)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(granularity.title) active duration chart")
            .accessibilityValue(
                Text("\(DistanceFormat.clock(periodMetrics.totalActiveSeconds)) total active time across \(periodMetrics.runCount) runs.")
            )

        case .frequency:
            Chart(buckets) { bucket in
                BarMark(
                    x: .value("Period", bucket.start, unit: granularity.calendarComponent),
                    y: .value("Runs", bucket.runCount)
                )
                .foregroundStyle(selectedBucket?.id == bucket.id ? SlorunTheme.accent.opacity(0.75) : SlorunTheme.accent)
                if let sel = selectedBucket, sel.id == bucket.id {
                    RuleMark(x: .value("Selected", sel.start, unit: granularity.calendarComponent))
                        .foregroundStyle(.secondary.opacity(0.4))
                }
            }
            .chartYScale(domain: 0...max(2, (buckets.map(\.runCount).max() ?? 1) + 1))
            .chartXAxis { xAxisMarks }
            .chartYAxisLabel(String(localized: "runs"))
            .chartXSelection(value: $selectedDate)
            .frame(height: 190)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(granularity.title) running frequency chart")
            .accessibilityValue(
                Text("\(periodMetrics.runCount) runs across \(periodMetrics.activeDayCount) active days.")
            )

        case .pace:
            if paceBuckets.isEmpty {
                Text("No valid pace observations in this period.")
                    .foregroundStyle(.secondary)
            } else {
                let convertedSeconds = paceBuckets.compactMap { b -> (bucket: AnalyticsTimeBucket, unitSeconds: Double)? in
                    guard let s = b.weightedPaceSecondsPerKilometer else { return nil }
                    return (b, s * format.unit.meters / 1_000)
                }
                let minSec = max(60.0, (convertedSeconds.map(\.unitSeconds).min() ?? 300) - 25)
                let maxSec = (convertedSeconds.map(\.unitSeconds).max() ?? 360) + 25
                let avgUnitSeconds = periodMetrics.weightedAveragePaceSecondsPerKilometer.value.map { $0 * format.unit.meters / 1_000 }

                Chart {
                    // Plot discrete measured observations ONLY; never draw lines across missing days/weeks.
                    ForEach(convertedSeconds, id: \.bucket.id) { item in
                        PointMark(
                            x: .value("Period", item.bucket.start, unit: granularity.calendarComponent),
                            y: .value("Pace", item.unitSeconds)
                        )
                        .symbolSize(selectedBucket?.id == item.bucket.id ? 110 : 65)
                        .foregroundStyle(SlorunTheme.accent)
                    }
                    if convertedSeconds.count >= 2, let avg = avgUnitSeconds {
                        RuleMark(y: .value("Period Weighted Average", avg))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartYScale(domain: minSec...max(minSec + 30, maxSec))
                .chartXAxis { xAxisMarks }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        if let sec = value.as(Double.self) {
                            AxisValueLabel {
                                Text(DistanceFormat.clock(sec.rounded()))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .chartYAxisLabel("\(format.unit.paceSymbol) (lower = faster)")
                .chartXSelection(value: $selectedDate)
                .frame(height: 190)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(granularity.title) weighted average pace chart")
                .accessibilityValue(
                    Text("Weighted average pace \(format.pace(secondsPerKilometer: periodMetrics.weightedAveragePaceSecondsPerKilometer.value)) \(format.unit.paceDescription) across \(paceBuckets.count) active \(granularity.title.lowercased()) periods. Lower duration means faster running.")
                )
            }
        }
    }

    @AxisContentBuilder
    private var xAxisMarks: some AxisContent {
        switch granularity {
        case .day:
            let strideCount = max(1, buckets.count > 14 ? 5 : (buckets.count > 7 ? 2 : 1))
            AxisMarks(values: .stride(by: .day, count: strideCount)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day())
            }
        case .week:
            AxisMarks(values: .stride(by: .weekOfYear, count: max(1, buckets.count / 6))) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        case .month:
            AxisMarks(values: .stride(by: .month, count: max(1, buckets.count > 12 ? 2 : 1))) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated))
            }
        }
    }

    private func selectedBucketCallout(_ bucket: AnalyticsTimeBucket) -> some View {
        SlorunCard {
            HStack {
                Text(bucketLabel(bucket))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Clear") { selectedDate = nil }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
            }
            if bucket.runCount == 0 {
                Text("No saved runs")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(format.distance(meters: bucket.distanceMeters)) · \(DistanceFormat.clock(bucket.activeSeconds)) · \(bucket.runCount) \(bucket.runCount == 1 ? "run" : "runs")")
                    .font(.subheadline)
                    .monospacedDigit()
                if let pace = bucket.weightedPaceSecondsPerKilometer {
                    Text("Weighted pace: \(format.pace(secondsPerKilometer: pace)) \(format.unit.paceSymbol)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }

    private var accessibleBucketList: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
            let visibleBuckets = buckets.count > 14 ? buckets.filter { $0.runCount > 0 } : buckets
            if visibleBuckets.isEmpty {
                Text("No active periods to list.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(visibleBuckets) { bucket in
                    HStack {
                        Text(bucketLabel(bucket))
                            .font(.subheadline)
                        Spacer()
                        Text(bucketValueSummary(bucket))
                            .font(.subheadline)
                            .foregroundStyle(bucket.runCount > 0 ? .primary : .secondary)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func bucketLabel(_ bucket: AnalyticsTimeBucket) -> String {
        switch bucket.granularity {
        case .day:
            return bucket.start.formatted(.dateTime.month(.abbreviated).day())
        case .week:
            return String(localized: "Week of \(bucket.start.formatted(.dateTime.month(.abbreviated).day()))")
        case .month:
            return bucket.start.formatted(.dateTime.month(.abbreviated).year())
        }
    }

    private func bucketValueSummary(_ bucket: AnalyticsTimeBucket) -> String {
        switch selectedMetric {
        case .distance:
            return format.distance(meters: bucket.distanceMeters)
        case .duration:
            return DistanceFormat.clock(bucket.activeSeconds)
        case .frequency:
            return bucket.runCount == 1
                ? String(localized: "1 run")
                : String(localized: "\(bucket.runCount) runs")
        case .pace:
            guard let pace = bucket.weightedPaceSecondsPerKilometer else {
                return String(localized: "No run")
            }
            return "\(format.pace(secondsPerKilometer: pace)) \(format.unit.paceSymbol)"
        }
    }
}

// MARK: - Goal Completion Chart (Task 8 & Task 13)

struct GoalCompletionBreakdownChart: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let report: GoalAnalyticsReport

    private struct CategoryRow: Identifiable {
        let id: String
        let category: String
        let outcome: String
        let count: Int
    }

    private var rows: [CategoryRow] {
        [
            CategoryRow(
                id: "dist-achieved",
                category: String(localized: "Distance"),
                outcome: String(localized: "Reached"),
                count: report.distanceGoalAchievedCount
            ),
            CategoryRow(
                id: "dist-incomplete",
                category: String(localized: "Distance"),
                outcome: String(localized: "In progress / short"),
                count: max(0, report.distanceGoalSessionsCount - report.distanceGoalAchievedCount)
            ),
            CategoryRow(
                id: "dur-achieved",
                category: String(localized: "Duration"),
                outcome: String(localized: "Reached"),
                count: report.durationGoalAchievedCount
            ),
            CategoryRow(
                id: "dur-incomplete",
                category: String(localized: "Duration"),
                outcome: String(localized: "In progress / short"),
                count: max(0, report.durationGoalSessionsCount - report.durationGoalAchievedCount)
            )
        ]
    }

    var body: some View {
        if report.explicitGoalSessionsCount > 0 && !dynamicTypeSize.isAccessibilitySize {
            Chart(rows) { row in
                BarMark(
                    x: .value("Sessions", row.count),
                    y: .value("Goal Type", row.category)
                )
                .foregroundStyle(by: .value("Outcome", row.outcome))
            }
            .chartForegroundStyleScale([
                String(localized: "Reached"): SlorunTheme.success,
                String(localized: "In progress / short"): SlorunTheme.accent.opacity(0.45)
            ])
            .frame(height: 130)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Goal completion chart by goal type")
            .accessibilityValue(
                Text("Distance goals: \(report.distanceGoalAchievedCount) of \(report.distanceGoalSessionsCount) reached. Duration goals: \(report.durationGoalAchievedCount) of \(report.durationGoalSessionsCount) reached.")
            )
        }
    }
}

// MARK: - Repeated Workout Work-Segment Chart (Task 8 & Task 12)

struct RepeatedWorkoutProgressChart: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let group: RepeatedWorkoutGroup

    private var pacePoints: [(point: RepeatedWorkoutExecutionPoint, unitSeconds: Double)] {
        group.executions.compactMap { exec in
            guard let pace = exec.workWeightedPaceSecondsPerKilometer else { return nil }
            return (exec, pace * format.unit.meters / 1_000)
        }
    }

    var body: some View {
        if !dynamicTypeSize.isAccessibilitySize {
            if pacePoints.count >= 2 {
                let minS = max(60.0, (pacePoints.map(\.unitSeconds).min() ?? 240) - 20)
                let maxS = (pacePoints.map(\.unitSeconds).max() ?? 320) + 20
                VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                    Text("Completed Work-segment weighted pace (\(format.unit.paceSymbol) · lower = faster)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Chart(pacePoints, id: \.point.id) { item in
                        PointMark(
                            x: .value("Date", item.point.date),
                            y: .value("Work Pace", item.unitSeconds)
                        )
                        .symbolSize(70)
                        .foregroundStyle(SlorunTheme.accent)
                    }
                    .chartYScale(domain: minS...max(minS + 30, maxS))
                    .chartYAxis {
                        AxisMarks(position: .leading) { val in
                            AxisGridLine()
                            if let sec = val.as(Double.self) {
                                AxisValueLabel {
                                    Text(DistanceFormat.clock(sec.rounded()))
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    .frame(height: 150)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Repeated workout work-segment pace comparison")
                    .accessibilityValue(Text("\(pacePoints.count) executions compared. Lower pace duration indicates faster running."))
                }
            } else if group.executions.count >= 2 {
                VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                    Text("Completed segments across executions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Chart(group.executions) { exec in
                        BarMark(
                            x: .value("Date", exec.date, unit: .day),
                            y: .value("Completed Segments", exec.completedSegments)
                        )
                        .foregroundStyle(SlorunTheme.accent)
                    }
                    .chartYScale(domain: 0...max(1, group.stepCount))
                    .frame(height: 140)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Repeated workout segment completion chart")
                    .accessibilityValue(Text("\(group.executions.count) executions of \(group.displayName)."))
                }
            }
        }
    }
}
