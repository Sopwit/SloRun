import SwiftUI
import Charts

/// Side-by-side factual comparison of two saved runs (Task 11).
/// Never modifies historical records and never claims physiological fitness improvements.
struct RunComparisonView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(RunStore.self) private var store
    @Environment(AnalyticsCoordinator.self) private var injectedCoordinator: AnalyticsCoordinator?

    var initialBaselineID: UUID? = nil
    var initialComparisonID: UUID? = nil

    @State private var fallbackCoordinator = AnalyticsCoordinator()
    @State private var baselineID: UUID? = nil
    @State private var comparisonID: UUID? = nil
    @State private var loadedDetails: [UUID: AnalyticsRunDetail] = [:]
    @State private var isLoadingDetails = false
    @State private var didInitializeSelection = false

    private var coordinator: AnalyticsCoordinator {
        injectedCoordinator ?? fallbackCoordinator
    }

    private var summaries: [AnalyticsRunSummary] {
        RunStatistics.summaries(from: store.history, plans: store.training.plans)
    }

    private var baselineSummary: AnalyticsRunSummary? {
        guard let baselineID else { return nil }
        return summaries.first { $0.id == baselineID }
    }

    private var comparisonSummary: AnalyticsRunSummary? {
        guard let comparisonID else { return nil }
        return summaries.first { $0.id == comparisonID }
    }

    private var selectionTaskKey: String {
        "\(store.dataRevision)|\(baselineID?.uuidString ?? "nil")|\(comparisonID?.uuidString ?? "nil")"
    }

    var body: some View {
        Group {
            if summaries.count < 2 {
                ContentUnavailableView(
                    "Need at least two saved runs",
                    systemImage: "arrow.left.arrow.right",
                    description: Text("Save two or more runs to compare distance, pace, splits, and structured workout execution.")
                )
            } else {
                comparisonScrollContent
            }
        }
        .background(SlorunTheme.background)
        .navigationTitle("Compare Runs")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            initializeSelectionIfNeeded()
        }
        .onChange(of: store.dataRevision) { _, _ in
            validateSelectionAgainstCurrentSummaries()
        }
        .task(id: selectionTaskKey) {
            let ids = [baselineID, comparisonID].compactMap { $0 }
            guard ids.count == 2 else { return }
            isLoadingDetails = true
            let validIDs = Set(summaries.map(\.id))
            let details = await coordinator.loadComparisonDetails(
                for: ids,
                container: store.modelContainer,
                validRunIDs: validIDs
            )
            if !Task.isCancelled {
                loadedDetails = details
                isLoadingDetails = false
            }
        }
    }

    private var comparisonScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                selectorCard

                if let base = baselineSummary, let comp = comparisonSummary {
                    if base.id == comp.id {
                        SlorunFeedback(
                            title: "Select two different runs",
                            message: "Choose two distinct saved runs above to view differences.",
                            kind: .information
                        )
                    } else {
                        let report = RunStatistics.compareRuns(
                            baselineSummary: base,
                            baselineDetail: loadedDetails[base.id],
                            comparisonSummary: comp,
                            comparisonDetail: loadedDetails[comp.id]
                        )
                        comparabilityBanner(report)
                        coreComparisonSection(report)
                        goalAndElevationSection(report)
                        splitsComparisonSection(report)
                        structuredSegmentsSection(report)
                        sourceRunLinksSection(base: base, comp: comp)
                    }
                }
            }
            .slorunReadingColumn()
        }
    }

    // MARK: - Run Selectors

    private var selectorCard: some View {
        SlorunCard {
            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                Text("Baseline Run (A)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Baseline Run", selection: $baselineID) {
                    ForEach(summaries) { run in
                        Text(pickerTitle(for: run)).tag(Optional(run.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }

            HStack {
                Divider()
                Button {
                    let temp = baselineID
                    baselineID = comparisonID
                    comparisonID = temp
                } label: {
                    Label("Swap A & B", systemImage: "arrow.up.arrow.down")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
            }

            VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                Text("Comparison Run (B)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Comparison Run", selection: $comparisonID) {
                    ForEach(summaries) { run in
                        Text(pickerTitle(for: run)).tag(Optional(run.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        }
    }

    private func pickerTitle(for run: AnalyticsRunSummary) -> String {
        let dateText = run.startedAt.formatted(date: .abbreviated, time: .omitted)
        return "\(dateText) · \(run.primaryDisplayTitle) (\(format.distance(meters: run.distanceMeters)))"
    }

    // MARK: - Comparability & Disclaimer

    private func comparabilityBanner(_ report: RunComparisonReport) -> some View {
        let kind: SlorunFeedbackKind = switch report.comparability {
        case .directlyComparable: .success
        case .partiallyComparable: .information
        case .notDirectlyComparable: .warning
        }
        let reasons = report.comparability.reasons
        let message = reasons.isEmpty
            ? report.neutralFitnessDisclaimer
            : (reasons.joined(separator: " ") + " " + report.neutralFitnessDisclaimer)

        return SlorunCard {
            SlorunFeedback(
                title: LocalizedStringKey(report.comparability.title),
                message: message,
                kind: kind
            )
        }
    }

    // MARK: - Core Totals Comparison

    private func coreComparisonSection(_ report: RunComparisonReport) -> some View {
        let base = report.baselineSummary
        let comp = report.comparisonSummary

        return SlorunSection("Core Metrics (B vs A)") {
            SlorunCard {
                comparisonMetricRow(
                    title: "Distance",
                    valueA: format.distance(meters: base.distanceMeters),
                    valueB: format.distance(meters: comp.distanceMeters),
                    deltaText: "\(format.number(meters: report.distanceDeltaMeters, signed: true)) \(format.unit.symbol)"
                )

                Divider()

                comparisonMetricRow(
                    title: "Active Duration",
                    valueA: DistanceFormat.clock(base.activeSeconds),
                    valueB: DistanceFormat.clock(comp.activeSeconds),
                    deltaText: signedDurationDelta(report.activeDurationDeltaSeconds)
                )

                Divider()

                comparisonMetricRow(
                    title: "Average Pace",
                    valueA: base.averagePaceSecondsPerKilometer.map { "\(format.pace(secondsPerKilometer: $0)) \(format.unit.paceSymbol)" } ?? "—",
                    valueB: comp.averagePaceSecondsPerKilometer.map { "\(format.pace(secondsPerKilometer: $0)) \(format.unit.paceSymbol)" } ?? "—",
                    deltaText: formattedPaceDelta(report.averagePaceDeltaSecondsPerKilometer)
                )
            }
        }
    }

    private func comparisonMetricRow(
        title: LocalizedStringKey,
        valueA: String,
        valueB: String,
        deltaText: String
    ) -> some View {
        VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(deltaText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SlorunTheme.accent)
                    .monospacedDigit()
            }
            HStack {
                Text("A: \(valueA)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text("B: \(valueB)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Goal & Elevation Comparison

    private func goalAndElevationSection(_ report: RunComparisonReport) -> some View {
        let base = report.baselineSummary
        let comp = report.comparisonSummary

        return SlorunSection("Goals & Elevation") {
            SlorunCard {
                Text("Run Goals")
                    .font(.subheadline.weight(.semibold))
                Text("Run A: \(goalDescription(for: base))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Run B: \(goalDescription(for: comp))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider()

                Text("GPS Elevation Gain")
                    .font(.subheadline.weight(.semibold))
                switch report.elevationComparison {
                case .comparable(let baseM, let compM, let deltaM):
                    let sign = deltaM >= 0 ? "+" : ""
                    Text("A: \(baseM.formatted(.number.precision(.fractionLength(0)))) m · B: \(compM.formatted(.number.precision(.fractionLength(0)))) m (\(sign)\(deltaM.formatted(.number.precision(.fractionLength(0)))) m)")
                        .font(.caption)
                        .monospacedDigit()
                    Text("Both runs have complete GPS altitude coverage (uncorrected GPS estimates).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                case .notComparable(let reason):
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 1 km Split Comparison

    @ViewBuilder
    private func splitsComparisonSection(_ report: RunComparisonReport) -> some View {
        SlorunSection("Recorded 1 km Splits") {
            if isLoadingDetails && report.splitComparisons.isEmpty {
                SwiftUI.ProgressView("Loading recorded splits…")
            } else {
                let pairedSplits = report.splitComparisons.filter {
                    $0.baselinePaceSecondsPerKilometer != nil && $0.comparisonPaceSecondsPerKilometer != nil
                }

                if pairedSplits.count >= 2 && !dynamicTypeSize.isAccessibilitySize {
                    splitComparisonChart(pairedSplits)
                }

                if let note = report.splitComparisonNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !report.splitComparisons.isEmpty {
                    SlorunCard {
                        ForEach(report.splitComparisons) { item in
                            HStack {
                                Text("Split \(item.splitNumber)")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("A: \(item.baselineDurationSeconds.map { DistanceFormat.clock($0.rounded()) } ?? "—")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                Text("B: \(item.comparisonDurationSeconds.map { DistanceFormat.clock($0.rounded()) } ?? "—")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let delta = item.durationDeltaSeconds {
                                    Text(signedDurationDelta(delta))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(SlorunTheme.accent)
                                        .monospacedDigit()
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }

    private func splitComparisonChart(_ items: [SplitComparisonItem]) -> some View {
        struct PlotPoint: Identifiable {
            let id: String
            let split: Int
            let runLabel: String
            let unitPaceSeconds: Double
        }
        var points: [PlotPoint] = []
        for item in items {
            if let b = item.baselinePaceSecondsPerKilometer {
                points.append(PlotPoint(
                    id: "A-\(item.splitNumber)",
                    split: item.splitNumber,
                    runLabel: String(localized: "Run A"),
                    unitPaceSeconds: b * format.unit.meters / 1_000
                ))
            }
            if let c = item.comparisonPaceSecondsPerKilometer {
                points.append(PlotPoint(
                    id: "B-\(item.splitNumber)",
                    split: item.splitNumber,
                    runLabel: String(localized: "Run B"),
                    unitPaceSeconds: c * format.unit.meters / 1_000
                ))
            }
        }
        let minS = max(60.0, (points.map(\.unitPaceSeconds).min() ?? 240) - 20)
        let maxS = (points.map(\.unitPaceSeconds).max() ?? 340) + 20

        return VStack(alignment: .leading, spacing: SlorunSpacing.extraSmall) {
            Text("Split pace (\(format.unit.paceSymbol) · lower = faster)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Chart(points) { pt in
                PointMark(
                    x: .value("Split", pt.split),
                    y: .value("Pace", pt.unitPaceSeconds)
                )
                .foregroundStyle(by: .value("Run", pt.runLabel))
                .symbol(by: .value("Run", pt.runLabel))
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
            .frame(height: 170)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Split pace comparison chart for Run A and Run B")
            .accessibilityValue(Text("Comparing \(items.count) common kilometer splits. Exact split times are listed below."))
        }
    }

    // MARK: - Structured Workout Segment Comparison

    @ViewBuilder
    private func structuredSegmentsSection(_ report: RunComparisonReport) -> some View {
        if !report.segmentComparisons.isEmpty || report.workoutComparisonNote != nil {
            SlorunSection("Structured Workout Segments") {
                if let note = report.workoutComparisonNote {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ForEach(report.segmentComparisons) { seg in
                    SlorunCard {
                        HStack {
                            Label("Step \(seg.stepIndex + 1): \(seg.title)", systemImage: seg.role.systemImage)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(format.workoutTargetDescription(seg.target))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        HStack {
                            Text("A: \(seg.baselineOutcome.title) · \(seg.baselinePaceSecondsPerKilometer.map { "\(format.pace(secondsPerKilometer: $0)) \(format.unit.paceSymbol)" } ?? (seg.baselineActiveSeconds.map(DistanceFormat.clock) ?? "—"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Text("B: \(seg.comparisonOutcome.title) · \(seg.comparisonPaceSecondsPerKilometer.map { "\(format.pace(secondsPerKilometer: $0)) \(format.unit.paceSymbol)" } ?? (seg.comparisonActiveSeconds.map(DistanceFormat.clock) ?? "—"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        if let paceDelta = seg.paceDeltaSecondsPerKilometer {
                            Text("Pace difference: \(formattedPaceDelta(paceDelta))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(SlorunTheme.accent)
                                .monospacedDigit()
                        } else if !seg.bothCompleted {
                            Text("Pace delta omitted because one or both segments were not completed in full.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if seg.hasApproximateMeasurement {
                            Text("Includes approximate boundary measurement.")
                                .font(.caption2)
                                .foregroundStyle(SlorunTheme.warning)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Source Run Links

    private func sourceRunLinksSection(base: AnalyticsRunSummary, comp: AnalyticsRunSummary) -> some View {
        SlorunSection("Activity Details") {
            NavigationLink {
                StoredRunDetailView(id: base.id)
            } label: {
                Label("Open Run A (\(base.startedAt.formatted(date: .abbreviated, time: .omitted)))", systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))

            NavigationLink {
                StoredRunDetailView(id: comp.id)
            } label: {
                Label("Open Run B (\(comp.startedAt.formatted(date: .abbreviated, time: .omitted)))", systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(SlorunSecondaryButtonStyle(fullWidth: true))
        }
    }

    // MARK: - Formatting & Selection Helpers

    private func initializeSelectionIfNeeded() {
        guard !didInitializeSelection, summaries.count >= 2 else { return }
        didInitializeSelection = true

        if let initBase = initialBaselineID, let initComp = initialComparisonID,
           summaries.contains(where: { $0.id == initBase }),
           summaries.contains(where: { $0.id == initComp }),
           initBase != initComp {
            baselineID = initBase
            comparisonID = initComp
            return
        }

        if let initComp = initialComparisonID,
           let target = summaries.first(where: { $0.id == initComp }) {
            comparisonID = target.id
            // Pick closest comparable distance run as baseline, or fallback to next available run.
            let candidate = summaries
                .filter { $0.id != target.id }
                .min { lhs, rhs in
                    abs(lhs.distanceMeters - target.distanceMeters) < abs(rhs.distanceMeters - target.distanceMeters)
                }
            baselineID = candidate?.id ?? summaries.first { $0.id != target.id }?.id
            return
        }

        // Default: latest run is Comparison (B), previous run is Baseline (A).
        comparisonID = summaries[0].id
        baselineID = summaries[1].id
    }

    private func validateSelectionAgainstCurrentSummaries() {
        let valid = Set(summaries.map(\.id))
        guard summaries.count >= 2 else { return }
        if baselineID == nil || !valid.contains(baselineID!) {
            baselineID = summaries.last?.id
        }
        if comparisonID == nil || !valid.contains(comparisonID!) || comparisonID == baselineID {
            comparisonID = summaries.first { $0.id != baselineID }?.id
        }
    }

    private func signedDurationDelta(_ deltaSeconds: TimeInterval) -> String {
        let rounded = Int(deltaSeconds.rounded())
        if rounded == 0 { return "0:00" }
        let sign = rounded > 0 ? "+" : "-"
        return "\(sign)\(DistanceFormat.clock(Double(abs(rounded))))"
    }

    private func formattedPaceDelta(_ deltaPerKm: Double?) -> String {
        guard let deltaPerKm, deltaPerKm.isFinite else { return "—" }
        let unitDelta = deltaPerKm * format.unit.meters / 1_000
        let rounded = Int(unitDelta.rounded())
        if abs(rounded) <= 1 {
            return String(localized: "Even pace")
        }
        let clock = DistanceFormat.clock(Double(abs(rounded)))
        if rounded < 0 {
            return String(localized: "\(clock)/\(format.unit.symbol) faster")
        } else {
            return String(localized: "\(clock)/\(format.unit.symbol) slower")
        }
    }

    private func goalDescription(for run: AnalyticsRunSummary) -> String {
        if run.hasGoalIssue { return String(localized: "Goal data unavailable") }
        guard let goal = run.goal else { return String(localized: "No goal recorded") }
        if goal == .open { return String(localized: "Open Free Run") }
        if let progress = run.goalProgress {
            let status = progress.reached ? String(localized: "Reached") : String(localized: "Not reached")
            return "\(format.goalTitle(goal)) (\(status))"
        }
        return format.goalTitle(goal)
    }
}
