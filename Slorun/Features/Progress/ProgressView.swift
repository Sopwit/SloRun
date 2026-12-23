import SwiftUI
import Charts

struct ProgressView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.calendar) private var environmentCalendar
    @Environment(RunPreferences.self) private var preferences: RunPreferences?
    @Environment(RunStore.self) private var store
    @Environment(AnalyticsCoordinator.self) private var injectedCoordinator: AnalyticsCoordinator?

    @State private var fallbackCoordinator = AnalyticsCoordinator()
    @State private var rangeKind: AnalyticsTimeRangeKind = .week
    @State private var customStartDate: Date = Calendar.current.date(byAdding: .day, value: -29, to: .now) ?? .now
    @State private var customEndDate: Date = .now
    @State private var selectedMetric: AnalyticsTrendMetric = .distance
    @State private var granularityOverride: AnalyticsBucketGranularity? = nil
    @State private var now: Date = .now

    private var coordinator: AnalyticsCoordinator {
        injectedCoordinator ?? fallbackCoordinator
    }

    private var activeRange: AnalyticsTimeRange {
        switch rangeKind {
        case .week: .week
        case .month: .month
        case .year: .year
        case .allTime: .allTime
        case .custom: .custom(start: customStartDate, end: customEndDate)
        }
    }

    private var refreshKey: String {
        let customToken: String
        if rangeKind == .custom {
            let s = Int(environmentCalendar.startOfDay(for: customStartDate).timeIntervalSinceReferenceDate)
            let e = Int(environmentCalendar.startOfDay(for: customEndDate).timeIntervalSinceReferenceDate)
            customToken = "\(s)-\(e)"
        } else {
            customToken = rangeKind.rawValue
        }
        return "\(store.dataRevision)|\(customToken)|\(granularityOverride?.rawValue ?? "auto")|\(environmentCalendar.timeZone.identifier)|\(environmentCalendar.firstWeekday)"
    }

    private var snapshot: AnalyticsDashboardSnapshot {
        if let current = coordinator.currentSnapshot,
           current.revision == store.dataRevision,
           current.interval.range == activeRange,
           (granularityOverride == nil || current.granularity == granularityOverride) {
            return current
        }
        let summaries = RunStatistics.summaries(from: store.history, plans: store.training.plans)
        return AnalyticsCoordinator.buildSnapshot(
            revision: store.dataRevision,
            allSummaries: summaries,
            details: [:],
            plans: store.training.plans,
            validRunIDs: store.training.validRunIDs,
            range: activeRange,
            granularityOverride: granularityOverride,
            now: now,
            calendar: environmentCalendar,
            isLoadingDetails: false
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                SlorunSectionHeading("Running performance")
                RunStoreNotice()

                if store.historyError == nil {
                    PersonalWeeklyGoalsCard(report: PersonalGoalEvaluator.evaluateCurrentWeek(
                        goals: preferences?.personalGoals ?? PersonalRunningGoals(), summaries: snapshot.allSummaries, now: now, calendar: environmentCalendar
                    ))
                    timeRangeControl

                    heroSummarySection

                    if snapshot.coreMetrics.runCount == 0 {
                        ContentUnavailableView(
                            "No runs in this period",
                            systemImage: "chart.bar",
                            description: Text("Completed saved runs will build your analytics here. Sample workouts and future dates are excluded.")
                        )
                    } else {
                        AnalyticsTrendsSection(
                            interval: snapshot.interval,
                            buckets: snapshot.buckets,
                            granularity: snapshot.granularity,
                            periodMetrics: snapshot.coreMetrics,
                            selectedMetric: $selectedMetric,
                            granularityOverride: $granularityOverride
                        )
                    }

                    ActivityCalendarSection(summaries: snapshot.allSummaries, now: now)

                    personalRecordsSection

                    goalsAndWorkoutsSection

                    trainingAdherenceSection

                    navigationFooterSection
                }
            }
            .slorunReadingColumn()
        }
        .background(SlorunTheme.background)
        .navigationTitle("Progress")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AnalyticsDataQualityView()
                } label: {
                    Label("Measurement Accuracy", systemImage: "info.circle")
                }
            }
        }
        .task(id: refreshKey) {
            now = .now
            coordinator.refresh(
                store: store,
                range: activeRange,
                granularityOverride: granularityOverride,
                now: now,
                calendar: environmentCalendar
            )
        }
        .onChange(of: rangeKind) { _, _ in
            granularityOverride = nil
        }
        .onDisappear {
            coordinator.cancelPendingWork()
        }
    }

    // MARK: - Time Range Picker

    private var timeRangeControl: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.small) {
            if dynamicTypeSize.isAccessibilitySize || dynamicTypeSize >= .xxLarge {
                rangePicker.pickerStyle(.menu)
            } else {
                rangePicker.pickerStyle(.segmented)
            }

            if rangeKind == .custom {
                SlorunCard {
                    DatePicker("From", selection: $customStartDate, displayedComponents: .date)
                    DatePicker("To", selection: $customEndDate, displayedComponents: .date)
                }
            }

            HStack(spacing: SlorunSpacing.small) {
                Text(formattedIntervalHeader(snapshot.interval))
                    .font(.subheadline.weight(.semibold))
                if snapshot.interval.isPartialPeriod && rangeKind != .allTime {
                    Text("· In progress")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            if let note = snapshot.interval.rangeNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if snapshot.interval.excludedFutureRunCount > 0 {
                Text("\(snapshot.interval.excludedFutureRunCount) future-dated entries excluded from current totals.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var rangePicker: some View {
        Picker("Time Range", selection: $rangeKind) {
            ForEach(AnalyticsTimeRangeKind.allCases) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .frame(minHeight: SlorunLayout.minimumTarget)
    }

    private func formattedIntervalHeader(_ interval: AnalyticsResolvedInterval) -> String {
        if rangeKind == .allTime && snapshot.allSummaries.isEmpty {
            return String(localized: "All saved runs")
        }
        let s = interval.start.formatted(date: .abbreviated, time: .omitted)
        let e = interval.displayEnd.formatted(date: .abbreviated, time: .omitted)
        return s == e ? s : "\(s) – \(e)"
    }

    // MARK: - Hero Summary & Core Performance Metrics (Tasks 5 & 7)

    private var heroSummarySection: some View {
        let metrics = snapshot.coreMetrics

        return VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
            SlorunCard {
                Text("Total distance")
                    .font(SlorunTypography.supporting)
                    .foregroundStyle(.secondary)

                Text(format.distance(meters: metrics.totalDistanceMeters))
                    .font(SlorunTypography.hero)
                    .monospacedDigit()

                periodComparisonBanner

                Divider()

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                        coreMetricItems(metrics)
                    }
                } else {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                        alignment: .leading,
                        spacing: SlorunSpacing.medium
                    ) {
                        coreMetricItems(metrics)
                    }
                }

                if let elevDisclosure = metrics.elevationGainMeters.disclosure, metrics.runCount > 0 {
                    Text(elevDisclosure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func coreMetricItems(_ metrics: AnalyticsCoreMetrics) -> some View {
        metricCell(
            title: "Saved runs",
            value: "\(metrics.runCount)",
            subtitle: metrics.runCount > 0 ? String(localized: "\(metrics.activeDayCount) active days") : nil
        )

        metricCell(
            title: "Active time",
            value: DistanceFormat.clock(metrics.totalActiveSeconds),
            subtitle: elapsedTimeSubtitle(metrics)
        )

        metricCell(
            title: "Weighted avg pace",
            value: metrics.weightedAveragePaceSecondsPerKilometer.value.map {
                "\(format.pace(secondsPerKilometer: $0)) \(format.unit.paceSymbol)"
            } ?? "—",
            subtitle: metrics.weightedAveragePaceSecondsPerKilometer.isAvailable
                ? String(localized: "Total time ÷ distance")
                : nil
        )

        metricCell(
            title: "Avg / Longest run",
            value: averageAndLongestText(metrics),
            subtitle: elevationSummarySubtitle(metrics)
        )
    }

    private func metricCell(title: LocalizedStringKey, value: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .monospacedDigit()
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var periodComparisonBanner: some View {
        switch snapshot.comparison {
        case .available(let delta):
            let diffMeters = delta.distanceDeltaMeters
            let symbol = abs(diffMeters) < 1 ? "equal" : (diffMeters > 0 ? "arrow.up.right" : "arrow.down.right")
            VStack(alignment: .leading, spacing: 2) {
                Label(
                    "\(format.number(meters: diffMeters, signed: true)) \(format.unit.symbol) \(delta.windowDescription)",
                    systemImage: symbol
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()

                if delta.hasLengthDifferenceWarning {
                    Text("Period calendar lengths differ (\(delta.currentDayCount)d vs \(delta.priorDayCount)d).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        case .unavailable(let reason), .notApplicable(let reason):
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func elapsedTimeSubtitle(_ metrics: AnalyticsCoreMetrics) -> String? {
        guard metrics.runCount > 0, let elapsed = metrics.totalElapsedSeconds.value else { return nil }
        let prefix = metrics.totalElapsedSeconds.quality == .incomplete
            ? String(localized: "Partial clock span")
            : String(localized: "Clock span")
        return "\(prefix): \(DistanceFormat.clock(elapsed))"
    }

    private func averageAndLongestText(_ metrics: AnalyticsCoreMetrics) -> String {
        guard let avg = metrics.averageDistanceMetersPerRun.value,
              let longest = metrics.longestRunMeters.value else {
            return "—"
        }
        return "\(format.number(meters: avg)) / \(format.distance(meters: longest))"
    }

    private func elevationSummarySubtitle(_ metrics: AnalyticsCoreMetrics) -> String? {
        guard metrics.runCount > 0 else { return nil }
        if let gain = metrics.elevationGainMeters.value {
            let qualityTag = metrics.elevationGainMeters.quality == .incomplete
                ? String(localized: "partial")
                : String(localized: "GPS est.")
            return String(localized: "Elev: \(gain.formatted(.number.precision(.fractionLength(0)))) m (\(qualityTag))")
        }
        return String(localized: "Elev: unavailable")
    }

    // MARK: - Personal Records Concise Summary (Task 6 & Task 7)

    private var personalRecordsSection: some View {
        let verified = snapshot.personalRecords.verifiedRecords
        let highlightedKinds: [PersonalRecordKind] = [.fastest1K, .fastest1Mile, .best5K, .best10K, .longestDistance]
        let highlighted = highlightedKinds.compactMap { kind in
            verified.first { $0.kind == kind }
        }

        return SlorunSection("Personal Records") {
            VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                if highlighted.isEmpty && verified.isEmpty {
                    Text("Complete runs to establish verified personal records. Approximations and extrapolated paces are never counted as personal bests.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array((highlighted.isEmpty ? verified : highlighted).prefix(4))) { entry in
                        NavigationLink {
                            StoredRunDetailView(id: entry.runID)
                        } label: {
                            SlorunCard {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.kind.title)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text("\(entry.basis.title) · \(entry.achievedAt.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(formatRecordValue(entry))
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }

                NavigationLink {
                    PersonalRecordsDetailView(report: snapshot.personalRecords)
                } label: {
                    HStack {
                        Text("All Personal Records (\(verified.count) verified)")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))
            }
        }
    }

    private func formatRecordValue(_ entry: PersonalRecordEntry) -> String {
        switch entry.kind {
        case .longestDistance:
            return format.distance(meters: entry.value)
        case .highestElevationGain:
            return "\(entry.value.formatted(.number.precision(.fractionLength(0)))) m"
        default:
            return DistanceFormat.clock(entry.value.rounded())
        }
    }

    // MARK: - Goals & Structured Workouts Concise Overview (Tasks 12 & 13)

    private var goalsAndWorkoutsSection: some View {
        let goals = snapshot.periodGoals
        let workouts = snapshot.periodStructuredWorkouts

        return SlorunSection("Goals & Structured Workouts") {
            VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                NavigationLink {
                    GoalAnalyticsDetailView(
                        periodReport: snapshot.periodGoals,
                        allTimeReport: snapshot.allTimeGoals,
                        periodTitle: rangeKind.title
                    )
                } label: {
                    SlorunCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Goal Achievement")
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                if goals.explicitGoalSessionsCount > 0 {
                                    let pct = ((goals.completionRate ?? 0) * 100).formatted(.number.precision(.fractionLength(0)))
                                    Text("\(goals.achievedCount) of \(goals.explicitGoalSessionsCount) explicit goal sessions reached (\(pct)%)")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                } else {
                                    Text("No explicit distance or duration goal runs in this period.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                NavigationLink {
                    StructuredWorkoutAnalyticsView(
                        periodReport: snapshot.periodStructuredWorkouts,
                        allTimeReport: snapshot.allTimeStructuredWorkouts,
                        periodTitle: rangeKind.title
                    )
                } label: {
                    SlorunCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Structured Workouts")
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                if workouts.totalStructuredRuns > 0 {
                                    Text("\(workouts.completedWorkoutsCount) completed · \(workouts.completedSegmentsCount)/\(workouts.totalSegmentsCount) segments")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    if workouts.skippedSegmentsCount > 0 || workouts.partialWorkoutsCount > 0 {
                                        Text("\(workouts.skippedSegmentsCount) skipped segments · \(workouts.partialWorkoutsCount) partial workouts")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } else {
                                    Text("No structured workouts recorded in this period.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Enhanced Training Adherence Section (Task 14)

    @ViewBuilder
    private var trainingAdherenceSection: some View {
        let adherence = snapshot.adherence
        let hasPlans = adherence.activePlanReport != nil || !adherence.otherPlanReports.isEmpty

        if hasPlans || store.training.error != nil {
            SlorunSection("Training Adherence") {
                if let error = store.training.error {
                    SlorunFeedback(title: "Plans unavailable", message: error, kind: .error)
                }
                if let active = adherence.activePlanReport {
                    adherencePlanCard(active)
                }
                ForEach(adherence.otherPlanReports) { report in
                    adherencePlanCard(report)
                }
            }
        }
    }

    private func adherencePlanCard(_ report: PlanAdherenceReport) -> some View {
        NavigationLink {
            TrainingPlanDetailView(id: report.planID)
        } label: {
            SlorunCard {
                HStack {
                    Text(report.planTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(report.isEnded ? String(localized: "Ended") : report.lifecycle.rawValue.capitalized)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text("Week \(report.currentWeek) of \(report.totalWeeks) · \(report.completedWorkouts) of \(report.totalScheduledWorkouts) scheduled workouts linked")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .monospacedDigit()

                SwiftUI.ProgressView(
                    value: Double(report.completedWorkouts),
                    total: Double(max(1, report.totalScheduledWorkouts))
                )
                .accessibilityLabel("\(report.planTitle) adherence")
                .accessibilityValue("\(report.completedWorkouts) of \(report.totalScheduledWorkouts) workouts linked")

                Text("Upcoming: \(report.upcomingWorkouts) · Skipped: \(report.skippedWorkouts) · Past unlinked: \(report.pastUncompletedWorkouts)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                if report.fullyCompletedStructuredCount > 0 || report.linkedWithSkipsOrPartialStructuredCount > 0 {
                    Text("Structured execution: \(report.fullyCompletedStructuredCount) fully completed · \(report.linkedWithSkipsOrPartialStructuredCount) partial or with skips")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let currentWeekItem = report.weeklyBreakdown.first(where: { $0.weekNumber == report.currentWeek }) {
                    Text("Current training week: \(currentWeekItem.completedCount) of \(currentWeekItem.scheduledCount) linked (rest days excluded)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Navigation Footer (Comparison & History)

    private var navigationFooterSection: some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
            if snapshot.allSummaries.count >= 2 {
                NavigationLink {
                    RunComparisonView()
                } label: {
                    Label("Compare Two Runs", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))
            }

            NavigationLink {
                RunHistoryView()
            } label: {
                Label("Run History & Filters", systemImage: "list.bullet")
            }
            .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))
        }
    }
}

#Preview { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
