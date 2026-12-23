import SwiftUI
import Charts

// MARK: - Concise Data Quality Badge & Disclosure Guide (Task 15)

struct AnalyticsQualityBadge: View {
    let quality: AnalyticsMeasurementQuality

    var body: some View {
        Label(quality.title, systemImage: quality.systemImage)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
    }

    private var color: Color {
        switch quality {
        case .exact, .derived: .secondary
        case .approximate, .incomplete: SlorunTheme.warning
        case .unavailable: .secondary
        }
    }
}

struct AnalyticsDataQualityView: View {
    var body: some View {
        List {
            Section("Measurement Classifications") {
                qualityRow(
                    .exact,
                    detail: "Directly captured by the running engine during active recording (accepted GPS distance, monotonic active duration, and completed 1,000 m split times)."
                )
                qualityRow(
                    .derived,
                    detail: "Calculated deterministically from exact recorded totals (distance-weighted average pace and average distance per run)."
                )
                qualityRow(
                    .approximate,
                    detail: "Uncorrected sensor estimates or boundary-interpolated GPS values (complete-coverage GPS altitude gain, rolling GPS track distance-effort windows, and multi-boundary workout segments)."
                )
                qualityRow(
                    .incomplete,
                    detail: "Aggregates where some saved runs in the period lacked a valid measurement (partial GPS elevation fixes or clock adjustments affecting wall-clock span)."
                )
                qualityRow(
                    .unavailable,
                    detail: "Omitted when historical records do not contain sufficient data. SloRun never substitutes unavailable measurements with fabricated zeros or extrapolated paces."
                )
            }

            Section("Scope & Integrity") {
                Text("All analytics are computed locally on this iPhone from your saved runs. Sample fixtures, future-dated timestamps, and unverified approximations are never counted toward personal bests or current totals.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Measurement Accuracy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func qualityRow(_ quality: AnalyticsMeasurementQuality, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
            Label(quality.title, systemImage: quality.systemImage)
                .font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, SlorunSpacing.extraSmall)
    }
}

// MARK: - Personal Records Detail View (Task 6)

struct PersonalRecordsDetailView: View {
    @Environment(\.distanceFormat) private var format
    let report: PersonalRecordReport

    private var timedEvaluations: [PersonalRecordEvaluation] {
        report.evaluations.filter { $0.kind.isTimeEffort }
    }

    private var magnitudeEvaluations: [PersonalRecordEvaluation] {
        report.evaluations.filter { !$0.kind.isTimeEffort }
    }

    var body: some View {
        List {
            Section {
                Text("Personal records are verified directly from recorded run totals, completed 1 km splits, or continuous unpaused GPS track data. Longer runs are never scaled by average pace to infer shorter-distance times.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section("Timed Distance Efforts") {
                ForEach(timedEvaluations) { evaluation in
                    recordEvaluationRow(evaluation)
                }
            }

            Section("Activity Totals") {
                ForEach(magnitudeEvaluations) { evaluation in
                    recordEvaluationRow(evaluation)
                }
            }
        }
        .navigationTitle("Personal Records")
    }

    @ViewBuilder
    private func recordEvaluationRow(_ evaluation: PersonalRecordEvaluation) -> some View {
        switch evaluation.availability {
        case .verified(let entry):
            NavigationLink {
                StoredRunDetailView(id: entry.runID)
            } label: {
                VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.kind.title)
                            .font(.headline)
                        Spacer()
                        Text(formattedValue(for: entry))
                            .font(.headline)
                            .monospacedDigit()
                    }

                    HStack(spacing: SlorunSpacing.small) {
                        Text(entry.basis.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(SlorunTheme.accent)
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        AnalyticsQualityBadge(quality: entry.quality)
                    }

                    if let pace = entry.derivedPaceSecondsPerKilometer {
                        Text("Pace: \(format.pace(secondsPerKilometer: pace)) \(format.unit.paceSymbol) · \(entry.achievedAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("Recorded \(entry.achievedAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Text(entry.explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, SlorunSpacing.extraSmall)
            }

        case .noQualifyingActivity(let reason):
            VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                HStack {
                    Text(evaluation.kind.title)
                        .font(.headline)
                    Spacer()
                    Text("—")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, SlorunSpacing.extraSmall)

        case .unsupportedResolution(let reason, let approximate):
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                HStack {
                    Text(evaluation.kind.title)
                        .font(.headline)
                    Spacer()
                    Text("Not verified")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let approximate {
                    NavigationLink {
                        StoredRunDetailView(id: approximate.runID)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(
                                "Approximate active-time effort: \(DistanceFormat.clock(approximate.activeDurationSeconds.rounded()))",
                                systemImage: "waveform.path.ecg"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SlorunTheme.warning)
                            .monospacedDigit()

                            Text("\(approximate.achievedAt.formatted(date: .abbreviated, time: .omitted)) · \(approximate.limitationExplanation)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.vertical, SlorunSpacing.extraSmall)
        }
    }

    private func formattedValue(for entry: PersonalRecordEntry) -> String {
        switch entry.kind {
        case .longestDistance:
            return format.distance(meters: entry.value)
        case .highestElevationGain:
            return "\(entry.value.formatted(.number.precision(.fractionLength(0)))) m"
        case .longestDuration, .fastest1K, .fastest1Mile, .best5K, .best10K, .bestHalfMarathon, .bestMarathon:
            return DistanceFormat.clock(entry.value.rounded())
        }
    }
}

// MARK: - Goal Analytics Detail View (Task 13)

struct GoalAnalyticsDetailView: View {
    @Environment(\.distanceFormat) private var format
    let periodReport: GoalAnalyticsReport
    let allTimeReport: GoalAnalyticsReport
    let periodTitle: String

    @State private var scopeAllTime = false

    private var activeReport: GoalAnalyticsReport {
        scopeAllTime ? allTimeReport : periodReport
    }

    var body: some View {
        List {
            Section {
                Picker("Scope", selection: $scopeAllTime) {
                    Text(periodTitle).tag(false)
                    Text("All Time").tag(true)
                }
                .pickerStyle(.segmented)
            }

            Section("Goal Completion Summary") {
                if let rate = activeReport.completionRate {
                    LabeledContent(
                        "Goal achievement rate",
                        value: "\((rate * 100).formatted(.number.precision(.fractionLength(0))))%"
                    )
                    .font(.headline)
                    .monospacedDigit()
                } else {
                    LabeledContent("Goal achievement rate", value: "—")
                }

                LabeledContent("Explicit goal sessions", value: activeReport.explicitGoalSessionsCount.formatted())
                LabeledContent("Goals reached", value: activeReport.achievedCount.formatted())
                LabeledContent("Goals below target", value: activeReport.incompleteCount.formatted())

                if activeReport.unavailableGoalCount > 0 {
                    LabeledContent("Unavailable goal records", value: activeReport.unavailableGoalCount.formatted())
                }

                Text("Completion percentages divide reached goals by explicit distance and duration goal sessions (\(activeReport.explicitGoalSessionsCount)). Open Free Runs (\(activeReport.openFreeRunCount)) and legacy runs without recorded goals (\(activeReport.legacyNoGoalCount)) are excluded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if activeReport.explicitGoalSessionsCount > 0 {
                Section("By Goal Type") {
                    GoalCompletionBreakdownChart(report: activeReport)

                    LabeledContent(
                        "Distance goals",
                        value: "\(activeReport.distanceGoalAchievedCount) of \(activeReport.distanceGoalSessionsCount) reached · \(format.distance(meters: activeReport.distanceGoalTotalMeters))"
                    )
                    .monospacedDigit()

                    LabeledContent(
                        "Duration goals",
                        value: "\(activeReport.durationGoalAchievedCount) of \(activeReport.durationGoalSessionsCount) reached · \(DistanceFormat.clock(activeReport.durationGoalTotalActiveSeconds))"
                    )
                    .monospacedDigit()
                }
            }

            Section("Goal Session History") {
                if activeReport.history.isEmpty {
                    Text("No explicit goal sessions recorded in this range.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activeReport.history) { item in
                        NavigationLink {
                            StoredRunDetailView(id: item.runID)
                        } label: {
                            VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                                HStack {
                                    Text(item.goal.map { format.goalTitle($0) } ?? String(localized: "Goal unavailable"))
                                        .font(.headline)
                                    Spacer()
                                    Text(outcomeLabel(item.outcome))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(outcomeColor(item.outcome))
                                }
                                Text("\(item.date.formatted(date: .abbreviated, time: .omitted)) · \(format.distance(meters: item.distanceMeters)) · \(DistanceFormat.clock(item.activeSeconds))")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let fraction = item.progressFraction {
                                    Text("\((fraction * 100).formatted(.number.precision(.fractionLength(0))))% of target recorded")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            .padding(.vertical, SlorunSpacing.extraSmall)
                        }
                    }
                }
            }
        }
        .navigationTitle("Goal Analytics")
    }

    private func outcomeLabel(_ outcome: GoalSessionOutcome) -> String {
        switch outcome {
        case .achieved: String(localized: "Reached")
        case .incomplete: String(localized: "Below target")
        case .unavailable: String(localized: "Unavailable")
        }
    }

    private func outcomeColor(_ outcome: GoalSessionOutcome) -> Color {
        switch outcome {
        case .achieved: SlorunTheme.success
        case .incomplete: .secondary
        case .unavailable: SlorunTheme.warning
        }
    }
}

// MARK: - Structured Workout Analytics View (Task 12)

struct StructuredWorkoutAnalyticsView: View {
    @Environment(\.distanceFormat) private var format
    let periodReport: StructuredWorkoutAnalyticsReport
    let allTimeReport: StructuredWorkoutAnalyticsReport
    let periodTitle: String

    @State private var scopeAllTime = false

    private var report: StructuredWorkoutAnalyticsReport {
        scopeAllTime ? allTimeReport : periodReport
    }

    var body: some View {
        List {
            Section {
                Picker("Scope", selection: $scopeAllTime) {
                    Text(periodTitle).tag(false)
                    Text("All Time").tag(true)
                }
                .pickerStyle(.segmented)
            }

            Section("Workout Execution Summary") {
                LabeledContent("Structured sessions", value: report.totalStructuredRuns.formatted())
                LabeledContent("Completed (all segments)", value: report.completedWorkoutsCount.formatted())
                LabeledContent("Completed with skipped segments", value: report.completedWithSkipsCount.formatted())
                LabeledContent("Partially completed", value: report.partialWorkoutsCount.formatted())
                if report.unreadablePayloadCount > 0 {
                    LabeledContent("Unavailable workout details", value: report.unreadablePayloadCount.formatted())
                }
                Text("Skipped segments are never counted as completed segments or full workout completions. Workout segments are analyzed from immutable session snapshots and never mixed with 1 km splits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if report.totalSegmentsCount > 0 {
                Section("Segments & Repetitions") {
                    LabeledContent("Completed segments", value: "\(report.completedSegmentsCount) of \(report.totalSegmentsCount)")
                    if report.skippedSegmentsCount > 0 {
                        LabeledContent("Skipped segments", value: report.skippedSegmentsCount.formatted())
                    }
                    if report.partialSegmentsCount > 0 {
                        LabeledContent("Partial segments", value: report.partialSegmentsCount.formatted())
                    }
                    if report.notStartedSegmentsCount > 0 {
                        LabeledContent("Not started segments", value: report.notStartedSegmentsCount.formatted())
                    }
                    if report.plannedRepetitionsCount > 0 {
                        LabeledContent(
                            "Full repetitions completed",
                            value: "\(report.completedRepetitionsCount) of \(report.plannedRepetitionsCount)"
                        )
                    }
                    if report.approximateSegmentsCount > 0 {
                        Label(
                            "\(report.approximateSegmentsCount) \(report.approximateSegmentsCount == 1 ? "segment has" : "segments have") approximate measurements due to GPS gaps or multi-boundary transitions.",
                            systemImage: "waveform.path.ecg"
                        )
                        .font(.caption)
                        .foregroundStyle(SlorunTheme.warning)
                    }
                }
            }

            if report.targetPaceSummary.segmentsWithTargetPace > 0 {
                Section("Target Pace Evaluation") {
                    let tp = report.targetPaceSummary
                    LabeledContent("Segments with target pace", value: tp.segmentsWithTargetPace.formatted())
                    LabeledContent("In target range (exact)", value: tp.inRangeCount.formatted())
                    LabeledContent("Faster than target", value: tp.fasterThanTargetCount.formatted())
                    LabeledContent("Slower than target", value: tp.slowerThanTargetCount.formatted())
                    if tp.unmeasuredOrApproximateCount > 0 {
                        LabeledContent("Skipped, partial, or approximate", value: tp.unmeasuredOrApproximateCount.formatted())
                    }
                }
            }

            if !report.roleSummaries.isEmpty {
                Section("Performance by Segment Role") {
                    ForEach(report.roleSummaries) { roleItem in
                        VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
                            HStack {
                                Label(roleItem.role.title, systemImage: roleItem.role.systemImage)
                                    .font(.headline)
                                Spacer()
                                Text("\(roleItem.completedSegments)/\(roleItem.totalSegments) completed")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text("Active: \(DistanceFormat.clock(roleItem.measuredActiveSeconds)) · Distance: \(format.distance(meters: roleItem.measuredDistanceMeters)) · Weighted pace: \(roleItem.weightedPaceSecondsPerKilometer.map { "\(format.pace(secondsPerKilometer: $0)) \(format.unit.paceSymbol)" } ?? "—")")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            if roleItem.skippedSegments > 0 || roleItem.approximateSegments > 0 {
                                Text("\(roleItem.skippedSegments) skipped · \(roleItem.approximateSegments) approximate")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, SlorunSpacing.extraSmall)
                    }
                }
            }

            if !report.repeatedGroups.isEmpty {
                Section("Repeated Comparable Workouts") {
                    ForEach(report.repeatedGroups) { group in
                        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                            Text(group.displayName)
                                .font(.headline)
                            Text("\(group.executions.count) executions · \(group.stepCount) segments · \(group.category.title)")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            RepeatedWorkoutProgressChart(group: group)

                            ForEach(group.executions) { exec in
                                NavigationLink {
                                    StoredRunDetailView(id: exec.runID)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(exec.date, format: .dateTime.month(.abbreviated).day().year())
                                                .font(.subheadline.weight(.medium))
                                            Text("\(exec.completedSegments)/\(exec.totalSegments) completed" + (exec.skippedSegments > 0 ? " · \(exec.skippedSegments) skipped" : ""))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if let pace = exec.workWeightedPaceSecondsPerKilometer {
                                            Text("Work \(format.pace(secondsPerKilometer: pace)) \(format.unit.paceSymbol)")
                                                .font(.caption.weight(.semibold))
                                                .monospacedDigit()
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.vertical, SlorunSpacing.extraSmall)
                    }
                }
            }
        }
        .navigationTitle("Workout Analytics")
    }
}
