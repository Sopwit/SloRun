import SwiftUI

struct HomeView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(RunStore.self) private var store
    var openRun: () -> Void = {}
    private var week: RunPeriodSummary { RunStatistics.period(.week, history: store.history) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                    Text(Date.now, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("Make time for your next run.").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                }
                Button(action: openRun) {
                    Text("Free Run").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .accessibilityHint("Opens Run preparation. Does not start recording.")
                RunRecoveryNotice()
                RunStoreNotice()
                if store.historyError == nil {
                    VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                        Text("This week").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text(format.distance(meters: week.totalDistance * 1000))
                            .font(.largeTitle.weight(.bold)).monospacedDigit()
                        Text("\(week.runs.count) saved \(week.runs.count == 1 ? "run" : "runs")")
                    }
                }
                Text("Recent activity").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if store.history.isEmpty, store.historyError == nil {
                    ContentUnavailableView("No saved runs", systemImage: "figure.run",
                                           description: Text("Finish a Free Run to see your activity here."))
                }
                ForEach(Array(store.history.prefix(3))) { entry in
                    NavigationLink { StoredRunDetailView(id: entry.id) } label: {
                        RunSummaryRow(run: entry.snapshot).foregroundStyle(.primary)
                    }
                    Divider()
                }
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(.bordered)
                TrainingHomeCard()
            }
            .padding(SlorunSpacing.standard)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Home")
    }
}

#Preview("Empty history") { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
