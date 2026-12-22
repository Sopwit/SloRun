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
                SlorunSectionHeading("Running performance")
                RunStoreNotice()
                if store.historyError == nil {
                    if dynamicTypeSize.isAccessibilitySize {
                        periodPicker.pickerStyle(.menu)
                    } else {
                        periodPicker.pickerStyle(.segmented)
                    }
                    Text("\(summary.start.formatted(date: .abbreviated, time: .omitted)) – \(summary.end.formatted(date: .abbreviated, time: .omitted))")
                        .font(.headline)
                    Text(format.distance(meters: summary.totalDistance * 1000))
                        .font(SlorunTypography.hero).monospacedDigit()
                    Text("\(summary.runs.count) saved \(summary.runs.count == 1 ? "run" : "runs") this \(period.title.lowercased())").font(.headline)
                    Text("Active duration: \(RunSessionSnapshot.clock(Int(min(Double(Int.max / 2), summary.runs.reduce(0) { $0 + ($1.snapshot.recordedRun?.metrics.activeSeconds ?? 0) }))))")
                    if let prior = summary.comparisonDistance {
                        let difference = summary.totalDistance - prior
                        let symbol = difference == 0 ? "equal" : difference > 0 ? "arrow.up" : "arrow.down"
                        Label("\(format.number(meters: difference * 1000, signed: true)) \(format.unit.symbol) vs equivalent prior period", systemImage: symbol)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("More saved history is needed for a prior-period comparison.").foregroundStyle(.secondary)
                    }
                    if summary.runs.isEmpty {
                        ContentUnavailableView("No runs this period", systemImage: "chart.bar",
                                               description: Text("Completed Free Runs will build your progress. Sample workouts are excluded."))
                    } else {
                        SlorunSectionHeading("Distance · \(format.unit.title.lowercased())")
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
                    if !store.history.isEmpty {
                        SlorunSection("Recent activity") {
                            ForEach(Array(store.history.prefix(3))) { entry in
                                NavigationLink { StoredRunDetailView(id: entry.id) } label: {
                                    SlorunCard { RunSummaryRow(run: entry.snapshot).foregroundStyle(.primary) }
                                }
                            }
                        }
                    }
                }
                let scheduledPlans = store.training.plans.filter { $0.lifecycle != .draft }
                if !scheduledPlans.isEmpty || store.training.error != nil {
                    SlorunSection("Training adherence") {
                        if let error = store.training.error {
                            SlorunFeedback(title: "Plans unavailable", message: error, kind: .error)
                        }
                        ForEach(scheduledPlans) { plan in
                            NavigationLink { TrainingPlanDetailView(id: plan.id) } label: {
                                SlorunCard { TrainingPlanSummary(plan: plan).foregroundStyle(.primary) }
                            }
                        }
                    }
                }
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(SlorunSecondaryButtonStyle())
            }
            .slorunReadingColumn()
        }
        .background(SlorunTheme.background)
        .navigationTitle("Progress")
    }
    private var periodPicker: some View {
        Picker("Period", selection: $period) {
            ForEach(ProgressPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .frame(minHeight: SlorunLayout.minimumTarget)
    }
}

#Preview { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
