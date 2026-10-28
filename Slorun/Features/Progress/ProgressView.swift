import SwiftUI
import Charts

struct ProgressView: View {
    @Environment(RunStore.self) private var store
    @State private var period: ProgressPeriod = .week
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var summary: RunPeriodSummary { RunStatistics.period(period, history: store.history) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                if !store.training.plans.isEmpty {
                    VStack(alignment: .leading, spacing: SlorunSpacing.standard) {
                        Text("Training adherence").font(.title2.weight(.semibold))
                        ForEach(store.training.plans.filter { $0.lifecycle != .draft }) { plan in
                            NavigationLink { TrainingPlanDetailView(id: plan.id) } label: { TrainingPlanSummary(plan: plan).foregroundStyle(.primary) }
                        }
                    }
                }
                Text("Recorded running performance").font(.title2.weight(.semibold))
                RunStoreNotice()
                if store.historyError == nil {
                    Picker("Period", selection: $period) {
                        ForEach(ProgressPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                    Text("\(summary.start.formatted(date: .abbreviated, time: .omitted)) – \(summary.end.formatted(date: .abbreviated, time: .omitted))")
                        .font(.headline)
                    Text("\(summary.totalDistance.formatted(.number.precision(.fractionLength(2)))) km")
                        .font(.largeTitle.weight(.bold)).monospacedDigit().accessibilityAddTraits(.isHeader)
                    Text("\(summary.runs.count) saved \(summary.runs.count == 1 ? "run" : "runs") this \(period.title.lowercased())").font(.headline)
                    Text("Active duration: \(RunSessionSnapshot.clock(Int(min(Double(Int.max / 2), summary.runs.reduce(0) { $0 + ($1.snapshot.recordedRun?.metrics.activeSeconds ?? 0) }))))")
                    if let prior = summary.comparisonDistance {
                        Text("\((summary.totalDistance - prior).formatted(.number.sign(strategy: .always()).precision(.fractionLength(2)))) km vs saved runs in the equivalent prior period")
                    } else {
                        Text("More saved history is needed for a prior-period comparison.").foregroundStyle(.secondary)
                    }
                    if summary.runs.isEmpty {
                        ContentUnavailableView("No runs this period", systemImage: "chart.bar",
                                               description: Text("Completed Free Runs will build your progress. Sample workouts are excluded."))
                    } else {
                        Text("Distance · kilometers").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        if !dynamicTypeSize.isAccessibilitySize {
                            Chart(summary.distances) { sample in
                                BarMark(x: .value("Date", sample.date, unit: .day), y: .value("Distance (km)", sample.kilometers))
                                    .foregroundStyle(SlorunTheme.accent)
                            }
                            .chartXAxis { AxisMarks(values: .stride(by: .day, count: period == .week ? 1 : 5)) { _ in AxisValueLabel(format: .dateTime.day()) } }
                            .chartYAxisLabel("km")
                            .frame(height: 180)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Saved run distance chart")
                            .accessibilityValue(Text("\(summary.totalDistance.formatted()) kilometers across \(summary.runs.count) runs. Daily distances are listed below."))
                        }
                        ForEach(summary.distances) { sample in
                            Text("\(sample.date.formatted(.dateTime.month(.abbreviated).day())): \(sample.kilometers.formatted()) km")
                        }
                    }
                    Text("Personal records").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if let longest = RunStatistics.longestRun(store.history) {
                        LabeledContent("Longest saved run", value: "\(longest.formatted(.number.precision(.fractionLength(2)))) km")
                    } else { Text("Record a run to establish your longest distance.").foregroundStyle(.secondary) }
                    if let fastest = RunStatistics.fastestKilometer(store.history) {
                        LabeledContent("Fastest completed 1K split", value: RunSessionSnapshot.clock(Int(fastest.rounded())))
                        Text("Uses recorded active split time.").font(.caption).foregroundStyle(.secondary)
                    } else { Text("A completed kilometer split is needed for a 1K record.").foregroundStyle(.secondary) }
                    Text("Recent activity").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(Array(store.history.prefix(3))) { entry in
                        NavigationLink { StoredRunDetailView(id: entry.id) } label: { RunSummaryRow(run: entry.snapshot).foregroundStyle(.primary) }
                        Divider()
                    }
                }
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(.bordered)
            }
            .padding(SlorunSpacing.standard)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Progress")
    }
}

#Preview { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
