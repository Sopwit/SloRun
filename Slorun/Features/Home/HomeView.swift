import SwiftUI

struct HomeView: View {
    var openRun: () -> Void = {}
    let runs: [RunSessionSnapshot]

    init(runs: [RunSessionSnapshot] = RunDemoData.recent, openRun: @escaping () -> Void = {}) {
        self.runs = runs
        self.openRun = openRun
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SlorunSpacing.large) {
                VStack(alignment: .leading, spacing: SlorunSpacing.small) {
                    Text(PlanDemoData.today, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("Make time for your next run.").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Label("Sample week • October 2026", systemImage: "info.circle").font(.body)
                }
                if let workout = PlanDemoData.week.today {
                    Text("Today’s workout").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    WorkoutCard(workout: workout)
                    NavigationLink { WorkoutDetailView(workout: workout) } label: { Text("Start Workout") }
                        .buttonStyle(SlorunPrimaryButtonStyle())
                        .accessibilityHint("Opens a sample workout preview. Structured execution is unavailable.")
                    Text("Preview the sample workout; structured execution is not available.")
                        .font(.body).foregroundStyle(.secondary)
                }
                Button(action: openRun) {
                    Text("Free Run").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Opens Run preparation. Does not start recording.")
                VStack(alignment: .leading, spacing: SlorunSpacing.medium) {
                    Text("This week").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    let week = ProgressDemoData.period(.week)
                    Text("\(week.totalDistance.formatted(.number.precision(.fractionLength(2)))) km")
                        .font(.largeTitle.weight(.bold)).monospacedDigit()
                    Text("\(week.runs.count) runs • \(ProgressDemoData.weeklyGoalKilometers.formatted()) km sample goal")
                    SwiftUI.ProgressView(value: week.totalDistance, total: ProgressDemoData.weeklyGoalKilometers)
                        .accessibilityLabel("Sample weekly distance goal")
                        .accessibilityValue(Text("\(week.totalDistance.formatted()) of \(ProgressDemoData.weeklyGoalKilometers.formatted()) kilometers"))
                }
                Text("Recent activity").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if runs.isEmpty {
                    ContentUnavailableView("No sample runs", systemImage: "figure.run", description: Text("Recent activities will appear here."))
                } else {
                    ForEach(runs.indices, id: \.self) { index in
                        NavigationLink { RunDetailView(snapshot: runs[index]) } label: {
                            RunSummaryRow(run: runs[index]).foregroundStyle(.primary)
                        }
                        Divider()
                    }
                }
                Text("All activity and progress shown here is sample data, not your recorded history.")
                    .font(.body).foregroundStyle(.secondary)
            }
            .padding(SlorunSpacing.standard)
        }
        .background(SlorunTheme.background)
        .navigationTitle("Home")
    }
}

#Preview { NavigationStack { HomeView() }.tint(SlorunTheme.accent) }
#Preview("Dark • large") { NavigationStack { HomeView() }.preferredColorScheme(.dark).environment(\.dynamicTypeSize, .accessibility3) }
#Preview("Empty history") { NavigationStack { HomeView(runs: []) } }
