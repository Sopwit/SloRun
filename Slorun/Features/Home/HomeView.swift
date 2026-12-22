import SwiftUI

struct HomeView: View {
    @Environment(\.distanceFormat) private var format
    @Environment(RunStore.self) private var store
    var openRun: () -> Void = {}
    var weatherAuthorized = false
    private var week: RunPeriodSummary { RunStatistics.period(.week, history: store.history) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                Button(action: openRun) {
                    Label("Prepare Run", systemImage: "figure.run")
                }
                .buttonStyle(SlorunPrimaryButtonStyle())
                .accessibilityHint("Opens Run preparation. Does not start recording.")
                RunRecoveryNotice()
                RunStoreNotice()
                if store.historyError == nil {
                    SlorunCard {
                        SlorunSectionHeading("This week")
                        Text(format.distance(meters: week.totalDistance * 1000))
                            .font(SlorunTypography.hero).monospacedDigit()
                        Text("\(week.runs.count) saved \(week.runs.count == 1 ? "run" : "runs")")
                    }
                }
                RunWeatherCard(surface: .home(openRun: openRun), authorized: weatherAuthorized)
                TrainingHomeCard()
                if store.historyError == nil || !store.history.isEmpty {
                    SlorunSectionHeading("Recent activity")
                }
                if store.history.isEmpty, store.historyError == nil {
                    ContentUnavailableView("No saved runs", systemImage: "figure.run",
                                           description: Text("Finish a run to see your activity here."))
                }
                ForEach(Array(store.history.prefix(3))) { entry in
                    NavigationLink { StoredRunDetailView(id: entry.id) } label: {
                        SlorunCard { RunSummaryRow(run: entry.snapshot).foregroundStyle(.primary) }
                    }
                }
                NavigationLink("Run History") { RunHistoryView() }.buttonStyle(SlorunSecondaryButtonStyle())
            }
            .slorunReadingColumn()
        }
        .background(SlorunTheme.background)
        .navigationTitle("Home")
    }
}

#Preview("Empty history") { AppRootView() }
#Preview("Dark • large") { AppRootView().preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
