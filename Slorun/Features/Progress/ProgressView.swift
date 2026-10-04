import SwiftUI
import Charts

struct ProgressView: View {
    @State private var period: ProgressPeriod = .week
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var summary: ProgressPeriodPresentation { ProgressDemoData.period(period) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Label("Sample progress", systemImage: "info.circle").font(.body)
                Picker("Period", selection: $period) {
                    ForEach(ProgressPeriod.allCases, id: \.self) { period in
                        Text(verbatim: period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 44)
                Text("\(summary.start.formatted(date: .abbreviated, time: .omitted)) – \(summary.end.formatted(date: .abbreviated, time: .omitted))")
                    .font(.headline)
                Text("\(summary.totalDistance.formatted(.number.precision(.fractionLength(2)))) km")
                    .font(.largeTitle.weight(.bold)).monospacedDigit().accessibilityAddTraits(.isHeader)
                Text("\(summary.change.formatted(.number.sign(strategy: .always()).precision(.fractionLength(2)))) km vs previous period")
                    .font(.headline)
                Text(verbatim: summary.comparison).font(.body).foregroundStyle(.secondary)
                Text("Distance · kilometers").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if !dynamicTypeSize.isAccessibilitySize {
                    Chart(summary.distances) { sample in
                        BarMark(x: .value("Date", sample.date, unit: .day), y: .value("Distance (km)", sample.kilometers))
                            .foregroundStyle(SlorunTheme.accent)
                    }
                    .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.day()) } }
                    .chartYAxisLabel("km")
                    .frame(height: 180)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Sample distance chart")
                    .accessibilityValue(Text("\(summary.totalDistance.formatted()) kilometers across \(summary.runs.count) runs. Daily distances are listed below."))
                }
                // Always offer the exact chart values as text, including zero-distance days.
                VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                    ForEach(summary.distances) { sample in
                        Text("\(sample.date.formatted(.dateTime.month(.abbreviated).day())): \(sample.kilometers.formatted()) km")
                    }
                }
                .font(.body)
                Text("\(summary.runs.count) runs this \(period.title.lowercased())")
                    .font(.title2.weight(.semibold))
                Text("Consistency builds one run at a time.").foregroundStyle(.secondary)
                Text("Sample personal records").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(ProgressDemoData.records.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                        Text(verbatim: ProgressDemoData.records[index].title).font(.headline)
                        Text(verbatim: ProgressDemoData.records[index].value).font(.title2).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Recent history").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(RunDemoData.recent.indices, id: \.self) { index in
                    NavigationLink { RunDetailView(snapshot: RunDemoData.recent[index]) } label: {
                        RunSummaryRow(run: RunDemoData.recent[index]).foregroundStyle(.primary)
                    }
                    Divider()
                }
                Text("All values are demonstration data. No analytics engine or real activity history is connected.").foregroundStyle(.secondary)
            }
            .padding(SlorunSpacing.standard)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Progress")
    }
}

#Preview { NavigationStack { ProgressView() }.tint(SlorunTheme.accent) }
#Preview("Dark") { NavigationStack { ProgressView() }.preferredColorScheme(.dark).tint(SlorunTheme.accent) }
#Preview("Large text") { NavigationStack { ProgressView() }.environment(\.dynamicTypeSize, .accessibility3) }
