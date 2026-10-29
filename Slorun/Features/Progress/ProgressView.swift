import SwiftUI
import Charts

struct ProgressView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(RunStore.self) private var store
    @State private var period: ProgressPeriod = .week
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var summary: RunPeriodSummary { RunStatistics.period(period, history: store.history) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                if !store.training.plans.isEmpty {
                    VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                        SlorunSectionHeading("Training adherence")
                        ForEach(store.training.plans.filter { $0.lifecycle != .draft }) { plan in
                            NavigationLink { TrainingPlanDetailView(id: plan.id) } label: { TrainingPlanSummary(plan: plan).foregroundStyle(.primary) }
                        }
                    }
                }
                SlorunSectionHeading("Recorded running performance")
                RunStoreNotice()
                if store.historyError == nil {
                    if dynamicTypeSize.isAccessibilitySize {
                        Picker("Period", selection: $period) {
                            ForEach(ProgressPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .frame(minHeight: 44)
                    } else {
                        Picker("Period", selection: $period) {
                            ForEach(ProgressPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(minHeight: 44)
                    }
                    Text("\(summary.start.formatted(date: .abbreviated, time: .omitted)) – \(summary.end.formatted(date: .abbreviated, time: .omitted))")
                        .font(.headline)
                    Text(format.distance(meters: summary.totalDistance * 1000))
                        .font(SlorunTypography.hero).monospacedDigit().accessibilityAddTraits(.isHeader)
                    Text("\(summary.runs.count) saved \(summary.runs.count == 1 ? "run" : "runs") this \(period.title.lowercased())").font(.headline)
                    Text("Active duration: \(RunSessionSnapshot.clock(Int(min(Double(Int.max / 2), summary.runs.reduce(0) { $0 + ($1.snapshot.recordedRun?.metrics.activeSeconds ?? 0) }))))")
                    if let prior = summary.comparisonDistance {
                        Text("\(format.number(meters: (summary.totalDistance - prior) * 1000, signed: true)) \(format.unit.symbol) vs saved runs in the equivalent prior period")
                    } else {
                        Text("More saved history is needed for a prior-period comparison.").foregroundStyle(.secondary)
                    }
                    if summary.runs.isEmpty {
                        ContentUnavailableView("No runs this period", systemImage: "chart.bar",
                                               description: Text("Completed Free Runs will build your progress. Sample workouts are excluded."))
                    } else {
                        Text("Distance · \(format.unit.title.lowercased())").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        if !dynamicTypeSize.isAccessibilitySize {
                            Chart(summary.distances) { sample in
                                BarMark(x: .value("Date", sample.date, unit: .day), y: .value("Distance", format.value(meters: sample.kilometers * 1000)))
                                    .foregroundStyle(SlorunTheme.accent)
                            }
                            .chartXAxis { AxisMarks(values: .stride(by: .day, count: period == .week ? 1 : 5)) { _ in AxisValueLabel(format: .dateTime.day()) } }
                            .chartYAxisLabel(format.unit.symbol)
                            .frame(height: 180)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Saved run distance chart")
                            .accessibilityValue(Text("\(format.distance(meters: summary.totalDistance * 1000)) across \(summary.runs.count) runs. Daily distances are listed below."))
                        }
                        ForEach(summary.distances) { sample in
                            Text("\(sample.date.formatted(.dateTime.month(.abbreviated).day())): \(format.distance(meters: sample.kilometers * 1000))")
                        }
                    }
                    SlorunSectionHeading("Personal records")
                    if let longest = RunStatistics.longestRun(store.history) {
                        LabeledContent("Longest saved run", value: format.distance(meters: longest * 1000))
                    } else { Text("Record a run to establish your longest distance.").foregroundStyle(.secondary) }
                    if let fastest = RunStatistics.fastestKilometer(store.history) {
                        LabeledContent("Fastest completed 1K split", value: RunSessionSnapshot.clock(Int(fastest.rounded())))
                        Text("Uses recorded active split time.").font(.caption).foregroundStyle(.secondary)
                    } else { Text("A completed kilometer split is needed for a 1K record.").foregroundStyle(.secondary) }
                    SlorunSectionHeading("Recent activity")
                    ForEach(Array(store.history.prefix(3))) { entry in
                        NavigationLink { StoredRunDetailView(id: entry.id) } label: { SlorunCard { RunSummaryRow(run: entry.snapshot).foregroundStyle(.primary) } }
                        }
                }
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(SlorunSecondaryButtonStyle())
            }
            .frame(maxWidth: SlorunLayout.readingWidth, alignment: .leading)
            .padding(SlorunSpacing.standard)
            .frame(maxWidth: .infinity)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Progress")
    }
}

#Preview { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
